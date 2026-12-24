import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';
import '../../orders/data/order.dart';
import 'room_calendar.dart';

abstract interface class RoomCalendarRepository {
  /// Lịch của ngày Việt Nam [date], [facilityId] null là mọi cơ sở.
  Future<RoomCalendar> day(
    DateTime date,
    OrderAccess access, {
    int? facilityId,
  });
}

class HttpRoomCalendarRepository implements RoomCalendarRepository {
  const HttpRoomCalendarRepository(this._api);

  final ApiClient _api;

  @override
  Future<RoomCalendar> day(
    DateTime date,
    OrderAccess access, {
    int? facilityId,
  }) async => RoomCalendar.fromJson(
    JsonObject.of(
      await _api.get(
        '/api/room-calendar',
        query: {
          'from': isoDate(date),
          'days': '1',
          if (facilityId != null) 'facilityId': '$facilityId',
        },
      ),
    ),
    access,
  );
}
