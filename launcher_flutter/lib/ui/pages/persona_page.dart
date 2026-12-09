import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/api/launcher_api.dart';
import '../../ui/widgets/launcher_widgets.dart';

class PersonaPage extends StatefulWidget {
  const PersonaPage({super.key, required this.controller});
  final LauncherAppController controller;

  @override
  State<PersonaPage> createState() => _PersonaPageState();
}

class _PersonaPageState extends State<PersonaPage> {
  final _name = TextEditingController();
  final _age = TextEditingController();
  final _job = TextEditingController();
  final _personality = TextEditingController();
  final _appearance = TextEditingController();
  final _experience = TextEditingController();
  final _speech = TextEditingController();
  final _custom = TextEditingController();
  String _preset = '';
  List<String> _presets = const <String>[];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in <TextEditingController>[
      _name,
      _age,
      _job,
      _personality,
      _appearance,
      _experience,
      _speech,
      _custom,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await c.api.config();
      final persona = data['persona'] is Map<String, dynamic>
          ? data['persona'] as Map<String, dynamic>
          : data;
      String str(String key) => '${persona[key] ?? ''}';
      setState(() {
        _name.text = str('name');
        _age.text = str('age');
        _job.text = str('job');
        _personality.text = str('personality');
        _appearance.text = str('appearance');
        _experience.text = str('experience');
        _speech.text = str('speechStyle');
        _custom.text = str('custom');
        _preset = str('preset');
        _loading = false;
        _error = null;
      });
      try {
        final presetData = await c.api.personPresets();
        final raw = presetData['presets'];
        if (raw is List) {
          _presets = raw
              .whereType<Map<String, dynamic>>()
              .map((item) => '${item['name'] ?? item['id'] ?? ''}')
              .where((item) => item.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    } on LauncherApiException catch (error) {
      setState(() {
        _loading = false;
        _error = error.message;
      });
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await c.savePatch(<String, dynamic>{
      'persona.name': _name.text.trim(),
      'persona.age': _age.text.trim(),
      'persona.job': _job.text.trim(),
      'persona.personality': _personality.text.trim(),
      'persona.appearance': _appearance.text.trim(),
      'persona.experience': _experience.text.trim(),
      'persona.speechStyle': _speech.text.trim(),
      'persona.custom': _custom.text.trim(),
    }, done: '人设已保存；下一轮对话生效');
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return PageScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: '人设',
            subtitle: '先设定内心，再选择表达。自动保存成功后，下一轮对话生效。',
            actions: <Widget>[
              LauncherButton('重新读取',
                  icon: Icons.refresh, onPressed: _loading ? null : _load),
            ],
          ),
          const SizedBox(height: 12),
          if (_error != null) _ErrorBanner(message: _error!, onRetry: _load),
          LauncherCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const H2('人设与预设'),
                const SizedBox(height: 14),
                Row(children: <Widget>[
                  Expanded(
                    flex: 2,
                    child: LauncherField(controller: _name, hint: '点击编辑人设名称'),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LauncherCombo(
                      value: _preset,
                      items: _presets,
                      onChanged: (value) =>
                          setState(() => _preset = value ?? ''),
                    ),
                  ),
                ]),
                const SizedBox(height: 10),
                Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                  LauncherButton('应用选中预设',
                      onPressed: _preset.isEmpty ? null : _save),
                  LauncherButton('创建自定义人设', onPressed: _save),
                  LauncherButton('打包分享',
                      onPressed: () => showAppDialog(context,
                          title: '打包分享', body: '将在数据目录生成人设包，不包含 API Key。')),
                  LauncherButton('仅分享提示词', onPressed: _save),
                  LauncherButton('更新此预设',
                      onPressed: _preset.isEmpty ? null : _save),
                  LauncherButton('恢复作者版本', onPressed: _load),
                  LauncherButton('重命名', onPressed: _save),
                  LauncherButton('删除预设',
                      danger: true,
                      onPressed: _preset.isEmpty
                          ? null
                          : () => showAppDialog(context,
                              title: '删除预设',
                              body: '删除后无法从启动器撤销。',
                              danger: true)),
                ]),
                const SizedBox(height: 18),
                Divider(color: colors.line, height: 1),
                const SizedBox(height: 16),
                const H2('内在性格'),
                const SizedBox(height: 5),
                const Small('这些基础字段决定它是不是。自定义内容用于补充，冲突时以当前基础字段为准。'),
                const SizedBox(height: 14),
                Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        flex: 4,
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const Label('名字'),
                              const SizedBox(height: 6),
                              Small('请务必与当前登录微信账号的昵称保持一致，避免群聊中因名称识别不一致而漏回消息。',
                                  color: colors.bad),
                              const SizedBox(height: 7),
                              LauncherField(controller: _name),
                            ]),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                          width: 120,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                const Label('年龄'),
                                const SizedBox(height: 23),
                                LauncherField(controller: _age),
                              ])),
                    ]),
                const SizedBox(height: 14),
                LauncherField(label: '职业', controller: _job),
                const SizedBox(height: 14),
                LauncherField(
                    label: '性格',
                    controller: _personality,
                    minLines: 5,
                    maxLines: 8),
                const SizedBox(height: 14),
                _ExpandedSection(
                  icon: Icons.face_retouching_natural,
                  title: '外观与经历',
                  child: Column(children: <Widget>[
                    LauncherField(
                        label: '外观',
                        controller: _appearance,
                        minLines: 3,
                        maxLines: 6),
                    const SizedBox(height: 12),
                    LauncherField(
                        label: '经历',
                        controller: _experience,
                        minLines: 3,
                        maxLines: 6),
                  ]),
                ),
                const SizedBox(height: 10),
                _ExpandedSection(
                  icon: Icons.record_voice_over_outlined,
                  title: '表达方式与自定义补充',
                  initiallyExpanded: true,
                  child: Column(children: <Widget>[
                    LauncherField(
                        label: '说话风格',
                        controller: _speech,
                        minLines: 3,
                        maxLines: 6),
                    const SizedBox(height: 12),
                    LauncherField(
                        label: '自定义补充',
                        controller: _custom,
                        minLines: 4,
                        maxLines: 8),
                  ]),
                ),
                const SizedBox(height: 16),
                Row(children: <Widget>[
                  LauncherButton(_saving ? '保存中…' : '保存人设',
                      kind: LauncherButtonKind.primary,
                      onPressed: _saving ? null : _save),
                  const SizedBox(width: 8),
                  LauncherButton('撤销未保存', onPressed: _load),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExpandedSection extends StatelessWidget {
  const _ExpandedSection({
    required this.icon,
    required this.title,
    required this.child,
    this.initiallyExpanded = false,
  });
  final IconData icon;
  final String title;
  final Widget child;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return Container(
      decoration:
          BoxDecoration(border: Border(top: BorderSide(color: colors.line))),
      padding: const EdgeInsets.only(top: 10),
      child: LauncherExpander(
        title: title,
        initiallyExpanded: initiallyExpanded,
        trailing: Icon(icon, size: 17, color: colors.muted),
        child: child,
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: colors.bad.withValues(alpha: 0.08),
        border: Border.all(color: colors.bad.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(children: <Widget>[
        Icon(Icons.info_outline, size: 16, color: colors.bad),
        const SizedBox(width: 8),
        Expanded(child: Small(message)),
        LauncherButton('重试', onPressed: onRetry),
      ]),
    );
  }
}
