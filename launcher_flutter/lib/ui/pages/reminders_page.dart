import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/launcher_controller.dart';
import '../../ui/widgets/launcher_widgets.dart';

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key, required this.controller});
  final LauncherAppController controller;
  @override
  State<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends State<RemindersPage> {
  final _time = TextEditingController();
  final _max = TextEditingController();
  final _quiet = TextEditingController();
  final _every = TextEditingController();
  final _jitter = TextEditingController();
  final _careMax = TextEditingController();
  final _careQuiet = TextEditingController();
  final _windows = TextEditingController();
  bool _diary = false, _send = false, _reminder = false, _care = false;
  bool _onlyMaster = true, _groups = false, _others = false;
  bool _loading = true, _generating = false;
  String _status = '';
  List<Map<String, dynamic>> _items = [];
  LauncherAppController get c => widget.controller;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final field in [
      _time,
      _max,
      _quiet,
      _every,
      _jitter,
      _careMax,
      _careQuiet,
      _windows
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final response = await c.api.config();
      final items = await c.api.reminders();
      if (!mounted) return;
      final config = response['config'] as Map<String, dynamic>? ?? {};
      final diary = config['diary'] as Map<String, dynamic>? ?? {};
      final reminder = config['reminder'] as Map<String, dynamic>? ?? {};
      final care = config['care'] as Map<String, dynamic>? ?? {};
      setState(() {
        _diary = diary['enabled'] == true;
        _send = diary['sendToOwner'] == true;
        _time.text = '${diary['time'] ?? '23:00'}';
        _reminder = reminder['enabled'] == true;
        _max.text = '${reminder['maxPerDay'] ?? 0}';
        _quiet.text = '${reminder['quietAfterMinutes'] ?? 30}';
        _care = care['enabled'] == true;
        _onlyMaster = care['onlyMaster'] != false;
        _groups = care['allowGroups'] == true;
        _others = care['allowOthers'] == true;
        _every.text = '${care['everyMinutes'] ?? 60}';
        _jitter.text = '${care['jitterMinutes'] ?? 10}';
        _careMax.text = '${care['maxPerDay'] ?? 0}';
        _careQuiet.text = '${care['quietAfterMinutes'] ?? 30}';
        _windows.text = care['windows'] is List
            ? (care['windows'] as List).join(', ')
            : '09:00-12:00, 14:00-23:00';
        _items = items;
        _loading = false;
        _status = '';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _status = '读取失败：$error';
        });
      }
    }
  }

  Future<void> _save() async {
    if (_loading) return;
    final patch = <String, dynamic>{
      'diary.enabled': _diary,
      'diary.sendToOwner': _send,
      'diary.time': _time.text.trim(),
      'reminder.enabled': _reminder,
      'care.enabled': _care,
      'care.windows': _windows.text
          .split(RegExp(r'[,，\n]'))
          .map((v) => v.trim())
          .where((v) => v.isNotEmpty)
          .toList(),
      'care.onlyMaster': _onlyMaster,
      'care.allowGroups': _groups,
      'care.allowOthers': _others,
    };
    for (final entry in {
      'reminder.maxPerDay': _max,
      'reminder.quietAfterMinutes': _quiet,
      'care.everyMinutes': _every,
      'care.jitterMinutes': _jitter,
      'care.maxPerDay': _careMax,
      'care.quietAfterMinutes': _careQuiet,
    }.entries) {
      final number = int.tryParse(entry.value.text.trim());
      if (number == null || number < 0) {
        if (mounted) setState(() => _status = '次数与分钟数须为非负整数');
        throw const FormatException('次数与分钟数须为非负整数');
      }
      patch[entry.key] = number;
    }
    final ok = await c.savePatch(patch, done: '主动与提醒设置已保存');
    if (!ok) throw StateError(c.statusText);
    if (mounted) setState(() => _status = c.statusText);
  }

  Future<void> _generate() async {
    setState(() => _generating = true);
    try {
      final result = await c.api.post('/api/diary/generate', {});
      if (mounted) {
        setState(
            () => _status = result.ok ? '日记生成已排队' : result.error ?? '生成失败');
      }
    } catch (error) {
      if (mounted) setState(() => _status = '$error');
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _cancel(String id) async {
    if (!await showAppDialog(context,
        title: '取消提醒', body: '确定取消这条提醒？', confirm: '取消提醒', danger: true)) {
      return;
    }
    try {
      final result = await c.api.post('/api/reminders/cancel', {'id': id});
      if (!result.ok) throw StateError(result.error ?? '取消失败');
      await _load();
    } catch (error) {
      if (mounted) setState(() => _status = '$error');
    }
  }

  Widget _number(String label, TextEditingController controller) => SizedBox(
      width: 230,
      child: LauncherField(
          label: label,
          controller: controller,
          keyboardType: TextInputType.number));
  @override
  Widget build(BuildContext context) => AutoSaveForm(
      save: _save,
      child: PageScroll(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageHeader(
              title: '主动与提醒',
              subtitle: '到点自动发送；发送失败 5 分钟后重试一次；过期的不会补发。',
              actions: [
                LauncherButton('刷新', icon: Icons.refresh, onPressed: _load)
              ]),
          const SizedBox(height: 12),
          if (_loading) const LinearProgressIndicator(),
          LauncherCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const H2('日记'),
                const SizedBox(height: 8),
                const Small('把当天的聊天，写成一篇 Markdown 日记'),
                Wrap(spacing: 16, children: [
                  LauncherCheckbox(
                      value: _diary,
                      label: '每天自动写',
                      onChanged: (v) => setState(() => _diary = v)),
                  LauncherCheckbox(
                      value: _send,
                      label: '写完发给主人',
                      onChanged: (v) => setState(() => _send = v)),
                ]),
                const SizedBox(height: 10),
                SizedBox(
                    width: 160,
                    child: LauncherField(label: '生成时间', controller: _time)),
                const SizedBox(height: 8),
                const Small('每天最多一篇；只记录主人私聊；当天已有就跳过。'),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  LauncherButton('立即写一篇',
                      onPressed:
                          c.snapshot.nodeUp && !_generating ? _generate : null),
                  LauncherButton('打开文件夹',
                      onPressed: () => c.platform
                          .openPath(p.join(c.platform.dataDirectory, 'diary'))),
                ]),
              ])),
          const SizedBox(height: 12),
          LauncherCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const H2('提醒规则'),
                const SizedBox(height: 8),
                LauncherCheckbox(
                    value: _reminder,
                    label: '开启提醒',
                    onChanged: (v) => setState(() => _reminder = v)),
                const SizedBox(height: 10),
                Wrap(spacing: 16, runSpacing: 12, children: [
                  _number('每天最多提醒几次（0 = 不限）', _max),
                  _number('刚聊过先跳过（分钟）', _quiet),
                ]),
              ])),
          const SizedBox(height: 12),
          LauncherCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const H2('主动搭话'),
                const SizedBox(height: 8),
                Wrap(spacing: 16, runSpacing: 6, children: [
                  LauncherCheckbox(
                      value: _care,
                      label: '开启主动搭话',
                      onChanged: (v) => setState(() => _care = v)),
                  LauncherCheckbox(
                      value: _onlyMaster,
                      label: '仅主人',
                      onChanged: (v) => setState(() => _onlyMaster = v)),
                  LauncherCheckbox(
                      value: _groups,
                      label: '允许群聊',
                      onChanged: (v) => setState(() => _groups = v)),
                  LauncherCheckbox(
                      value: _others,
                      label: '允许其他联系人',
                      onChanged: (v) => setState(() => _others = v)),
                ]),
                const SizedBox(height: 10),
                Wrap(spacing: 16, runSpacing: 12, children: [
                  _number('间隔（分钟）', _every),
                  _number('随机浮动（分钟）', _jitter),
                  _number('每天最多次数（0 = 不限）', _careMax),
                  _number('刚聊过先跳过（分钟）', _careQuiet),
                ]),
                const SizedBox(height: 12),
                LauncherField(label: '主动搭话时段（逗号分隔）', controller: _windows),
              ])),
          const SizedBox(height: 12),
          LauncherCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                const H2('提醒列表'),
                const SizedBox(height: 10),
                if (!_loading && _items.isEmpty) const Small('还没有提醒'),
                for (final item in _items)
                  Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(children: [
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              ValueText(
                                  '${item['time'] ?? item['dueAt'] ?? ''}',
                                  bold: false),
                              Small('${item['text'] ?? item['content'] ?? ''}'),
                              Small('${item['status'] ?? '等待'}'),
                            ])),
                        LauncherButton('取消',
                            onPressed: c.snapshot.nodeUp
                                ? () => _cancel('${item['id'] ?? ''}')
                                : null),
                      ])),
              ])),
          const SizedBox(height: 10),
          Small(_status),
        ]),
      ));
}
