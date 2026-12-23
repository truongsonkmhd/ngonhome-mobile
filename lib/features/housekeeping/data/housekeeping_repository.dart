import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';
import 'housekeeping_room.dart';

abstract interface class HousekeepingRepository {
  /// Mọi phòng, kể cả phòng khoá ([HousekeepingRoom.salesSuspended]).
  Future<List<HousekeepingRoom>> rooms({int? facilityId});

  /// Gửi lại cùng một lệnh thì phải dùng lại đúng [idempotencyKey].
  Future<HousekeepingResult> setStatus({
    required int roomId,
    required HousekeepingStatus target,
    required String idempotencyKey,
  });
}

class HttpHousekeepingRepository implements HousekeepingRepository {
  const HttpHousekeepingRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<HousekeepingRoom>> rooms({int? facilityId}) async {
    final body = JsonObject.of(
      await _api.get(
        '/api/housekeeping/rooms',
        query: facilityId == null ? null : {'facilityId': '$facilityId'},
      ),
    );
    return readJsonList(
      body.required<Object>('items'),
      HousekeepingRoom.fromJson,
    );
  }

  @override
  Future<HousekeepingResult> setStatus({
    required int roomId,
    required HousekeepingStatus target,
    required String idempotencyKey,
  }) async {
    final result = HousekeepingResult.fromJson(
      await _api.put(
        '/api/rooms/$roomId/housekeeping-status',
        body: {'status': target.wire},
        idempotencyKey: idempotencyKey,
      ),
    );
    // Trả lời cho phòng khác hoặc đích khác: không chắc lệnh đã ghi đúng
    if (result.roomId != roomId || result.status != target) {
      throw const ApiException.badResponse();
    }
    return result;
  }
}
