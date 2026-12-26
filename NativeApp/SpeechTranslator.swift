import Foundation
import Speech
import AVFoundation

final class LiveTranslatorManager: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    
    private var pauseTimer: Timer?
    private var currentTranscript = ""
    private var isRunning = false
    private var isBusy = false
    private var isRuToEn = true
    private var activeNetworkTask: URLSessionDataTask?
    private var sessionGeneration = 0
    
    private var onLive: ((String) -> Void)?
    private var onDone: ((String, String) -> Void)?
    
    override init() {
        super.init()
        synthesizer.delegate = self
    }
    
    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
                DispatchQueue.main.async {
                    completion(status == .authorized && micGranted)
                }
            }
        }
    }
    
    func start(isRuToEn: Bool, onLiveText: @escaping (String) -> Void, onTranslated: @escaping (String, String) -> Void) {
        self.isRuToEn = isRuToEn
        self.onLive = onLiveText
        self.onDone = onTranslated
        self.isRunning = true
        self.isBusy = false
        resetAndStartListening()
    }
    
    func switchLanguage(isRuToEn: Bool) {
        self.isRuToEn = isRuToEn
        if isRunning {
            isBusy = false
            resetAndStartListening()
        }
    }
    
    func stop() {
        isRunning = false
        isBusy = false
        sessionGeneration += 1
        pauseTimer?.invalidate()
        pauseTimer = nil
        activeNetworkTask?.cancel()
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        cleanUpEngine()
    }
    
    private func cleanUpEngine() {
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        if let engine = audioEngine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
    }
    
    private func resetAndStartListening() {
        guard isRunning else { return }
        sessionGeneration += 1
        let activeGen = sessionGeneration
        
        pauseTimer?.invalidate()
        pauseTimer = nil
        currentTranscript = ""
        isBusy = false
        cleanUpEngine()
        
        onLive?("Слушаю...")
        
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        
        let engine = AVAudioEngine()
        self.audioEngine = engine
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        self.request = req
        
        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0 && format.channelCount > 0 else { return }
        
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }
        
        engine.prepare()
        guard (try? engine.start()) != nil else {
            cleanUpEngine()
            return
        }
        
        let localeId = isRuToEn ? "ru-RU" : "en-US"
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
        
        task = recognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self = self, self.isRunning, !self.isBusy, self.sessionGeneration == activeGen else { return }
            
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    guard self.sessionGeneration == activeGen, !self.isBusy else { return }
                    self.currentTranscript = text
                    self.onLive?(text)
                    self.schedulePauseTimer()
                }
            }
            
            if error != nil && self.isRunning && !self.isBusy && self.sessionGeneration == activeGen {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    if self.isRunning && !self.isBusy && self.sessionGeneration == activeGen {
                        self.resetAndStartListening()
                    }
                }
            }
        }
    }
    private func schedulePauseTimer() {
        pauseTimer?.invalidate()
        let timer = Timer(timeInterval: 1.5, repeats: false) { [weak self] _ in
            self?.finishPhraseAndTranslate()
        }
        RunLoop.main.add(timer, forMode: .common)
        pauseTimer = timer
    }
    
    private func finishPhraseAndTranslate() {
        pauseTimer?.invalidate()
        guard !isBusy else { return }
        
        let phrase = currentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty else { return }
        
        isBusy = true
        cleanUpEngine()
        onLive?("Перевожу...")
        
        let targetLangName = isRuToEn ? "English" : "Russian"
        let sl = isRuToEn ? "ru" : "en"
        let tl = isRuToEn ? "en" : "ru"
        let voiceLang = isRuToEn ? "en-US" : "ru-RU"
        
        askAIAgentToTranslate(text: phrase, targetLanguage: targetLangName, sl: sl, tl: tl) { [weak self] translated in
            guard let self = self, self.isRunning else { return }
            DispatchQueue.main.async {
                self.onDone?(phrase, translated)
                self.speak(text: translated, language: voiceLang)
            }
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if self.isRunning {
                self.resetAndStartListening()
            }
        }
    }
    
    private func askAIAgentToTranslate(text: String, targetLanguage: String, sl: String, tl: String, completion: @escaping (String) -> Void) {
        activeNetworkTask?.cancel()
        
        var components = URLComponents()
        components.scheme = "https"
        components.host = "text." + "pollinations.ai"
        components.path = "/openai"
        
        guard let url = components.url else {
            fetchFallbackTranslation(text: text, from: sl, to: tl, completion: completion)
            return
        }
        
        let systemPrompt = "You are a simultaneous voice interpreter. Fix speech-to-text typos by context and translate naturally into \(targetLanguage). Reply ONLY with the final translation."
        
        let payload: [String: Any] = [
            "model": "openai",
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": text]
            ],
            "temperature": 0.3
        ]
        
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 2.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        
        activeNetworkTask = URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self else { return }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let choices = json["choices"] as? [[Any]],
               let message = choices.first?["message"] as? [String: Any],
               let content = message["content"] as? String {
                let cleaned = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    completion(cleaned)
                    return
                }
            }
            self.fetchFallbackTranslation(text: text, from: sl, to: tl, completion: completion)
        }
        activeNetworkTask?.resume()
    }
    
    private func fetchFallbackTranslation(text: String, from: String, to: String, completion: @escaping (String) -> Void) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "translate." + "googleapis.com"
        components.path = "/translate_a/single"
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: from),
            URLQueryItem(name: "tl", value: to),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        guard let url = components.url else {
            DispatchQueue.main.async { if self.isRunning { self.resetAndStartListening() } }
            return
        }
        
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            guard let self = self else { return }
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let sentences = json.first as? [[Any]] {
                let translated = sentences.compactMap { $0.first as? String }.joined()
                if !translated.isEmpty {
                    completion(translated)
                    return
                }
            }
            DispatchQueue.main.async {
                if self.isRunning { self.resetAndStartListening() }
            }
        }.resume()
    }
    
    private func speak(text: String, language: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = 0.55
        synthesizer.speak(utterance)
    }
}
