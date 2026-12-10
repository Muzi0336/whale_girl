import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:file_selector/file_selector.dart';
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
  final _custom = TextEditingController();
  Map<String, String> _presetIds = {};
  String _preset = '';
  List<String> _presets = const <String>[];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _sourcePreset = '';
  String _presetSource = '';
  Map<String, Map<String, dynamic>> _presetInfo = {};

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
      _custom,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = (await c.api.get('/api/persona')).data;
      if (!mounted) return;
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
        _experience.text = str('background');
        _custom.text = str('customPrompt');
        _sourcePreset = str('sourcePreset');
        _preset = _sourcePreset;
        final source = data['presetSource'];
        _presetSource = source is String ? source : '';
        _loading = false;
        _error = null;
      });
      try {
        final presetData = await c.api.personPresets();
        final raw = presetData['presets'];
        if (raw is List) {
          if (!mounted) return;
          setState(() {
            _presetIds = {
              for (final item in raw.whereType<Map<String, dynamic>>())
                '${item['name'] ?? item['id']}': '${item['id'] ?? ''}'
            };
            _presetInfo = {
              for (final item in raw.whereType<Map<String, dynamic>>())
                '${item['id']}': item
            };
            _presets = _presetIds.keys.toList();
            _preset = _presetIds.entries
                    .where((entry) => entry.value == _preset)
                    .map((entry) => entry.key)
                    .firstOrNull ??
                '';
          });
        }
      } catch (_) {}
    } on LauncherApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error.message;
      });
    }
  }

  Future<void> _applyPreset() async {
    final id = _presetIds[_preset];
    if (id == null || id.isEmpty) return;
    try {
      final result = await c.api.post('/api/persona/preset', {'id': id});
      if (!result.ok) throw LauncherApiException(result.error ?? '应用失败');
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final result = await c.api.post('/api/persona', {
        'name': _name.text.trim(),
        'age': int.tryParse(_age.text.trim()) ?? 23,
        'job': _job.text.trim(),
        'personality': _personality.text.trim(),
        'appearance': _appearance.text.trim(),
        'background': _experience.text.trim(),
        'customPrompt': _custom.text.trim(),
      });
      if (!result.ok) throw LauncherApiException(result.error ?? '保存失败');
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = '$error';
          _saving = false;
        });
      }
      rethrow;
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _presetAction(String action) async {
    final id = _presetIds[_preset];
    try {
      if (action == 'save') {
        final name = await showAppPrompt(context,
            title: '另存为人设预设',
            label: '预设标题（1～40 字）',
            initial: _name.text,
            maxLength: 40);
        if (name == null || name.isEmpty) return;
        await _save();
        final result =
            await c.api.post('/api/persona/preset/save', {'name': name});
        if (!result.ok) throw LauncherApiException(result.error ?? '创建失败');
      } else {
        if (id == null) return;
        final body = <String, dynamic>{'id': id};
        if (action == 'rename') {
          final name = await showAppPrompt(context,
              title: '重命名预设', label: '预设标题', initial: _preset, maxLength: 40);
          if (name == null || name.isEmpty) return;
          body['name'] = name;
        } else if (action == 'delete' || action == 'reset-market') {
          if (!await showAppDialog(context,
              title: action == 'delete' ? '删除预设' : '恢复作者版本',
              body: action == 'delete' ? '删除后无法从启动器撤销。' : '将清除这个市场人设的本地修改。',
              danger: true)) {
            return;
          }
        } else if (action == 'update') {
          await _save();
          action = 'save';
          body['name'] = _preset;
        }
        final result = await c.api.post('/api/persona/preset/$action', body);
        if (!result.ok) throw LauncherApiException(result.error ?? '操作失败');
      }
      if (mounted) await _load();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Future<void> _export(bool promptOnly) async {
    try {
      if (!await showAppDialog(context,
          title: '打包分享',
          body: promptOnly
              ? '仅导出自定义补充提示词。请确认正文不含个人信息。'
              : '导出人设和表达设置，不含账号、密钥或聊天记忆。请检查正文是否含个人信息。',
          confirm: '继续')) {
        return;
      }
      if (!mounted) return;
      final title = await showAppPrompt(context,
          title: '打包分享', label: '分享包名称', initial: _name.text);
      if (title == null || title.isEmpty || !mounted) return;
      final author =
          await showAppPrompt(context, title: '打包分享', label: '作者昵称（公开显示）');
      if (author == null || author.isEmpty || !mounted) return;
      final id = await showAppPrompt(context,
          title: '打包分享',
          label: '包 ID：小写字母、数字、短横线',
          initial: 'persona-${DateTime.now().millisecondsSinceEpoch}',
          maxLength: 48);
      if (id == null || !mounted) return;
      final version = await showAppPrompt(context,
          title: '打包分享', label: '版本', initial: '1.0.0');
      if (version == null || !mounted) return;
      if (!RegExp(r'^[a-z][a-z0-9-]{0,47}$').hasMatch(id) ||
          !RegExp(r'^\d+\.\d+\.\d+(\.\d+)?$').hasMatch(version)) {
        throw const FormatException('包 ID 或版本无效');
      }
      final location = await getSaveLocation(
          suggestedName: '$id-$version.zip',
          acceptedTypeGroups: const [
            XTypeGroup(label: '人设插件包', extensions: ['zip'])
          ]);
      if (location == null) return;
      await _save();
      final result = await c.api.post('/api/persona/export', {});
      if (!result.ok) throw LauncherApiException(result.error ?? '导出失败');
      final original = result.data['persona'];
      if (original is! Map<String, dynamic>) {
        throw const FormatException('人设数据无效');
      }
      final document = promptOnly
          ? <String, dynamic>{'customPrompt': original['customPrompt']}
          : original;
      if (promptOnly && ('${document['customPrompt'] ?? ''}'.trim().isEmpty)) {
        throw const FormatException('仅分享提示词需要非空的自定义提示词');
      }
      final manifest = {
        'Id': id,
        'Name': title,
        'Author': author,
        'Version': version,
        'Api': 1,
        'Kind': 'persona',
        'MinAppVersion': promptOnly ? '4.1.0' : '4.1.5',
        'Description': promptOnly ? '纯提示词人设' : '可编辑的人设与表达设置',
        'AppCompatibility': [
          {'Api': 1, 'MinAppVersion': promptOnly ? '4.1.0' : '4.1.5'},
          {'Api': 2, 'MinAppVersion': '1.0.0'}
        ]
      };
      final archive = Archive();
      final payload = utf8.encode(jsonEncode(document));
      if (payload.length > (promptOnly ? 64 : 192) * 1024) {
        throw const FormatException('人设文件超出大小限制');
      }
      archive.addFile(
          ArchiveFile.bytes('plugin.json', utf8.encode(jsonEncode(manifest))));
      archive.addFile(ArchiveFile.bytes('persona.json', payload));
      await File(location.path)
          .writeAsBytes(ZipEncoder().encode(archive), flush: true);
      if (mounted) setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = '导出失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return AutoSaveForm(
        save: _save,
        child: PageScroll(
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
              if (_error != null)
                _ErrorBanner(message: _error!, onRetry: _load),
              LauncherCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const H2('人设与预设'),
                    const SizedBox(height: 14),
                    Row(children: <Widget>[
                      Expanded(
                        flex: 2,
                        child:
                            LauncherField(controller: _name, hint: '点击编辑人设名称'),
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
                          onPressed: _preset.isEmpty ? null : _applyPreset),
                      LauncherButton('创建自定义人设',
                          onPressed: () => _presetAction('save')),
                      LauncherButton('打包分享', onPressed: () => _export(false)),
                      LauncherButton('仅分享提示词', onPressed: () => _export(true)),
                      LauncherButton('更新此预设',
                          onPressed: _preset.isEmpty
                              ? null
                              : () => _presetAction('update')),
                      LauncherButton('恢复作者版本',
                          onPressed: _presetSource == 'market'
                              ? () => _presetAction('reset-market')
                              : null),
                      LauncherButton('重命名',
                          onPressed: _presetInfo[_presetIds[_preset]]
                                      ?['source'] ==
                                  'user'
                              ? () => _presetAction('rename')
                              : null),
                      LauncherButton('删除预设',
                          danger: true,
                          onPressed: _preset.isEmpty ||
                                  _presetIds[_preset] == _sourcePreset
                              ? null
                              : () => _presetAction('delete')),
                    ]),
                    const SizedBox(height: 18),
                    Divider(color: colors.line, height: 1),
                    const SizedBox(height: 16),
                    const H2('内在性格'),
                    const SizedBox(height: 5),
                    const Small('这些基础字段决定它是不是。自定义内容用于补充，冲突时以当前基础字段为准。'),
                    const SizedBox(height: 14),
                    ResponsiveColumns(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            flex: 4,
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  const Label('名字'),
                                  const SizedBox(height: 6),
                                  Small(
                                      '请务必与当前登录微信账号的昵称保持一致，避免群聊中因名称识别不一致而漏回消息。',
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
        ));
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
