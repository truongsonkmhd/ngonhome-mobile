import '../../../core/api/json_read.dart';
import '../../orders/data/order.dart';

/// Phòng bán được của cơ sở đang dùng.
class CalendarRoom {
  const CalendarRoom({
    required this.id,
    required this.code,
    required this.facilityId,
    required this.housekeepingStatus,
    this.salesSuspended = false,
    this.typeName,
  });

  factory CalendarRoom.fromJson(JsonObject o) => CalendarRoom(
    id: o.required<int>('roomId'),
    code: o.required<String>('roomCode'),
    facilityId: o.required<int>('facilityId'),
    housekeepingStatus: o.required<String>('housekeepingStatus'),
    salesSuspended: o.required<bool>('salesSuspended'),
    typeName: o.optional<String>('roomTypeName'),
  );

  final int id;
  final String code;
  final int facilityId;

  /// CLEAN, DIRTY, hoặc mã mới app chưa biết.
  final String housekeepingStatus;
  final bool salesSuspended;
  final String? typeName;
}

/// Đơn trên lịch. Máy chủ không trả số điện thoại ở đây.
class CalendarOrder {
  const CalendarOrder({
    required this.code,
    required this.roomId,
    required this.facilityId,
    required this.statusCode,
    required this.guestName,
    required this.checkInAt,
    required this.checkOutAt,
    this.balance,
    this.overlapping = false,
    this.pastCheckout = false,
    this.unassigned = false,
  });

  factory CalendarOrder.fromJson(JsonObject o, OrderAccess access) =>
      CalendarOrder(
        code: o.required<int>('code'),
        roomId: o.required<int>('roomId'),
        facilityId: o.required<int>('facilityId'),
        statusCode: o.required<String>('status'),
        guestName: o.optional<String>('guestName') ?? '',
        checkInAt: o.requiredInstant('checkInAt'),
        checkOutAt: o.requiredInstant('checkOutAt'),
        balance: access.money ? o.optional<int>('balance') : null,
        overlapping: o.optional<bool>('overlapping') ?? false,
        pastCheckout: o.optional<bool>('pastCheckout') ?? false,
        unassigned: o.optional<bool>('unassigned') ?? false,
      );

  final int code;

  /// Đơn [unassigned] thì đây là phòng cuối cùng của đơn, đơn không giữ phòng.
  final int roomId;
  final int facilityId;
  final String statusCode;
  final String guestName;
  final DateTime checkInAt;
  final DateTime checkOutAt;

  /// Null khi thiếu quyền xem tiền.
  final int? balance;

  /// Máy chủ thấy chồng giờ với đơn khác, đã tính giờ dọn.
  final bool overlapping;

  /// Đơn nhập từ GoHost còn ghi đang ở dù ngày trả đã qua từ lúc nhập.
  final bool pastCheckout;

  /// Đang ở "Phòng chưa xếp".
  final bool unassigned;

  OrderStatus? get status => OrderStatus.fromWire(statusCode);
}

/// Loại khoá tạo được.
enum RoomLockKind {
  maintenance('MAINTENANCE', 'Sửa phòng'),
  guestHold('GUEST_HOLD', 'Khách đặt'),
  other('OTHER', 'Khác');

  const RoomLockKind(this.wire, this.label);

  final String wire;
  final String label;
}

/// Khoảng khoá phòng, không tính lúc [endsAt].
class RoomLock {
  const RoomLock({
    required this.id,
    required this.roomId,
    required this.startsAt,
    required this.endsAt,
    required this.kind,
    this.note,
    this.createdBy,
  });

  factory RoomLock.fromJson(JsonObject o) => RoomLock(
    id: o.required<int>('id'),
    roomId: o.required<int>('roomId'),
    startsAt: o.requiredInstant('startsAt'),
    endsAt: o.requiredInstant('endsAt'),
    kind: o.required<String>('kind'),
    note: o.optional<String>('note'),
    createdBy: o.optional<String>('createdBy'),
  );

  final int id;
  final int roomId;
  final DateTime startsAt;
  final DateTime endsAt;
  final String kind;
  final String? note;

  /// Như máy chủ ghi, ví dụ `user:<tên đăng nhập>`.
  final String? createdBy;

  String get kindLabel {
    for (final k in RoomLockKind.values) {
      if (k.wire == kind) return k.label;
    }
    return kind;
  }
}

/// Lịch một ngày, từ [from] tới trước [to].
class RoomCalendar {
  const RoomCalendar({
    required this.from,
    required this.to,
    required this.rooms,
    required this.orders,
    required this.locks,
  });

  factory RoomCalendar.fromJson(JsonObject o, OrderAccess access) =>
      RoomCalendar(
        from: o.requiredInstant('from'),
        to: o.requiredInstant('to'),
        rooms: readJsonList(o.required<Object>('rooms'), CalendarRoom.fromJson),
        orders: readJsonList(
          o.required<Object>('orders'),
          (item) => CalendarOrder.fromJson(item, access),
        ),
        locks: readJsonList(o.required<Object>('locks'), RoomLock.fromJson),
      );

  final DateTime from;
  final DateTime to;

  /// Theo thứ tự cơ sở rồi phòng của máy chủ.
  final List<CalendarRoom> rooms;
  final List<CalendarOrder> orders;
  final List<RoomLock> locks;
}
