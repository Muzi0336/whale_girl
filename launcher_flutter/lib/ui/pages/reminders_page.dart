import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/api/launcher_api.dart';
import '../../ui/widgets/launcher_widgets.dart';

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key, required this.controller});
  final LauncherAppController controller;

  @override
  State<RemindersPage> createState() => _RemindersPageState();
}

class _RemindersPageState extends State<RemindersPage> {
  final _diaryTime = TextEditingController(text: '23:00');
  final _maxDaily = TextEditingController(text: '0');
  final _cooldown = TextEditingController(text: '30');
  bool _diaryDaily = false;
  bool _diaryToOwner = false;
  bool _reminderEnabled = false;
  bool _careEnabled = false;
  List<Map<String, dynamic>> _items = const <Map<String, dynamic>>[];
  bool _loading = true;
  String? _error;

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _diaryTime.dispose();
    _maxDaily.dispose();
    _cooldown.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final items = await c.api.reminders();
      if (!mounted) return;
      setState(() {
        _items = items;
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

  Future<void> _saveDiary() async {
    await c.savePatch(<String, dynamic>{
      'diary.daily': _diaryDaily,
      'diary.toOwner': _diaryToOwner,
      'diary.time': _diaryTime.text.trim(),
    }, done: '日记设置已保存');
  }

  Future<void> _saveRules() async {
    await c.savePatch(<String, dynamic>{
      'reminders.enabled': _reminderEnabled,
      'reminders.maxDaily': int.tryParse(_maxDaily.text) ?? 0,
      'reminders.cooldownMinutes': int.tryParse(_cooldown.text) ?? 0,
      'care.enabled': _careEnabled,
    }, done: '提醒与主动搭话规则已保存');
  }

  Future<void> _delete(String id) async {
    final ok = await showAppDialog(context,
        title: '删除提醒', body: '确定删除这条提醒？', confirm: '删除', danger: true);
    if (!ok) return;
    await c.savePatch(<String, dynamic>{'reminders.delete': id}, done: '提醒已删除');
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return PageScroll(
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
                title: '主动与提醒',
                subtitle: '到点自动发送；发送失败 5 分钟后重试一次；过期的不会补发。',
                actions: <Widget>[
                  LauncherButton('⟳ 刷新', icon: Icons.refresh, onPressed: _load),
                ]),
            const SizedBox(height: 12),
            LauncherCard(
              padding: EdgeInsets.zero,
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Expanded(
                      flex: 3,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Row(children: <Widget>[
                                Container(
                                    width: 4,
                                    height: 26,
                                    decoration: BoxDecoration(
                                        color: colors.accent,
                                        borderRadius:
                                            BorderRadius.circular(3))),
                                const SizedBox(width: 9),
                                const Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      H2('日记'),
                                      Small('把当天的聊天，写成一篇 Markdown 日记'),
                                    ]),
                                const Spacer(),
                                Column(children: <Widget>[
                                  LauncherCheckbox(
                                      value: _diaryDaily,
                                      label: '每天自动写',
                                      onChanged: (value) =>
                                          setState(() => _diaryDaily = value)),
                                  LauncherCheckbox(
                                      value: _diaryToOwner,
                                      label: '写完整给主人',
                                      onChanged: (value) => setState(
                                          () => _diaryToOwner = value)),
                                ]),
                              ]),
                              const SizedBox(height: 14),
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                    color: colors.surface3,
                                    borderRadius: BorderRadius.circular(8)),
                                child: Row(children: <Widget>[
                                  Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                        const Label('生成时间'),
                                        const SizedBox(height: 6),
                                        SizedBox(
                                            width: 110,
                                            child: LauncherField(
                                                controller: _diaryTime)),
                                      ])),
                                  Expanded(
                                      child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                        const Label('保存位置'),
                                        const SizedBox(height: 9),
                                        const Small(
                                            '按设置里的时区  data/diary/年份-月-日.md'),
                                      ])),
                                ]),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: <Widget>[
                                    LauncherButton('保存日记设置',
                                        kind: LauncherButtonKind.primary,
                                        onPressed: _saveDiary),
                                    const Small('每天最多一篇；只记录主人私聊；当天已有就跳过。'),
                                  ]),
                            ]),
                      ),
                    ),
                    Container(width: 1, color: colors.line),
                    SizedBox(
                      width: 250,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              const H2('当前状态'),
                              const SizedBox(height: 8),
                              const Small('尚未生成日记'),
                              const Spacer(),
                              Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: <Widget>[
                                    LauncherButton('立即写一篇',
                                        kind: LauncherButtonKind.primary,
                                        onPressed: c.snapshot.nodeUp
                                            ? () =>
                                                c.savePatch(<String, dynamic>{
                                                  'diary.writeNow': true
                                                }, done: '日记生成已排队')
                                            : null),
                                    LauncherButton('打开文件夹',
                                        onPressed: c.openDataDirectory),
                                  ]),
                            ]),
                      ),
                    ),
                  ]),
            ),
            const SizedBox(height: 12),
            LauncherCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const H2('提醒规则'),
                    const SizedBox(height: 5),
                    const Small(
                        '和主动搭话同一套规则语义，但配置独立：当日次数用完、或刚聊过（按下面设置）就不发。提醒不受时间段限制。'),
                    const SizedBox(height: 10),
                    LauncherCheckbox(
                        value: _reminderEnabled,
                        label: '开启提醒',
                        onChanged: (value) =>
                            setState(() => _reminderEnabled = value)),
                    const SizedBox(height: 10),
                    Row(children: <Widget>[
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                            const Label('每天最多提醒几次（0 = 不限）'),
                            const SizedBox(height: 6),
                            SizedBox(
                                width: 150,
                                child: LauncherField(
                                    controller: _maxDaily,
                                    keyboardType: TextInputType.number)),
                          ])),
                      Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                            const Label('刚聊过先跳过（分钟，0 = 不跳过）'),
                            const SizedBox(height: 6),
                            SizedBox(
                                width: 150,
                                child: LauncherField(
                                    controller: _cooldown,
                                    keyboardType: TextInputType.number)),
                          ])),
                    ]),
                    const SizedBox(height: 12),
                    Align(
                        alignment: Alignment.centerLeft,
                        child: LauncherButton('保存规则',
                            kind: LauncherButtonKind.primary,
                            onPressed: _saveRules)),
                  ]),
            ),
            const SizedBox(height: 12),
            LauncherCard(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(children: <Widget>[
                      const Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                            H2('主动搭话'),
                            SizedBox(height: 4),
                            Small('定时关心按间隔发送；群聊冷场开话题单独设置在下方。两种方式都遵守微信发言黑白名单。'),
                          ])),
                      LauncherButton('黑白名单',
                          onPressed: () => c.selectPage(LauncherPage.bridge)),
                    ]),
                    const SizedBox(height: 10),
                    LauncherCheckbox(
                        value: _careEnabled,
                        label: '开启定时关心',
                        onChanged: (value) =>
                            setState(() => _careEnabled = value)),
                    const SizedBox(height: 10),
                    LauncherButton('保存主动搭话设置', onPressed: _saveRules),
                  ]),
            ),
            const SizedBox(height: 12),
            LauncherCard(
              padding: const EdgeInsets.all(10),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(children: <Widget>[
                      const H2('提醒列表'),
                      const Spacer(),
                      if (_loading)
                        SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                                strokeWidth: 1.5, color: colors.accent)),
                    ]),
                    const SizedBox(height: 10),
                    if (_error != null)
                      Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(children: <Widget>[
                            Expanded(child: Small('读取失败：$_error')),
                            LauncherButton('重试', onPressed: _load),
                          ]))
                    else if (_items.isEmpty && !_loading)
                      const SizedBox(
                          height: 140, child: Center(child: Small('还没有提醒')))
                    else
                      for (final item in _items)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                              color: colors.surface3,
                              border: Border.all(color: colors.line),
                              borderRadius: BorderRadius.circular(7)),
                          child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                SizedBox(
                                    width: 78,
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                          ValueText('${item['time'] ?? ''}'),
                                          const SizedBox(height: 4),
                                          Small('${item['status'] ?? '等待'}'),
                                        ])),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: <Widget>[
                                      Row(children: <Widget>[
                                        Text('${item['name'] ?? ''}',
                                            style: TextStyle(
                                                color: colors.text,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600)),
                                        const SizedBox(width: 8),
                                        Small('${item['wxid'] ?? ''}'),
                                      ]),
                                      const SizedBox(height: 4),
                                      Small('${item['text'] ?? ''}',
                                          color: colors.muted),
                                      if ('${item['error'] ?? ''}'
                                          .isNotEmpty) ...<Widget>[
                                        const SizedBox(height: 4),
                                        Small('${item['error']}',
                                            color: colors.bad),
                                      ],
                                    ])),
                                LauncherButton('删除',
                                    onPressed: () =>
                                        _delete('${item['id'] ?? ''}')),
                              ]),
                        ),
                  ]),
            ),
          ]),
    );
  }
}
