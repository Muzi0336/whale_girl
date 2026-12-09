import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class LauncherProcessInfo {
  LauncherProcessInfo({required this.process, required this.label});

  final Process process;
  final String label;
  final List<String> logLines = <String>[];
  bool stopping = false;
}

class LauncherPlatform {
  LauncherPlatform(this.rootDirectory);

  final String rootDirectory;

  bool get isWindows => Platform.isWindows;
  bool get isLinux => Platform.isLinux;
  bool get isMacOS => Platform.isMacOS;

  String get dataDirectory => p.join(rootDirectory, 'data');
  String get uiConfigPath => p.join(dataDirectory, 'launcher-ui.json');
  String get logPath => p.join(dataDirectory, 'launcher.log');

  bool get bridgeSupported => isWindows || isLinux;
  String get bridgeEntry => isWindows
      ? p.join(rootDirectory, 'bridge', '__main__.py')
      : p.join(rootDirectory, 'bridge_linux', '__main__.py');

  String get bridgeRuntime {
    if (isWindows) {
      return p.join(rootDirectory, 'runtime', 'python', 'python.exe');
    }
    return 'python3';
  }

  String get nodeRuntime {
    final bundled =
        p.join(rootDirectory, 'runtime', isWindows ? 'node.exe' : 'node');
    return File(bundled).existsSync() ? bundled : 'node';
  }

  bool get kernelAvailable =>
      File(p.join(rootDirectory, 'server.js')).existsSync();

  Future<LauncherProcessInfo> startKernel() async {
    if (!kernelAvailable) {
      throw StateError('安装目录缺少 server.js，请使用完整启动器目录。');
    }
    final process = await Process.start(
      nodeRuntime,
      const <String>['server.js', '--no-browser'],
      workingDirectory: rootDirectory,
      runInShell: false,
    );
    final info = LauncherProcessInfo(process: process, label: '内核');
    _pipe(process.stdout, info, 'I');
    _pipe(process.stderr, info, 'E');
    return info;
  }

  Future<LauncherProcessInfo> startBridge() async {
    if (isMacOS) {
      throw StateError('macOS 暂无成熟的微信桥接实现，未伪造可用状态。');
    }
    if (!File(bridgeEntry).existsSync()) {
      throw StateError(
          '安装目录缺少 ${isWindows ? 'bridge' : 'bridge_linux'}，桥接无法启动。');
    }
    final process = await Process.start(
      bridgeRuntime,
      <String>['-u', bridgeEntry],
      workingDirectory: rootDirectory,
      runInShell: false,
    );
    final info = LauncherProcessInfo(process: process, label: '桥接');
    _pipe(process.stdout, info, 'B');
    _pipe(process.stderr, info, 'E');
    return info;
  }

  void _pipe(Stream<List<int>> stream, LauncherProcessInfo info, String level) {
    stream
        .transform(const SystemEncoding().decoder)
        .transform(const LineSplitter())
        .listen((line) {
      final stamp = DateTime.now().toIso8601String().substring(11, 19);
      info.logLines.add('$stamp  $level  $line');
      if (info.logLines.length > 2000) info.logLines.removeAt(0);
    });
  }

  Future<void> openPath(String path) async {
    if (isWindows) {
      await Process.start('explorer.exe', <String>[path],
          mode: ProcessStartMode.detached);
    } else if (isMacOS) {
      await Process.start('open', <String>[path],
          mode: ProcessStartMode.detached);
    } else {
      await Process.start('xdg-open', <String>[path],
          mode: ProcessStartMode.detached);
    }
  }

  static Future<String> findRoot({String? start}) async {
    var current = Directory(p.normalize(start ?? Directory.current.path));
    for (var depth = 0; depth < 10; depth++) {
      if (File(p.join(current.path, 'server.js')).existsSync() &&
          Directory(p.join(current.path, 'launcher')).existsSync()) {
        return current.path;
      }
      if (File(p.join(current.path, 'data', 'launcher-ui.json')).existsSync()) {
        return current.path;
      }
      final parent = current.parent;
      if (parent.path == current.path) break;
      current = parent;
    }
    return Directory.current.path;
  }
}
