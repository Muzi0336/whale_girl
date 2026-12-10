import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/api/launcher_api.dart';
import '../data/config/launcher_ui_config.dart';
import '../data/plugins/plugin_market_service.dart';
import '../data/theme/launcher_theme_package.dart';
import '../platform/launcher_platform.dart';

enum LauncherPage {
  status('状态', '工作台'),
  persona('人设', '工作台'),
  stickers('表情包', '工作台'),
  voice('语音发送', '工作台'),
  moments('朋友圈', '工作台'),
  reminders('主动与提醒', '工作台'),
  bridge('微信桥接', '连接'),
  diagnostics('诊断', '连接'),
  plugins('插件市场', '系统'),
  settings('设置', '系统');

  const LauncherPage(this.label, this.group);
  final String label;
  final String group;
}

class LauncherAppController extends ChangeNotifier {
  LauncherAppController({
    required this.platform,
    LauncherApi? api,
    PluginMarketService? pluginMarket,
    LauncherUiConfig? initialConfig,
  })  : api = api ?? LauncherApi(),
        pluginMarket = pluginMarket ??
            PluginMarketService(rootDirectory: platform.rootDirectory),
        _config = initialConfig ?? const LauncherUiConfig();

  final LauncherPlatform platform;
  final LauncherApi api;
  final PluginMarketService pluginMarket;
  LauncherUiConfig _config;
  LauncherThemePackage? activeTheme;
  String activeThemePluginId = '';
  LauncherRuntimeSnapshot snapshot = const LauncherRuntimeSnapshot();
  LauncherPage page = LauncherPage.status;
  bool compactSidebar = false;
  bool loadingStatus = false;
  bool shuttingDown = false;
  bool logPaused = false;
  String statusText = '启动器就绪';
  String version = '4.3.1';
  List<String> logs = <String>[];
  LauncherProcessInfo? _kernel;
  LauncherProcessInfo? _bridge;
  Timer? _pollTimer;
  Timer? _logTimer;
  int _logCursor = 0;

  LauncherUiConfig get config => _config;
  bool get kernelOwned => _kernel != null;
  bool get bridgeOwned => _bridge != null;
  bool get isBusy => loadingStatus || shuttingDown;

  Future<void> initialize() async {
    _config = await LauncherUiConfigStore(platform.uiConfigPath).load();
    final theme = LauncherThemeStore(platform.dataDirectory).loadSelection();
    activeTheme = theme?.package;
    activeThemePluginId = theme?.pluginId ?? '';
    _appendLog('I', '启动器就绪 · ${platform.rootDirectory}');
    notifyListeners();
    await refreshStatus();
    _pollTimer =
        Timer.periodic(const Duration(seconds: 2), (_) => refreshStatus());
    _logTimer =
        Timer.periodic(const Duration(milliseconds: 350), (_) => _drainLogs());
  }

  void selectPage(LauncherPage value) {
    if (page == value) return;
    page = value;
    statusText = '${value.label} · 已切换';
    notifyListeners();
  }

  void setCompact(bool value) {
    if (compactSidebar == value) return;
    compactSidebar = value;
    notifyListeners();
  }

  Future<void> refreshStatus() async {
    if (loadingStatus) return;
    loadingStatus = true;
    notifyListeners();
    final next = await api.status();
    final ownedNode = _kernel != null;
    final ownedBridge = _bridge != null;
    snapshot = LauncherRuntimeSnapshot(
      nodeUp: next.nodeUp || ownedNode,
      nodeReady: next.nodeReady || ownedNode,
      externalNode: next.nodeUp && !ownedNode,
      ownedNode: ownedNode,
      bridgeOnline: next.bridgeOnline || ownedBridge,
      bridgeOwned: ownedBridge,
      wechatOnline: next.wechatOnline,
      port: next.port,
      uptimeSeconds: next.uptimeSeconds,
      provider: next.provider,
      model: next.model,
      needsKey: next.needsKey,
      hasKey: next.hasKey,
      mock: next.mock,
      bridgeLastSeenSeconds: next.bridgeLastSeenSeconds,
      bridgeUia: next.bridgeUia,
      bridgeListener: next.bridgeListener,
      bridgeWechatPid: next.bridgeWechatPid,
      error: next.error,
    );
    loadingStatus = false;
    notifyListeners();
  }

