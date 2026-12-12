import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

class LauncherAnnouncement {
  const LauncherAnnouncement(
      {required this.title, required this.body, this.level = 'info'});
  final String title;
  final String body;
  final String level;
}

/// Static announcement feed with an offline cache; it never depends on the kernel.
class LauncherAnnouncements {
  LauncherAnnouncements(this.dataDirectory);
  final String dataDirectory;

  static const _sources = <String>[
    'https://raw.githubusercontent.com/whalegirl12/whale_girl/main/website/content/announcements.json',
    'https://cdn.jsdelivr.net/gh/whalegirl12/whale_girl@main/website/content/announcements.json',
    'https://wgirl.zyyc.cc/content/announcements.json',
  ];

  Future<List<LauncherAnnouncement>> load(
      {Duration timeout = const Duration(seconds: 4)}) async {
    final cacheFile = File(p.join(dataDirectory, 'announcements-cache.json'));
    final localFile = File(p.join(dataDirectory, 'announcements.json'));
    String? cached;
    var localOverride = false;
    try {
      if (await localFile.exists()) {
        cached = await localFile.readAsString();
        localOverride = true;
      }
      if (cached == null && await cacheFile.exists()) {
        cached = await cacheFile.readAsString();
        final info = await cacheFile.stat();
        if (DateTime.now().difference(info.modified) <
            const Duration(hours: 6)) {
          return _parse(cached);
        }
      }
    } catch (_) {}
    if (localOverride && cached != null) return _parse(cached);

    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final downloads = await Future.wait(
        _sources.map((source) => _download(client, source, timeout)),
        eagerError: false,
      ).timeout(timeout + const Duration(milliseconds: 250));
      for (final raw in downloads.whereType<String>()) {
        final parsed = _parse(raw);
        if (parsed.isEmpty && !_validFeed(raw)) continue;
        try {
          await cacheFile.parent.create(recursive: true);
          await cacheFile.writeAsString(raw, flush: true);
        } catch (_) {
          // An unwritable cache must not hide a successfully fetched notice.
        }
        return parsed;
      }
    } catch (_) {
      // Use cache below when every mirror is unavailable or slow.
    } finally {
      client.close(force: true);
    }
    return cached == null ? const <LauncherAnnouncement>[] : _parse(cached);
  }

  Future<String?> _download(
      HttpClient client, String source, Duration timeout) async {
    try {
      final request = await client.getUrl(Uri.parse(source)).timeout(timeout);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) return null;
      final raw = await utf8.decodeStream(response).timeout(timeout);
      return _validFeed(raw) ? raw : null;
    } catch (_) {
      return null;
    }
  }

  bool _validFeed(String raw) {
    try {
      final value = jsonDecode(raw);
      return value is Map<String, dynamic> &&
          value['manifest_version'] is int &&
          value['announcements'] is List;
    } catch (_) {
      return false;
    }
  }

  List<LauncherAnnouncement> _parse(String raw) {
    try {
      final value = jsonDecode(raw);
      if (value is! Map<String, dynamic> || value['announcements'] is! List) {
        return const [];
      }
      return (value['announcements'] as List)
          .whereType<Map<String, dynamic>>()
          .map((item) {
            final title = '${item['title'] ?? ''}'.trim();
            final body = '${item['body'] ?? ''}'.trim();
            return LauncherAnnouncement(
                title: title, body: body, level: '${item['level'] ?? 'info'}');
          })
          .where((item) => item.title.isNotEmpty || item.body.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }
}
