import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/config/launcher_ui_config.dart';
import '../../ui/tokens/launcher_tokens.dart';
import '../../ui/widgets/launcher_widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final LauncherAppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const List<String> _tabs = <String>['聊天', '看图', '语音', '搜索'];
  static const List<String> _advancedTabs = <String>[
    '群聊',
    '微信',
    '联网',
    '服务',
  ];

  final TextEditingController _provider = TextEditingController();
  final TextEditingController _baseUrl = TextEditingController();
  final TextEditingController _model = TextEditingController();
  final TextEditingController _apiKey = TextEditingController();
  final TextEditingController _temperature = TextEditingController();
  final TextEditingController _maxTokens = TextEditingController();
  final TextEditingController _frequencyPenalty = TextEditingController();
  final TextEditingController _presencePenalty = TextEditingController();
  final TextEditingController _requestTimeout = TextEditingController();
  final TextEditingController _adminSpell = TextEditingController();
  final TextEditingController _adminMinutes = TextEditingController();

  Map<String, dynamic> _config = <String, dynamic>{};
  Map<String, dynamic> _settings = <String, dynamic>{};
  List<String> _providers = <String>[];
  LauncherUiConfig _appearance = const LauncherUiConfig();
  int _tab = 0;
  int _advancedTab = -1;
  bool _loading = true;
  bool _busy = false;
  bool _thinking = false;
  bool _adminConfigured = false;
  String _status = '正在读取设置…';

  LauncherAppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _appearance = c.config;
    _load();
  }

  @override
  void dispose() {
    _provider.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _apiKey.dispose();
    _temperature.dispose();
    _maxTokens.dispose();
    _frequencyPenalty.dispose();
    _presencePenalty.dispose();
    _requestTimeout.dispose();
    _adminSpell.dispose();
    _adminMinutes.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _status = '正在读取设置…';
      });
    }
    try {
      final configResult = await c.api.config();
      final settingsResult = await c.api.settings();
      final config = configResult['config'];
      _config = config is Map<String, dynamic>
          ? Map<String, dynamic>.from(config)
          : <String, dynamic>{};
      _settings = settingsResult;

      final providers = settingsResult['providers'];
      _providers = providers is Map
          ? providers.keys.map((key) => '$key').toList(growable: false)
          : <String>[];

      _fill(_provider, _read('provider'));
      _fill(_baseUrl, _read('baseUrl'));
      _fill(_model, _read('model'));
      _fill(_temperature, _read('temperature'));
      _fill(_maxTokens, _read('maxTokens', fallback: '700'));
      _fill(_frequencyPenalty, _read('frequencyPenalty'));
      _fill(_presencePenalty, _read('presencePenalty'));
      _fill(
        _requestTimeout,
        _read('requestTimeoutMs', fallback: '60000'),
      );
      _fill(_adminMinutes, _read('admin.minutes', fallback: '30'));
      _thinking = _read('thinking') == 'true';
      final secrets = configResult['secrets'];
      _adminConfigured = secrets is Map && secrets['admin.spell'] == true;
      _appearance = c.config;
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = '设置已读取。修改后点对应卡片里的保存按钮。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _status = '读取配置失败：$error';
      });
    }
  }

  String _read(String path, {String fallback = ''}) {
    final fromSettings = _valueAt(_settings, path);
    if (fromSettings != null && '$fromSettings'.isNotEmpty) {
      return '$fromSettings';
    }
    final fromConfig = _valueAt(_config, path);
    if (fromConfig != null && '$fromConfig'.isNotEmpty) {
      return '$fromConfig';
    }
    return fallback;
  }

  Object? _valueAt(Map<String, dynamic> root, String path) {
    Object? current = root;
    for (final part in path.split('.')) {
      if (current is Map && current.containsKey(part)) {
        current = current[part];
      } else {
        return null;
      }
    }
    return current;
  }

  void _fill(TextEditingController controller, String value) {
    if (controller.text != value) controller.text = value;
  }

  num? _number(TextEditingController controller) {
    final text = controller.text.trim();
    if (text.isEmpty) return null;
    return num.tryParse(text);
  }

  Future<void> _saveChat() async {
    if (_busy) return;
    setState(() => _busy = true);
    final patch = <String, dynamic>{
      'provider': _provider.text.trim(),
      'baseUrl': _baseUrl.text.trim(),
      'model': _model.text.trim(),
      'thinking': _thinking,
    };
    final key = _apiKey.text.trim();
    if (key.isNotEmpty) patch['apiKey'] = key;
    final values = <String, num?>{
      'temperature': _number(_temperature),
      'maxTokens': _number(_maxTokens),
      'frequencyPenalty': _number(_frequencyPenalty),
      'presencePenalty': _number(_presencePenalty),
      'requestTimeoutMs': _number(_requestTimeout),
    };
    for (final entry in values.entries) {
      if (entry.value != null) patch[entry.key] = entry.value;
    }
    final ok = await c.savePatch(patch, done: 'API 接入设置已保存');
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = ok ? 'API 接入设置已保存。' : c.statusText;
      if (ok) _apiKey.clear();
    });
  }

  Future<void> _testConnection() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = '正在测试模型连接…';
    });
    try {
      final result = await c.api.testSettings();
      if (!mounted) return;
      final message =
          '${result['message'] ?? result['detail'] ?? result['result'] ?? '连接测试通过。'}';
      setState(() {
        _busy = false;
        _status = message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '连接测试失败：$error';
      });
    }
  }

  Future<void> _saveAdmin() async {
    if (_busy) return;
    final spell = _adminSpell.text.trim();
    final minutes = _number(_adminMinutes)?.toInt() ?? 30;
    setState(() => _busy = true);
    final ok = await c.savePatch(
      <String, dynamic>{
        if (spell.isNotEmpty) 'admin.spell': spell,
        'admin.minutes': minutes,
      },
      done: '管理员魔咒已保存',
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = ok ? '管理员魔咒已保存。' : c.statusText;
      if (ok) {
        _adminSpell.clear();
        if (spell.isNotEmpty) _adminConfigured = true;
      }
    });
  }

  Future<void> _clearAdmin() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await c.api.clearSecrets(const <String>['admin.spell']);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _adminConfigured = false;
        _status = '管理员魔咒已清除。';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '清除失败：$error';
      });
    }
  }

  Future<void> _saveAppearance() async {
    await c.updateConfig(_appearance, message: '外观设置已保存');
    if (!mounted) return;
    setState(() => _status = '外观设置已保存。');
  }

  @override
  Widget build(BuildContext context) {
    final colors = LauncherTheme.of(context).colors;
    return PageScroll(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _apiCard(colors),
          const SizedBox(height: 14),
          _adminCard(colors),
          const SizedBox(height: 14),
          _advancedCard(colors),
          const SizedBox(height: 14),
          _appearanceCard(colors),
          const SizedBox(height: 10),
          LauncherCard(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            child: Row(
              children: <Widget>[
                if (_loading || _busy) ...<Widget>[
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: colors.accent,
                    ),
                  ),
                  const SizedBox(width: 9),
                ],
                Expanded(child: Small(_status, color: colors.muted)),
                LauncherButton(
                  '重新读取',
                  icon: Icons.refresh,
                  onPressed: _busy ? null : _load,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _apiCard(LauncherColors colors) {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('API 接入'),
          const SizedBox(height: 6),
          const Small(
            '聊天、看图、语音识别、搜索分页签。模型、接口地址和采样参数沿用现有配置，不创建新的配置格式。',
            maxLines: 3,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (var i = 0; i < _tabs.length; i++)
                LauncherChip(
                  label: _tabs[i],
                  selected: _tab == i,
                  onTap: () => setState(() => _tab = i),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_tab == 0) ..._chatFields() else _pendingTab(),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              LauncherButton(
                _busy ? '处理中…' : '保存 API 接入',
                kind: LauncherButtonKind.primary,
                icon: Icons.save_outlined,
                onPressed: _busy ? null : _saveChat,
              ),
              LauncherButton(
                '测试连接',
                icon: Icons.network_check,
                onPressed: _busy ? null : _testConnection,
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<Widget> _chatFields() {
    final providerItems = <String>{
      if (_provider.text.trim().isNotEmpty) _provider.text.trim(),
      ..._providers,
    }.toList(growable: false);
    return <Widget>[
      FieldRow(
        label: '模型服务',
        child: providerItems.isEmpty
            ? LauncherField(
                controller: _provider,
                hint: '例如 deepseek、qwen、custom',
              )
            : LauncherCombo(
                value: _provider.text,
                items: providerItems,
                onChanged: (value) {
                  if (value != null) _provider.text = value;
                },
              ),
      ),
      const SizedBox(height: 10),
      FieldRow(
        label: '接口地址',
        child: LauncherField(
          controller: _baseUrl,
          hint: 'https://api.example.com/v1',
        ),
      ),
      const SizedBox(height: 10),
      FieldRow(
        label: '模型名',
        child: LauncherField(
          controller: _model,
          hint: '选择或直接输入模型 ID',
        ),
      ),
      const SizedBox(height: 10),
      FieldRow(
        label: 'API Key',
        note: _apiKey.text.isEmpty ? '留空表示不修改已保存的 Key' : '只保存到本机配置',
        child: LauncherField(
          controller: _apiKey,
          hint: '输入新 Key 后保存',
          obscure: true,
        ),
      ),
      const SizedBox(height: 10),
      LauncherCheckbox(
        value: _thinking,
        onChanged: (value) => setState(() => _thinking = value),
        label: '启用深度思考（由当前模型服务支持情况决定）',
      ),
      const SizedBox(height: 12),
      const Label('采样'),
      const SizedBox(height: 8),
      LayoutBuilder(
        builder: (context, constraints) {
          final twoColumns = constraints.maxWidth >= 560;
          final fields = <Widget>[
            _compactField('温度', _temperature, '0.7'),
            _compactField('最多 token', _maxTokens, '700'),
            _compactField('频率惩罚', _frequencyPenalty, '0'),
            _compactField('在场惩罚', _presencePenalty, '0'),
            _compactField('请求超时(ms)', _requestTimeout, '60000'),
          ];
          if (!twoColumns) {
            return Column(
              children: <Widget>[
                for (var i = 0; i < fields.length; i++) ...<Widget>[
                  fields[i],
                  if (i != fields.length - 1) const SizedBox(height: 10),
                ],
              ],
            );
          }
          return Wrap(
            spacing: 18,
            runSpacing: 10,
            children: <Widget>[
              for (final field in fields)
                SizedBox(width: (constraints.maxWidth - 18) / 2, child: field),
            ],
          );
        },
      ),
    ];
  }

  Widget _compactField(
    String label,
    TextEditingController controller,
    String hint,
  ) {
    return LauncherField(label: label, controller: controller, hint: hint);
  }

  Widget _pendingTab() {
    return LauncherCard(
      radius: 10,
      color: LauncherTheme.of(context).colors.fieldBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const ValueText('页面结构已就位'),
          const SizedBox(height: 5),
          Small('${_tabs[_tab]}配置将在下一阶段按 WPF 动态字段逐项迁移。'),
        ],
      ),
    );
  }

  Widget _adminCard(LauncherColors colors) {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('管理员魔咒'),
          const SizedBox(height: 6),
          const Small(
            '主人在微信私聊发送魔咒后，可在同一私聊发送管理命令。口令只显示是否已设置。',
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Icon(
                _adminConfigured
                    ? Icons.check_circle_outline
                    : Icons.info_outline,
                size: 16,
                color: _adminConfigured ? colors.ok : colors.muted,
              ),
              const SizedBox(width: 7),
              Small(_adminConfigured ? '已设置管理员魔咒' : '未设置管理员魔咒'),
            ],
          ),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, constraints) {
              final spell = LauncherField(
                label: '管理员口令',
                controller: _adminSpell,
                hint: _adminConfigured ? '输入新口令可替换' : '设置后只显示是否已设置',
                obscure: true,
              );
              final minutes = LauncherField(
                label: '有效期（分钟）',
                controller: _adminMinutes,
                hint: '30',
                keyboardType: TextInputType.number,
              );
              if (constraints.maxWidth < 560) {
                return Column(
                  children: <Widget>[
                    spell,
                    const SizedBox(height: 10),
                    minutes,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  Expanded(flex: 3, child: spell),
                  const SizedBox(width: 12),
                  SizedBox(width: 170, child: minutes),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              LauncherButton(
                '保存魔咒',
                onPressed: _busy ? null : _saveAdmin,
              ),
              LauncherButton(
                '清除魔咒',
                danger: true,
                onPressed: _busy ? null : _clearAdmin,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _advancedCard(LauncherColors colors) {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('高级模式'),
          const SizedBox(height: 6),
          const Small('群聊、微信数据与管道、联网与链接、服务端口。点页签展开对应分组。'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              for (var i = 0; i < _advancedTabs.length; i++)
                LauncherChip(
                  label: _advancedTabs[i],
                  selected: _advancedTab == i,
                  onTap: () => setState(
                    () => _advancedTab = _advancedTab == i ? -1 : i,
                  ),
                ),
            ],
          ),
          if (_advancedTab >= 0) ...<Widget>[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.fieldBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.line),
              ),
              child: Small(
                '${_advancedTabs[_advancedTab]}字段表已预留。下一阶段会直接读取 '
                'linux/rust/resources/windows-settings.json 并按 WPF 顺序生成表单。',
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _appearanceCard(LauncherColors colors) {
    return LauncherCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const H2('外观'),
          const SizedBox(height: 6),
          const Small(
            '只影响启动器界面。背景图、模糊和透明度继续写入现有 launcher-ui.json。',
          ),
          const SizedBox(height: 12),
          LauncherCheckbox(
            value: _appearance.isDark,
            onChanged: (value) => setState(
              () => _appearance = _appearance.copyWith(
                theme: value ? 'dark' : 'light',
              ),
            ),
            label: '深色模式（关闭后使用浅色）',
          ),
          const SizedBox(height: 10),
          FieldRow(
            label: '背景填充',
            child: LauncherCombo(
              value: switch (_appearance.backdropFit) {
                'contain' => '等比完整（留边）',
                'cover' => '等比裁剪（铺满）',
                _ => '拉伸铺满',
              },
              items: const <String>[
                '等比裁剪（铺满）',
                '拉伸铺满',
                '等比完整（留边）',
              ],
              onChanged: (value) {
                final fit = switch (value) {
                  '等比裁剪（铺满）' => 'cover',
                  '等比完整（留边）' => 'contain',
                  _ => 'fill',
                };
                setState(
                  () => _appearance = _appearance.copyWith(backdropFit: fit),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          _sliderRow(
            colors,
            label: '背景模糊',
            value: _appearance.backdropBlur,
            min: 0,
            max: 60,
            text: '${_appearance.backdropBlur.round()} px',
            onChanged: (value) => setState(
              () => _appearance = _appearance.copyWith(backdropBlur: value),
            ),
          ),
          _sliderRow(
            colors,
            label: '背景透明度',
            value: (1 - _appearance.backdropOpacity) * 100,
            min: 0,
            max: 100,
            text: '${((1 - _appearance.backdropOpacity) * 100).round()}%',
            onChanged: (value) => setState(
              () => _appearance = _appearance.copyWith(
                backdropOpacity: 1 - value / 100,
              ),
            ),
          ),
          _sliderRow(
            colors,
            label: '面板不透明度',
            value: _appearance.surfaceOpacity * 100,
            min: 0,
            max: 100,
            text: '${(_appearance.surfaceOpacity * 100).round()}%',
            onChanged: (value) => setState(
              () => _appearance = _appearance.copyWith(
                surfaceOpacity: value / 100,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: LauncherButton(
              '保存外观',
              icon: Icons.palette_outlined,
              onPressed: _busy ? null : _saveAppearance,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderRow(
    LauncherColors colors, {
    required String label,
    required double value,
    required double min,
    required double max,
    required String text,
    required ValueChanged<double> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: <Widget>[
          SizedBox(width: 118, child: Label(label)),
          Expanded(
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              activeColor: colors.accent,
              inactiveColor: colors.surface3,
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 52,
            child: Small(text, textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}
