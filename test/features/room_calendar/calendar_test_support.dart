import 'dart:async';
import 'dart:convert';

import 'package:ngonhome_mobile/core/api/json_read.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/room_calendar/data/room_calendar.dart';
import 'package:ngonhome_mobile/features/room_calendar/data/room_calendar_repository.dart';

/// Giờ Việt Nam của tháng 12/2026.
DateTime at(int day, int hour, [int minute = 0]) =>
    DateTime.utc(2026, 12, day, hour - 7, minute);

Map<String, Object?> roomJson(
  int id, {
  int facilityId = 1,
  bool suspended = false,
  String housekeeping = 'CLEAN',
}) => {
  'roomId': id,
  'roomCode': '$id',
  'facilityId': facilityId,
  'housekeepingStatus': housekeeping,
  'salesSuspended': suspended,
  'roomTypeName': 'Loại Mẫu',
};

Map<String, Object?> orderJson(
  int code,
  int roomId,
  DateTime checkIn,
  DateTime checkOut, {
  int facilityId = 1,
  String status = 'NEW',
  int? balance = 300000,
  bool overlapping = false,
  bool pastCheckout = false,
  bool unassigned = false,
}) => {
  'code': code,
  'roomId': roomId,
  'facilityId': facilityId,
  'status': status,
  'guestName': 'Khách Mẫu $code',
  'checkInAt': checkIn.toIso8601String(),
  'checkOutAt': checkOut.toIso8601String(),
  'balance': balance,
  'overlapping': overlapping,
  'bookingSourceId': 1,
  'bookingSourceName': 'Nguồn Mẫu',
  'guestCount': 2,
  'createdAt': '2026-12-01T00:00:00Z',
  'pastCheckout': pastCheckout,
  'unassigned': unassigned,
};

Map<String, Object?> lockJson(
  int id,
  int roomId,
  DateTime start,
  DateTime end, {
  String kind = 'MAINTENANCE',
  String? note,
}) => {
  'id': id,
  'roomId': roomId,
  'startsAt': start.toIso8601String(),
  'endsAt': end.toIso8601String(),
  'kind': kind,
  'note': note,
  'createdBy': 'user:nhanvien.mau',
  'createdAt': '2026-12-01T00:00:00Z',
};

/// Phản hồi của ngày [day], mặc định 23/12/2026.
Map<String, Object?> calendarJson({
  int day = 23,
  List<Map<String, Object?>>? rooms,
  List<Map<String, Object?>> orders = const [],
  List<Map<String, Object?>> locks = const [],
}) => {
  // Máy chủ trả kèm +07:00
  'from': '2026-12-${day}T00:00:00+07:00',
  'to': '2026-12-${day + 1}T00:00:00+07:00',
  'rooms': rooms ?? [roomJson(301)],
  'orders': orders,
  'locks': locks,
};

final fullAccess = OrderAccess.of({'money.view'});

RoomCalendar calendarOf(Map<String, Object?> json, [OrderAccess? access]) =>
    RoomCalendar.fromJson(
      JsonObject.of(jsonDecode(jsonEncode(json))),
      access ?? fullAccess,
    );

typedef LockCall = ({
  String key,
  int? unlockId,
  int? roomId,
  DateTime? startsAt,
  DateTime? endsAt,
  RoomLockKind? kind,
  String? note,
});

class FakeRoomCalendarRepository implements RoomCalendarRepository {
  final List<({DateTime date, int? facilityId})> calls = [];
  FutureOr<Map<String, Object?>> Function(DateTime date) onDay = (date) =>
      calendarJson(day: date.day);

  final List<LockCall> writes = [];

  /// Trả khoá vừa tạo; lệnh mở khoá thì bỏ qua kết quả.
  FutureOr<Map<String, Object?>?> Function(LockCall call) onWrite = (call) =>
      call.roomId == null
      ? null
      : lockJson(9, call.roomId!, call.startsAt!, call.endsAt!);

  @override
  Future<RoomLock> lock({
    required int roomId,
    required DateTime startsAt,
    required DateTime endsAt,
    required RoomLockKind kind,
    required String note,
    required String idempotencyKey,
  }) async {
    final call = (
      key: idempotencyKey,
      unlockId: null,
      roomId: roomId,
      startsAt: startsAt,
      endsAt: endsAt,
      kind: kind,
      note: note,
    );
    writes.add(call);
    return RoomLock.fromJson(JsonObject.of(await onWrite(call)));
  }

  @override
  Future<void> unlock(int lockId, {required String idempotencyKey}) async {
    final call = (
      key: idempotencyKey,
      unlockId: lockId,
      roomId: null,
      startsAt: null,
      endsAt: null,
      kind: null,
      note: null,
    );
    writes.add(call);
    await onWrite(call);
  }

  @override
  Future<RoomCalendar> day(
    DateTime date,
    OrderAccess access, {
    int? facilityId,
  }) async {
    calls.add((date: date, facilityId: facilityId));
    return calendarOf(await onDay(date), access);
  }
}
