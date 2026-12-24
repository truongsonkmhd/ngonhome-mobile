import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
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

  /// Khoá phòng từ [startsAt] tới trước [endsAt].
  Future<RoomLock> lock({
    required int roomId,
    required DateTime startsAt,
    required DateTime endsAt,
    required RoomLockKind kind,
    required String note,
    required String idempotencyKey,
  });

  /// Khoá đã được gỡ từ trước thì cũng coi là xong.
  Future<void> unlock(int lockId, {required String idempotencyKey});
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

  @override
  Future<RoomLock> lock({
    required int roomId,
    required DateTime startsAt,
    required DateTime endsAt,
    required RoomLockKind kind,
    required String note,
    required String idempotencyKey,
  }) async {
    final reply = JsonObject.of(
      await _api.post(
        '/api/room-locks',
        body: {
          'roomIds': [roomId],
          'startsAt': startsAt.toUtc().toIso8601String(),
          'endsAt': endsAt.toUtc().toIso8601String(),
          'kind': kind.wire,
          'note': note.isEmpty ? null : note,
        },
        idempotencyKey: idempotencyKey,
      ),
    );
    final locks = readJsonList(
      reply.required<Object>('items'),
      RoomLock.fromJson,
    );
    return switch (locks) {
      [final lock] when lock.roomId == roomId => lock,
      _ => throw const ApiException.badResponse(),
    };
  }

  @override
  Future<void> unlock(int lockId, {required String idempotencyKey}) =>
      _api.delete('/api/room-locks/$lockId', idempotencyKey: idempotencyKey);
}
