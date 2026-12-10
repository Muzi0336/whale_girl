import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'dart:io';
import 'package:url_launcher/url_launcher.dart';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/plugins/plugin_market_service.dart';
import '../../ui/tokens/launcher_tokens.dart';
import '../../ui/widgets/launcher_widgets.dart';
import '../../ui/widgets/plugin_settings_form.dart';
import '../../ui/widgets/plugin_readme_view.dart';
import '../../data/plugins/plugin_settings_validation.dart';

class PluginsPage extends StatefulWidget {
  const PluginsPage({super.key, required this.controller});

  final LauncherAppController controller;

  @override
  State<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends State<PluginsPage> {
  final TextEditingController _search = TextEditingController();
  List<PluginCatalogEntry> _catalog = const <PluginCatalogEntry>[];
  List<InstalledPlugin> _installed = const <InstalledPlugin>[];
  List<PersonaCatalogEntry> _personas = [];
  Map<String, MarketFavorite> _favorites = {};
  Map<int, int> _comments = {};
  final Set<String> _savingFavorites = {};
  PluginCatalogEntry? _detailEntry;
  int _tab = 0;
  int _level = -1;
  String _sort = '名称';
  String? _busyId;
  bool _loading = true;
  bool _disclaimerAccepted = false;
  bool _pluginsEnabled = false;
  bool _accepting = false;
  String _status = '正在读取市场目录…';

  LauncherAppController get c => widget.controller;
  PluginMarketService get market => c.pluginMarket;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool forceCatalog = false}) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _status = '正在刷新市场与已安装插件…';
      });
    }
    final accepted = await _loadDisclaimerAcknowledgement();
    try {
      final result = await c.api.get('/api/features');
      if (!result.ok) throw StateError(result.error ?? '无法读取总开关');
      final features = result.data['features'];
      _pluginsEnabled = features is List &&
          features.any(
              (f) => f is Map && f['key'] == 'plugins' && f['value'] == true);
    } catch (_) {
      _pluginsEnabled = false;
    }
    if (!mounted) return;
    setState(() => _disclaimerAccepted = accepted);
    final localPersonas = await market.installedPersonas();
    if (!mounted) return;
    var catalogError = '';
    var personas = _personas;
    var installedError = '';
    var catalog = _catalog;
    var installed = _installed;
    await Future.wait<void>(<Future<void>>[
      market.personaCatalog().then((value) {
        personas = value;
      }).catchError((Object error) {
        catalogError = '人设目录读取失败：$error';
      }),
      market.catalog(force: forceCatalog).then((value) {
        catalog = value;
      }).catchError((Object error) {
        catalogError = '$error';
      }),
      market.listInstalled().then((value) {
        installed = value;
      }).catchError((Object error) {
        installedError = '$error';
      }),
    ]);
    if (!mounted) return;
    setState(() {
      _catalog = catalog;
      _personas = [
        ...personas,
        ...localPersonas
            .where((local) => !personas.any((e) => e.id == local.id))
      ];
      _installed = installed;
      _disclaimerAccepted = _disclaimerAccepted || accepted;
      _loading = false;
      if (catalogError.isNotEmpty && installedError.isNotEmpty) {
        _status = '市场目录与已安装列表读取失败：$catalogError';
      } else if (catalogError.isNotEmpty) {
        _status = '本地插件可用，市场目录读取失败：$catalogError';
      } else if (installedError.isNotEmpty) {
        _status = '市场目录已读取，已安装列表读取失败：$installedError';
      } else {
        _status =
            '市场 ${_catalog.length + _personas.length} 个条目 · 已安装 ${_installed.length} 个';
      }
    });
    _loadActivity();
  }

  Future<void> _loadActivity() async {
    await Future.wait([
      market.favorites(_catalog.map((entry) => entry.id)).then((states) {
        if (mounted) setState(() => _favorites = states);
      }).catchError((Object _) {}),
      market.feedback().then((states) {
        if (mounted) setState(() => _comments = states);
      }).catchError((Object _) {}),
    ]);
  }

  Future<void> _favorite(PluginCatalogEntry entry) async {
    if (!_savingFavorites.add(entry.id)) return;
    setState(() {});
    try {
      final state = await market.setFavorite(
          entry.id, !(_favorites[entry.id]?.favorited ?? false));
      if (mounted) setState(() => _favorites[entry.id] = state);
    } catch (error) {
      if (mounted) setState(() => _status = '收藏失败：$error');
    } finally {
      _savingFavorites.remove(entry.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _comment(PluginCatalogEntry entry) async {
    try {
      if (!await launchUrl(
          Uri.parse(
              'https://github.com/Muzi0336/WG-plugins/issues/${entry.discussionIssue}'),
          mode: LaunchMode.externalApplication)) {
        throw StateError('无法打开浏览器');
      }
    } catch (error) {
      if (mounted) setState(() => _status = '评论打开失败：$error');
    }
  }

  Widget _activity(PluginCatalogEntry entry) =>
      Wrap(spacing: 6, runSpacing: 6, children: [
        if (entry.discussionIssue > 0)
          LauncherButton('评论 ${_comments[entry.discussionIssue] ?? '—'}',
              icon: Icons.chat_bubble_outline,
              onPressed: () => _comment(entry)),
        LauncherButton(
            '${_favorites[entry.id]?.favorited == true ? '已收藏' : '收藏'} ${_favorites[entry.id]?.count ?? '—'}',
            icon: _favorites[entry.id]?.favorited == true
                ? Icons.favorite
                : Icons.favorite_border,
            onPressed: _savingFavorites.contains(entry.id)
                ? null
                : () => _favorite(entry)),
      ]);

  Future<String> _disclaimerHash() async {
    final file = File(p.join(c.platform.rootDirectory, 'docs', '插件免责声明.md'));
    final text = (await file.readAsString())
        .replaceFirst(RegExp(r'^﻿'), '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    return sha256.convert(utf8.encode(text)).toString();
  }

  Future<bool> _loadDisclaimerAcknowledgement() async {
    try {
      final expected = await _disclaimerHash();
      final response = await c.api.config();
      final config = response['config'];
      final plugins = config is Map ? config['plugins'] : null;
      final ack = plugins is Map ? plugins['disclaimer'] : null;
      return ack is Map &&
          ack['acknowledged'] == true &&
          '${ack['documentHash']}'.toLowerCase() == expected;
    } catch (_) {
      return false;
    }
  }

  Future<void> _acceptDisclaimer() async {
    if (_accepting) return;
    setState(() => _accepting = true);
    try {
      final hash = await _disclaimerHash();
      await c.api.patchConfig({
        'plugins.disclaimer.acknowledged': true,
        'plugins.disclaimer.documentHash': hash
      });
      if (!await _loadDisclaimerAcknowledgement()) {
        throw StateError('保存后确认状态不一致，请重试');
      }
      if (mounted) setState(() => _disclaimerAccepted = true);
    } catch (error) {
      if (mounted) {
        await showAppDialog(context,
            title: '免责声明确认失败', body: '$error', confirm: '知道了');
      }
    } finally {
      if (mounted) setState(() => _accepting = false);
    }
  }

  Future<void> _togglePlugins() async {
    final target = !_pluginsEnabled;
    try {
      final result = await c.api
          .post('/api/features', {'key': 'plugins', 'value': target});
      if (!result.ok) throw StateError(result.error ?? '保存失败');
      if (!target) await c.clearThemePackage();
      if (mounted) {
        setState(() {
          _pluginsEnabled = target;
          _status = target ? '总开关已开，仍需逐个确认权限。' : '已关闭插件、人设与主题总开关。';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _status = '插件总开关保存失败：$error');
    }
  }

  List<PluginCatalogEntry> get _visibleCatalog {
    final query = _search.text.trim().toLowerCase();
    final result = _catalog.where((entry) {
      if (_level >= 0 && entry.level != _level) return false;
      if (query.isEmpty) return true;
      return <String>[
        entry.manifest.name,
        entry.manifest.id,
        entry.manifest.author,
        entry.manifest.description,
      ].join(' ').toLowerCase().contains(query);
    }).toList(growable: false);
    switch (_sort) {
      case '等级':
        result.sort((a, b) => a.level.compareTo(b.level));
      case '最近更新':
        result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      case '作者':
        result.sort(
          (a, b) => a.author.toLowerCase().compareTo(b.author.toLowerCase()),
        );
      default:
        result.sort(
          (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        );
    }
    if (_level < 0) {
      return [
        ...result.where((entry) => entry.isOfficial),
        ...result.where((entry) => !entry.isOfficial),
      ];
    }
    return result;
  }

  List<InstalledPlugin> get _visibleInstalled {
    final query = _search.text.trim().toLowerCase();
    final result = _installed.where((item) {
      if (_level >= 0 && item.manifest.level != _level) return false;
      if (query.isEmpty) return true;
      return <String>[
        item.manifest.name,
        item.manifest.id,
        item.manifest.author,
        item.manifest.description,
      ].join(' ').toLowerCase().contains(query);
    }).toList(growable: false);
    result.sort((a, b) => a.manifest.name.compareTo(b.manifest.name));
    return result;
  }

  InstalledPlugin? _installedFor(String id) {
    for (final item in _installed) {
      if (item.id == id) return item;
    }
    return null;
  }

  bool _effectiveEnabled(InstalledPlugin item) =>
      item.manifest.isTheme ? c.activeThemePluginId == item.id : item.enabled;

  static const _documents = <String>[
    '插件下载指南',
    '插件免责声明',
    '插件作者入门',
    '插件市场规范',
    '插件安全检测',
  ];

  Future<void> _showDocument(String name) async {
    try {
      final file = File(p.join(c.platform.rootDirectory, 'docs', '$name.md'));
      final text = await file.readAsString();
      if (!mounted) return;
      await showDialog<void>(
          context: context,
          builder: (dialogContext) => LauncherDialog(
              width: 760,
              title: H2(name),
              actions: [
                LauncherButton('关闭',
                    onPressed: () => Navigator.pop(dialogContext)),
              ],
              child: SelectableText(text)));
    } catch (error) {
      if (mounted) setState(() => _status = '文档读取失败：$error');
    }
  }

  Future<void> _pickLocalPackage() async {
    if (!_pluginsEnabled) {
      if (mounted) setState(() => _status = '请先启用插件、人设与主题总开关。');
      return;
    }
    if (!_disclaimerAccepted) {
      await _showDisclaimerGate();
      if (!_disclaimerAccepted) return;
    }
    const typeGroup = XTypeGroup(
      label: '鲸鲸插件安装包',
      extensions: <String>['zip'],
    );
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[typeGroup],
    );
    if (!mounted || file == null) return;
    setState(() {
      _busyId = 'local';
      _status = '正在校验本地插件包…';
    });
    try {
      final bytes = await file.readAsBytes();
      final persona = market.localPersona(bytes);
      if (persona != null) {
        if (!mounted ||
            !await showAppDialog(context,
                title: '安装本地人设',
                body:
                    '${persona.name} · ${persona.author} · v${persona.version}',
                confirm: '安装')) {
          return;
        }
        await market.installPersonaBytes(persona, bytes);
        await _refresh();
        return;
      }
      if (!mounted) return;
      final bundle = market.validatePackageFile(file.path);
      final existing = _installedFor(bundle.manifest.id);
      final confirmed = await showAppDialog(
        context,
        title: existing == null ? '安装本地插件' : '更新本地插件',
        body: '${bundle.manifest.name} · v${bundle.manifest.version}\n'
            '${bundle.manifest.id} · ${bundle.manifest.levelLabel}\n\n'
            '${bundle.manifest.description.isEmpty ? '作者未提供简介。' : bundle.manifest.description}\n\n'
            '安装不会自动授予运行权限。',
        confirm: existing == null ? '安装' : '更新',
        cancel: '取消',
      );
      if (!confirmed) return;
      await market.install(bundle, replaceExisting: existing != null);
      await _refresh();
      if (!mounted) return;
      setState(() => _status = '已安装 ${bundle.manifest.name}。');
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = '本地安装失败：$error');
      await showAppDialog(
        context,
        title: '本地安装失败',
        body: '$error',
        confirm: '知道了',
        cancel: '关闭',
        danger: true,
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _showDisclaimerGate() async {
    final accepted = await showAppDialog(
      context,
      title: '插件免责声明',
      body: '插件由第三方作者提供，拥有其清单声明的能力。'
          '4 级插件以当前用户权限运行，不是沙箱；声明的 calls 只约束宿主 SDK，'
          '不限制代码本身。请只安装你信任的插件。\n\n'
          '继续使用表示你已阅读并理解上述风险。',
      confirm: '我已了解',
      cancel: '取消',
      danger: true,
    );
    if (accepted) await _acceptDisclaimer();
  }

  Future<void> _installCatalogEntry(PluginCatalogEntry entry) async {
    if (!_pluginsEnabled) {
      if (mounted) setState(() => _status = '请先启用插件、人设与主题总开关。');
      return;
    }
    if (!_disclaimerAccepted) {
      await _showDisclaimerGate();
      if (!_disclaimerAccepted) return;
    }
    final existing = _installedFor(entry.id);
    if (existing != null &&
        _compareVersions(entry.version, existing.manifest.version) <= 0) {
      if (!mounted) return;
      setState(() => _status = '${entry.name} 已安装，无需更新。');
      return;
    }
    if (!mounted) return;
    final confirmed = await showAppDialog(
      context,
      title: existing == null ? '安装插件' : '更新插件',
      body: '${entry.name} · v${entry.version}\n'
          '${entry.id} · ${entry.manifest.levelLabel} · ${entry.author}\n\n'
          '${entry.manifest.description.isEmpty ? '作者未提供简介。' : entry.manifest.description}\n\n'
          '下载后会校验大小、SHA-256 和插件清单。安装完成不会自动授予运行权限。',
      confirm: existing == null ? '下载并安装' : '下载并更新',
      cancel: '取消',
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busyId = entry.id;
      _status = '正在下载并校验 ${entry.name}…';
    });
    try {
      final bundle = await market.downloadPackage(entry);
      if (!mounted) return;
      await market.install(bundle, replaceExisting: existing != null);
      await _refresh();
      if (!mounted) return;
      setState(() => _status = '已安装 ${entry.name}，当前未启用。');
      final enable = await showAppDialog(
        context,
        title: '安装完成',
        body: '${entry.name} 已通过校验并安装。\n\n现在启用它吗？'
            '${entry.manifest.level == 4 ? '\n\n这是 4 级 Node 插件，会以当前用户权限运行。' : ''}',
        confirm: '启用',
        cancel: '稍后',
        danger: entry.manifest.level == 4,
      );
      if (enable) {
        final installed = _installedFor(entry.id);
        if (installed != null) await _enablePlugin(installed);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = '安装失败：$error');
      await showAppDialog(
        context,
        title: '安装失败',
        body: '$error',
        confirm: '知道了',
        cancel: '关闭',
        danger: true,
      );
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  int _compareVersions(String left, String right) {
    final leftParts = left.split(RegExp(r'[.+-]'));
    final rightParts = right.split(RegExp(r'[.+-]'));
    for (var index = 0; index < 3; index++) {
      final a =
          index < leftParts.length ? int.tryParse(leftParts[index]) ?? 0 : 0;
      final b =
          index < rightParts.length ? int.tryParse(rightParts[index]) ?? 0 : 0;
      if (a != b) return a.compareTo(b);
    }
    return 0;
  }

  Future<void> _enablePlugin(InstalledPlugin item) async {
    if (!_pluginsEnabled) {
      if (mounted) setState(() => _status = '请先启用插件、人设与主题总开关。');
      return;
    }
    final manifest = item.manifest;
    if (manifest.isTheme) {
      if (manifest.isExecutableTheme) {
        final approved = await showAppDialog(
          context,
          title: '应用可执行主题',
          body: '这个 1 级主题会在启动器页面中运行包内 Dart/Flutter Widget、'
              'HTML 与脚本，并加载包内背景图片。\n\n'
              '运行环境不会自动获得宿主文件、网络或方法通道权限；'
              '但主题内容仍由插件作者提供，请只应用你信任的包。',
          confirm: '允许并应用',
          cancel: '取消',
          danger: true,
        );
        if (!approved || !mounted) return;
      }
      await market.enable(item.id);
      await c.applyThemePackage(
        item.id,
        item.bundle.entryBytes,
        installDirectory: item.installDirectory,
      );
      await _refresh();
      if (mounted) setState(() => _status = '已选中主题 ${manifest.name}。');
      return;
    }
    final warnings = <String>[
      if (manifest.provides.isNotEmpty)
        '扩展点：${manifest.provides.keys.join('、')}',
      if (manifest.calls.isNotEmpty) '宿主调用：${manifest.calls.join('、')}',
      if (manifest.dataAccess.isNotEmpty)
        '数据访问：${manifest.dataAccess.join('、')}',
      if (manifest.requiresFullAccess) '此插件是 4 级 Node，以当前用户权限执行，不是沙箱。',
      if (manifest.requiresChatAccess) '此插件会读取当前聊天内容，可能在发送前改写回复。',
    ].join('\n');
    final confirmed = await showAppDialog(
      context,
      title: '${item.enabled ? '更新权限并启用' : '启用'} ${manifest.name}',
      body: '$warnings\n\n停用权限不能撤销插件已经产生的副作用。',
      confirm: manifest.requiresFullAccess ? '确认完整权限并启用' : '确认并启用',
      cancel: '取消',
      danger: manifest.requiresFullAccess || manifest.requiresChatAccess,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyId = item.id);
    try {
      await market.enable(
        item.id,
        PluginInstallPermissions(
          fullAccessApproved: manifest.requiresFullAccess,
          chatAccessApproved: manifest.requiresChatAccess,
        ),
      );
      await _refresh();
      if (mounted) setState(() => _status = '已启用 ${manifest.name}。');
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = '启用失败：$error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _disablePlugin(InstalledPlugin item) async {
    setState(() => _busyId = item.id);
    try {
      await market.disable(item.id);
      if (item.manifest.isTheme && c.activeThemePluginId == item.id) {
        await c.clearThemePackage();
      }
      await _refresh();
      if (mounted) setState(() => _status = '已停用 ${item.manifest.name}。');
    } catch (error) {
      if (mounted) setState(() => _status = '停用失败：$error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _uninstallPlugin(InstalledPlugin item) async {
    final confirmed = await showAppDialog(
      context,
      title: '卸载插件',
      body: '卸载 ${item.manifest.name}？\n\n'
          '插件包、清单、入口、设置与授权会被移除；插件自己的 data 目录会保留。',
      confirm: '卸载',
      cancel: '取消',
      danger: true,
    );
    if (!confirmed) return;
    setState(() => _busyId = item.id);
    try {
      if (item.manifest.isTheme && c.activeThemePluginId == item.id) {
        await c.clearThemePackage();
      }
      await market.uninstall(item.id);
      await _refresh();
      if (mounted) setState(() => _status = '已卸载 ${item.manifest.name}。');
    } catch (error) {
      if (mounted) setState(() => _status = '卸载失败：$error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _openSettings(InstalledPlugin item) async {
    try {
      final current = await market.readSettings(item.id);
      if (!mounted) return;
      final saved = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _PluginSettingsDialog(
              item: item,
              current: current,
              save: (settings) => market.saveSettings(item.id, settings)));
      if (saved != true || !mounted) return;
      await _refresh();
      if (mounted) setState(() => _status = '${item.manifest.name} 设置已保存。');
    } catch (error) {
      if (mounted) setState(() => _status = '设置读取失败：$error');
    }
  }

  Future<void> _openDetail(
    PluginCatalogEntry entry, {
    InstalledPlugin? installed,
  }) async {
    setState(() => _detailEntry = entry);
  }

  Widget _detailPage(PluginCatalogEntry entry) {
    final installed = _installedFor(entry.id);
    return PageScroll(
        child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PageHeader(title: entry.name, actions: [
          LauncherButton('返回市场',
              icon: Icons.arrow_back,
              onPressed: () => setState(() => _detailEntry = null)),
        ]),
        if (entry.isOfficial)
          const Tooltip(
              message: '鲸鲸维护的官方插件，不代表梗 Wiki 平台出品。',
              child: LauncherChip(label: '官方', icon: Icons.verified_outlined)),
        _LevelBadge(manifest: entry.manifest),
        const SizedBox(height: 12),
        _DetailBlock(
            title: '插件信息',
            body:
                '版本：v${entry.version}（当前版本：${installed == null ? '未安装' : 'v${installed.manifest.version}'}）\n'
                '作者：${entry.author}\n更新时间：${entry.updatedAt.isEmpty ? '未知' : entry.updatedAt}\n'
                '${entry.manifest.description}'),
        const SizedBox(height: 12),
        _activity(entry),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          LauncherButton(
              installed == null
                  ? '安装'
                  : _compareVersions(
                              entry.version, installed.manifest.version) >
                          0
                      ? '更新'
                      : '已安装',
              onPressed: _busyId != null ||
                      !_pluginsEnabled ||
                      (installed != null &&
                          _compareVersions(
                                  entry.version, installed.manifest.version) <=
                              0)
                  ? null
                  : () => _installCatalogEntry(entry)),
          LauncherButton('设置',
              onPressed:
                  installed == null ? null : () => _openSettings(installed)),
          LauncherButton(
              installed != null && _effectiveEnabled(installed) ? '停用' : '启用',
              onPressed: installed == null || _busyId != null
                  ? null
                  : () => _effectiveEnabled(installed)
                      ? _disablePlugin(installed)
                      : _enablePlugin(installed)),
          LauncherButton('卸载',
              danger: true,
              onPressed: installed == null || _busyId != null
                  ? null
                  : () => _uninstallPlugin(installed)),
        ]),
        const SizedBox(height: 16),
        _DetailBlock(title: '清单声明', body: _capabilityText(entry.manifest)),
        const SizedBox(height: 12),
        _DetailBlock(
            title: '兼容版本', body: '鲸鲸 ${entry.manifest.minAppVersion} 及以上'),
        const SizedBox(height: 16),
        const H2('README'),
        if (entry.readme == null)
          const Small('暂无图文介绍')
        else
          PluginReadmeView(
              key: ValueKey('${entry.id}-${entry.version}'),
              entry: entry,
              market: market),
      ],
    ));
  }

  Future<void> _openInstalledDetail(InstalledPlugin item) async {
    for (final entry in _catalog) {
      if (entry.id == item.id) {
        await _openDetail(entry, installed: item);
        return;
      }
    }

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return LauncherDialog(
          width: 620,
          actions: <Widget>[
            LauncherButton(
              '关闭',
              onPressed: () => Navigator.pop(dialogContext),
            ),
            LauncherButton(
              '设置',
              icon: Icons.tune,
              onPressed: () => Navigator.pop(dialogContext, 'settings'),
            ),
            LauncherButton(
              _effectiveEnabled(item) ? '停用' : '启用',
              kind: _effectiveEnabled(item)
                  ? LauncherButtonKind.ghost
                  : LauncherButtonKind.primary,
              onPressed: () => Navigator.pop(
                dialogContext,
                _effectiveEnabled(item) ? 'disable' : 'enable',
              ),
            ),
            LauncherButton(
              '卸载',
              danger: true,
              onPressed: () => Navigator.pop(dialogContext, 'uninstall'),
            ),
          ],
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(child: H1(item.manifest.name)),
                    _LevelBadge(manifest: item.manifest),
                  ],
                ),
                const SizedBox(height: 6),
                Small(
                  '${item.id} · v${item.manifest.version} · ${item.manifest.author}',
                ),
                const SizedBox(height: 4),
                Small(_effectiveEnabled(item) ? '当前已启用' : '当前已停用'),
                const SizedBox(height: 14),
                Small(
                  item.manifest.description.isEmpty
                      ? '作者未提供简介。'
                      : item.manifest.description,
                ),
                const SizedBox(height: 14),
                _DetailBlock(
                  title: '清单声明',
                  body: _capabilityText(item.manifest),
                ),
                const SizedBox(height: 14),
              ]),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'settings':
        await _openSettings(item);
      case 'enable':
        await _enablePlugin(item);
      case 'disable':
        await _disablePlugin(item);
      case 'uninstall':
        await _uninstallPlugin(item);
    }
  }

  String _capabilityText(PluginManifest manifest) {
    final lines = <String>[
      '扩展点：${manifest.provides.isEmpty ? '无' : manifest.provides.keys.join('、')}',
      '宿主调用：${manifest.calls.isEmpty ? '无' : manifest.calls.join('、')}',
      '数据访问：${manifest.dataAccess.isEmpty ? '无' : manifest.dataAccess.join('、')}',
    ];
    if (manifest.level == 4) {
      lines.add('完整系统权限：是（Node 运行时不是沙箱）');
    }
    return lines.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    if (_detailEntry != null) return _detailPage(_detailEntry!);
    return Stack(children: [
      PageScroll(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '插件市场',
              actions: <Widget>[
                PopupMenuButton<String>(
                  tooltip: '文档（必看）',
                  onSelected: _showDocument,
                  itemBuilder: (_) => [
                    for (final name in _documents)
                      PopupMenuItem(value: name, child: Text(name))
                  ],
                  child: const Padding(
                      padding: EdgeInsets.all(8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('文档（必看）'),
                          Icon(Icons.arrow_drop_down, size: 16)
                        ],
                      )),
                ),
                LauncherButton(
                  '从本地安装…',
                  icon: Icons.archive_outlined,
                  onPressed: _busyId == null ? _pickLocalPackage : null,
                ),
                LauncherButton(
                  '刷新',
                  icon: Icons.refresh,
                  onPressed:
                      _loading ? null : () => _refresh(forceCatalog: true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                LauncherButton(
                  '发现',
                  kind: _tab == 0
                      ? LauncherButtonKind.primary
                      : LauncherButtonKind.ghost,
                  minWidth: 80,
                  onPressed: () => setState(() => _tab = 0),
                ),
                LauncherButton(
                  '已安装',
                  kind: _tab == 1
                      ? LauncherButtonKind.primary
                      : LauncherButtonKind.ghost,
                  minWidth: 80,
                  onPressed: () => setState(() => _tab = 1),
                ),
                LauncherButton(
                  _pluginsEnabled ? '关闭插件、人设与主题' : '启用插件、人设与主题',
                  icon: Icons.tune_rounded,
                  onPressed: _busyId == null ? _togglePlugins : null,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ResponsiveColumns(
              breakpoint: 720,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      const Padding(
                        padding: EdgeInsets.only(right: 4),
                        child: Label('分类'),
                      ),
                      for (var index = -1; index <= 4; index++)
                        LauncherChip(
                          label: index < 0 ? '全部' : 'LV.$index',
                          selected: _level == index,
                          onTap: () => setState(() => _level = index),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                    width: 126,
                    child: LauncherCombo(
                      value: _sort,
                      items: const <String>['名称', '等级', '作者', '最近更新'],
                      onChanged: (value) {
                        if (value != null) setState(() => _sort = value);
                      },
                    )),
                const SizedBox(width: 8),
                SizedBox(width: 228, child: _searchField(colors)),
              ],
            ),
            const SizedBox(height: 10),
            if (!_disclaimerAccepted) ...<Widget>[
              _disclaimerBanner(colors),
              const SizedBox(height: 10),
            ],
            Row(
              children: <Widget>[
                Expanded(child: Small(_status)),
                if (_loading || _busyId != null) ...<Widget>[
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: colors.accent,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            if (_loading && _catalog.isEmpty && _installed.isEmpty)
              const SizedBox(
                height: 220,
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_tab == 0)
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_visibleCatalog.isNotEmpty || _personas.isEmpty)
                  _catalogGrid(),
                if (_level <= 0) _personaCards(installedOnly: false),
              ])
            else
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _installedGrid(colors),
                if (_level <= 0) _personaCards(installedOnly: true),
              ]),
          ],
        ),
      ),
      if (!_disclaimerAccepted) ...[
        const Positioned.fill(
            child: ModalBarrier(dismissible: false, color: Color(0x99000000))),
        Positioned.fill(
            child: Center(
                child: SingleChildScrollView(
                    child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: LauncherCard(
                color: (LauncherTheme.of(context).tokens.dialogSurface ??
                        LauncherTheme.of(context).colors.popupBg)
                    .withValues(alpha: 1),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const H2('插件免责声明'),
                      const SizedBox(height: 12),
                      const Small(
                          '插件由第三方作者提供。检测通过不代表代码无害。插件可能读取聊天、访问文件或执行系统命令。4 级 Node 插件以当前用户权限运行，不是沙箱。请只安装你信任的插件。'),
                      const SizedBox(height: 12),
                      LauncherButton('阅读完整免责声明',
                          onPressed: () => _showDocument('插件免责声明')),
                      const SizedBox(height: 12),
                      LauncherButton('我已阅读并理解，继续使用',
                          kind: LauncherButtonKind.primary,
                          onPressed: _accepting ? null : _acceptDisclaimer),
                    ])),
          ),
        )))),
      ],
    ]);
  }

  Widget _searchField(LauncherColors colors) {
    return TextField(
      controller: _search,
      style: TextStyle(color: colors.text, fontSize: LauncherTokens.field),
      decoration: InputDecoration(
        hintText: '搜索名称、作者或简介',
        prefixIcon: Icon(Icons.search, size: 18, color: colors.muted),
        suffixIcon: _search.text.isEmpty
            ? null
            : IconButton(
                tooltip: '清除搜索',
                onPressed: () {
                  _search.clear();
                  setState(() {});
                },
                icon: Icon(Icons.close, size: 16, color: colors.muted),
              ),
      ),
      onChanged: (_) => setState(() {}),
    );
  }

  Widget _disclaimerBanner(LauncherColors colors) {
    return LauncherCard(
      color: colors.surface3,
      borderColor: colors.warn.withValues(alpha: 0.45),
      child: Row(
        children: <Widget>[
          Icon(Icons.warning_amber_rounded, size: 19, color: colors.warn),
          const SizedBox(width: 9),
          const Expanded(
            child: Small(
              '安装前请阅读插件免责声明。第三方插件可能读取聊天、访问文件或执行系统命令。',
            ),
          ),
          const SizedBox(width: 10),
          LauncherButton(
            '阅读并确认',
            onPressed: _showDisclaimerGate,
          ),
        ],
      ),
    );
  }

  Widget _personaCards({required bool installedOnly}) {
    final query = _search.text.trim().toLowerCase();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final entry in _personas)
        if ((!installedOnly || market.personaInstalled(entry.id)) &&
            '${entry.name} ${entry.author} ${entry.description}'
                .toLowerCase()
                .contains(query))
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: LauncherCard(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: H2(entry.name)),
                    const LauncherChip(label: 'LV.0 · 人设')
                  ]),
                  const SizedBox(height: 6),
                  Small('${entry.author} · v${entry.version}'),
                  const SizedBox(height: 6),
                  Small(entry.description),
                  const SizedBox(height: 10),
                  LauncherButton(
                      market.personaInstalled(entry.id) ? '卸载人设' : '安装人设',
                      onPressed:
                          _busyId != null ? null : () => _managePersona(entry)),
                ],
              ))),
    ]);
  }

  Future<void> _managePersona(PersonaCatalogEntry entry) async {
    if (!_disclaimerAccepted) return;
    setState(() => _busyId = entry.id);
    try {
      if (market.personaInstalled(entry.id)) {
        if (!await showAppDialog(context,
            title: '卸载人设', body: '确定卸载 ${entry.name}？', danger: true)) {
          return;
        }
        await market.uninstallPersona(entry.id);
      } else {
        if (!_pluginsEnabled) throw StateError('请先启用插件总开关');
        await market.installPersona(entry);
      }
      if (mounted) setState(() => _status = '人设包已更新；在人设页选择预设后应用');
    } catch (error) {
      if (mounted) setState(() => _status = '$error');
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Widget _catalogGrid() {
    final visible = _visibleCatalog;
    if (visible.isEmpty) {
      return _emptyState(
        icon: Icons.storefront_outlined,
        title: _catalog.isEmpty ? '市场目录为空' : '没有符合条件的插件',
        body:
            _catalog.isEmpty ? '检查网络后点刷新重新读取 index-v5.json。' : '调整搜索内容或分类后再试。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 920
            ? 3
            : constraints.maxWidth >= 620
                ? 2
                : 1;
        const gap = 10.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final entry in visible)
              SizedBox(
                width: width,
                child: _CatalogCard(
                  entry: entry,
                  installed: _installedFor(entry.id),
                  busy: _busyId == entry.id,
                  activity: _activity(entry),
                  onInstall: () => _installCatalogEntry(entry),
                  onTap: () => _openDetail(
                    entry,
                    installed: _installedFor(entry.id),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _installedGrid(LauncherColors colors) {
    final visible = _visibleInstalled;
    if (visible.isEmpty) {
      return _emptyState(
        icon: Icons.extension_off_outlined,
        title: '还没有安装插件',
        body: '从市场安装后会在这里显示版本、权限和启停状态。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 920
            ? 3
            : constraints.maxWidth >= 620
                ? 2
                : 1;
        const gap = 10.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: <Widget>[
            for (final item in visible)
              SizedBox(
                width: width,
                child: _InstalledCard(
                  item: item,
                  enabled: _effectiveEnabled(item),
                  busy: _busyId == item.id,
                  onOpen: () {
                    final entry = _catalog
                        .where((candidate) => candidate.id == item.id)
                        .firstOrNull;
                    if (entry != null) {
                      _openDetail(entry, installed: item);
                    } else {
                      _openInstalledDetail(item);
                    }
                  },
                  onToggle: () => _effectiveEnabled(item)
                      ? _disablePlugin(item)
                      : _enablePlugin(item),
                  onSettings: () => _openSettings(item),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _emptyState({
    required IconData icon,
    required String title,
    required String body,
  }) {
    final colors = LauncherTheme.of(context).colors;
    return LauncherCard(
      child: SizedBox(
        height: 230,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 430),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 34, color: colors.dim),
                const SizedBox(height: 12),
                ValueText(title),
                const SizedBox(height: 6),
                Small(body, textAlign: TextAlign.center),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CatalogCard extends StatelessWidget {
  const _CatalogCard({
    required this.entry,
    required this.installed,
    required this.busy,
    required this.onTap,
    required this.activity,
    required this.onInstall,
  });

  final Widget activity;
  final VoidCallback onInstall;
  final PluginCatalogEntry entry;
  final InstalledPlugin? installed;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final upToDate =
        installed != null && entry.version == installed!.manifest.version;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(LauncherTokens.radiusCard),
        child: LauncherCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  _PluginIcon(level: entry.level),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        ValueText(entry.name, bold: true),
                        if (entry.isOfficial)
                          const Tooltip(
                              message: '鲸鲸维护的官方插件，不代表梗 Wiki 平台出品。',
                              child: LauncherChip(
                                  label: '官方', icon: Icons.verified_outlined)),
                        const SizedBox(height: 2),
                        Small('${entry.author} · v${entry.version}',
                            maxLines: 1),
                      ],
                    ),
                  ),
                  _LevelBadge(manifest: entry.manifest),
                ],
              ),
              const SizedBox(height: 12),
              Small(
                entry.manifest.description.isEmpty
                    ? '作者未提供简介。'
                    : entry.manifest.description,
                maxLines: 3,
              ),
              const SizedBox(height: 12),
              activity,
              const SizedBox(height: 6),
              Row(
                children: <Widget>[
                  Icon(
                    upToDate
                        ? Icons.check_circle_outline
                        : Icons.person_outline,
                    size: 14,
                    color: upToDate ? colors.ok : colors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Small(
                      upToDate ? '已安装' : entry.author,
                      maxLines: 1,
                    ),
                  ),
                  if (!upToDate && !busy)
                    LauncherButton(installed == null ? '安装' : '更新',
                        onPressed: onInstall),
                  if (busy)
                    SizedBox(
                      width: 13,
                      height: 13,
                      child: CircularProgressIndicator(
                        strokeWidth: 1.5,
                        color: colors.accent,
                      ),
                    )
                  else
                    Icon(Icons.chevron_right, size: 17, color: colors.dim),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InstalledCard extends StatelessWidget {
  const _InstalledCard({
    required this.item,
    required this.enabled,
    required this.busy,
    required this.onOpen,
    required this.onToggle,
    required this.onSettings,
  });

  final InstalledPlugin item;
  final bool enabled;
  final bool busy;
  final VoidCallback onOpen;
  final VoidCallback onToggle;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: busy ? null : onOpen,
            borderRadius: BorderRadius.circular(9),
            child: Row(
              children: <Widget>[
                _PluginIcon(level: item.manifest.level),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      ValueText(item.manifest.name),
                      const SizedBox(height: 2),
                      Small(
                        '${item.id} · v${item.manifest.version}',
                        maxLines: 1,
                      ),
                    ],
                  ),
                ),
                _LevelBadge(manifest: item.manifest),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: enabled ? colors.ok : colors.idle,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Small(enabled ? '已启用' : '已停用'),
              const Spacer(),
              LauncherButton(
                '设置',
                kind: LauncherButtonKind.top,
                onPressed: busy ? null : onSettings,
              ),
              const SizedBox(width: 4),
              LauncherButton(
                enabled ? '停用' : '启用',
                kind: enabled
                    ? LauncherButtonKind.top
                    : LauncherButtonKind.primary,
                onPressed: busy ? null : onToggle,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PluginIcon extends StatelessWidget {
  const _PluginIcon({required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final icon = switch (level) {
      0 => Icons.palette_outlined,
      1 || 2 => Icons.extension_outlined,
      3 => Icons.forum_outlined,
      4 => Icons.terminal_rounded,
      _ => Icons.extension_outlined,
    };
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: level >= 3 ? colors.accentDim : colors.surface3,
        borderRadius: BorderRadius.circular(9),
      ),
      child: Icon(icon, size: 19, color: colors.accent),
    );
  }
}

class _DetailBlock extends StatelessWidget {
  const _DetailBlock({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.fieldBg,
        border: Border.all(color: colors.line),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Label(title),
          const SizedBox(height: 6),
          SelectableText(
            body,
            style: TextStyle(
              color: colors.text2,
              fontSize: LauncherTokens.body,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    return iterator.moveNext() ? iterator.current : null;
  }
}

class _PluginSettingsDialog extends StatefulWidget {
  const _PluginSettingsDialog(
      {required this.item, required this.current, required this.save});
  final InstalledPlugin item;
  final Map<String, dynamic> current;
  final Future<void> Function(Map<String, dynamic>) save;
  @override
  State<_PluginSettingsDialog> createState() => _PluginSettingsDialogState();
}

class _PluginSettingsDialogState extends State<_PluginSettingsDialog> {
  bool _raw = false;
  @override
  void initState() {
    super.initState();
    final schema = widget.item.manifest.settingsSchema;
    if (schema != null) {
      try {
        validatePluginSettings(schema, widget.current);
      } on FormatException catch (error) {
        _raw = true;
        _error = '当前设置不符合插件声明，已保留原始 JSON：${error.message}';
      }
    }
  }

  late final _editor = TextEditingController(
      text: const JsonEncoder.withIndent('  ').convert(widget.current));
  bool _busy = false;
  String? _error;
  @override
  void dispose() {
    _editor.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final value = jsonDecode(_editor.text);
      if (value is! Map<String, dynamic>) {
        throw const FormatException('设置必须是 JSON 对象');
      }
      final schema = widget.item.manifest.settingsSchema;
      if (schema != null) validatePluginSettings(schema, value);
      await widget.save(value);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = '保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
      canPop: !_busy,
      child: LauncherDialog(
          title: H2('${widget.item.manifest.name} · 设置'),
          actions: [
            LauncherButton('取消',
                onPressed: _busy ? null : () => Navigator.pop(context, false)),
            LauncherButton(_busy ? '正在保存…' : '保存设置',
                kind: LauncherButtonKind.primary,
                onPressed: _busy ? null : _save),
          ],
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Small('保存设置只更新 settings 快照，不会重新选择或扩大权限集合。'),
                const SizedBox(height: 12),
                if (widget.item.manifest.settingsSchema != null) ...[
                  LauncherButton(_raw ? '返回表单' : '编辑原始 JSON',
                      onPressed: _busy
                          ? null
                          : () {
                              try {
                                final value = jsonDecode(_editor.text);
                                if (value is! Map<String, dynamic>) {
                                  throw const FormatException('设置必须是 JSON 对象');
                                }
                                if (_raw) {
                                  validatePluginSettings(
                                      widget.item.manifest.settingsSchema!,
                                      value);
                                }
                                setState(() {
                                  _raw = !_raw;
                                  _error = null;
                                });
                              } catch (error) {
                                setState(() => _error = '$error');
                              }
                            }),
                  const SizedBox(height: 8),
                ],
                if (!_raw && widget.item.manifest.settingsSchema != null)
                  PluginSettingsForm(
                      schema: widget.item.manifest.settingsSchema!,
                      value: jsonDecode(_editor.text) as Map<String, dynamic>,
                      enabled: !_busy,
                      onChanged: (value) => _editor.text =
                          const JsonEncoder.withIndent('  ').convert(value))
                else
                  SizedBox(
                      height: 240,
                      child: TextField(
                          controller: _editor,
                          enabled: !_busy,
                          maxLines: null,
                          expands: true,
                          decoration: const InputDecoration(hintText: '{}'))),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Small(_error!, color: LauncherTheme.of(context).colors.bad)
                ],
              ])));
}

class _LevelBadge extends StatelessWidget {
  const _LevelBadge({required this.manifest});
  final PluginManifest manifest;
  @override
  Widget build(BuildContext context) {
    final foreground = const [
      0xff86adff,
      0xff98a6b8,
      0xff48e3a1,
      0xffffc266,
      0xffff7b7b
    ][manifest.level.clamp(0, 4)];
    final background = const [
      0xff1a2a47,
      0xff1a2431,
      0xff123126,
      0xff3a2a12,
      0xff3a171a
    ][manifest.level.clamp(0, 4)];
    return Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: manifest.levelLabel,
          child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                  color: Color(background),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: Color(foreground))),
              child: Text('LV.${manifest.level}',
                  style: TextStyle(color: Color(foreground), fontSize: 11))),
        ));
  }
}
