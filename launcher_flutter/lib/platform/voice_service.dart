import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

class VoiceProvider {
  const VoiceProvider(
    this.id,
    this.name,
    this.baseUrl,
    this.keyUrl,
    this.defaultModel,
    this.defaultVoice,
  );

  final String id;
  final String name;
  final String baseUrl;
  final String keyUrl;
  final String defaultModel;
  final String defaultVoice;
}

class VoiceChoice {
  const VoiceChoice(this.id, this.name);

  final String id;
  final String name;

  @override
  String toString() => name;
}

class VoiceProfile {
  VoiceProfile({
    this.model = '',
    this.voice = '',
    this.instructions = '',
    Map<String, String>? modelVoices,
  }) : modelVoices = modelVoices ?? <String, String>{};

  String model;
  String voice;
  String instructions;
  Map<String, String> modelVoices;

  VoiceProfile copy() => VoiceProfile(
        model: model,
        voice: voice,
        instructions: instructions,
        modelVoices: Map<String, String>.from(modelVoices),
      );
}

class VoiceSettings {
  VoiceSettings({
    this.enabled = false,
    this.probability = 25,
    this.groups = true,
    this.private = true,
    this.provider = 'breezeblue',
    this.model = 'breeze-tts-2',
    this.voice = 'voc_u3nxkd5578wc',
    this.device = '',
    this.instructions = '',
    this.recordingHotkey = 'Ctrl+Alt',
    this.synthTimeoutSec = 85,
    Map<String, VoiceProfile>? profiles,
  }) : profiles = profiles ?? <String, VoiceProfile>{};

  bool enabled;
  double probability;
  bool groups;
  bool private;
  String provider;
  String model;
  String voice;
  String device;
  String instructions;
  String recordingHotkey;
  double synthTimeoutSec;
  Map<String, VoiceProfile> profiles;
}

class VoiceDevice {
  const VoiceDevice(this.id, this.name);

  final String id;
  final String name;
}

class VoiceCatalog {
  const VoiceCatalog(this.models, this.voices);

  final List<VoiceChoice> models;
  final List<VoiceChoice> voices;
}

class VoiceKeyCheck {
  const VoiceKeyCheck(this.ok, this.message);

  final bool ok;
  final String message;
}

class VoiceService {
  VoiceService(this.rootDirectory);

  final String rootDirectory;

  static const providers = <VoiceProvider>[
    VoiceProvider(
      'breezeblue',
      'BreezeBlue',
      'https://api.breeze.blue/v1',
      'https://breezeblue.ai/zh/app/developer/api-keys',
      'breeze-tts-2',
      'voc_u3nxkd5578wc',
    ),
    VoiceProvider(
      'minimax',
      'MiniMax',
      'https://api.minimax.cn/v1',
      'https://platform.minimax.cn/console/keys',
      'speech-2.8-turbo',
      'qiaopi_mengmei',
    ),
    VoiceProvider(
      'siliconflow',
      '硅基流动 SiliconFlow',
      'https://api.siliconflow.cn/v1',
      'https://cloud.siliconflow.cn/account/ak',
      'FunAudioLLM/CosyVoice2-0.5B',
      'FunAudioLLM/CosyVoice2-0.5B:claire',
    ),
    VoiceProvider(
      'deepseek',
      'DeepSeek',
      'https://api.deepseek.com',
      'https://platform.deepseek.com/api_keys',
      'deepseek-tts',
      'stella',
    ),
  ];

  static VoiceProvider provider(String id) => providers
      .firstWhere((item) => item.id == id, orElse: () => providers.first);

  String get settingsPath => p.join(rootDirectory, 'data', 'voice-send.json');
  String get jobsDirectory => p.join(rootDirectory, 'data', 'voice-send-jobs');
  String get testsDirectory =>
      p.join(rootDirectory, 'data', 'voice-send-tests');

  String keyPath(String providerId) => p.join(
        rootDirectory,
        'data',
        providerId == 'breezeblue'
            ? 'voice-send-breeze.key'
            : 'voice-send-$providerId.key',
      );

