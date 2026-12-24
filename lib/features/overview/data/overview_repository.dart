import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import 'overview.dart';

/// [facilityId] null là mọi cơ sở.
abstract interface class OverviewRepository {
  Future<Dashboard> dashboard({int? facilityId});
  Future<OpenAlerts> alerts({int? facilityId});
}

class HttpOverviewRepository implements OverviewRepository {
  const HttpOverviewRepository(this._api);

  final ApiClient _api;

  @override
  Future<Dashboard> dashboard({int? facilityId}) async =>
      Dashboard.fromJson(await _get('/api/dashboard', facilityId));

  @override
  Future<OpenAlerts> alerts({int? facilityId}) async =>
      OpenAlerts.fromJson(await _get('/api/alerts', facilityId));

  Future<JsonObject> _get(String path, int? facilityId) async => JsonObject.of(
    await _api.get(
      path,
      query: facilityId == null ? null : {'facilityId': '$facilityId'},
    ),
  );
}
