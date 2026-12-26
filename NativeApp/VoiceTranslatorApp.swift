import SwiftUI

@main
struct VoiceTranslatorApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var recognizedText = "Нажмите «Включить» и говорите..."
    @State private var translatedText = "Перевод появится автоматически"
    @State private var isActive = false
    @State private var isRuToEn = true
    
    @StateObject private var translator = LiveTranslatorManager()
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Синхронный переводчик")
                .font(.title2).bold()
            
            Button(action: {
                isRuToEn.toggle()
                if isActive {
                    translator.switchLanguage(isRuToEn: isRuToEn)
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
                    translator.requestPermissions { granted in
                        if granted {
                            isActive = true
                            recognizedText = "Слушаю..."
                            translatedText = ""
                            translator.start(
                                isRuToEn: isRuToEn,
                                onLiveText: { text in
                                    recognizedText = text
                                },
                                onTranslated: { orig, trans in
                                    recognizedText = orig
                                    translatedText = trans
                                }
                            )
                        } else {
                            recognizedText = "Включите микрофон и распознавание речи в Настройках iPhone."
                        }
                    }
                } else {
                    isActive = false
                    translator.stop()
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
