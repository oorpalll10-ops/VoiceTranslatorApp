import SwiftUI
import Speech
import AVFoundation

@main
struct VoiceTranslatorApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var recognizedText = "Нажмите кнопку ниже и просто говорите..."
    @State private var translatedText = "Перевод появится автоматически"
    @State private var isActive = false
    @State private var isRuToEn = true
    
    @StateObject private var liveTranslator = LiveTranslatorManager()
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Синхронный переводчик")
                .font(.title2).bold()
            
            Button(action: {
                isRuToEn.toggle()
                if isActive {
                    liveTranslator.restart(isRuToEn: isRuToEn)
                }
            }) {
                Text(isRuToEn ? "🇷🇺 Русский ➔ 🇺🇸 Английский" : "🇺🇸 Английский ➔ 🇷🇺 Русский")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.blue.opacity(0.15))
                    .cornerRadius(12)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Слышу сейчас:")
                    .font(.subheadline).bold()
                ScrollView {
                    Text(recognizedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
                .frame(height: 130)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(isActive ? Color.green : Color.gray, lineWidth: 1.5))
            }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Мгновенный перевод:")
                    .font(.subheadline).bold()
                ScrollView {
                    Text(translatedText)
                        .foregroundColor(.purple)
                        .font(.title3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
                .frame(height: 130)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.purple, lineWidth: 1.5))
            }
            
            Spacer()
            
            Button(action: {
                if !isActive {
                    liveTranslator.requestPermissions { granted in
                        if granted {
                            isActive = true
                            recognizedText = "Слушаю..."
                            translatedText = ""
                            liveTranslator.start(
                                isRuToEn: isRuToEn,
                                onPartialText: { liveText in
                                    recognizedText = liveText
                                },
                                onTranslated: { finalOriginal, finalTranslation in
                                    recognizedText = finalOriginal
                                    translatedText = finalTranslation
                                }
                            )
                        } else {
                            recognizedText = "Нет доступа к микрофону или распознаванию речи в настройках iPhone."
                        }
                    }
                } else {
                    isActive = false
                    liveTranslator.stop()
                }
            }) {
                Text(isActive ? "⏹ Выключить переводчик" : "🎙 Включить переводчик")
                    .font(.title3).bold()
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .background(isActive ? Color.red : Color.green)
                    .cornerRadius(30)
            }
        }
        .padding(24)
    }
}

final class LiveTranslatorManager: ObservableObject {
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    
    private var pauseTimer: Timer?
    private var currentTranscript = ""
    private var lastTranslatedSentence = ""
    private var isRunning = false
    private var currentIsRuToEn = true
    private var currentDataTask: URLSessionDataTask?
    
    private var onPartial: ((String) -> Void)?
    private var onFinalTranslated: ((String, String) -> Void)?
    
    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
                DispatchQueue.main.async {
                    completion(status == .authorized && micGranted)
                }
            }
        }
    }
    
    func start(isRuToEn: Bool, onPartialText: @escaping (String) -> Void, onTranslated: @escaping (String, String) -> Void) {
        self.currentIsRuToEn = isRuToEn
        self.onPartial = onPartialText
        self.onFinalTranslated = onTranslated
        self.isRunning = true
        startSession()
    }
    
    func restart(isRuToEn: Bool) {
        self.currentIsRuToEn = isRuToEn
        if isRunning {
            stopEngineOnly()
            startSession()
        }
    }
    
    func stop() {
        isRunning = false
        pauseTimer?.invalidate()
        currentDataTask?.cancel()
        stopEngineOnly()
    }
    
    private func stopEngineOnly() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }
    
    private func startSession() {
        guard isRunning else { return }
        stopEngineOnly()
        currentTranscript = ""
        lastTranslatedSentence = ""
        
        let localeId = currentIsRuToEn ? "ru-RU" : "en-US"
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
        
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        
        request = SFSpeechAudioBufferRecognitionRequest()
        guard let request = request else { return }
        request.shouldReportPartialResults = true
        if #available(iOS 13, *) {
            request.requiresOnDeviceRecognition = false
        }
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 512, format: format) { buffer, _ in
            request.append(buffer)
        }
        
        audioEngine.prepare()
        try? audioEngine.start()
        
        task = recognizer?.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self, self.isRunning else { return }
            
            if let result = result {
                let text = result.bestTranscription.formattedString
                DispatchQueue.main.async {
                    self.currentTranscript = text
                    self.onPartial?(text)
                    self.resetPauseTimer()
                }
                
                if result.isFinal {
                    DispatchQueue.main.async {
                        self.triggerFastTranslation()
                    }
                }
            }
            
            if error != nil && self.isRunning {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    if self.isRunning { self.startSession() }
                }
            }
        }
    }
    
    private func resetPauseTimer() {
        pauseTimer?.invalidate()
        // Пауза 0.8 секунды после слова запускает мгновенный перевод и озвучку
        pauseTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { [weak self] _ in
            self?.triggerFastTranslation()
        }
    }
    
    private func triggerFastTranslation() {
        pauseTimer?.invalidate()
        let fullText = currentTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fullText.isEmpty, fullText != lastTranslatedSentence else { return }
        
        // Берем только новую произнесенную часть, чтобы не переводить заново весь длинный текст
        var phraseToTranslate = fullText
        if !lastTranslatedSentence.isEmpty && fullText.hasPrefix(lastTranslatedSentence) {
            phraseToTranslate = String(fullText.dropFirst(lastTranslatedSentence.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        
        guard !phraseToTranslate.isEmpty else { return }
        lastTranslatedSentence = fullText
        
        let sl = currentIsRuToEn ? "ru" : "en"
        let tl = currentIsRuToEn ? "en" : "ru"
        let voiceLang = currentIsRuToEn ? "en-US" : "ru-RU"
        
        fastTranslate(text: phraseToTranslate, from: sl, to: tl) { [weak self] translated in
            guard let self = self, self.isRunning else { return }
            DispatchQueue.main.async {
                self.onFinalTranslated?(phraseToTranslate, translated)
                self.speak(text: translated, language: voiceLang)
                
                // Если накопилось больше 120 символов, перезапускаем буфер речи для максимальной скорости
                if self.currentTranscript.count > 120 {
                    self.startSession()
                }
            }
        }
    }
    
    private func fastTranslate(text: String, from: String, to: String, completion: @escaping (String) -> Void) {
        currentDataTask?.cancel()
        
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
        req.timeoutInterval = 3.0
        
        currentDataTask = URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let sentences = json.first as? [[Any]] {
                let translated = sentences.compactMap { $0.first as? String }.joined()
                if !translated.isEmpty {
                    completion(translated)
                    return
                }
            }
            
            var backup = URLComponents()
            backup.scheme = "https"
            backup.host = "api.mymemory.translated.net"
            backup.path = "/get"
            backup.queryItems = [
                URLQueryItem(name: "q", value: text),
                URLQueryItem(name: "langpair", value: "\(from)|\(to)")
            ]
            guard let backupUrl = backup.url else { return }
            URLSession.shared.dataTask(with: backupUrl) { bData, _, _ in
                if let bData = bData,
                   let dict = try? JSONSerialization.jsonObject(with: bData) as? [String: Any],
                   let resp = dict["responseData"] as? [String: Any],
                   let translated = resp["translatedText"] as? String {
                    completion(translated)
                }
            }.resume()
        }
        currentDataTask?.resume()
    }
    
    private func speak(text: String, language: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = 0.54
        synthesizer.speak(utterance)
    }
}
