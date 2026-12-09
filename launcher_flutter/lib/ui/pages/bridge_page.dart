import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/api/launcher_api.dart';
import '../../ui/widgets/launcher_widgets.dart';

class BridgePage extends StatefulWidget {
  const BridgePage({super.key, required this.controller});
  final LauncherAppController controller;

  @override
  State<BridgePage> createState() => _BridgePageState();
}

class _BridgePageState extends State<BridgePage> {
  List<Map<String, dynamic>> _accounts = const <Map<String, dynamic>>[];
  final Set<String> _selectedContacts = <String>{};
  String _sendMethod = '自动选择';
  bool _snap = false;
  bool _onlyErrors = false;
  bool _loadingAccounts = false;
  String? _accountError;

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  Future<void> _loadAccounts() async {
    setState(() {
      _loadingAccounts = true;
      _accountError = null;
    });
    try {
      final accounts = await c.api.accounts();
      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _loadingAccounts = false;
      });
    } on LauncherApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _accounts = const <Map<String, dynamic>>[];
        _loadingAccounts = false;
        _accountError = error.message;
      });
    }
  }

  Future<void> _selectAccount(Map<String, dynamic> account) async {
    final wxid = '${account['wxid'] ?? account['id'] ?? ''}';
    if (wxid.isEmpty) return;
    await c.savePatch(<String, dynamic>{'wechat.account': wxid},
        done: '已切换微信账号，正在重启桥接');
    await c.restartAll();
    await _loadAccounts();
  }

  Future<void> _openContacts() async {
    try {
      final contacts = await c.api.contacts();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.6),
        builder: (context) => _ContactsDialog(
          contacts: contacts,
          selected: _selectedContacts,
        ),
      );
      if (_selectedContacts.isNotEmpty) {
        await c.savePatch(
            <String, dynamic>{'wechat.chatScope': _selectedContacts.toList()},
            done: '发言范围已保存');
      }
    } on LauncherApiException catch (error) {
      if (!mounted) return;
      await showAppDialog(context,
          title: '读取联系人失败', body: error.message, confirm: '知道了', cancel: '关闭');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final logs = _onlyErrors
        ? c.logs.where((line) => line.contains(' E ')).toList()
        : c.logs;
    return PageScroll(
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            PageHeader(
              title: '微信 · 桥接',
              subtitle: '账号：点一下卡片就切换到这个号\n桥接没连上，读不到账号。先确认微信已登录、桥接在跑。',
              actions: <Widget>[
                LauncherButton('发言范围·黑白名单', onPressed: _openContacts),
                LauncherButton('⟳ 刷新账号', onPressed: _loadAccounts),
                LauncherButton('↻ 重启桥接',
                    onPressed: c.isBusy ? null : c.restartAll),
              ],
            ),
            const SizedBox(height: 12),
            Row(children: <Widget>[
              const SizedBox(width: 92, child: Label('文字发送方式')),
              SizedBox(
                  width: 250,
                  child: LauncherCombo(
                    value: _sendMethod,
                    items: const <String>[
                      '自动选择',
                      '发送到当前窗口',
                      '前台粘贴',
                      '剪贴板 + 回车'
                    ],
                    onChanged: (value) =>
                        setState(() => _sendMethod = value ?? _sendMethod),
                  )),
            ]),
            const SizedBox(height: 7),
            const Small('表情包、语音和朋友圈会切到微信前台。'),
            const SizedBox(height: 12),
            if (_loadingAccounts)
              const LinearProgressIndicator(minHeight: 2)
            else if (_accountError != null)
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: colors.surface3,
                    borderRadius: BorderRadius.circular(8)),
                child: Row(children: <Widget>[
                  Icon(Icons.link_off_rounded, size: 17, color: colors.warn),
                  const SizedBox(width: 8),
                  Expanded(child: Small(_accountError!)),
                  LauncherButton('重试', onPressed: _loadAccounts),
                ]),
              )
            else if (_accounts.isEmpty)
              const Small('没有读到微信账号。确认微信已登录并启动桥接。')
            else
              Wrap(spacing: 10, runSpacing: 10, children: <Widget>[
                for (var i = 0; i < _accounts.length; i++)
                  SizedBox(
                    width: 180,
                    child: InkWell(
                      onTap: () => _selectAccount(_accounts[i]),
                      borderRadius: BorderRadius.circular(10),
                      child: LauncherCard(
                        radius: 10,
                        padding: const EdgeInsets.all(10),
                        color: _accounts[i]['active'] == true
                            ? colors.accentDim
                            : null,
                        child: Row(children: <Widget>[
                          CircleAvatar(
                            radius: 18,
                            backgroundColor: colors.surface3,
                            child: Text(
                                (_accounts[i]['name'] ??
                                        _accounts[i]['nickname'] ??
                                        '微')
                                    .toString()
                                    .characters
                                    .first,
                                style: TextStyle(
                                    color: colors.text, fontSize: 14)),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                ValueText(
                                    '${_accounts[i]['name'] ?? _accounts[i]['nickname'] ?? '微信账号'}',
                                    bold: true),
                                const SizedBox(height: 2),
                                Small(
                                    '${_accounts[i]['wxid'] ?? _accounts[i]['id'] ?? ''}',
                                    maxLines: 1),
                                Small(
                                    _accounts[i]['active'] == true
                                        ? '当前账号'
                                        : '点击切换',
                                    color: _accounts[i]['active'] == true
                                        ? colors.accent
                                        : colors.muted),
                              ])),
                        ]),
                      ),
                    ),
                  ),
              ]),
            const SizedBox(height: 12),
            LauncherCard(
                padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
                child: LauncherExpander(
                  title: '账号与图片兼容',
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        LauncherCheckbox(
                            value: _snap,
                            label: '启用拍一拍',
                            onChanged: (value) =>
                                setState(() => _snap = value)),
                        const SizedBox(height: 12),
                        const Label('权限与窗口'),
                        const SizedBox(height: 6),
                        const Small(
                            '桥接需要读取微信窗口控件并操作键盘。Windows 版使用 UIA，Linux 版使用 AT-SPI；macOS 暂无成熟桥接会显示不可用。'),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
                          LauncherButton('保存兼容选项',
                              onPressed: () => c.savePatch(<String, dynamic>{
                                    'wechat.snap': _snap,
                                    'wechat.sendMethod': _sendMethod
                                  }, done: '桥接兼容选项已保存')),
                          LauncherButton('打开桥接数据',
                              onPressed: c.openDataDirectory),
                        ]),
                      ]),
                )),
            const SizedBox(height: 12),
            LauncherCard(
              padding: const EdgeInsets.all(12),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(children: <Widget>[
                      const H2('桥接控制台'),
                      const SizedBox(width: 14),
                      LauncherCheckbox(
                          value: _snap,
                          label: '跟随',
                          onChanged: (value) => setState(() => _snap = value)),
                      const SizedBox(width: 12),
                      LauncherCheckbox(
                          value: _onlyErrors,
                          label: '仅错误',
                          onChanged: (value) =>
                              setState(() => _onlyErrors = value)),
                      const SizedBox(width: 12),
                      SizedBox(width: 210, child: LauncherField(hint: '筛选日志')),
                      const Spacer(),
                      LauncherButton(c.logPaused ? '继续' : '暂停',
                          onPressed: () => c.setLogPaused(!c.logPaused)),
                      const SizedBox(width: 8),
                      LauncherButton('清屏', onPressed: c.clearLogs),
                      const SizedBox(width: 8),
                      LauncherButton('复制',
                          onPressed: () => c.savePatch(
                              <String, dynamic>{'diagnostics.copyLogs': true},
                              done: '日志已复制')),
                    ]),
                    const SizedBox(height: 8),
                    Container(
                      height: 265,
                      decoration: BoxDecoration(
                          color: colors.bgDeep,
                          borderRadius: BorderRadius.circular(6)),
                      padding: const EdgeInsets.all(8),
                      child: logs.isEmpty
                          ? const Center(child: Small('暂无桥接日志'))
                          : ListView.builder(
                              itemCount: logs.length,
                              itemBuilder: (context, index) => Text(
                                logs[index],
                                style: TextStyle(
                                  color: logs[index].contains(' E ')
                                      ? colors.bad
                                      : colors.text2,
                                  fontFamily: 'Consolas',
                                  fontSize: 10.5,
                                  height: 1.55,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 7),
                    Row(children: <Widget>[
                      Small(
                          '共 ${logs.length} 行 · 缓冲 1/3000 · 内核${c.snapshot.nodeUp ? '运行中' : '未启动'} · 错误 ${logs.where((l) => l.contains(' E ')).length} 条'),
                      const Spacer(),
                      LauncherButton('打开日志文件',
                          onPressed: () =>
                              c.platform.openPath(c.platform.logPath)),
                    ]),
                  ]),
            ),
          ]),
    );
  }
}

