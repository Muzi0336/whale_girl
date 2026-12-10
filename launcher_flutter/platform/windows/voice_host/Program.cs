using System.IO;
using System.Text;
using System.Text.Json;
using NAudio.CoreAudioApi;
using WhaleLauncher;

Console.InputEncoding = Encoding.UTF8;
Console.OutputEncoding = new UTF8Encoding(false);
try
{
    var root = Path.GetFullPath(args[0]);
    using var document = JsonDocument.Parse(await Console.In.ReadToEndAsync());
    var request = document.RootElement;
    var action = request.GetProperty("action").GetString();
    using var cancellation = new CancellationTokenSource(TimeSpan.FromSeconds(210));
    string Text(string key) => request.TryGetProperty(key, out var value) ? value.GetString() ?? "" : "";
    var file = Path.Combine(root, "data", "voice-send.json");
    var settings = File.Exists(file) ? AutoVoiceSettings.Load(root) ?? new() : new AutoVoiceSettings();
    object output;
    if (action == "load")
    {
        object[] devices;
        using (var enumerator = new MMDeviceEnumerator())
            devices = enumerator.EnumerateAudioEndPoints(DataFlow.Render, DeviceState.Active)
                .Select(device => { var value = new { id = device.ID, name = device.FriendlyName }; device.Dispose(); return (object)value; }).ToArray();
        output = new { ok = true, settings, devices,
            providers = SpeechProviders.All.Select(provider => new { provider.Id, provider.Name, provider.KeyUrl,
                defaults = SpeechProviders.Defaults(provider.Id),
                hasKey = !string.IsNullOrWhiteSpace(BreezeSpeech.LoadKey(SpeechProviders.KeyFile(root, provider.Id))) }).ToArray() };
    }
    else if (action == "save")
    {
        var next = JsonSerializer.Deserialize<AutoVoiceSettings>(request.GetProperty("settings").GetRawText())
            ?? throw new InvalidDataException("语音设置无效");
        var provider = SpeechProviders.Get(next.Provider);
        if (!double.IsFinite(next.Probability) || next.Probability < 0 || next.Probability > 100)
            throw new InvalidDataException("概率必须为 0～100");
        if (!double.IsFinite(next.SynthTimeoutSec) || next.SynthTimeoutSec < 15 || next.SynthTimeoutSec > 180)
            throw new InvalidDataException("合成超时必须为 15～180 秒");
        next.RecordingHotkey = RecordingShortcut.Parse(next.RecordingHotkey).Label;
        next.Address = provider.BaseUrl;
        var keyFile = SpeechProviders.KeyFile(root, next.Provider);
        if (next.Enabled)
        {
            if (string.IsNullOrWhiteSpace(next.Model) || string.IsNullOrWhiteSpace(next.Voice) || string.IsNullOrWhiteSpace(next.Device))
                throw new InvalidDataException("请选择模型、音色和虚拟声卡");
            using var enumerator = new MMDeviceEnumerator();
            using var device = enumerator.GetDevice(next.Device);
            if (device.State != DeviceState.Active || device.DataFlow != DataFlow.Render)
                throw new InvalidDataException("所选声卡不可用");
            if (string.IsNullOrWhiteSpace(Text("key")) && string.IsNullOrWhiteSpace(BreezeSpeech.LoadKey(keyFile)))
                throw new InvalidDataException("请先配置当前厂商的 Key");
        }
        BreezeSpeech.SaveKey(keyFile, Text("key"));
        next.Profiles[next.Provider] = new SpeechProfile { Model = next.Model, Voice = next.Voice,
            Instructions = next.Instructions, ModelVoices = next.Profiles.GetValueOrDefault(next.Provider)?.ModelVoices ?? new() };
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        var temporary = file + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try { File.WriteAllText(temporary, JsonSerializer.Serialize(next)); File.Move(temporary, file, true); }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
        if (!next.Enabled) AutoVoiceSettings.CancelJobs(root);
        output = new { ok = true };
    }
    else if (action == "check-key" || action == "models" || action == "voices")
    {
        var provider = Text("provider");
        var key = Text("key");
        if (string.IsNullOrWhiteSpace(key)) key = BreezeSpeech.LoadKey(SpeechProviders.KeyFile(root, provider));
        if (action == "check-key")
        {
            var result = await SpeechProviders.CheckKey(provider, key, cancellation.Token);
            output = new { ok = result.Available, message = result.Message, error = result.Available ? null : result.Message };
        }
        else output = new { ok = true, choices = await SpeechProviders.Catalog(provider, key, action == "voices",
            Text("search"), cancellation.Token, model: Text("model")) };
    }
    else if (action == "test") output = new { ok = true, message = await VoiceSendTest.Run(root, cancellation.Token) };
    else throw new InvalidDataException("未知语音操作");
    Console.Write(JsonSerializer.Serialize(output));
}
catch (Exception error) { Console.Write(JsonSerializer.Serialize(new { ok = false, error = error.Message })); Environment.ExitCode = 1; }
