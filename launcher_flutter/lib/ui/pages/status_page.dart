import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/api/launcher_api.dart';
import '../../ui/tokens/launcher_tokens.dart';
import '../../ui/widgets/launcher_widgets.dart';

class StatusPage extends StatefulWidget {
  const StatusPage({super.key, required this.controller});
  final LauncherAppController controller;

  @override
  State<StatusPage> createState() => _StatusPageState();
}

class _StatusPageState extends State<StatusPage> {
  List<Map<String, dynamic>> _recent = const <Map<String, dynamic>>[];
  bool _loading = true;
  String? _error;
  Timer? _timer;

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _refreshRecent();
    _timer = Timer.periodic(
        const Duration(seconds: 5), (_) => _refreshRecent(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refreshRecent({bool silent = false}) async {
    if (!silent && mounted) setState(() => _loading = true);
    try {
      final items = await c.api.recent();
      if (!mounted) return;
      setState(() {
        _recent = items;
        _loading = false;
        _error = null;
      });
    } on LauncherApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final snap = c.snapshot;
    return PageScroll(
      padding: LauncherTokens.statusPagePadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: '状态',
            actions: <Widget>[
              LauncherButton('⟳ 刷新', icon: Icons.refresh, onPressed: () async {
                await c.refreshStatus();
                await _refreshRecent();
              }),
            ],
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              final width = (constraints.maxWidth - 20) / 3;
              final cards = <Widget>[
                StatusCard(
                  label: '内核',
                  value: snap.nodeLabel,
                  state: snap.nodeReady
                      ? 'ok'
                      : snap.nodeUp
                          ? 'warn'
                          : 'idle',
                  meta: snap.nodeUp
                      ? '${snap.externalNode ? '后台启动 · ' : ''}已跑 ${_shortUptime(snap.uptimeSeconds)}'
                      : '点顶栏启动',
                ),
                StatusCard(
                  label: '桥接',
                  value: snap.bridgeLabel,
                  state: snap.bridgeOnline
                      ? 'ok'
                      : snap.nodeUp
                          ? 'warn'
                          : 'idle',
                  meta: snap.bridgeOnline
                      ? '心跳 ${snap.bridgeLastSeenSeconds < 0 ? '—' : '${snap.bridgeLastSeenSeconds} 秒前'}'
                      : '启动内核后尝试连接',
                ),
                StatusCard(
                  label: '微信',
                  value: snap.wechatLabel,
                  state: snap.wechatOnline ? 'ok' : 'idle',
                  meta: snap.wechatOnline ? '桥接已识别账号窗口' : '等待桥接识别',
                ),
              ];
              if (constraints.maxWidth < 760) {
                return Column(
                  children: <Widget>[
                    for (var i = 0; i < cards.length; i++) ...<Widget>[
                      cards[i],
                      if (i != cards.length - 1) const SizedBox(height: 10),
                    ],
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  for (var i = 0; i < cards.length; i++) ...<Widget>[
                    SizedBox(width: width, child: cards[i]),
                    if (i != cards.length - 1) const SizedBox(width: 10),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          LauncherCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    const H2('最近动态'),
                    const Spacer(),
                    if (_loading)
                      SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                              strokeWidth: 1.5, color: colors.accent)),
                  ],
                ),
                const SizedBox(height: 12),
                if (_error != null)
                  _StateMessage(
                    icon: Icons.wifi_off_rounded,
                    title: '内核离线',
                    body: _error!,
                    action: LauncherButton('重试', onPressed: _refreshRecent),
                  )
                else if (_recent.isEmpty)
                  _StateMessage(
                    icon: snap.nodeUp
                        ? Icons.inbox_outlined
                        : Icons.hourglass_empty_rounded,
                    title: snap.nodeUp ? '暂无最近动态。' : '内核没起，看不到消息。',
                    body: snap.nodeUp
                        ? '有新聊天或处理结果后会显示最近 10 条动态。'
                        : '启动后会在这里显示最近 10 条动态。',
                  )
                else
                  for (final item in _recent.take(10))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 9),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          SizedBox(
                              width: 58, child: Small('${item['time'] ?? ''}')),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Small('${item['who'] ?? item['name'] ?? ''}',
                                    color: colors.text2, maxLines: 1),
                                const SizedBox(height: 2),
                                Text('${item['text'] ?? item['message'] ?? ''}',
                                    style: TextStyle(
                                        color: colors.text,
                                        fontSize: LauncherTokens.body)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          LauncherCard(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            child: LauncherExpander(
              title: '用量与主动搭话',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ValueText(
                      '本次运行  ${snap.nodeUp ? _shortUptime(snap.uptimeSeconds) : '—'}'),
                  const SizedBox(height: 7),
                  Row(children: <Widget>[
                    Expanded(child: Small('本轮用量  —')),
                    Expanded(child: Small('主动搭话  —')),
                  ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          LauncherCard(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            child: LauncherExpander(
              title: '主机与远程控制',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  ValueText(
                      '会话  ${Platform.isWindows ? 'Windows 桌面' : Platform.operatingSystem}'),
                  const SizedBox(height: 5),
                  Small('保活、关闭屏幕与远程操作沿用原启动器平台适配。'),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                    LauncherButton('打开数据目录', onPressed: c.openDataDirectory),
                    LauncherButton('诊断',
                        onPressed: () =>
                            c.selectPage(LauncherPage.diagnostics)),
                  ]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _shortUptime(int seconds) {
    if (seconds <= 0) return '—';
    if (seconds < 60) return '$seconds 秒';
    if (seconds < 3600) return '${seconds ~/ 60} 分钟';
    return '${seconds ~/ 3600} 小时';
  }
}

class _StateMessage extends StatelessWidget {
  const _StateMessage(
      {required this.icon,
      required this.title,
      required this.body,
      this.action});
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = LauncherTheme.of(context).colors;
    return SizedBox(
      height: 116,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 22, color: c.dim),
            const SizedBox(height: 7),
            Small(title, color: c.text2),
            const SizedBox(height: 3),
            Small(body, textAlign: TextAlign.center),
            if (action != null) ...<Widget>[const SizedBox(height: 8), action!],
          ],
        ),
      ),
    );
  }
}
