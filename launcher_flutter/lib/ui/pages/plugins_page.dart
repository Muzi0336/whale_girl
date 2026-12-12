import 'dart:convert';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../platform/disclaimer_ack_store.dart';
import '../../platform/launcher_docs.dart';
import '../../data/plugins/plugin_market_service.dart';
import '../../ui/tokens/launcher_tokens.dart';
import '../../ui/widgets/launcher_widgets.dart';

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
  int _tab = 0;
  int _level = -1;
  String _sort = '名称';
  String? _busyId;
  bool _loading = true;
  bool _disclaimerAccepted = false;
  bool _disclaimerPromptOpen = false;
  String _status = '正在读取市场目录…';

  LauncherAppController get c => widget.controller;
  PluginMarketService get market => c.pluginMarket;
  LauncherDocs get docs => LauncherDocs(c.platform.rootDirectory);
  DisclaimerAckStore get disclaimerStore =>
      DisclaimerAckStore(c.platform.rootDirectory);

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
    var catalogError = '';
    var installedError = '';
    var catalog = _catalog;
    var installed = _installed;
    await Future.wait<void>(<Future<void>>[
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
    final accepted = await _loadDisclaimerAcknowledgement();
    if (!mounted) return;
    setState(() {
      _catalog = catalog;
      _installed = installed;
      _disclaimerAccepted = accepted;
      _loading = false;
      if (catalogError.isNotEmpty && installedError.isNotEmpty) {
        _status = '市场目录与已安装列表读取失败：$catalogError';
      } else if (catalogError.isNotEmpty) {
        _status = '本地插件可用，市场目录读取失败：$catalogError';
      } else if (installedError.isNotEmpty) {
        _status = '市场目录已读取，已安装列表读取失败：$installedError';
      } else {
        _status = '市场 ${_catalog.length} 个条目 · 已安装 ${_installed.length} 个';
      }
    });
    if (!accepted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _showDisclaimerGateIfNeeded();
      });
    }
  }

  Future<bool> _loadDisclaimerAcknowledgement() async {
    try {
      final content = await docs.read(LauncherDocs.disclaimer);
      try {
        final value = await c.api.config();
        final root = value['config'];
        final config = root is Map<String, dynamic>
            ? root
            : Map<String, dynamic>.from(value);
        if (disclaimerStore.isAcknowledged(config, content.sha256Hex)) {
          return true;
        }
      } catch (_) {
        // 内核没启动时仍按旧 WPF 的本地 config.json 标记判断。
      }
      return await disclaimerStore.isLocallyAcknowledged(content.sha256Hex);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _acceptDisclaimer(String documentHash) async {
    final patch = <String, dynamic>{
      'plugins.disclaimer.acknowledged': true,
      'plugins.disclaimer.documentHash': documentHash,
    };
    try {
      await c.api.patchConfig(patch);
      final value = await c.api.config();
      final root = value['config'];
      final config = root is Map<String, dynamic>
          ? root
          : Map<String, dynamic>.from(value);
      if (disclaimerStore.isAcknowledged(config, documentHash)) {
        if (mounted) setState(() => _disclaimerAccepted = true);
        return true;
      }
    } catch (_) {
      // 内核不可用时退回直接更新旧 data/config.json。
    }
    try {
      await disclaimerStore.saveLocal(documentHash);
      if (!mounted) return false;
      setState(() => _disclaimerAccepted = true);
      return true;
    } catch (_) {
      return false;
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

  Future<void> _showDocs() async {
    final selected = await showDialog<LauncherDoc>(
      context: context,
      builder: (dialogContext) {
        final colors = LauncherTheme.of(dialogContext).colors;
        return Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            width: 520,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.popupBg,
              border: Border.all(color: colors.cardBorder),
              borderRadius: BorderRadius.circular(
                LauncherTokens.radiusDialog,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const H2('插件文档（必看）'),
                const SizedBox(height: 8),
                const Small('文档从安装目录 docs 读取。'),
                const SizedBox(height: 12),
                for (final doc in LauncherDocs.all) ...<Widget>[
                  LauncherButton(
                    doc.title,
                    icon: Icons.description_outlined,
                    onPressed: () => Navigator.pop(dialogContext, doc),
                  ),
                  const SizedBox(height: 6),
                ],
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: LauncherButton(
                    '知道了',
                    kind: LauncherButtonKind.primary,
                    onPressed: () => Navigator.pop(dialogContext),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (selected != null && mounted) await _openDoc(selected);
  }

  Future<void> _openDoc(LauncherDoc doc) async {
    try {
      final content = await docs.read(doc);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final colors = LauncherTheme.of(dialogContext).colors;
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(28),
            child: Container(
              width: 760,
              height: 620,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.popupBg,
                border: Border.all(color: colors.cardBorder),
                borderRadius: BorderRadius.circular(
                  LauncherTokens.radiusDialog,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(child: H2(content.doc.title)),
                      LauncherButton(
                        '关闭',
                        kind: LauncherButtonKind.top,
                        onPressed: () => Navigator.pop(dialogContext),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Small(content.doc.fileName),
                  const SizedBox(height: 12),
                  Expanded(
                    child: Scrollbar(
                      child: SingleChildScrollView(
                        child: SelectableText(
                          content.text,
                          style: TextStyle(
                            color: colors.text2,
                            fontSize: LauncherTokens.body,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (error) {
      if (!mounted) return;
      await showAppDialog(
        context,
        title: '文档无法打开',
        body: '$error',
        confirm: '知道了',
        cancel: '关闭',
        danger: true,
      );
    }
  }

  Future<void> _pickLocalPackage() async {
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
    if (_disclaimerPromptOpen) return;
    _disclaimerPromptOpen = true;
    try {
      LauncherDocContent content;
      try {
        content = await docs.read(LauncherDocs.disclaimer);
      } catch (error) {
        if (!mounted) return;
        await showAppDialog(
          context,
          title: '免责声明无法读取',
          body: '请修复安装目录中的 docs/${LauncherDocs.disclaimer.fileName}。\n\n$error',
          confirm: '知道了',
          cancel: '关闭',
          danger: true,
        );
        return;
      }
      if (!mounted) return;
      final accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => _DisclaimerGateDialog(
          content: content,
          accept: () => _acceptDisclaimer(content.sha256Hex),
        ),
      );
      if (accepted == true && mounted) {
        setState(() => _status = '免责声明已确认。');
      }
    } finally {
      _disclaimerPromptOpen = false;
    }
  }

  Future<void> _showDisclaimerGateIfNeeded() async {
    if (!mounted || _disclaimerAccepted || _disclaimerPromptOpen) return;
    await _showDisclaimerGate();
  }

  Future<void> _installCatalogEntry(PluginCatalogEntry entry) async {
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
    final manifest = item.manifest;
    if (manifest.isTheme) {
      await market.enable(item.id);
      await c.applyThemePackage(item.id, item.bundle.entryBytes);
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

  Future<void> _openReadme(PluginCatalogEntry entry) async {
    try {
      final bytes = await market.fetchReadme(entry);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final colors = LauncherTheme.of(dialogContext).colors;
          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.all(34),
            child: Container(
              width: 720,
              height: 570,
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: colors.popupBg,
                border: Border.all(color: colors.cardBorder),
                borderRadius: BorderRadius.circular(
                  LauncherTokens.radiusDialog,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(child: H2('${entry.name} · README')),
                      LauncherButton(
                        '关闭',
                        kind: LauncherButtonKind.top,
                        onPressed: () => Navigator.pop(dialogContext),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: Scrollbar(
                      child: SingleChildScrollView(
                        child: SelectableText(
                          utf8.decode(bytes),
                          style: TextStyle(
                            color: colors.text2,
                            fontSize: LauncherTokens.body,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = 'README 读取失败：$error');
    }
  }

  Future<void> _openSettings(InstalledPlugin item) async {
    final current = await market.readSettings(item.id);
    if (!mounted) return;
    final editor = TextEditingController(
      text: const JsonEncoder.withIndent('  ').convert(current),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = LauncherTheme.of(dialogContext).colors;
        return Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            width: 620,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.popupBg,
              border: Border.all(color: colors.cardBorder),
              borderRadius: BorderRadius.circular(
                LauncherTokens.radiusDialog,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                H2('${item.manifest.name} · 设置'),
                const SizedBox(height: 6),
                const Small(
                  '保存设置只更新 settings 快照，不会重新选择或扩大权限集合。',
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 330,
                  child: TextField(
                    controller: editor,
                    maxLines: null,
                    expands: true,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: 12,
                      fontFamily: 'Cascadia Mono',
                      fontFamilyFallback: const <String>[
                        'Consolas',
                        'monospace',
                      ],
                    ),
                    decoration: const InputDecoration(
                      hintText: '{}',
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    LauncherButton(
                      '取消',
                      onPressed: () => Navigator.pop(dialogContext),
                    ),
                    const SizedBox(width: 8),
                    LauncherButton(
                      '保存设置',
                      kind: LauncherButtonKind.primary,
                      onPressed: () =>
                          Navigator.pop(dialogContext, editor.text),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    editor.dispose();
    if (result == null || !mounted) return;
    try {
      final value = jsonDecode(result);
      if (value is! Map<String, dynamic>) {
        throw const FormatException('设置必须是 JSON 对象');
      }
      await market.saveSettings(item.id, value);
      await _refresh();
      if (mounted) setState(() => _status = '${item.manifest.name} 设置已保存。');
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = '设置保存失败：$error');
    }
  }

  Future<void> _openDetail(
    PluginCatalogEntry entry, {
    InstalledPlugin? installed,
  }) async {
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = LauncherTheme.of(dialogContext).colors;
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(28),
          child: Container(
            width: 640,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.popupBg,
              border: Border.all(color: colors.cardBorder),
              borderRadius: BorderRadius.circular(
                LauncherTokens.radiusDialog,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(child: H1(entry.name)),
                    LauncherChip(label: 'LV.${entry.level}'),
                  ],
                ),
                const SizedBox(height: 6),
                Small(
                  '${entry.id} · v${entry.version} · ${entry.author} · ${entry.manifest.levelLabel}',
                ),
                if (entry.updatedAt.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 3),
                  Small('更新：${entry.updatedAt}'),
                ],
                const SizedBox(height: 14),
                Small(
                  entry.manifest.description.isEmpty
                      ? '作者未提供简介。'
                      : entry.manifest.description,
                ),
                const SizedBox(height: 14),
                _DetailBlock(
                  title: '清单声明',
                  body: _capabilityText(entry.manifest),
                ),
                const SizedBox(height: 12),
                _DetailBlock(
                  title: '兼容版本',
                  body: '鲸鲸 ${entry.manifest.minAppVersion} 及以上',
                ),
                const SizedBox(height: 18),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    LauncherButton(
                      '关闭',
                      onPressed: () => Navigator.pop(dialogContext),
                    ),
                    if (entry.readme != null)
                      LauncherButton(
                        'README',
                        icon: Icons.menu_book_outlined,
                        onPressed: () => Navigator.pop(dialogContext, 'readme'),
                      ),
                    if (installed != null) ...<Widget>[
                      LauncherButton(
                        '设置',
                        icon: Icons.tune,
                        onPressed: () =>
                            Navigator.pop(dialogContext, 'settings'),
                      ),
                      LauncherButton(
                        _effectiveEnabled(installed) ? '停用' : '启用',
                        kind: _effectiveEnabled(installed)
                            ? LauncherButtonKind.ghost
                            : LauncherButtonKind.primary,
                        onPressed: () => Navigator.pop(
                          dialogContext,
                          _effectiveEnabled(installed) ? 'disable' : 'enable',
                        ),
                      ),
                      LauncherButton(
                        '卸载',
                        danger: true,
                        onPressed: () =>
                            Navigator.pop(dialogContext, 'uninstall'),
                      ),
                    ] else
                      LauncherButton(
                        '下载并安装',
                        kind: LauncherButtonKind.primary,
                        icon: Icons.download_outlined,
                        onPressed: () =>
                            Navigator.pop(dialogContext, 'install'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'readme':
        await _openReadme(entry);
      case 'install':
        await _installCatalogEntry(entry);
      case 'settings':
        if (installed != null) await _openSettings(installed);
      case 'enable':
        if (installed != null) await _enablePlugin(installed);
      case 'disable':
        if (installed != null) await _disablePlugin(installed);
      case 'uninstall':
        if (installed != null) await _uninstallPlugin(installed);
    }
  }

  Future<void> _openInstalledDetail(InstalledPlugin item) async {
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final colors = LauncherTheme.of(dialogContext).colors;
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(28),
          child: Container(
            width: 620,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: colors.popupBg,
              border: Border.all(color: colors.cardBorder),
              borderRadius: BorderRadius.circular(
                LauncherTokens.radiusDialog,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(child: H1(item.manifest.name)),
                    LauncherChip(label: 'LV.${item.manifest.level}'),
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
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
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
                      onPressed: () =>
                          Navigator.pop(dialogContext, 'uninstall'),
                    ),
                  ],
                ),
              ],
            ),
          ),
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
    return PageScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: '插件市场',
            actions: <Widget>[
              LauncherButton(
                '文档（必看）',
                icon: Icons.menu_book_outlined,
                onPressed: _showDocs,
              ),
              LauncherButton(
                '从本地安装…',
                icon: Icons.archive_outlined,
                onPressed: _busyId == null ? _pickLocalPackage : null,
              ),
              LauncherButton(
                '刷新',
                icon: Icons.refresh,
                onPressed: _loading ? null : () => _refresh(forceCatalog: true),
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
                '启用插件、人设与主题',
                icon: Icons.tune_rounded,
                onPressed: () => showAppDialog(
                  context,
                  title: '插件总开关',
                  body: '插件总开关仍由鲸鲸内核配置管理。Flutter 启动器不会绕开现有权限流程，'
                      '也会在授权文件缺失或哈希不匹配时按停用处理。',
                  confirm: '知道了',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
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
            _catalogGrid()
          else
            _installedGrid(colors),
        ],
      ),
    );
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

class _DisclaimerGateDialog extends StatefulWidget {
  const _DisclaimerGateDialog({
    required this.content,
    required this.accept,
  });

  final LauncherDocContent content;
  final Future<bool> Function() accept;

  @override
  State<_DisclaimerGateDialog> createState() => _DisclaimerGateDialogState();
}

class _DisclaimerGateDialogState extends State<_DisclaimerGateDialog> {
  final ScrollController _scroll = ScrollController();
  bool _showDocument = false;
  bool _atBottom = false;
  bool _saving = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateScrollState);
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_updateScrollState)
      ..dispose();
    super.dispose();
  }

  void _updateScrollState() {
    if (!_scroll.hasClients || _atBottom) return;
    final position = _scroll.position;
    final next = position.maxScrollExtent <= 0 ||
        position.pixels >= position.maxScrollExtent - 2;
    if (next && mounted) setState(() => _atBottom = true);
  }

  void _openDocument() {
    setState(() {
      _showDocument = true;
      _error = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _updateScrollState();
    });
  }

  Future<void> _confirm() async {
    if (!_atBottom || _saving) return;
    setState(() {
      _saving = true;
      _error = '';
    });
    var accepted = false;
    try {
      accepted = await widget.accept();
    } catch (error) {
      if (mounted) setState(() => _error = '保存失败：$error');
    }
    if (!mounted) return;
    if (accepted) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _saving = false;
      if (_error.isEmpty) _error = '确认文件未按预期保存，请重试。';
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(28),
        child: Container(
          width: 700,
          height: 640,
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: colors.popupBg,
            border: Border.all(color: colors.cardBorder),
            borderRadius: BorderRadius.circular(LauncherTokens.radiusDialog),
          ),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            child: _showDocument ? _reader(context, colors) : _welcome(colors),
          ),
        ),
      ),
    );
  }

  Widget _welcome(LauncherColors colors) {
    return Column(
      key: const ValueKey('welcome'),
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        const H1('使用第三方插件前请阅读免责声明'),
        const SizedBox(height: 14),
        const Small(
          '第三方插件拥有其清单声明的能力。4 级插件以当前用户权限运行，不是沙箱；'
          '声明的 calls 只约束宿主 SDK，不限制代码本身。\n\n'
          '进入市场前需要阅读完整免责声明。',
        ),
        const SizedBox(height: 22),
        LauncherButton(
          '阅读完整免责声明',
          kind: LauncherButtonKind.primary,
          onPressed: _openDocument,
        ),
      ],
    );
  }

  Widget _reader(BuildContext context, LauncherColors colors) {
    final enabled = _atBottom && !_saving;
    return Column(
      key: const ValueKey('reader'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const H2('插件免责声明'),
        const SizedBox(height: 8),
        const Small('请向下滚动到免责声明底部。读完后，确认按钮会由灰色变为白色。'),
        const SizedBox(height: 12),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: colors.fieldBg,
              border: Border.all(color: colors.line),
              borderRadius: BorderRadius.circular(10),
            ),
            padding: const EdgeInsets.all(14),
            child: Scrollbar(
              controller: _scroll,
              child: SingleChildScrollView(
                controller: _scroll,
                child: SelectableText(
                  widget.content.text,
                  style: TextStyle(
                    color: colors.text,
                    fontSize: LauncherTokens.body,
                    height: 1.65,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Small(
          _saving
              ? '正在保存阅读确认…'
              : _atBottom
                  ? '已读到底部，可以确认。'
                  : '请先滚动到免责声明底部。',
          color: _error.isEmpty ? colors.text2 : colors.bad,
        ),
        if (_error.isNotEmpty) ...<Widget>[
          const SizedBox(height: 4),
          Small(_error, color: colors.bad),
        ],
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: Opacity(
            opacity: enabled ? 1 : 0.72,
            child: Material(
              color: enabled ? Colors.white : colors.chipBg,
              borderRadius: BorderRadius.circular(LauncherTokens.radiusButton),
              child: InkWell(
                onTap: enabled ? _confirm : null,
                borderRadius:
                    BorderRadius.circular(LauncherTokens.radiusButton),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: enabled ? colors.line : colors.cardBorder,
                    ),
                    borderRadius:
                        BorderRadius.circular(LauncherTokens.radiusButton),
                  ),
                  child: Text(
                    '我已阅读并理解',
                    style: TextStyle(
                      color: enabled ? Colors.black : colors.dim,
                      fontSize: LauncherTokens.control,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CatalogCard extends StatelessWidget {
  const _CatalogCard({
    required this.entry,
    required this.installed,
    required this.busy,
    required this.onTap,
  });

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
                        const SizedBox(height: 2),
                        Small('${entry.id} · v${entry.version}', maxLines: 1),
                      ],
                    ),
                  ),
                  LauncherChip(label: 'LV.${entry.level}'),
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
                LauncherChip(label: 'LV.${item.manifest.level}'),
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