  Future<VoiceSettings> load() async {
    final file = File(settingsPath);
    if (!await file.exists()) return VoiceSettings();
    try {
      final value = jsonDecode(await file.readAsString());
      if (value is! Map<String, dynamic>) return VoiceSettings();
      final profileMap = <String, VoiceProfile>{};
      final rawProfiles = value['Profiles'];
      if (rawProfiles is Map) {
        for (final entry in rawProfiles.entries) {
          if (entry.value is! Map) continue;
          final profile = entry.value as Map;
          profileMap['${entry.key}'] = VoiceProfile(
            model: _text(profile['Model']),
            voice: _text(profile['Voice']),
            instructions: _text(profile['Instructions']),
            modelVoices: _stringMap(profile['ModelVoices']),
          );
        }
      }
      return VoiceSettings(
        enabled: value['Enabled'] == true,
        probability: _number(value['Probability'], 25).clamp(0, 100).toDouble(),
        groups: value['Groups'] != false,
        private: value['Private'] != false,
        provider: _text(value['Provider'], 'breezeblue'),
        model: _text(
            value['Model'], provider(_text(value['Provider'])).defaultModel),
        voice: _text(
            value['Voice'], provider(_text(value['Provider'])).defaultVoice),
        device: _text(value['Device']),
        instructions: _text(value['Instructions']),
        recordingHotkey: _text(value['RecordingHotkey'], 'Ctrl+Alt'),
        synthTimeoutSec:
            _number(value['SynthTimeoutSec'], 85).clamp(5, 90).toDouble(),
        profiles: profileMap,
      );
    } catch (_) {
      return VoiceSettings();
    }
  }

