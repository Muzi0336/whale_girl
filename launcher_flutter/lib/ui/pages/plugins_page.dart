import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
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
  int _tab = 0;
  int _level = -1;
  bool _loading = true;
  String _status = '正在读取插件状态…';
  List<Map<String, dynamic>> _installed = const <Map<String, dynamic>>[];

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _loadInstalled();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadInstalled() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _status = '正在读取已安装插件…';
      });
    }
    try {
      final status = await c.api.pluginsStatus();
      if (!mounted) return;
      final installed = _firstList(status, const <String>[
        'installed',
        'plugins',
        'items',
      ]);
      setState(() {
        _installed = installed;
        _loading = false;
        _status = installed.isEmpty
            ? '还没有读取到已安装插件。市场目录与安装校验服务将在下一阶段接入。'
            : '已读取 ${installed.length} 个已安装插件。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _installed = const <Map<String, dynamic>>[];
        _loading = false;
        _status = '插件状态读取失败：$error';
      });
    }
  }

  List<Map<String, dynamic>> _firstList(
    Map<String, dynamic> data,
    List<String> keys,
  ) {
    for (final key in keys) {
      final value = data[key];
      if (value is List) {
        return value
            .whereType<Map<dynamic, dynamic>>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false);
      }
      if (value is Map) {
        return value.values
            .whereType<Map<dynamic, dynamic>>()
            .map((item) => Map<String, dynamic>.from(item))
            .toList(growable: false);
      }
    }
    return const <Map<String, dynamic>>[];
  }

  Future<void> _pickLocalPackage() async {
    const typeGroup = XTypeGroup(
      label: '鲸鲸插件安装包',
      extensions: <String>['zip'],
    );
    final file = await openFile(acceptedTypeGroups: const <XTypeGroup>[
      typeGroup,
    ]);
    if (!mounted || file == null) return;
    await showAppDialog(
      context,
      title: '本地插件安装',
      body: '已选择：${file.path}\n\n'
          '框架已接入文件选择入口。安装前仍会校验大小、SHA-256、清单、ZIP 白名单、'
          '路径穿越和符号链接，校验未通过不会解压写入。',
      confirm: '知道了',
      cancel: '关闭',
    );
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
                onPressed: () => showAppDialog(
                  context,
                  title: '插件文档',
                  body: '下载与安装指南、免责声明、开发规范和投稿说明会在插件服务接入时放入同一入口。',
                  confirm: '知道了',
                ),
              ),
              LauncherButton(
                '从本地安装…',
                icon: Icons.archive_outlined,
                onPressed: _pickLocalPackage,
              ),
              LauncherButton(
                '刷新',
                icon: Icons.refresh,
                onPressed: _loading ? null : _loadInstalled,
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
                  body: '插件总开关继续由内核配置管理；Flutter 启动器不会绕开现有权限流程。',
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
                    for (var i = -1; i <= 4; i++)
                      LauncherChip(
                        label: i < 0 ? '全部' : 'LV.$i',
                        selected: _level == i,
                        onTap: () => setState(() => _level = i),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 5,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(width: 228, child: _searchField(colors)),
            ],
          ),
          const SizedBox(height: 10),
          Small(_status),
          const SizedBox(height: 10),
          if (_loading)
            const SizedBox(
              height: 190,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            )
          else if (_tab == 0)
            _emptyState(
              colors,
              icon: Icons.storefront_outlined,
              title: '市场目录尚未加载',
              body: '目录下载、搜索、排序、插件详情、README 与安装流程将在下一阶段接入。',
            )
          else
            _installedList(colors),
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

  Widget _installedList(LauncherColors colors) {
    final query = _search.text.trim().toLowerCase();
    final filtered = _installed.where((plugin) {
      final level = plugin['level'];
      if (_level >= 0 && level is num && level.toInt() != _level) return false;
      if (query.isEmpty) return true;
      final text = <String>[
        '${plugin['name'] ?? ''}',
        '${plugin['id'] ?? ''}',
        '${plugin['author'] ?? ''}',
        '${plugin['description'] ?? plugin['summary'] ?? ''}',
      ].join(' ').toLowerCase();
      return text.contains(query);
    }).toList(growable: false);
    if (filtered.isEmpty) {
      return _emptyState(
        colors,
        icon: Icons.extension_off_outlined,
        title: _installed.isEmpty ? '还没有安装插件' : '没有符合条件的插件',
        body:
            _installed.isEmpty ? '从市场安装后会在这里显示插件、版本、权限和启停状态。' : '调整搜索内容或分类后再试。',
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 900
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
            for (final plugin in filtered)
              SizedBox(
                width: width,
                child: _PluginCard(plugin: plugin),
              ),
          ],
        );
      },
    );
  }

  Widget _emptyState(
    LauncherColors colors, {
    required IconData icon,
    required String title,
    required String body,
  }) {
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

class _PluginCard extends StatelessWidget {
  const _PluginCard({required this.plugin});

  final Map<String, dynamic> plugin;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final id = '${plugin['id'] ?? plugin['pluginId'] ?? 'unknown'}';
    final name = '${plugin['name'] ?? plugin['displayName'] ?? id}';
    final level = plugin['level'] ?? plugin['pluginLevel'] ?? '?';
    final version = '${plugin['version'] ?? ''}';
    final author = '${plugin['author'] ?? ''}';
    final enabled = plugin['enabled'] == true;
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: colors.accentDim,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(Icons.extension, size: 19, color: colors.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    ValueText(name),
                    const SizedBox(height: 2),
                    Small('$id${version.isEmpty ? '' : ' · v$version'}'),
                  ],
                ),
              ),
              LauncherChip(label: 'LV.$level'),
            ],
          ),
          const SizedBox(height: 12),
          Small(
            '${plugin['description'] ?? plugin['summary'] ?? '暂无简介'}',
            maxLines: 3,
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Icon(
                enabled
                    ? Icons.check_circle_outline
                    : Icons.pause_circle_outline,
                size: 15,
                color: enabled ? colors.ok : colors.muted,
              ),
              const SizedBox(width: 6),
              Small(enabled ? '已启用' : '已停用'),
              const Spacer(),
              if (author.isNotEmpty) Small(author, maxLines: 1),
            ],
          ),
        ],
      ),
    );
  }
}
