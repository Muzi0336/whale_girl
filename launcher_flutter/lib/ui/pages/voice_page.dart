import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/api/launcher_api.dart';
import '../../ui/widgets/launcher_widgets.dart';

class VoicePage extends StatefulWidget {
  const VoicePage({super.key, required this.controller});
  final LauncherAppController controller;

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  bool _enabled = false;
  bool _testRunning = false;
  String _provider = '跟随聊天服务';
  String _voice = '默认音色';
  String _soundCard = '系统默认';
  String _shortcut = 'Ctrl+Alt+V';
  String _status = '语音发送当前关闭。';

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final data = await c.api.config();
      final voice = data['voiceSend'] is Map<String, dynamic>
          ? data['voiceSend'] as Map<String, dynamic>
          : data;
      if (!mounted) return;
      setState(() {
        _enabled = voice['enabled'] == true;
        _provider = '${voice['provider'] ?? _provider}';
        _voice = '${voice['voice'] ?? _voice}';
        _soundCard = '${voice['soundCard'] ?? _soundCard}';
        _shortcut = '${voice['shortcut'] ?? _shortcut}';
        _status = _enabled ? '等待下一次语音任务。' : '语音发送当前关闭。';
      });
    } on LauncherApiException catch (error) {
      if (mounted) setState(() => _status = '读取语音设置失败：${error.message}');
    }
  }

  Future<void> _save() async {
    final ok = await c.savePatch(<String, dynamic>{
      'voiceSend.enabled': _enabled,
      'voiceSend.provider': _provider,
      'voiceSend.voice': _voice,
      'voiceSend.soundCard': _soundCard,
      'voiceSend.shortcut': _shortcut,
    }, done: '语音发送设置已保存');
    if (mounted) setState(() => _status = ok ? '已保存。' : c.statusText);
  }

  Future<void> _test() async {
    setState(() {
      _testRunning = true;
      _status = '正在准备测试语音…';
    });
    try {
      final result = await c.api.post(
          '/api/features',
          <String, dynamic>{
            'action': 'voice-test',
            'provider': _provider,
            'voice': _voice,
            'soundCard': _soundCard,
          },
          timeoutSeconds: 45);
      if (!mounted) return;
      setState(() {
        _testRunning = false;
        _status = result.ok ? '测试语音已进入发送队列。' : '测试失败：${result.error ?? '未知错误'}';
      });
    } on LauncherApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _testRunning = false;
        _status = '测试失败：${error.message}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return PageScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: '语音发送',
            actions: <Widget>[
              LauncherButton('⟳ 刷新', icon: Icons.refresh, onPressed: _load)
            ],
          ),
          const SizedBox(height: 12),
          LauncherCard(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  LauncherCheckbox(
                    value: _enabled,
                    label: '启用语音发送（实验性）',
                    onChanged: (value) {
                      setState(() => _enabled = value);
                      _save();
                    },
                  ),
                  const SizedBox(height: 6),
                  const Small(
                      '把正常回复转成语音，按概率自动发，或者响应对方明确要的语音。关闭开关会立刻停止新的语音任务，已经发出去的消息不会撤回。'),
                  const SizedBox(height: 6),
                  const Small('录制并发送语音时，微信需要保持在前台，键盘焦点会切到微信。'),
                  const SizedBox(height: 4),
                  if (_status.isNotEmpty) Small(_status, color: colors.text2),
                ]),
          ),
          const SizedBox(height: 12),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: _enabled ? 1 : 0.42,
            child: IgnorePointer(
              ignoring: !_enabled,
              child: Column(children: <Widget>[
                LauncherCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const H2('声音与设备'),
                        const SizedBox(height: 14),
                        _Row(
                            label: '厂商',
                            child: LauncherCombo(
                                value: _provider,
                                items: const <String>[
                                  '跟随聊天服务',
                                  'Edge TTS',
                                  'Azure',
                                  'ElevenLabs',
                                  '自定义'
                                ],
                                onChanged: (value) => setState(
                                    () => _provider = value ?? _provider))),
                        const SizedBox(height: 12),
                        _Row(
                            label: '音色',
                            child: LauncherCombo(
                                value: _voice,
                                items: const <String>[
                                  '默认音色',
                                  '晓晓 · 温柔',
                                  '云希 · 活泼',
                                  '晓伊 · 少女',
                                  '自定义 Voice ID'
                                ],
                                onChanged: (value) =>
                                    setState(() => _voice = value ?? _voice))),
                        const SizedBox(height: 12),
                        _Row(
                            label: '声卡',
                            child: LauncherCombo(
                                value: _soundCard,
                                items: const <String>[
                                  '系统默认',
                                  'VB-Audio Virtual Cable',
                                  'Whale Girl 虚拟声卡'
                                ],
                                onChanged: (value) => setState(
                                    () => _soundCard = value ?? _soundCard))),
                        const SizedBox(height: 12),
                        _Row(
                            label: '快捷键',
                            child: SizedBox(
                                width: 220,
                                child: LauncherField(
                                    controller:
                                        TextEditingController(text: _shortcut),
                                    onChanged: (value) => _shortcut = value))),
                      ]),
                ),
                const SizedBox(height: 12),
                LauncherCard(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        const H2('自动发送与测试'),
                        const SizedBox(height: 12),
                        const Small(
                            '按概率在聊天中主动发送语音；对方明确要求时优先响应。音频设备不可用时会退回文字并写入诊断。'),
                        const SizedBox(height: 14),
                        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                          LauncherButton('保存',
                              kind: LauncherButtonKind.primary,
                              onPressed: _save),
                          LauncherButton(_testRunning ? '测试中…' : '测试语音',
                              icon: Icons.play_arrow_rounded,
                              onPressed: _testRunning ? null : _test),
                          LauncherButton('刷新声卡', onPressed: _load),
                          LauncherButton('打开音频诊断',
                              onPressed: () =>
                                  c.selectPage(LauncherPage.diagnostics)),
                        ]),
                      ]),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(children: <Widget>[
      SizedBox(width: 100, child: Label(label)),
      Expanded(child: Align(alignment: Alignment.centerLeft, child: child)),
    ]);
  }
}
