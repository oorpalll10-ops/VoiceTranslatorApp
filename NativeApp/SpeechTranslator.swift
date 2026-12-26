import Foundation
import Speech
import AVFoundation

final class LiveTranslatorManager: NSObject, ObservableObject {
    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    
    private var pauseTimer: Timer?
    private var fullTranscript = ""
    private var lastTranslatedText = ""
    private var isRunning = false
    private var isRuToEn = true
    private var activeNetworkTask: URLSessionDataTask?
    
    private var onLive: ((String) -> Void)?
    private var onDone: ((String, String) -> Void)?
    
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
        beginContinuousListening()
    }
    
    func switchLanguage(isRuToEn: Bool) {
        self.isRuToEn = isRuToEn
        if isRunning {
            cleanUpEngine()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                if self.isRunning { self.beginContinuousListening() }
            }
        }
    }
    
    func stop() {
        isRunning = false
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
    
    private func beginContinuousListening() {
        guard isRunning else { return }
        cleanUpEngine()
        fullTranscript = ""
        lastTranslatedText = ""
        
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers])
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
            guard let self = self, self.isRunning else { return }
            
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.fullTranscript = text
                    self.onLive?(text)
                    self.scheduleTranslation()
                }
                if result.isFinal {
                    DispatchQueue.main.async {
                        self.translateNewWords()
                        if self.isRunning { self.beginContinuousListening() }
                    }
                }
            }
            
            if error != nil && self.isRunning {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    if self.isRunning { self.beginContinuousListening() }
                }
            }
        }
    }
    
    private func scheduleTranslation() {
        pauseTimer?.invalidate()
        let timer = Timer(timeInterval: 0.85, repeats: false) { [weak self] _ in
            self?.translateNewWords()
        }
        RunLoop.main.add(timer, forMode: .common)
        pauseTimer = timer
    }
    
    private func translateNewWords() {
        pauseTimer?.invalidate()
        let current = fullTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty, current != lastTranslatedText else { return }
        
        var delta = current
        if !lastTranslatedText.isEmpty && current.lowercased().hasPrefix(lastTranslatedText.lowercased()) {
            delta = String(current.dropFirst(lastTranslatedText.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !delta.isEmpty else { return }
        lastTranslatedText = current
        
        let sl = isRuToEn ? "ru" : "en"
        let tl = isRuToEn ? "en" : "ru"
        let voiceLang = isRuToEn ? "en-US" : "ru-RU"
        
        fetchTranslation(text: delta, from: sl, to: tl) { [weak self] translated in
            guard let self = self, self.isRunning else { return }
            DispatchQueue.main.async {
                self.onDone?(current, translated)
                self.speak(text: translated, language: voiceLang)
                
                // Перезапускаем буфер только когда накопилось много слов, чтобы не терять скорость
                if self.fullTranscript.count > 150 {
                    self.beginContinuousListening()
                }
            }
        }
    }
    
    private func fetchTranslation(text: String, from: String, to: String, completion: @escaping (String) -> Void) {
        activeNetworkTask?.cancel()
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
        guard let url = components.url else { return }
        
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)", forHTTPHeaderField: "User-Agent")
        
        activeNetworkTask = URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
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
            self.fetchBackupTranslation(text: text, from: from, to: to, completion: completion)
        }
        activeNetworkTask?.resume()
    }
    
    private func fetchBackupTranslation(text: String, from: String, to: String, completion: @escaping (String) -> Void) {
        var backup = URLComponents()
        backup.scheme = "https"
        backup.host = "api.mymemory.translated.net"
        backup.path = "/get"
        let pair = from + "|" + to
        backup.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: pair)
        ]
        guard let backupUrl = backup.url else { return }
        
        URLSession.shared.dataTask(with: backupUrl) { bData, _, _ in
            if let bData = bData,
               let dict = try? JSONSerialization.jsonObject(with: bData) as? [String: Any],
               let resp = dict["responseData"] as? [String: Any],
               let translated = resp["translatedText"] as? String,
               !translated.isEmpty {
                completion(translated)
            }
        }.resume()
    }
    
    private func speak(text: String, language: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = 0.56
        synthesizer.speak(utterance)
    }
}