  Future<void> startAll() async {
    if (shuttingDown) return;
    try {
      if (!snapshot.nodeUp) {
        statusText = '正在启动内核…';
        notifyListeners();
        _kernel = await platform.startKernel();
        await Future<void>.delayed(const Duration(milliseconds: 900));
      } else if (snapshot.externalNode) {
        statusText = '检测到外部内核，将直接连接，不接管进程';
      }
      await refreshStatus();
      if (snapshot.nodeUp &&
          platform.bridgeSupported &&
          !snapshot.bridgeOnline) {
        try {
          _bridge = await platform.startBridge();
          statusText = '内核已启动，桥接正在连接微信…';
        } catch (error) {
          statusText = '内核已启动；桥接未启动：$error';
        }
      } else if (!platform.bridgeSupported) {
        statusText = '内核已启动；macOS 微信桥接当前不可用';
      }
      await refreshStatus();
    } catch (error) {
      statusText = '启动失败：$error';
    }
    notifyListeners();
  }

  Future<void> stopAll({bool force = false}) async {
    if (shuttingDown) return;
    shuttingDown = true;
    statusText = '正在停止内核与桥接…';
    notifyListeners();
    if (force || _bridge != null) await _stopProcess(_bridge);
    if (force || _kernel != null) await _stopProcess(_kernel);
    _bridge = null;
    _kernel = null;
    shuttingDown = false;
    statusText = snapshot.externalNode ? '外部内核仍在运行；启动器未将它终止' : '已停止';
    notifyListeners();
    await refreshStatus();
  }

  Future<void> restartAll() async {
    await stopAll(force: false);
    await startAll();
  }

  Future<void> _stopProcess(LauncherProcessInfo? info) async {
    if (info == null) return;
    info.stopping = true;
    try {
      if (platform.isWindows) {
        Process.killPid(info.process.pid, ProcessSignal.sigterm);
        await info.process.exitCode.timeout(const Duration(seconds: 3));
      } else {
        info.process.kill(ProcessSignal.sigterm);
        await info.process.exitCode.timeout(const Duration(seconds: 5));
      }
    } catch (_) {
      try {
        info.process.kill(ProcessSignal.sigkill);
      } catch (_) {}
    }
  }

  Future<void> toggleTheme() async {
    _config = _config.copyWith(theme: _config.isDark ? 'light' : 'dark');
    await LauncherUiConfigStore(platform.uiConfigPath).save(_config);
    statusText = _config.isDark ? '已切换为深色模式' : '已切换为浅色模式';
    notifyListeners();
  }

  Future<void> updateConfig(LauncherUiConfig value, {String? message}) async {
    _config = value;
    await LauncherUiConfigStore(platform.uiConfigPath).save(value);
    statusText = message ?? '外观设置已保存';
    notifyListeners();
  }

  Future<void> applyThemePackage(
    String pluginId,
    List<int> bytes,
  ) async {
    final package = LauncherThemePackage.parse(bytes);
    if (package.id != pluginId) {
      throw const LauncherThemeException('theme.json 的 id 必须与插件清单 id 一致。');
    }
    validateThemeAgainstPalette(package);
    await LauncherThemeStore(platform.dataDirectory).save(
      package,
      pluginId: pluginId,
    );
    activeTheme = package;
    activeThemePluginId = pluginId;
    statusText = '已应用主题 ${package.name}';
    notifyListeners();
  }

  Future<void> clearThemePackage() async {
    await LauncherThemeStore(platform.dataDirectory).clear();
    activeTheme = null;
    activeThemePluginId = '';
    statusText = '已恢复内置外观';
    notifyListeners();
  }

  Future<bool> savePatch(Map<String, dynamic> patch, {String? done}) async {
    try {
      await api.patchConfig(patch);
      statusText = done ?? '已保存';
      notifyListeners();
      return true;
    } on LauncherApiException catch (error) {
      statusText = '保存失败：${error.message}';
      notifyListeners();
      return false;
    }
  }

  Future<void> openDataDirectory() async {
    await platform.openPath(platform.dataDirectory);
  }

  void setLogPaused(bool value) {
    logPaused = value;
    notifyListeners();
  }

  void clearLogs() {
    logs = <String>[];
    _logCursor = 0;
    notifyListeners();
  }

  void appendUiLog(String level, String message) => _appendLog(level, message);

  void _appendLog(String level, String message) {
    final stamp = DateTime.now().toIso8601String().substring(11, 19);
    logs.add('$stamp  $level  $message');
    if (logs.length > 2000) logs.removeAt(0);
  }

  void _drainLogs() {
    if (logPaused) return;
    final sources = <LauncherProcessInfo?>[_kernel, _bridge];
    var changed = false;
    for (final source in sources) {
      if (source == null) continue;
      while (_logCursor < source.logLines.length) {
        logs.add(source.logLines[_logCursor++]);
        changed = true;
      }
    }
    if (changed) {
      if (logs.length > 2000) logs.removeRange(0, logs.length - 2000);
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _logTimer?.cancel();
    api.close();
    pluginMarket.close();
    super.dispose();
  }
}
