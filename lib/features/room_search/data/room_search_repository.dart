import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import 'room_search.dart';

abstract interface class RoomSearchRepository {
  /// Phòng còn trống, theo thứ tự máy chủ trả: cơ sở rồi phòng.
  Future<List<AvailableRoom>> search(RoomSearchQuery query);
}

class HttpRoomSearchRepository implements RoomSearchRepository {
  const HttpRoomSearchRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<AvailableRoom>> search(RoomSearchQuery query) async {
    final facilityId = query.facilityId;
    final body = JsonObject.of(
      await _api.get(
        '/api/availability',
        query: {
          'checkInAt': query.checkInAt.toUtc().toIso8601String(),
          'checkOutAt': query.checkOutAt.toUtc().toIso8601String(),
          'guestCount': '${query.guestCount}',
          if (facilityId != null) 'facilityId': '$facilityId',
        },
      ),
    );
    return readJsonList(body.required<Object>('rooms'), AvailableRoom.fromJson);
  }
}