  Future<void> save(VoiceSettings value) async {
    final file = File(settingsPath);
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    final profiles = <String, dynamic>{
      for (final entry in value.profiles.entries)
        entry.key: <String, dynamic>{
          'Model': entry.value.model,
          'Voice': entry.value.voice,
          'Instructions': entry.value.instructions,
          'ModelVoices': entry.value.modelVoices,
        },
    };
    final active = provider(value.provider);
    await temporary.writeAsString(
      jsonEncode(<String, dynamic>{
        'Enabled': value.enabled,
        'Probability': value.probability,
        'Groups': value.groups,
        'Private': value.private,
        'Provider': value.provider,
        'Address': active.baseUrl,
        'Model': value.model,
        'Voice': value.voice,
        'Profiles': profiles,
        'Device': value.device,
        'Instructions': value.instructions,
        'RecordingHotkey': value.recordingHotkey,
        'SynthTimeoutSec': value.synthTimeoutSec,
      }),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
    if (!value.enabled) await cancelJobs();
  }

  Future<bool> hasKey(String providerId) async =>
      File(keyPath(providerId)).exists();

  Future<void> saveKey(String providerId, String key) async {
    if (key.trim().isEmpty) return;
    final encrypted = await _protect(key.trim());
    final file = File(keyPath(providerId));
    await file.parent.create(recursive: true);
    final temporary = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await temporary.writeAsBytes(encrypted, flush: true);
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }

  Future<String> loadKey(String providerId) async {
    final file = File(keyPath(providerId));
    if (!await file.exists()) return '';
    try {
      return await _unprotect(await file.readAsBytes());
    } catch (_) {
      return '';
    }
  }

  Future<List<VoiceDevice>> devices() async {
    if (!Platform.isWindows) return const <VoiceDevice>[];
    const script = r'''
$ErrorActionPreference = 'SilentlyContinue'
$root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render'
$items = @()
Get-ChildItem $root | ForEach-Object {
  $guid = Split-Path $_.PSPath -Leaf
  $props = Get-ItemProperty (Join-Path $_.PSPath 'Properties')
  $name = $props.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'
  if ($name) {
    $items += [pscustomobject]@{ id = "{0.0.0.00000000}.{$guid}"; name = $name }
  }
}
if ($items.Count -eq 0) { '[]' } else { $items | ConvertTo-Json -Compress }
''';
    final result = await Process.run(
      'powershell.exe',
      const <String>['-NoProfile', '-NonInteractive', '-Command', script],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError('声卡读取失败：${result.stderr}');
    }
    final raw = jsonDecode(
        '${result.stdout}'.trim().isEmpty ? '[]' : '${result.stdout}'.trim());
    final values = raw is List ? raw : <dynamic>[raw];
    return values
        .whereType<Map<String, dynamic>>()
        .map((item) => VoiceDevice('${item['id']}', '${item['name']}'))
        .toList(growable: false);
  }

  Future<VoiceKeyCheck> checkKey(
    String providerId, {
    String draftKey = '',
  }) async {
    final active = provider(providerId);
    final key =
        draftKey.trim().isEmpty ? await loadKey(providerId) : draftKey.trim();
    if (key.isEmpty) return VoiceKeyCheck(false, '请先填写 ${active.name} Key');
    try {
      http.Response response;
      if (providerId == 'breezeblue') {
        response = await http.get(
          Uri.parse('${active.baseUrl}/models'),
          headers: <String, String>{'xi-api-key': key},
        ).timeout(const Duration(seconds: 15));
      } else if (providerId == 'minimax') {
        response = await http
            .post(
              Uri.parse('${active.baseUrl}/get_voice'),
              headers: <String, String>{
                'Authorization': 'Bearer $key',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{'voice_type': 'all'}),
            )
            .timeout(const Duration(seconds: 15));
      } else if (providerId == 'deepseek') {
        response = await http.get(
          Uri.parse('${active.baseUrl}/v1/models'),
          headers: <String, String>{'Authorization': 'Bearer $key'},
        ).timeout(const Duration(seconds: 15));
      } else {
        response = await http.get(
          Uri.parse('${active.baseUrl}/models?type=audio'),
          headers: <String, String>{'Authorization': 'Bearer $key'},
        ).timeout(const Duration(seconds: 15));
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return VoiceKeyCheck(
          false,
          'API Key 不可用：HTTP ${response.statusCode}',
        );
      }
      return VoiceKeyCheck(true, '${active.name} 连接与鉴权通过');
    } catch (error) {
      return VoiceKeyCheck(false, 'API Key 检查失败：$error');
    }
  }

  Future<VoiceCatalog> catalog(
    String providerId, {
    String draftKey = '',
    String model = '',
  }) async {
    final active = provider(providerId);
    final models = <VoiceChoice>[
      VoiceChoice(active.defaultModel, '${active.defaultModel}（默认）'),
    ];
    final voices = <VoiceChoice>[
      VoiceChoice(active.defaultVoice, '${active.defaultVoice}（默认）'),
    ];
    if (providerId == 'breezeblue') {
      models
        ..clear()
        ..add(const VoiceChoice('breeze-tts-2', 'Breeze TTS 2 · 中英双语版（默认）'))
        ..add(const VoiceChoice(
          'breeze-tts-2-multilingual',
          'Breeze TTS 2 · 多语言版',
        ));
      voices
        ..clear()
        ..add(const VoiceChoice('voc_u3nxkd5578wc', '大肥鱼（机灵版）（默认）'));
    } else if (providerId == 'minimax') {
      models
        ..clear()
        ..addAll(const <VoiceChoice>[
          VoiceChoice('speech-2.8-turbo', 'Speech 2.8 Turbo（默认）'),
          VoiceChoice('speech-2.8-hd', 'Speech 2.8 HD'),
          VoiceChoice('speech-2.6-turbo', 'Speech 2.6 Turbo'),
          VoiceChoice('speech-2.6-hd', 'Speech 2.6 HD'),
          VoiceChoice('speech-02-turbo', 'Speech 02 Turbo'),
          VoiceChoice('speech-02-hd', 'Speech 02 HD'),
          VoiceChoice('speech-01-turbo', 'Speech 01 Turbo'),
          VoiceChoice('speech-01-hd', 'Speech 01 HD'),
        ]);
      voices
        ..clear()
        ..addAll(const <VoiceChoice>[
          VoiceChoice('qiaopi_mengmei', '俏皮萌妹（普通话）（默认）'),
          VoiceChoice('Chinese (Mandarin)_Gentle_Senior', '温柔学姐'),
          VoiceChoice('male-qn-qingse', '青涩青年'),
        ]);
    } else if (providerId == 'siliconflow') {
      models
        ..clear()
        ..addAll(const <VoiceChoice>[
          VoiceChoice(
            'FunAudioLLM/CosyVoice2-0.5B',
            'CosyVoice 2（默认）',
          ),
          VoiceChoice('fnlp/MOSS-TTSD-v0.5', 'MOSS-TTSD 0.5 · 中英对话语音'),
        ]);
      final selectedModel =
          model.trim().isEmpty ? active.defaultModel : model.trim();
      voices
        ..clear()
        ..addAll(<VoiceChoice>[
          for (final item in const <String>[
            'claire',
            'anna',
            'bella',
            'diana',
            'alex',
            'benjamin',
            'charles',
            'david',
          ])
            VoiceChoice('$selectedModel:$item', item),
        ]);
    } else {
      models
        ..clear()
        ..add(const VoiceChoice(
          'deepseek-tts',
          'DeepSeek 语音合成（按字符计费）',
        ));
      voices
        ..clear()
        ..addAll(const <VoiceChoice>[
          VoiceChoice('stella', '海星（女声，默认）'),
          VoiceChoice('tide', '暗潮（男声）'),
        ]);
    }

    final key =
        draftKey.trim().isEmpty ? await loadKey(providerId) : draftKey.trim();
    if (key.isEmpty) return VoiceCatalog(models, voices);
    try {
      if (providerId == 'breezeblue') {
        final response = await http.get(
          Uri.parse('${active.baseUrl}/voices?page_size=100'),
          headers: <String, String>{'xi-api-key': key},
        ).timeout(const Duration(seconds: 20));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final root = jsonDecode(utf8.decode(response.bodyBytes));
          final entries = root is Map<String, dynamic> ? root['voices'] : null;
          if (entries is List) {
            for (final entry in entries.whereType<Map<String, dynamic>>()) {
              voices.add(VoiceChoice(
                '${entry['voice_id']}',
                '${entry['name'] ?? entry['voice_id']}',
              ));
            }
          }
        }
      } else if (providerId == 'minimax') {
        final response = await http
            .post(
              Uri.parse('${active.baseUrl}/get_voice'),
              headers: <String, String>{
                'Authorization': 'Bearer $key',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{'voice_type': 'all'}),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final root = jsonDecode(utf8.decode(response.bodyBytes));
          if (root is Map) {
            for (final keyName in const <String>[
              'system_voice',
              'voice_cloning',
              'voice_generation',
            ]) {
              final entries = root[keyName];
              if (entries is! List) continue;
              for (final entry in entries.whereType<Map<String, dynamic>>()) {
                voices.add(VoiceChoice(
                  '${entry['voice_id']}',
                  '${entry['voice_name'] ?? entry['voice_id']}',
                ));
              }
            }
          }
        }
      } else if (providerId == 'siliconflow') {
        final response = await http.get(
          Uri.parse('${active.baseUrl}/audio/voice/list'),
          headers: <String, String>{'Authorization': 'Bearer $key'},
        ).timeout(const Duration(seconds: 20));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final root = jsonDecode(utf8.decode(response.bodyBytes));
          final entries = root is Map<String, dynamic> ? root['results'] : null;
          if (entries is List) {
            for (final entry in entries.whereType<Map<String, dynamic>>()) {
              voices.add(VoiceChoice(
                '${entry['uri']}',
                '${entry['customName'] ?? entry['uri']}',
              ));
            }
          }
        }
      }
    } catch (_) {
      // 网络或账户目录失败时保留本地预置项，页面仍可手动填写。
    }
    return VoiceCatalog(
      _distinct(models),
      _distinct(voices),
    );
  }

  Future<String> runTest() async {
    final settings = await load();
    if (!settings.enabled) throw StateError('请先打开语音发送实验开关');
    final directory = Directory(testsDirectory);
    await directory.create(recursive: true);
    final id = _randomId();
    final request = File(p.join(directory.path, '$id.json'));
    final base = p.join(directory.path, id);
    await request.writeAsString(jsonEncode(<String, dynamic>{
      'CreatedAt': DateTime.now().toUtc().millisecondsSinceEpoch,
    }));
    var complete = false;
    try {
      final started = DateTime.now();
      while (true) {
        if (await File('$base.result').exists()) {
          complete = true;
          final result = jsonDecode(await File('$base.result').readAsString());
          final status = result is Map ? '${result['Status']}' : '';
          final error = result is Map ? '${result['Error'] ?? ''}' : '';
          if (status == 'sent_unconfirmed') {
            return '测试录音和发送操作已完成，请到文件传输助手试听（尚未确认微信送达）';
          }
          if (status == 'uncertain') {
            return '测试发送结果未确认，请检查文件传输助手；不会自动重发。$error';
          }
          return '测试发送失败：$error';
        }
        final elapsed = DateTime.now().difference(started);
        if (!await File('$base.claimed').exists() &&
            elapsed > const Duration(seconds: 8)) {
          throw StateError('桥接未接收测试，请启动或重启桥接后再试');
        }
        if (elapsed > const Duration(seconds: 200)) {
          throw StateError('测试超时，已请求取消；请检查文件传输助手，不会自动重发');
        }
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } finally {
      if (!complete) {
        try {
          await File('$base.cancel').writeAsString('cancelled');
        } catch (_) {}
      }
      for (final suffix in complete
          ? const <String>['.json', '.tmp', '.claimed', '.result', '.cancel']
          : const <String>['.json', '.tmp']) {
        try {
          await File('$base$suffix').delete();
        } catch (_) {}
      }
    }
  }

  Future<void> cancelJobs() async {
    final directory = Directory(jobsDirectory);
    if (!await directory.exists()) return;
    await for (final entity in directory.list()) {
      if (entity is File && entity.path.endsWith('.json')) {
        try {
          await File('${entity.path}.cancel').writeAsString('cancelled');
        } catch (_) {}
      }
    }
  }

  Future<void> openDriver() async {
    final installer = p.join(
      rootDirectory,
      'VB-CABLE虚拟声卡',
      'VBCABLE_Setup_x64.exe',
    );
    if (!await File(installer).exists()) {
      throw FileSystemException('安装目录缺少 VB-CABLE 驱动安装程序', installer);
    }
    await Process.start(
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Start-Process -Verb RunAs -FilePath ${_psQuote(installer)}',
      ],
      mode: ProcessStartMode.detached,
    );
  }

  Future<List<int>> _protect(String value) async =>
      _runProtected('protect', utf8.encode(value));

  Future<String> _unprotect(List<int> value) async {
    final decoded = await _runProtected('unprotect', value);
    return utf8.decode(decoded);
  }

  Future<List<int>> _runProtected(String action, List<int> value) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('语音 Key 仅支持 Windows DPAPI');
    }
    final script = '''
\$ErrorActionPreference = 'Stop'
\$raw = [Console]::In.ReadToEnd()
\$bytes = [Convert]::FromBase64String(\$raw)
\$scope = [Security.Cryptography.DataProtectionScope]::CurrentUser
\$result = if ('$action' -eq 'protect') {
  [Security.Cryptography.ProtectedData]::Protect(\$bytes, \$null, \$scope)
} else {
  [Security.Cryptography.ProtectedData]::Unprotect(\$bytes, \$null, \$scope)
}
[Console]::Out.Write([Convert]::ToBase64String(\$result))
''';
    final process = await Process.start(
      'powershell.exe',
      <String>['-NoProfile', '-NonInteractive', '-Command', script],
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    process.stdin.write(base64Encode(value));
    await process.stdin.close();
    final code = await process.exitCode;
    final error = await stderr;
    if (code != 0) throw StateError('DPAPI 操作失败：$error');
    return base64Decode((await stdout).trim());
  }

  static List<VoiceChoice> _distinct(List<VoiceChoice> values) {
    final seen = <String>{};
    return values.where((item) => seen.add(item.id)).toList(growable: false);
  }

  static String _text(Object? value, [String fallback = '']) =>
      value is String ? value : fallback;

  static double _number(Object? value, double fallback) {
    if (value is num) return value.toDouble();
    return double.tryParse('$value') ?? fallback;
  }

  static Map<String, String> _stringMap(Object? value) {
    if (value is! Map) return <String, String>{};
    return <String, String>{
      for (final entry in value.entries) '${entry.key}': '${entry.value}',
    };
  }

  static String _randomId() {
    final random = Random.secure();
    return List<int>.generate(16, (_) => random.nextInt(256))
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String _psQuote(String value) => "'${value.replaceAll("'", "''")}'";
}
