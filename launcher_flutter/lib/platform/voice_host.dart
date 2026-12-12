import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

class VoiceHost {
  VoiceHost(this.root);
  final String root;
  bool get supported => Platform.isWindows;
  Future<Map<String, dynamic>> call(String action,
      [Map<String, dynamic> body = const {}]) async {
    if (!supported) throw UnsupportedError('当前平台尚无与原版等价的语音录制发送适配');
    final executableDirectory = p.dirname(Platform.resolvedExecutable);
    final candidates = [
      p.join(executableDirectory, 'launcher_runtime', 'voice_host',
          'voice_host.exe'),
      p.join(root, 'launcher_flutter', 'build', 'windows', 'x64', 'runner',
          'Release', 'launcher_runtime', 'voice_host', 'voice_host.exe'),
    ];
    final executable = candidates.firstWhere((path) => File(path).existsSync(),
        orElse: () => '');
    if (executable.isEmpty) {
      throw StateError(
          '缺少语音适配器，请构建 launcher_flutter/platform/windows/voice_host');
    }
    final process =
        await Process.start(executable, [root], workingDirectory: root);
    final output = process.stdout.transform(utf8.decoder).join();
    final errors = process.stderr.transform(utf8.decoder).join();
    process.stdin.write(jsonEncode({'action': action, ...body}));
    await process.stdin.close();
    final code = await process.exitCode.timeout(const Duration(seconds: 220),
        onTimeout: () {
      process.kill();
      throw StateError('语音适配器执行超时');
    });
    await errors;
    final text = await output;
    final result = jsonDecode(text) as Map<String, dynamic>;
    if (code != 0 || result['ok'] != true) {
      throw StateError('${result['error'] ?? '语音操作失败'}');
    }
    return result;
  }
}
