import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../ui/tokens/launcher_tokens.dart';
import '../../ui/widgets/launcher_widgets.dart';

class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key, required this.controller});

  final LauncherAppController controller;

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  final TextEditingController _search = TextEditingController();
  bool _onlyErrors = false;
  int _tail = 500;
  bool _busy = false;

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    c.removeListener(_onControllerChanged);
    _search.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _recheck() async {
    if (_busy) return;
    setState(() => _busy = true);
    await c.refreshStatus();
    if (!mounted) return;
    setState(() => _busy = false);
  }

  Future<void> _exportLogs() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final file = File(
        p.join(c.platform.dataDirectory, 'launcher-diagnostic-$stamp.log'),
      );
      await file.parent.create(recursive: true);
      await file.writeAsString(
        '${c.logs.join('\n')}\n',
        flush: true,
      );
      if (!mounted) return;
      await showAppDialog(
        context,
        title: '日志已导出',
        body: file.path,
        confirm: '知道了',
        cancel: '关闭',
      );
    } catch (error) {
      if (!mounted) return;
      await showAppDialog(
        context,
        title: '导出失败',
        body: '$error',
        confirm: '知道了',
        cancel: '关闭',
        danger: true,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showUiaCheck() async {
    await showAppDialog(
      context,
      title: 'UIA 自检',
      body: c.platform.isWindows
          ? 'UIA 自检命令入口已预留。正式执行前会检查运行时、脚本和微信窗口状态，只返回真实结果。'
          : '当前平台不使用 Windows UIA 微信桥接。',
      confirm: '知道了',
      cancel: '关闭',
    );
  }

  Future<void> _maintenance(String title, String body) async {
    await showAppDialog(
      context,
      title: title,
      body: body,
      confirm: '知道了',
      cancel: '关闭',
    );
  }

  List<String> _filteredLogs() {
    final query = _search.text.trim().toLowerCase();
    var rows = c.logs.where((line) {
      if (_onlyErrors && !_looksLikeError(line)) return false;
      if (query.isNotEmpty && !line.toLowerCase().contains(query)) return false;
      return true;
    }).toList(growable: false);
    if (_tail > 0 && rows.length > _tail) {
      rows = rows.sublist(rows.length - _tail);
    }
    return rows;
  }

  bool _looksLikeError(String line) {
    final lower = line.toLowerCase();
    return lower.contains(' error ') ||
        lower.contains('失败') ||
        lower.contains('异常') ||
        lower.contains('exception') ||
        RegExp(r'\sE\s').hasMatch(line);
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return PageScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: '诊断',
            actions: <Widget>[
              LauncherButton(
                '重新自检',
                icon: Icons.refresh,
                onPressed: _busy ? null : _recheck,
              ),
              LauncherButton(
                'UIA 自检',
                icon: Icons.accessibility_new,
                onPressed: _busy ? null : _showUiaCheck,
              ),
              LauncherButton(
                '数据目录',
                icon: Icons.folder_open_outlined,
                onPressed: c.openDataDirectory,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  LauncherCheckbox(
                    value: _onlyErrors,
                    onChanged: (value) => setState(() => _onlyErrors = value),
                    label: '包含原文',
                  ),
                ],
              ),
              LauncherButton(
                '导出日志',
                icon: Icons.download_outlined,
                onPressed: _busy ? null : _exportLogs,
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final checks = _checks(colors);
              final logs = _logCard(colors);
              if (constraints.maxWidth < 760) {
                return Column(
                  children: <Widget>[
                    checks,
                    const SizedBox(height: 12),
                    logs,
                  ],
                );
              }
              return SizedBox(
                height: 354,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    SizedBox(width: 330, child: checks),
                    const SizedBox(width: 12),
                    Expanded(child: logs),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final paths = _pathsCard(colors);
              final runtime = _runtimeCard(colors);
              if (constraints.maxWidth < 680) {
                return Column(
                  children: <Widget>[
                    paths,
                    const SizedBox(height: 12),
                    runtime,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(child: paths),
                  const SizedBox(width: 12),
                  Expanded(child: runtime),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          _maintenanceCard(colors),
        ],
      ),
    );
  }

  Widget _checks(LauncherColors colors) {
    final snap = c.snapshot;
    final nodeRuntime = File(c.platform.nodeRuntime).existsSync();
    return LauncherCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('自检'),
          const SizedBox(height: 10),
          _CheckRow(
            ok: snap.nodeUp,
            title: '内核在跑',
            detail: snap.nodeUp ? '端口 ${snap.port}' : '点顶栏启动',
          ),
          _CheckRow(
            ok: snap.bridgeOnline,
            title: '桥接在线',
            detail: snap.bridgeOnline
                ? '心跳 ${snap.bridgeLastSeenSeconds < 0 ? '—' : '${snap.bridgeLastSeenSeconds} 秒前'}'
                : c.platform.bridgeSupported
                    ? '还没有桥接心跳'
                    : '当前平台暂不支持成熟桥接',
          ),
          _CheckRow(
            ok: nodeRuntime,
            title: 'Node 运行时',
            detail: c.platform.nodeRuntime,
          ),
          _CheckRow(
            ok: c.platform.kernelAvailable,
            title: '内核文件',
            detail: 'server.js',
          ),
          _CheckRow(
            ok: snap.bridgeUia,
            title: 'UIA 可用',
            detail: snap.bridgeUia ? '能读取微信窗口树' : '等待桥接报告',
          ),
          _CheckRow(
            ok: !snap.needsKey || snap.hasKey || snap.mock,
            title: '模型 Key',
            detail: !snap.needsKey
                ? '当前模型不需要 Key'
                : snap.mock
                    ? '演示模式'
                    : snap.hasKey
                        ? '已配置'
                        : '去设置页填写',
          ),
          const SizedBox(height: 4),
          Small(
            _busy ? '正在刷新诊断状态…' : '检查结果只反映当前本机状态。',
            color: _busy ? colors.accent : colors.muted,
          ),
        ],
      ),
    );
  }

  Widget _logCard(LauncherColors colors) {
    final rows = _filteredLogs();
    return LauncherCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.line)),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                const H2('内核日志'),
                Small('桥接日志在微信桥接页'),
                LauncherCheckbox(
                  value: _onlyErrors,
                  onChanged: (value) => setState(() => _onlyErrors = value),
                  label: '仅异常',
                ),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: _search,
                    style: TextStyle(
                      color: colors.text,
                      fontSize: LauncherTokens.body,
                    ),
                    decoration: const InputDecoration(hintText: '搜索关键字'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                LauncherCombo(
                  value: _tail == 0 ? '全部' : '尾部 $_tail',
                  items: const <String>['尾部 500', '尾部 2000', '全部'],
                  width: 104,
                  onChanged: (value) => setState(() {
                    _tail = switch (value) {
                      '尾部 2000' => 2000,
                      '全部' => 0,
                      _ => 500,
                    };
                  }),
                ),
                LauncherButton(
                  '清屏',
                  kind: LauncherButtonKind.top,
                  onPressed: () {
                    c.clearLogs();
                    setState(() {});
                  },
                ),
                LauncherButton(
                  '复制',
                  kind: LauncherButtonKind.top,
                  onPressed: () => Clipboard.setData(
                    ClipboardData(text: rows.join('\n')),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(
                    child: Small(
                      _onlyErrors ? '没有异常日志。' : '还没有内核日志。',
                      textAlign: TextAlign.center,
                    ),
                  )
                : Scrollbar(
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final line = rows[index];
                        final error = _looksLikeError(line);
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            line,
                            style: TextStyle(
                              color: error ? colors.bad : colors.text2,
                              fontSize: 11.5,
                              fontFamily: 'Cascadia Mono',
                              fontFamilyFallback: const <String>[
                                'Consolas',
                                'monospace',
                              ],
                              height: 1.35,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _pathsCard(LauncherColors colors) {
    return LauncherCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Label('路径与占用'),
          const SizedBox(height: 8),
          _PathRow(label: '数据目录', value: c.platform.dataDirectory),
          _PathRow(label: '启动器日志', value: c.platform.logPath),
        ],
      ),
    );
  }

  Widget _runtimeCard(LauncherColors colors) {
    final snap = c.snapshot;
    return LauncherCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const Label('运行与通道'),
          const SizedBox(height: 8),
          ValueText(
            '内核 node ${snap.nodeUp ? '运行中' : '未运行'}',
            bold: false,
          ),
          const SizedBox(height: 4),
          ValueText(
            '桥接 ${snap.bridgeOnline ? '在线' : '离线'}',
            bold: false,
          ),
          const SizedBox(height: 4),
          Small(
            '端口 ${snap.port} · ${snap.provider.isEmpty ? '模型服务未声明' : '${snap.provider}/${snap.model}'}',
          ),
        ],
      ),
    );
  }

  Widget _maintenanceCard(LauncherColors colors) {
    return LauncherCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              LauncherButton(
                '备份记忆',
                onPressed: () => _maintenance(
                  '备份记忆',
                  '记忆备份会调用现有 scripts/memory-tool.js。执行链路与文件选择器已预留，下一阶段接入真实导出。',
                ),
              ),
              LauncherButton(
                '恢复记忆',
                onPressed: () => _maintenance(
                  '恢复记忆',
                  '恢复前必须先停止内核并确认端口关闭。这里不会在框架阶段写入或覆盖任何记忆数据。',
                ),
              ),
              LauncherButton(
                '重置全部',
                danger: true,
                onPressed: () => _maintenance(
                  '重置全部',
                  '危险操作入口已预留。正式实现会要求两次明确确认，并在停止服务、确认端口关闭后才执行。',
                ),
              ),
            ],
          );
          final hint = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Label('数据维护'),
              const SizedBox(height: 5),
              Small(
                '备份默认不含 Key；恢复前会自动留一份当前记忆。',
                color: colors.dim,
              ),
            ],
          );
          if (constraints.maxWidth < 700) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                hint,
                const SizedBox(height: 10),
                actions,
              ],
            );
          }
          return Row(
            children: <Widget>[
              Expanded(child: hint),
              const SizedBox(width: 14),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.ok,
    required this.title,
    required this.detail,
  });

  final bool ok;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            margin: const EdgeInsets.only(top: 2),
            width: 16,
            height: 16,
            decoration: BoxDecoration(
              color: ok ? colors.ok : colors.bad,
              shape: BoxShape.circle,
            ),
            child: Icon(
              ok ? Icons.check : Icons.close,
              size: 11,
              color: colors.bg,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                ValueText(title, bold: false),
                const SizedBox(height: 2),
                Small(detail, maxLines: 2),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PathRow extends StatelessWidget {
  const _PathRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(width: 82, child: Small(label)),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: LauncherTheme.of(context).colors.text2,
                fontSize: LauncherTokens.small,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
