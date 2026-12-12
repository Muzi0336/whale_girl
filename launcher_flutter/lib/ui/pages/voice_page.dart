import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../platform/voice_service.dart';
import '../../ui/tokens/launcher_tokens.dart';
import '../../ui/widgets/launcher_widgets.dart';

class VoicePage extends StatefulWidget {
  const VoicePage({super.key, required this.controller});

  final LauncherAppController controller;

  @override
  State<VoicePage> createState() => _VoicePageState();
}

class _VoicePageState extends State<VoicePage> {
  final TextEditingController _probability = TextEditingController();
  final TextEditingController _timeout = TextEditingController();
  final TextEditingController _hotkey = TextEditingController();
  final TextEditingController _key = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final TextEditingController _voice = TextEditingController();
  final TextEditingController _instructions = TextEditingController();
  final TextEditingController _search = TextEditingController();

  VoiceSettings _settings = VoiceSettings();
  VoiceCatalog _catalog = const VoiceCatalog(
    <VoiceChoice>[],
    <VoiceChoice>[],
  );
  List<VoiceDevice> _devices = const <VoiceDevice>[];
  String _providerId = 'breezeblue';
  bool _enabled = false;
  bool _groups = true;
  bool _private = true;
  bool _loading = true;
  bool _busy = false;
  bool _dirty = false;
  bool _guideOpen = false;
  bool _advancedOpen = false;
  String _status = '正在读取本机语音配置…';
  String _keyStatus = '';
  String _testStatus = '';

