import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whale_launcher/platform/voice_service.dart';

void main() {
  test('reads and writes WPF-compatible voice-send.json', () async {
    final root = await Directory.systemTemp.createTemp('whale-voice-');
    addTearDown(() => root.delete(recursive: true));
    final data = Directory(p.join(root.path, 'data'));
    await data.create();
    await File(p.join(data.path, 'voice-send.json')).writeAsString(
      jsonEncode(<String, dynamic>{
        'Enabled': true,
        'Probability': 35,
        'Groups': false,
        'Private': true,
        'Provider': 'minimax',
        'Model': 'speech-2.8-hd',
        'Voice': 'qiaopi_mengmei',
        'Device': 'device-id',
        'Instructions': '自然地说',
        'RecordingHotkey': 'Ctrl+Tab',
        'SynthTimeoutSec': 42,
        'Profiles': <String, dynamic>{
          'breezeblue': <String, dynamic>{
            'Model': 'breeze-tts-2',
            'Voice': 'voc_saved',
            'Instructions': '',
            'ModelVoices': <String, String>{},
          },
        },
      }),
    );
    final service = VoiceService(root.path);
    final loaded = await service.load();

    expect(loaded.enabled, isTrue);
    expect(loaded.probability, 35);
    expect(loaded.groups, isFalse);
    expect(loaded.provider, 'minimax');
    expect(loaded.profiles['breezeblue']?.voice, 'voc_saved');

    loaded
      ..probability = 0
      ..device = 'another-device'
      ..synthTimeoutSec = 20;
    await service.save(loaded);
    final saved = jsonDecode(
      await File(p.join(data.path, 'voice-send.json')).readAsString(),
    ) as Map<String, dynamic>;

    expect(saved['Enabled'], isTrue);
    expect(saved['Probability'], 0);
    expect(saved['Device'], 'another-device');
    expect(saved['SynthTimeoutSec'], 20);
    expect(
      (saved['Profiles'] as Map<String, dynamic>)['breezeblue'],
      isA<Map<String, dynamic>>(),
    );
  });

  test('provider defaults stay aligned with the WPF launcher', () {
    expect(VoiceService.provider('breezeblue').defaultModel, 'breeze-tts-2');
    expect(VoiceService.provider('minimax').defaultVoice, 'qiaopi_mengmei');
    expect(
      VoiceService.provider('siliconflow').defaultModel,
      'FunAudioLLM/CosyVoice2-0.5B',
    );
    expect(VoiceService.provider('deepseek').defaultVoice, 'stella');
  });
}
