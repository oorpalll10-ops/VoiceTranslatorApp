#if IOS
using AVFoundation;
using Foundation;
using Speech;

namespace VoiceTranslatorApp.Platforms.iOS;

public class IosVoiceService
{
    private readonly AVAudioEngine _audioEngine = new();
    private SFSpeechAudioBufferRecognitionRequest? _recognitionRequest;
    private SFSpeechRecognitionTask? _recognitionTask;
    private SFSpeechRecognizer? _speechRecognizer;
    private readonly AVSpeechSynthesizer _synthesizer = new();

    public async Task<bool> RequestPermissionsAsync()
    {
        var tcs = new TaskCompletionSource<bool>();
        SFSpeechRecognizer.RequestAuthorization(status =>
        {
            tcs.SetResult(status == SFSpeechRecognizerAuthorizationStatus.Authorized);
        });
        return await tcs.Task;
    }

    public void StartListening(Action<string> onTextRecognized)
    {
        _speechRecognizer ??= new SFSpeechRecognizer(new NSLocale("ru-RU"));

        var audioSession = AVAudioSession.SharedInstance();
        audioSession.SetCategory(AVAudioSessionCategory.PlayAndRecord, AVAudioSessionCategoryOptions.DefaultToSpeaker);
        audioSession.SetActive(true);

        _recognitionRequest = new SFSpeechAudioBufferRecognitionRequest();
        var inputNode = _audioEngine.InputNode;
        var recordingFormat = inputNode.GetBusOutputFormat(0);

        inputNode.InstallTapOnBus(0, 1024, recordingFormat, (buffer, when) =>
        {
            _recognitionRequest?.Append(buffer);
        });

        _audioEngine.Prepare();
        _audioEngine.StartAndReturnError(out _);

        _recognitionTask = _speechRecognizer.GetRecognitionTask(_recognitionRequest, (result, error) =>
        {
            if (result != null)
            {
                onTextRecognized?.Invoke(result.BestTranscription.FormattedString);
            }
        });
    }

    public void StopListening()
    {
        _audioEngine.Stop();
        _audioEngine.InputNode.RemoveTapOnBus(0);
        _recognitionRequest?.EndAudio();
        _recognitionTask?.Cancel();
    }

    public void Speak(string text, string languageCode = "en-US")
    {
        var utterance = new AVSpeechUtterance(text)
        {
            Voice = AVSpeechSynthesisVoice.FromLanguage(languageCode),
            Rate = AVSpeechUtterance.DefaultSpeechRate
        };
        _synthesizer.SpeakUtterance(utterance);
    }
}
#endif
