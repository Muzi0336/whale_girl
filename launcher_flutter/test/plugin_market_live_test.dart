import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whale_launcher/data/plugins/plugin_market_service.dart';

void main() {
  test(
    'loads the live WG-plugins v5 catalog',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'whale-plugin-live-',
      );
      final service = PluginMarketService(rootDirectory: directory.path);
      try {
        final entries = await service.catalog(force: true);
        expect(entries, isNotEmpty);
        expect(entries.every((entry) => entry.level >= 0), isTrue);
        final smallest = entries.reduce(
          (left, right) =>
              left.packageBytes <= right.packageBytes ? left : right,
        );
        final bundle = await service.downloadPackage(smallest);
        expect(bundle.manifest.id, smallest.id);
        expect(bundle.archiveBytes, isNotEmpty);
        await service.install(bundle);
        final installed = await service.listInstalled();
        expect(installed.map((item) => item.id), contains(smallest.id));
      } finally {
        service.close();
        if (await directory.exists()) await directory.delete(recursive: true);
      }
    },
    skip: Platform.environment['WHALE_LIVE_MARKET'] != '1',
  );
}
