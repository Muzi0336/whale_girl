import 'launcher_api.dart';

/// Only the running kernel may import into its active store. Offline upgrades
/// use the maintenance runner and must never fall back to configuration writes.
class LegacyMemoryImport {
  LegacyMemoryImport(this.api);
  final LauncherApi api;

  Future<Map<String, dynamic>> inspect() async {
    final result = await api.get('/api/memory/import/status');
    _check(result);
    return result.data;
  }

  Future<Map<String, dynamic>> apply() async {
    final result = await api.post('/api/memory/import', <String, dynamic>{});
    _check(result);
    return result.data;
  }

  // Call only after the result has actually been presented to the user.
  Future<void> acknowledge() async {
    final result =
        await api.post('/api/memory/import/ack', <String, dynamic>{});
    _check(result);
  }

  void _check(LauncherApiResult result) {
    if (!result.ok) {
      throw LauncherApiException(result.error ?? '旧版记忆操作失败');
    }
  }
}
