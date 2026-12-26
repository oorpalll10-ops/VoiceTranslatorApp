using GTranslate.Translators;
#if IOS
using VoiceTranslatorApp.Platforms.iOS;
#endif

namespace VoiceTranslatorApp;

public partial class MainPage : ContentPage
{
    private readonly AggregateTranslator _translator = new();
    private string _recognizedText = string.Empty;
    private bool _isListening = false;

#if IOS
    private readonly IosVoiceService _voiceService = new();
#endif

    public MainPage()
    {
        InitializeComponent();
    }

    private async void OnRecordButtonClicked(object sender, EventArgs e)
    {
#if IOS
        if (!_isListening)
        {
            bool allowed = await _voiceService.RequestPermissionsAsync();
            if (!allowed)
            {
                await DisplayAlertAsync("Ошибка", "Нет доступа к микрофону или распознаванию речи", "OK");
                return;
            }

            _isListening = true;
            _recognizedText = string.Empty;
            OriginalLabel.Text = "Слушаю...";
            TranslatedLabel.Text = "";
            RecordButton.Text = "⏹ Остановить и перевести";
            RecordButton.BackgroundColor = Colors.Red;

            _voiceService.StartListening(text =>
            {
                MainThread.BeginInvokeOnMainThread(() =>
                {
                    _recognizedText = text;
                    OriginalLabel.Text = text;
                });
            });
        }
        else
        {
            _isListening = false;
            RecordButton.Text = "🎤 Говорить";
            RecordButton.BackgroundColor = Color.FromArgb("#512BD4");
            _voiceService.StopListening();

            if (!string.IsNullOrWhiteSpace(_recognizedText))
            {
                TranslatedLabel.Text = "Перевожу...";
                var result = await _translator.TranslateAsync(_recognizedText, "en");
                TranslatedLabel.Text = result.Translation;
                _voiceService.Speak(result.Translation, "en-US");
            }
            else
            {
                OriginalLabel.Text = "Речь не распознана. Попробуйте еще раз.";
            }
        }
#else
        await DisplayAlertAsync("Внимание", "Распознавание речи настроено для iPhone (iOS).", "OK");
#endif
    }
}
