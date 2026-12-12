import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:whale_launcher/platform/disclaimer_ack_store.dart';

void main() {
  test('uses the old WPF config.json disclaimer marker', () async {
    final root = await Directory.systemTemp.createTemp('whale-disclaimer-');
    addTearDown(() => root.delete(recursive: true));
    final data = Directory(p.join(root.path, 'data'));
    await data.create();
    final config = File(p.join(data.path, 'config.json'));
    await config.writeAsString(
      jsonEncode(<String, dynamic>{
        'features': <String, dynamic>{'plugins': true},
        'plugins': <String, dynamic>{
          'disclaimer': <String, dynamic>{
            'acknowledged': true,
            'documentHash': 'old-doc-hash',
          },
        },
      }),
    );
    final store = DisclaimerAckStore(root.path);

    expect(
      store.isAcknowledged(await store.readLocalConfig(), 'old-doc-hash'),
      isTrue,
    );
    expect(
      store.isAcknowledged(await store.readLocalConfig(), 'new-doc-hash'),
      isFalse,
    );
  });

  test('writes the marker without dropping existing config keys', () async {
    final root = await Directory.systemTemp.createTemp('whale-disclaimer-');
    addTearDown(() => root.delete(recursive: true));
    final data = Directory(p.join(root.path, 'data'));
    await data.create();
    final config = File(p.join(data.path, 'config.json'));
    await config.writeAsString(
      jsonEncode(<String, dynamic>{
        'features': <String, dynamic>{'plugins': true},
        'plugins': <String, dynamic>{'other': 'keep-me'},
      }),
    );
    final store = DisclaimerAckStore(root.path);

    await store.saveLocal('new-doc-hash');
    final saved =
        jsonDecode(await config.readAsString()) as Map<String, dynamic>;
    final plugins = saved['plugins'] as Map<String, dynamic>;
    final disclaimer = plugins['disclaimer'] as Map<String, dynamic>;

    expect(saved['features'], isA<Map<String, dynamic>>());
    expect(plugins['other'], 'keep-me');
    expect(disclaimer['acknowledged'], isTrue);
    expect(disclaimer['documentHash'], 'new-doc-hash');
  });
}