class _ContactsDialog extends StatefulWidget {
  const _ContactsDialog({required this.contacts, required this.selected});
  final List<Map<String, dynamic>> contacts;
  final Set<String> selected;

  @override
  State<_ContactsDialog> createState() => _ContactsDialogState();
}

class _ContactsDialogState extends State<_ContactsDialog> {
  final _search = TextEditingController();
  final Set<String> _selected = <String>{};
  String _filter = '全部';
  bool _groups = true;
  bool _friends = true;

  @override
  void initState() {
    super.initState();
    _selected.addAll(widget.selected);
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final query = _search.text.trim().toLowerCase();
    final items = widget.contacts.where((item) {
      final type = '${item['type'] ?? ''}';
      final group = type.contains('group') || type.contains('群');
      if (group && !_groups) return false;
      if (!group && !_friends) return false;
      if (query.isEmpty) return true;
      return '${item['name'] ?? item['nickname'] ?? item['wxid'] ?? ''}'
          .toLowerCase()
          .contains(query);
    }).toList();
    return Dialog(
      backgroundColor: Colors.transparent,
      child: Container(
        width: 590,
        height: 600,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: colors.popupBg,
          border: Border.all(color: colors.cardBorder),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(children: <Widget>[
                const H2('发言范围 · 黑白名单'),
                const Spacer(),
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 18)),
              ]),
              const SizedBox(height: 8),
              const Small('未选表示沿用所有可发言群；点名或 @ 回复不受此名单限制。'),
              const SizedBox(height: 12),
              LauncherField(controller: _search, hint: '搜索联系人或群聊'),
              const SizedBox(height: 10),
              Row(children: <Widget>[
                for (final item in const <String>['全部', '群聊', '联系人'])
                  Padding(
                      padding: const EdgeInsets.only(right: 7),
                      child: LauncherChip(
                          label: item,
                          selected: _filter == item,
                          onTap: () => setState(() => _filter = item))),
                const Spacer(),
                LauncherCheckbox(
                    value: _groups,
                    label: '群聊',
                    onChanged: (value) => setState(() => _groups = value)),
                const SizedBox(width: 10),
                LauncherCheckbox(
                    value: _friends,
                    label: '联系人',
                    onChanged: (value) => setState(() => _friends = value)),
              ]),
              const SizedBox(height: 10),
              Expanded(
                  child: Container(
                decoration: BoxDecoration(
                    color: colors.fieldBg,
                    border: Border.all(color: colors.fieldBorder),
                    borderRadius: BorderRadius.circular(8)),
                child: items.isEmpty
                    ? const Center(child: Small('没有匹配的联系人'))
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final id =
                              '${item['wxid'] ?? item['id'] ?? item['name'] ?? index}';
                          final selected = _selected.contains(id);
                          return InkWell(
                            onTap: () => setState(() => selected
                                ? _selected.remove(id)
                                : _selected.add(id)),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
                              decoration: BoxDecoration(
                                  border: Border(
                                      bottom:
                                          BorderSide(color: colors.lineSoft))),
                              child: Row(children: <Widget>[
                                Checkbox(
                                    value: selected,
                                    onChanged: (_) => setState(() => selected
                                        ? _selected.remove(id)
                                        : _selected.add(id))),
                                Expanded(
                                    child: Small(
                                        '${item['name'] ?? item['nickname'] ?? id}',
                                        color: colors.text2)),
                                Small('${item['type'] ?? ''}'),
                              ]),
                            ),
                          );
                        },
                      ),
              )),
              const SizedBox(height: 12),
              Row(children: <Widget>[
                Small('已选 ${_selected.length} 个'),
                const Spacer(),
                LauncherButton('取消', onPressed: () {
                  widget.selected.clear();
                  Navigator.pop(context);
                }),
                const SizedBox(width: 8),
                LauncherButton('保存范围', kind: LauncherButtonKind.primary,
                    onPressed: () {
                  widget.selected
                    ..clear()
                    ..addAll(_selected);
                  Navigator.pop(context);
                }),
              ]),
            ]),
      ),
    );
  }
}
