import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/launcher_controller.dart';
import '../../app/launcher_theme.dart';
import '../../data/config/launcher_ui_config.dart';
import '../../data/config/settings_schema.dart';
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
  final TextEditingController _accentColor = TextEditingController();
  final TextEditingController _tintColor = TextEditingController();
  final TextEditingController _textColor = TextEditingController();
  final Map<String, TextEditingController> _fieldControllers =
      <String, TextEditingController>{};
  final Map<String, dynamic> _fieldValues = <String, dynamic>{};

  Map<String, dynamic> _config = <String, dynamic>{};
  Map<String, dynamic> _settings = <String, dynamic>{};
  List<String> _providers = <String>[];
  LauncherSettingsSchema? _schema;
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
    _accentColor.dispose();
    _tintColor.dispose();
    _textColor.dispose();
    for (final controller in _fieldControllers.values) {
      controller.dispose();
    }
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
      if (_schema == null) {
        final raw = await rootBundle.loadString(
          'assets/config/windows-settings.json',
        );
        _schema = LauncherSettingsSchema.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      }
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
      final provider = _provider.text.trim();
      _fill(_temperature, _read('$provider.temperature'));
      _fill(_maxTokens, _read('$provider.maxTokens', fallback: '700'));
      _fill(_frequencyPenalty, _read('$provider.frequencyPenalty'));
      _fill(_presencePenalty, _read('$provider.presencePenalty'));
      _fill(
        _requestTimeout,
        _read('$provider.timeoutMs', fallback: '60000'),
      );
      _fill(_adminMinutes, _read('admin.minutes', fallback: '30'));
      _thinking = _read('thinking') == 'true';
      final secrets = configResult['secrets'];
      _adminConfigured = secrets is Map && secrets['admin.spell'] == true;
      _appearance = c.config;
      _fill(_accentColor, _appearance.accentColor);
      _fill(_tintColor, _appearance.tintColor);
      _fill(_textColor, _appearance.textColor);
      _loadFieldValues();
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

  void _loadFieldValues() {
    final schema = _schema;
    if (schema == null) return;
    for (final group in schema.groups) {
      for (final field in group.fields) {
        if (group.id == 'api.chat') continue;
        final value = _readField(field);
        _fieldValues[field.path] = value;
        if (_isTextLike(field)) {
          final controller = _controllerFor(field);
          final text = value == null ? '' : '$value';
          if (controller.text != text) controller.text = text;
        }
      }
    }
  }

  bool _isTextLike(SettingsFieldSpec field) => const <String>{
        'text',
        'secret',
        'multiline',
        'file',
        'color',
        'num',
        'selectnum',
      }.contains(field.kind);

  Object? _readField(SettingsFieldSpec field) {
    final path = field.readPath;
    switch (field.interfaceKind) {
      case 'settings':
        return _valueAt(_settings, path);
      case 'launcher-json':
        return _valueAt(c.config.toJson(), path);
      default:
        final configPath = path.startsWith('config.')
            ? path.substring('config.'.length)
            : path;
        return _valueAt(_config, configPath);
    }
  }

  TextEditingController _controllerFor(SettingsFieldSpec field) {
    return _fieldControllers.putIfAbsent(
      field.path,
      () => TextEditingController(),
    );
  }

  dynamic _currentFieldValue(SettingsFieldSpec field) {
    if (_isTextLike(field)) {
      final text = _controllerFor(field).text.trim();
      if (field.numeric) return num.tryParse(text);
      return text;
    }
    return _fieldValues[field.path];
  }

  Future<void> _saveGroup(SettingsGroupSpec group) async {
    if (_busy) return;
    setState(() => _busy = true);
    final settingsBody = <String, dynamic>{};
    final patch = <String, dynamic>{};
    for (final field in group.fields) {
      final value = _currentFieldValue(field);
      if (value == null) continue;
      if (value is String && value.isEmpty && field.kind == 'secret') continue;
      switch (field.interfaceKind) {
        case 'settings':
          settingsBody[field.requestPath] = value;
        case 'config-patch':
          final requestPath = field.requestPath.startsWith('patch.')
              ? field.requestPath.substring('patch.'.length)
              : field.requestPath;
          _setPath(patch, requestPath, value);
        case 'launcher-json':
          break;
      }
    }
    try {
      if (settingsBody.isNotEmpty) {
        await c.api.saveSettings(settingsBody);
      }
      if (patch.isNotEmpty) {
        await c.api.patchConfig(patch);
      }
      await _load();
      if (!mounted) return;
      setState(() => _status = '${group.title}设置已保存。');
    } catch (error) {
      if (!mounted) return;
      setState(() => _status = '${group.title}保存失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _setPath(Map<String, dynamic> root, String path, dynamic value) {
    final parts = path.split('.');
    Map<String, dynamic> current = root;
    for (var index = 0; index < parts.length - 1; index++) {
      final next = current[parts[index]];
      if (next is Map<String, dynamic>) {
        current = next;
      } else {
        final child = <String, dynamic>{};
        current[parts[index]] = child;
        current = child;
      }
    }
    current[parts.last] = value;
  }

  Future<void> _saveChat() async {
    if (_busy) return;
    setState(() => _busy = true);
    final body = <String, dynamic>{
      'provider': _provider.text.trim(),
      'baseUrl': _baseUrl.text.trim(),
      'model': _model.text.trim(),
      'thinking': _thinking,
      'mock': false,
    };
    final key = _apiKey.text.trim();
    if (key.isNotEmpty) body['apiKey'] = key;
    final provider = _provider.text.trim();
    final patch = <String, dynamic>{};
    final values = <String, num?>{
      '$provider.temperature': _number(_temperature),
      '$provider.maxTokens': _number(_maxTokens),
      '$provider.frequencyPenalty': _number(_frequencyPenalty),
      '$provider.presencePenalty': _number(_presencePenalty),
      '$provider.timeoutMs': _number(_requestTimeout),
    };
    for (final entry in values.entries) {
      if (entry.value != null) patch[entry.key] = entry.value;
    }
    try {
      await c.api.saveSettings(body);
      if (patch.isNotEmpty) await c.api.patchConfig(patch);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'API 接入设置已保存。';
        _apiKey.clear();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = 'API 接入保存失败：$error';
      });
    }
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

  Future<void> _testCurrentService() async {
    if (_busy) return;
    if (_tab == 2) {
      await showAppDialog(
        context,
        title: '语音识别测试',
        body: '语音服务测试需要先保存配置，并提供一段不超过 2 MiB 的 WAV 音频。'
            '当前 Flutter 页面已接入接口入口，录音和音频选择会在语音发送页统一完成。',
        confirm: '知道了',
      );
      return;
    }
    setState(() {
      _busy = true;
      _status = _tab == 1 ? '正在测试视觉模型…' : '正在测试搜索服务…';
    });
    try {
      final result = _tab == 1
          ? await c.api.testVision(<String, dynamic>{})
          : await c.api.testService(
              'deepseek',
              <String, dynamic>{'provider': 'deepseek'},
            );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status =
            '${result['message'] ?? result['detail'] ?? result['result'] ?? '测试通过。'}';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _status = '测试失败：$error';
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
    _appearance = _appearance.copyWith(
      accentColor: _accentColor.text.trim(),
      tintColor: _tintColor.text.trim(),
      textColor: _textColor.text.trim(),
    );
    await c.updateConfig(_appearance, message: '外观设置已保存');
    if (!mounted) return;
    setState(() => _status = '外观设置已保存。');
  }

  Future<void> _pickBackdrop() async {
    const typeGroup = XTypeGroup(
      label: '背景图片',
      extensions: <String>['png', 'jpg', 'jpeg', 'bmp'],
    );
    final file = await openFile(
      acceptedTypeGroups: const <XTypeGroup>[typeGroup],
    );
    if (file == null || !mounted) return;
    setState(() {
      _appearance = _appearance.copyWith(backdrop: file.path);
    });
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
    final group = _apiGroup(_tab);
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
                onPressed: _busy
                    ? null
                    : _tab == 0
                        ? _saveChat
                        : group == null
                            ? null
                            : () => _saveGroup(group),
              ),
              LauncherButton(
                _tab == 1
                    ? '测试视觉'
                    : _tab == 2
                        ? '测试语音'
                        : _tab == 3
                            ? '测试搜索'
                            : '测试连接',
                icon: Icons.network_check,
                onPressed: _busy
                    ? null
                    : _tab == 0
                        ? _testConnection
                        : _testCurrentService,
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
    final group = _apiGroup(_tab);
    if (group == null) {
      return const Small('字段表尚未加载。');
    }
    return _genericGroup(group);
  }

  SettingsGroupSpec? _apiGroup(int index) {
    final id = switch (index) {
      0 => 'api.chat',
      1 => 'api.vision',
      2 => 'api.voice',
      3 => 'api.search',
      _ => '',
    };
    return _schema?.group(id);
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
    final groups =
        _schema?.groupsInSection('advanced') ?? const <SettingsGroupSpec>[];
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
              for (var i = 0; i < groups.length; i++)
                LauncherChip(
                  label: groups[i].title,
                  selected: _advancedTab == i,
                  onTap: () => setState(
                    () => _advancedTab = _advancedTab == i ? -1 : i,
                  ),
                ),
            ],
          ),
          if (_advancedTab >= 0) ...<Widget>[
            const SizedBox(height: 12),
            if (_advancedTab >= groups.length)
              const Small('字段表尚未加载。')
            else ...<Widget>[
              _genericGroup(groups[_advancedTab]),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: LauncherButton(
                  '保存${groups[_advancedTab].title}',
                  icon: Icons.save_outlined,
                  onPressed:
                      _busy ? null : () => _saveGroup(groups[_advancedTab]),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _genericGroup(SettingsGroupSpec group) {
    final colors = LauncherTheme.of(context).colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (group.note.isNotEmpty) ...<Widget>[
          Small(group.note),
          const SizedBox(height: 10),
        ],
        for (final field in group.fields)
          if (_fieldVisible(group, field)) ...<Widget>[
            _genericField(field),
            const SizedBox(height: 10),
          ],
        if (group.fields.isEmpty)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colors.fieldBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colors.line),
            ),
            child: const Small('这一组没有可编辑字段。'),
          ),
      ],
    );
  }

  bool _fieldVisible(SettingsGroupSpec group, SettingsFieldSpec field) {
    if (group.id == 'api.voice' &&
        const <String>{
          'voice.apiKey',
          'voice.baseUrl',
          'voice.model',
        }.contains(field.path)) {
      return _stringValue('voice.provider') != 'follow';
    }
    return true;
  }

  String _stringValue(String path) {
    final draft = _fieldValues[path];
    if (draft != null) return '$draft';
    final settings = _valueAt(_settings, path);
    if (settings != null) return '$settings';
    return _read(path);
  }

  Widget _genericField(SettingsFieldSpec field) {
    final colors = LauncherTheme.of(context).colors;
    if (field.kind == 'bool') {
      return FieldRow(
        label: field.label,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            LauncherCheckbox(
              value: _fieldValues[field.path] == true,
              onChanged: (value) {
                setState(() => _fieldValues[field.path] = value);
              },
              label: field.hint.isEmpty ? field.label : field.hint,
            ),
          ],
        ),
      );
    }
    if (field.options.isNotEmpty) {
      final current = '${_fieldValues[field.path] ?? ''}';
      final option = field.options.where((item) => item.value == current);
      final label = option.isEmpty ? current : option.first.label;
      return FieldRow(
        label: field.label,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            LauncherCombo(
              value: label,
              items: field.options.map((item) => item.label).toList(),
              onChanged: (selected) {
                if (selected == null) return;
                final picked = field.options
                    .where((item) => item.label == selected)
                    .firstOrNull;
                setState(() {
                  _fieldValues[field.path] = picked?.value ?? selected;
                });
              },
            ),
            if (field.hint.isNotEmpty) ...<Widget>[
              const SizedBox(height: 4),
              Small(field.hint),
            ],
          ],
        ),
      );
    }
    if (field.kind == 'slider') {
      final min = (field.min ?? 0).toDouble();
      final max = (field.max ?? 100).toDouble();
      final raw = _fieldValues[field.path];
      final value = raw is num ? raw.toDouble().clamp(min, max) : min;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: <Widget>[
            SizedBox(width: 118, child: Label(field.label)),
            Expanded(
              child: Slider(
                value: value,
                min: min,
                max: max,
                divisions: max > min ? (max - min).round() : null,
                activeColor: colors.accent,
                inactiveColor: colors.surface3,
                onChanged: (next) {
                  setState(() {
                    _fieldValues[field.path] =
                        field.isInteger ? next.round() : next;
                  });
                },
              ),
            ),
            SizedBox(
              width: 74,
              child: Small(
                '${field.isInteger ? value.round() : value.toStringAsFixed(1)}${field.unit}',
                textAlign: TextAlign.right,
              ),
            ),
          ],
        ),
      );
    }
    final controller = _controllerFor(field);
    return FieldRow(
      label: field.label,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          LauncherField(
            controller: controller,
            hint: field.hint,
            obscure: field.kind == 'secret',
            maxLines: field.kind == 'multiline' ? 3 : 1,
            minLines: field.kind == 'multiline' ? 3 : null,
            keyboardType: field.numeric ? TextInputType.number : null,
          ),
          if (field.unit.isNotEmpty) ...<Widget>[
            const SizedBox(height: 3),
            Small(field.unit),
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
          if (c.activeTheme != null) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colors.fieldBg,
                border: Border.all(color: colors.line),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Icon(Icons.palette_outlined, size: 18, color: colors.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Small(
                      '当前主题：${c.activeTheme!.name} · '
                      '${c.activeThemePluginId}',
                      color: colors.text2,
                    ),
                  ),
                  Small('在插件市场启停', color: colors.muted),
                ],
              ),
            ),
          ],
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
          LayoutBuilder(
            builder: (context, constraints) {
              final hasBackdrop = _appearance.backdrop.isNotEmpty &&
                  File(_appearance.backdrop).existsSync();
              final preview = Container(
                width: 216,
                height: 116,
                decoration: BoxDecoration(
                  color: colors.surface3,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: colors.cardBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: hasBackdrop
                    ? Image.file(
                        File(_appearance.backdrop),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Center(
                            child:
                                Small('背景图无法读取', textAlign: TextAlign.center)),
                      )
                    : const Center(child: Small('未设置背景图')),
              );
              final details = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Small(
                    _appearance.backdrop.isEmpty
                        ? '支持 PNG、JPG、JPEG、BMP。'
                        : _appearance.backdrop,
                    maxLines: 2,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      LauncherButton(
                        '选择图片…',
                        icon: Icons.image_outlined,
                        onPressed: _busy ? null : _pickBackdrop,
                      ),
                      LauncherButton(
                        '清除背景',
                        icon: Icons.hide_image_outlined,
                        onPressed: _appearance.backdrop.isEmpty
                            ? null
                            : () => setState(
                                  () => _appearance = _appearance.copyWith(
                                    backdrop: '',
                                  ),
                                ),
                      ),
                    ],
                  ),
                ],
              );
              if (constraints.maxWidth < 560) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    preview,
                    const SizedBox(height: 10),
                    details,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  preview,
                  const SizedBox(width: 14),
                  Expanded(child: details),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          FieldRow(
            label: '背景填充',
            child: LauncherCombo(
              value: switch (_appearance.backdropFit) {
                'uniform' => '等比完整（留边）',
                'stretch' => '拉伸铺满',
                _ => '等比裁剪（铺满）',
              },
              items: const <String>[
                '等比裁剪（铺满）',
                '拉伸铺满',
                '等比完整（留边）',
              ],
              onChanged: (value) {
                final fit = switch (value) {
                  '等比裁剪（铺满）' => 'fill',
                  '等比完整（留边）' => 'uniform',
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
          const SizedBox(height: 4),
          LauncherCheckbox(
            value: _appearance.monet,
            onChanged: (value) => setState(
              () => _appearance = _appearance.copyWith(monet: value),
            ),
            label: '从背景图自动取色（莫奈）',
          ),
          LauncherCheckbox(
            value: _appearance.textHalo,
            onChanged: (value) => setState(
              () => _appearance = _appearance.copyWith(textHalo: value),
            ),
            label: '文字描边（有背景图时提高可读性）',
          ),
          const SizedBox(height: 8),
          _colorRow('主题色', _accentColor, colors.accent),
          _colorRow('遮罩色', _tintColor, colors.backdropTint),
          _colorRow('文字色', _textColor, colors.text),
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

  Widget _colorRow(
    String label,
    TextEditingController controller,
    Color fallback,
  ) {
    final color = launcherColorFromHex(controller.text, fallback: fallback);
    return Padding(
      padding: const EdgeInsets.only(top: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          SizedBox(width: 118, child: Label(label)),
          Container(
            width: 38,
            height: 32,
            margin: const EdgeInsets.only(right: 8),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: LauncherTheme.of(context).colors.cardBorder,
              ),
            ),
          ),
          Expanded(
            child: LauncherField(
              controller: controller,
              hint: '#RRGGBB',
              onChanged: (_) => setState(() {}),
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
