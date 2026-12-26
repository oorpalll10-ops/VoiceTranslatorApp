name: VoiceTranslatorApp
options:
  bundleIdPrefix: com.vsevolod
targets:
  VoiceTranslatorApp:
    type: application
    platform: iOS
    deploymentTarget: "16.0"
    sources:
      - VoiceTranslatorApp.swift
    info:
      path: Info.plist
      properties:
        UILaunchScreen: {}
        NSMicrophoneUsageDescription: "Приложению нужен доступ к микрофону для записи голоса"
        NSSpeechRecognitionUsageDescription: "Приложению нужно распознавание речи для перевода слов"
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.vsevolod.voicetranslator
        CODE_SIGNING_ALLOWED: "NO"
        CODE_SIGNING_REQUIRED: "NO"
        CODE_SIGN_IDENTITY: ""
