import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Reads and writes the same config.json marker used by the old WPF launcher.
class DisclaimerAckStore {
  DisclaimerAckStore(this.rootDirectory);

  final String rootDirectory;

  String get configPath => p.join(rootDirectory, 'data', 'config.json');

  bool isAcknowledged(Map<String, dynamic> config, String documentHash) {
    final plugins = config['plugins'];
    if (plugins is! Map<String, dynamic>) return false;
    final disclaimer = plugins['disclaimer'];
    if (disclaimer is! Map<String, dynamic>) return false;
    return disclaimer['acknowledged'] == true &&
        disclaimer['documentHash'] == documentHash;
  }

  Future<bool> isLocallyAcknowledged(String documentHash) async {
    try {
      return isAcknowledged(await readLocalConfig(), documentHash);
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> readLocalConfig() async {
    final file = File(configPath);
    if (!await file.exists()) return <String, dynamic>{};
    final value = jsonDecode(await file.readAsString());
    return value is Map<String, dynamic> ? value : <String, dynamic>{};
  }

  Future<void> saveLocal(String documentHash) async {
    final config = await readLocalConfig();
    final plugins = config['plugins'] is Map<String, dynamic>
        ? config['plugins'] as Map<String, dynamic>
        : <String, dynamic>{};
    final disclaimer = plugins['disclaimer'] is Map<String, dynamic>
        ? plugins['disclaimer'] as Map<String, dynamic>
        : <String, dynamic>{};
    disclaimer['acknowledged'] = true;
    disclaimer['documentHash'] = documentHash;
    plugins['disclaimer'] = disclaimer;
    config['plugins'] = plugins;

    final file = File(configPath);
    await file.parent.create(recursive: true);
    final temporary =
        File('${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(config)}\n',
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temporary.rename(file.path);
  }
}