  LauncherAppController get c => widget.controller;
  VoiceService get service => VoiceService(c.platform.rootDirectory);
  VoiceProvider get provider => VoiceService.provider(_providerId);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final controller in <TextEditingController>[
      _probability,
      _timeout,
      _hotkey,
      _key,
      _model,
      _voice,
      _instructions,
      _search,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _load({bool saveFirst = false}) async {
    if (saveFirst && _dirty && !await _save()) return;
    if (mounted) {
      setState(() {
        _loading = true;
        _status = '正在读取本机语音配置…';
      });
    }
    try {
      final settings = await service.load();
      final devices = await service.devices();
      if (!mounted) return;
      setState(() {
        _settings = settings;
        _devices = devices;
        _providerId = settings.provider;
        _enabled = settings.enabled;
        _groups = settings.groups;
        _private = settings.private;
        _probability.text = _formatNumber(settings.probability);
        _timeout.text = _formatNumber(settings.synthTimeoutSec);
        _hotkey.text = settings.recordingHotkey;
        _applyProfile();
        _loading = false;
        _dirty = false;
        _status = settings.enabled ? '等待下一次语音任务。' : '语音发送当前关闭。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = '读取语音设置失败：$error';
      });
    }
  }

  void _applyProfile() {
    final profile = _settings.profiles[_providerId] ??
        VoiceProfile(
          model: provider.defaultModel,
          voice: provider.defaultVoice,
        );
    _model.text = profile.model.isEmpty ? provider.defaultModel : profile.model;
    _voice.text = profile.voice.isEmpty ? provider.defaultVoice : profile.voice;
    _instructions.text = profile.instructions;
    _key.clear();
    _keyStatus = '';
    _loadLocalCatalog();
  }

  void _loadLocalCatalog() {
    _catalog = VoiceCatalog(
      <VoiceChoice>[
        VoiceChoice(provider.defaultModel, '${provider.defaultModel}（默认）'),
      ],
      <VoiceChoice>[
        VoiceChoice(provider.defaultVoice, '${provider.defaultVoice}（默认）'),
      ],
    );
  }

  void _rememberProfile() {
    final previous = _settings.profiles[_providerId];
    _settings.profiles[_providerId] = VoiceProfile(
      model: _model.text.trim(),
      voice: _voice.text.trim(),
      instructions: _instructions.text.trim(),
      modelVoices: Map<String, String>.from(previous?.modelVoices ?? {}),
    );
  }

  Future<void> _changeProvider(String? name) async {
    if (name == null) return;
    final next = VoiceService.providers.firstWhere((item) => item.name == name);
    if (next.id == _providerId) return;
    _rememberProfile();
    setState(() {
      _providerId = next.id;
      _applyProfile();
      _dirty = true;
      _status = '已选择 ${next.name}，保存后生效。';
    });
  }

  Future<bool> _save() async {
    if (!_enabled) {
      setState(() => _status = '请先打开实验开关。');
      return false;
    }
    final probability = double.tryParse(_probability.text.trim());
    final timeout = double.tryParse(_timeout.text.trim());
    if (probability == null || probability < 0 || probability > 100) {
      setState(() => _status = '随机概率必须是 0～100 的整数。');
      return false;
    }
    if (timeout == null || timeout < 5 || timeout > 90) {
      setState(() => _status = '语音合成最长等待必须是 5～90 秒。');
      return false;
    }
    if (_model.text.trim().isEmpty || _voice.text.trim().isEmpty) {
      setState(() => _status = '请选择模型和音色。');
      return false;
    }
    if (_settings.device.trim().isEmpty) {
      setState(() => _status = '请选择虚拟声卡播放端。');
      return false;
    }
    setState(() {
      _busy = true;
      _status = '正在保存语音配置…';
    });
    try {
      await service.saveKey(_providerId, _key.text);
      if (!await service.hasKey(_providerId)) {
        throw StateError('请配置 ${provider.name} Key');
      }
      _rememberProfile();
      _settings
        ..enabled = _enabled
        ..probability = probability
        ..groups = _groups
        ..private = _private
        ..provider = _providerId
        ..model = _model.text.trim()
        ..voice = _voice.text.trim()
        ..instructions = _instructions.text.trim()
        ..recordingHotkey = _hotkey.text.trim()
        ..synthTimeoutSec = timeout;
      await service.save(_settings);
      if (!mounted) return false;
      setState(() {
        _busy = false;
        _dirty = false;
        _key.clear();
        _status = '已保存，微信录音快捷键：${_hotkey.text.trim()}。';
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      setState(() {
        _busy = false;
        _status = '语音配置未保存：$error';
      });
      return false;
    }
  }

  Future<void> _toggleEnabled(bool value) async {
    setState(() {
      _enabled = value;
      _dirty = true;
      _status = value ? '实验功能已打开，请配置后保存。' : '语音发送已关闭。';
    });
    if (!value) {
      _settings
        ..enabled = false
        ..probability =
            double.tryParse(_probability.text) ?? _settings.probability;
      try {
        await service.save(_settings);
      } catch (error) {
        if (mounted) setState(() => _status = '关闭状态保存失败：$error');
      }
    }
  }

  Future<void> _checkKey() async {
    setState(() => _keyStatus = '正在测试 API Key（最多 15 秒）…');
    final result = await service.checkKey(
      _providerId,
      draftKey: _key.text,
    );
    if (!mounted) return;
    setState(() => _keyStatus = result.message);
  }

  Future<void> _readCatalog() async {
    setState(() {
      _busy = true;
      _status = '正在读取模型和音色…';
    });
    try {
      final catalog = await service.catalog(
        _providerId,
        draftKey: _key.text,
        model: _model.text,
      );
      final query = _search.text.trim().toLowerCase();
      final voices = query.isEmpty
          ? catalog.voices
          : catalog.voices
              .where(
                (item) =>
                    item.id == _voice.text ||
                    item.id.toLowerCase().contains(query) ||
                    item.name.toLowerCase().contains(query),
              )
              .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _catalog = VoiceCatalog(catalog.models, voices);
        _busy = false;
        _status = '已读取，保留当前选择。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '读取模型和音色失败：$error';
      });
    }
  }

  Future<void> _testVoice() async {
    if (!await _save()) return;
    setState(() {
      _busy = true;
      _testStatus = '正在给文件传输助手发送测试语音…';
    });
    try {
      final message = await service.runTest();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _testStatus = message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _testStatus = '测试发送失败：$error';
      });
    }
  }

  Future<void> _openKeyPage() async {
    final uri = Uri.tryParse(provider.keyUrl);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _openDriver() async {
    try {
      await service.openDriver();
      if (mounted) {
        setState(() => _status = '已打开官方驱动安装程序，请按提示安装并重启 Windows。');
      }
    } catch (error) {
      if (mounted) setState(() => _status = '驱动安装程序无法打开：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    final enabled = !_loading && Platform.isWindows;
    return PageScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          PageHeader(
            title: '语音发送',
            actions: <Widget>[
              LauncherButton(
                '刷新',
                icon: Icons.refresh,
                onPressed: _loading ? null : () => _load(saveFirst: true),
              ),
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
                  onChanged: enabled && !_loading
                      ? (value) => _toggleEnabled(value)
                      : null,
                ),
                const SizedBox(height: 6),
                const Small(
                  '把正常回复转成语音：按概率自动发，或者响应对方明确要的语音。'
                  '关掉开关会立刻停止新的语音任务，已经发出去的消息不会撤回。',
                ),
                const SizedBox(height: 6),
                const Small('录制并发送语音时，微信需要保持在前台，键盘焦点会切到微信。'),
                if (!Platform.isWindows) ...<Widget>[
                  const SizedBox(height: 6),
                  Small(
                    '语音发送依赖 Windows Core Audio 与 VB-CABLE。',
                    color: colors.bad,
                  ),
                ],
                if (_status.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  Small(_status, color: colors.text2),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: _enabled ? 1 : 0.42,
            child: IgnorePointer(
              ignoring: !_enabled || _busy,
              child: Column(
                children: <Widget>[
                  _guideCard(),
                  const SizedBox(height: 12),
                  _replyCard(),
                  const SizedBox(height: 12),
                  _modelCard(colors),
                  const SizedBox(height: 12),
                  _audioCard(colors),
                  const SizedBox(height: 12),
                  _driverCard(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _guideCard() {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          LauncherButton(
            _guideOpen ? '首次使用 · 收起完整教程' : '首次使用 · 展开完整教程',
            icon: _guideOpen ? Icons.expand_less : Icons.expand_more,
            onPressed: () => setState(() => _guideOpen = !_guideOpen),
          ),
          const SizedBox(height: 8),
          const Small(
            '包内已附 VB-CABLE 安装程序，位于安装目录的 VB-CABLE虚拟声卡 文件夹；'
            '打开启动器或实验开关不会自动安装驱动。',
          ),
          if (_guideOpen) ...<Widget>[
            const SizedBox(height: 12),
            _guideSection(
              '1. 安装 VB-CABLE 虚拟声卡',
              '点击本页底部「安装 VB-CABLE 官方驱动」，按 Windows 提示允许，'
                  '再在官方窗口中安装驱动并重启电脑。不要选择 Remove Driver。',
            ),
            _guideSection(
              '2. 设置微信语音快捷键',
              '微信设置中的「发语音」快捷键与本页「微信录音快捷键」必须完全一致。'
                  '教程使用 Ctrl+Tab；不要设置成语音输入。',
            ),
            _guideSection(
              '3. 选择语音厂商和 Key',
              '每个厂商独立计费，Key 也不通用。先打开厂商 Key 页面创建密钥，'
                  '填入当前厂商 Key 并点「测试 API Key 连接」。',
            ),
            _guideSection(
              '4. 接好虚拟声卡',
              '本页播放端选 CABLE Input，微信麦克风选 CABLE Output。'
                  '声音路线是：程序 → CABLE Input → 虚拟声卡 → CABLE Output → 微信。',
            ),
            _guideSection(
              '5. 保存后先测试',
              '建议随机概率先设为 0%，保存后发送测试语音到文件传输助手。'
                  '测试会消耗语音账户额度，完成后到文件传输助手实际试听。',
            ),
          ],
        ],
      ),
    );
  }

  Widget _guideSection(String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          H2(title),
          const SizedBox(height: 4),
          Small(body),
        ],
      ),
    );
  }

  Widget _replyCard() {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('回复方式'),
          const SizedBox(height: 6),
          const Small(
            '每条完整回复抽一次，不是「每四条必发一次」；0% 不随机发，只响应明确的语音要求。',
          ),
          const SizedBox(height: 12),
          _responsiveFields(<Widget>[
            LauncherField(
              controller: _probability,
              label: '随机概率（0～100%）',
              keyboardType: TextInputType.number,
              onChanged: (_) => _markDirty(),
            ),
            LauncherField(
              controller: _hotkey,
              label: '微信录音快捷键',
              hint: '例如 Ctrl+Tab 或 Ctrl+Alt',
              onChanged: (_) => _markDirty(),
            ),
          ]),
          const SizedBox(height: 12),
          LauncherField(
            controller: _timeout,
            label: '语音合成最长等待（5～90 秒）',
            keyboardType: TextInputType.number,
            onChanged: (_) => _markDirty(),
          ),
          const SizedBox(height: 8),
          const Small(
            '合成超时会取消本次请求并改发原始文字；已经开始录音的消息不会重复补发文字。',
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 22,
            runSpacing: 8,
            children: <Widget>[
              LauncherCheckbox(
                value: _groups,
                label: '群聊',
                onChanged: (value) {
                  setState(() {
                    _groups = value;
                    _dirty = true;
                  });
                },
              ),
              LauncherCheckbox(
                value: _private,
                label: '私聊',
                onChanged: (value) {
                  setState(() {
                    _private = value;
                    _dirty = true;
                  });
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _modelCard(LauncherColors colors) {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('模型与音色'),
          const SizedBox(height: 6),
          const Small('选择语音厂商后填写对应 Key。各厂商独立保存模型、音色和密钥。'),
          const SizedBox(height: 12),
          _labeled(
            '语音厂商',
            LauncherCombo(
              value: provider.name,
              items: VoiceService.providers
                  .map((item) => item.name)
                  .toList(growable: false),
              onChanged: _changeProvider,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              LauncherButton(
                '打开当前厂商的 Key 页面',
                icon: Icons.open_in_new,
                onPressed: _openKeyPage,
              ),
              LauncherButton(
                '测试 API Key 连接',
                onPressed: _checkKey,
              ),
            ],
          ),
          if (_keyStatus.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            Small(_keyStatus, color: colors.text2),
          ],
          const SizedBox(height: 12),
          LauncherField(
            controller: _key,
            label: '当前厂商 API Key（留空沿用已保存 Key）',
            obscure: true,
            hint: '输入后保存或测试',
          ),
          const SizedBox(height: 12),
          _responsiveFields(<Widget>[
            _choiceDropdown(
              label: '语音模型',
              choices: _catalog.models,
              value: _model.text,
              onChanged: (value) {
                _model.text = value.id;
                _markDirty();
              },
            ),
            _choiceDropdown(
              label: '回复音色',
              choices: _catalog.voices,
              value: _voice.text,
              onChanged: (value) {
                _voice.text = value.id;
                _markDirty();
              },
            ),
          ]),
          const SizedBox(height: 12),
          LauncherField(
            controller: _instructions,
            label: '语气指令（可选）',
            hint: '例如：自然、轻松地说',
            maxLines: 3,
            onChanged: (_) => _markDirty(),
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(
                child: LauncherField(
                  controller: _search,
                  label: '搜索其他音色（可选）',
                ),
              ),
              const SizedBox(width: 8),
              LauncherButton(
                '读取模型和音色',
                icon: Icons.cloud_download_outlined,
                onPressed: _busy ? null : _readCatalog,
              ),
            ],
          ),
          const SizedBox(height: 8),
          LauncherButton(
            _advancedOpen ? '收起高级：手动填写模型 / 音色 ID' : '高级：手动填写模型 / 音色 ID',
            kind: LauncherButtonKind.top,
            onPressed: () => setState(() => _advancedOpen = !_advancedOpen),
          ),
          if (_advancedOpen) ...<Widget>[
            const SizedBox(height: 8),
            _responsiveFields(<Widget>[
              LauncherField(
                controller: _model,
                label: '模型 ID',
                onChanged: (_) => _markDirty(),
              ),
              LauncherField(
                controller: _voice,
                label: '音色 ID',
                onChanged: (_) => _markDirty(),
              ),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _audioCard(LauncherColors colors) {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('声卡与测试'),
          const SizedBox(height: 6),
          const Small(
            '微信麦克风选 CABLE Output，本页播放端选 CABLE Input。'
            '录音期间请保持目标微信会话，切换会话会中止。',
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Expanded(child: _deviceDropdown()),
              const SizedBox(width: 8),
              LauncherButton(
                '刷新声卡',
                onPressed: _busy ? null : _refreshDevices,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              LauncherButton(
                '保存语音配置',
                kind: LauncherButtonKind.primary,
                onPressed: _busy ? null : _save,
              ),
              LauncherButton(
                _busy ? '处理中…' : '发送测试语音到文件传输助手',
                icon: Icons.record_voice_over_outlined,
                onPressed: _busy ? null : _testVoice,
              ),
            ],
          ),
          if (_testStatus.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Small(
              _testStatus,
              color: _testStatus.contains('失败') ? colors.bad : colors.text2,
            ),
          ],
          const SizedBox(height: 8),
          const Small('可以手动保存；切换页面或退出启动器时也会尝试保存当前修改。'),
        ],
      ),
    );
  }

  Widget _driverCard() {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('虚拟声卡驱动'),
          const SizedBox(height: 6),
          const Small(
            '运行包只附带官方安装文件；解压、打开启动器和打开实验开关都不会替你安装 Windows 驱动。',
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: LauncherButton(
              '安装 VB-CABLE 官方驱动',
              icon: Icons.system_update_alt,
              onPressed: _busy ? null : _openDriver,
            ),
          ),
          const SizedBox(height: 8),
          const Small(
            'VB-CABLE · vb-audio.com/Cable/ · Donationware，可向官方捐赠或许可。',
          ),
        ],
      ),
    );
  }

  Future<void> _refreshDevices() async {
    setState(() => _busy = true);
    try {
      final devices = await service.devices();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _busy = false;
        _status = devices.isEmpty ? '未找到可用播放设备，请安装并启用 VB-CABLE 后刷新。' : '已刷新声卡。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '声卡读取失败：$error';
      });
    }
  }

  Widget _deviceDropdown() {
    final colors = LauncherTheme.of(context).colors;
    final selected = _devices.where((item) => item.id == _settings.device);
    final value = selected.isEmpty ? null : selected.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const Label('虚拟声卡播放端（例如 CABLE Input）'),
        const SizedBox(height: 6),
        Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: colors.fieldBg,
            border: Border.all(color: colors.fieldBorder),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<VoiceDevice>(
              value: value,
              isExpanded: true,
              hint: Text('选择声卡', style: TextStyle(color: colors.dim)),
              dropdownColor: colors.popupBg,
              icon: Icon(Icons.keyboard_arrow_down, color: colors.muted),
              style: TextStyle(color: colors.text),
              items: _devices
                  .map(
                    (item) => DropdownMenuItem<VoiceDevice>(
                      value: item,
                      child: Text(item.name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (item) {
                if (item == null) return;
                setState(() {
                  _settings.device = item.id;
                  _dirty = true;
                });
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _choiceDropdown({
    required String label,
    required List<VoiceChoice> choices,
    required String value,
    required ValueChanged<VoiceChoice> onChanged,
  }) {
    final colors = LauncherTheme.of(context).colors;
    final selected = choices.where((item) => item.id == value);
    final selectedValue = selected.isEmpty ? null : selected.first;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Label(label),
        const SizedBox(height: 6),
        Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: colors.fieldBg,
            border: Border.all(color: colors.fieldBorder),
            borderRadius: BorderRadius.circular(8),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<VoiceChoice>(
              value: selectedValue,
              isExpanded: true,
              hint: Text(value, style: TextStyle(color: colors.text)),
              dropdownColor: colors.popupBg,
              icon: Icon(Icons.keyboard_arrow_down, color: colors.muted),
              style: TextStyle(color: colors.text),
              items: choices
                  .map(
                    (item) => DropdownMenuItem<VoiceChoice>(
                      value: item,
                      child: Text(item.name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(growable: false),
              onChanged: (item) {
                if (item != null) onChanged(item);
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _responsiveFields(List<Widget> children) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 620) {
          return Column(
            children: <Widget>[
              for (var index = 0; index < children.length; index++) ...<Widget>[
                children[index],
                if (index != children.length - 1) const SizedBox(height: 12),
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (var index = 0; index < children.length; index++) ...<Widget>[
              Expanded(child: children[index]),
              if (index != children.length - 1) const SizedBox(width: 12),
            ],
          ],
        );
      },
    );
  }

  Widget _labeled(String label, Widget child) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Label(label),
        const SizedBox(height: 6),
        child,
      ],
    );
  }

  void _markDirty() {
    if (!_dirty) setState(() => _dirty = true);
  }

  static String _formatNumber(double value) =>
      value == value.roundToDouble() ? '${value.toInt()}' : '$value';
}
