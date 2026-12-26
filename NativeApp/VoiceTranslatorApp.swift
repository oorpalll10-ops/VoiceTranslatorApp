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
    @State private var recognizedText = "Нажмите кнопку ниже и скажите фразу..."
    @State private var translatedText = "Здесь появится перевод"
    @State private var isListening = false
    @State private var isRuToEn = true
    
    @StateObject private var speechManager = SpeechManager()
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Голосовой переводчик")
                .font(.title2).bold()
            
            Button(action: {
                isRuToEn.toggle()
            }) {
                Text(isRuToEn ? "🇷🇺 Русский ➔ 🇺🇸 Английский" : "🇺🇸 Английский ➔ 🇷🇺 Русский")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.blue.opacity(0.15))
                    .cornerRadius(12)
            }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Распознанный текст:")
                    .font(.subheadline).bold()
                ScrollView {
                    Text(recognizedText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.gray, lineWidth: 1))
            }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("Перевод:")
                    .font(.subheadline).bold()
                ScrollView {
                    Text(translatedText)
                        .foregroundColor(.purple)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding()
                .frame(height: 120)
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.purple, lineWidth: 1))
            }
            
            Spacer()
            
            Button(action: {
                if !isListening {
                    speechManager.requestPermissions { granted in
                        if granted {
                            isListening = true
                            recognizedText = "Слушаю..."
                            translatedText = ""
                            let sourceLang = isRuToEn ? "ru-RU" : "en-US"
                            speechManager.startRecording(localeId: sourceLang) { text in
                                recognizedText = text
                            }
                        } else {
                            recognizedText = "Нет доступа к микрофону или распознаванию речи в настройках iPhone."
                        }
                    }
                } else {
                    isListening = false
                    speechManager.stopRecording()
                    let textToTranslate = recognizedText
                    if !textToTranslate.isEmpty && textToTranslate != "Слушаю..." {
                        translatedText = "Перевожу..."
                        let sl = isRuToEn ? "ru" : "en"
                        let tl = isRuToEn ? "en" : "ru"
                        let voiceLang = isRuToEn ? "en-US" : "ru-RU"
                        
                        translateText(text: textToTranslate, from: sl, to: tl) { result in
                            DispatchQueue.main.async {
                                translatedText = result
                                speechManager.speak(text: result, language: voiceLang)
                            }
                        }
                    }
                }
            }) {
                Text(isListening ? "⏹ Остановить и перевести" : "🎤 Говорить")
                    .font(.title3).bold()
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .background(isListening ? Color.red : Color.purple)
                    .cornerRadius(30)
            }
        }
        .padding(24)
    }
    
       func translateText(text: String, from: String, to: String, completion: @escaping (String) -> Void) {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "https://googleapis.com"
        components.path = "/translate_a/single"
        components.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: from),
            URLQueryItem(name: "tl", value: to),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: text)
        ]
        
        guard let url = components.url else {
            completion("Ошибка ссылки")
            return
        }
        
        URLSession.shared.dataTask(with: url) { data, _, _ in
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let sentences = json.first as? [[Any]] {
                let translated = sentences.compactMap { $0.first as? String }.joined()
                if !translated.isEmpty {
                    completion(translated)
                    return
                }
            }
            
            // Резервный бесплатный переводчик (MyMemory API), если Google недоступен
            var backup = URLComponents()
            backup.scheme = "https"
            backup.host = "api.mymemory.translated.net"
            backup.path = "/get"
            backup.queryItems = [
                URLQueryItem(name: "q", value: text),
                URLQueryItem(name: "langpair", value: "\(from)|\(to)")
            ]
            guard let backupUrl = backup.url else {
                completion("Ошибка резервной ссылки")
                return
            }
            URLSession.shared.dataTask(with: backupUrl) { bData, _, _ in
                if let bData = bData,
                   let dict = try? JSONSerialization.jsonObject(with: bData) as? [String: Any],
                   let resp = dict["responseData"] as? [String: Any],
                   let translated = resp["translatedText"] as? String {
                    completion(translated)
                } else {
                    completion("Нет связи с сервером перевода")
                }
            }.resume()
        }.resume()
    }


final class SpeechManager: ObservableObject {
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let synthesizer = AVSpeechSynthesizer()
    
    func requestPermissions(completion: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            AVAudioSession.sharedInstance().requestRecordPermission { micGranted in
                DispatchQueue.main.async {
                    completion(status == .authorized && micGranted)
                }
            }
        }
    }
    
    func startRecording(localeId: String, onResult: @escaping (String) -> Void) {
        stopRecording()
        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId))
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
        try? session.setActive(true, options: .notifyOthersOnDeactivation)
        
        request = SFSpeechAudioBufferRecognitionRequest()
        guard let request = request else { return }
        request.shouldReportPartialResults = true
        
        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
        
        audioEngine.prepare()
        try? audioEngine.start()
        
        task = recognizer?.recognitionTask(with: request) { result, _ in
            if let result = result {
                DispatchQueue.main.async {
                    onResult(result.bestTranscription.formattedString)
                }
            }
        }
    }
    
    func stopRecording() {
        audioEngine.stop()
        audioEngine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }
    
    func speak(text: String, language: String) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default)
        try? session.setActive(true)
        
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = 0.5
        synthesizer.speak(utterance)
    }
}

