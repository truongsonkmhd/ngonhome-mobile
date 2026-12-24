import '../../orders/data/order.dart';
import '../data/room_calendar.dart';

/// Một khoảng trong ngày của phòng, đã cắt theo mép ngày.
sealed class DaySlot {
  const DaySlot(this.start, this.end);

  final DateTime start;
  final DateTime end;
}

/// Giờ ở theo đơn.
class OrderSlot extends DaySlot {
  const OrderSlot(super.start, super.end, this.order);

  final CalendarOrder order;
}

/// Từ giờ trả tới lúc này, khách của [order] vẫn chưa trả phòng.
class OverrunSlot extends DaySlot {
  const OverrunSlot(super.start, super.end, this.order);

  final CalendarOrder order;
}

class LockSlot extends DaySlot {
  const LockSlot(super.start, super.end, this.lock);

  final RoomLock lock;
}

/// Không đơn, không khoá. Chưa trừ giờ dọn: máy chủ không trả số phút dọn.
class FreeSlot extends DaySlot {
  const FreeSlot(super.start, super.end, {this.guestStillIn = false});

  /// Khách trước chưa trả phòng, kể cả đơn GoHost còn ghi đang ở: chỉ trống khi
  /// khách trả.
  final bool guestStillIn;
}

/// Một phòng trong ngày.
class RoomDay {
  const RoomDay({
    required this.room,
    required this.slots,
    required this.previous,
    required this.noShows,
    this.issue,
  });

  final CalendarRoom room;

  /// Theo giờ bắt đầu. Phòng ngừng bán thì không có [FreeSlot].
  final List<DaySlot> slots;

  /// Đơn đã hết giờ trước 0 giờ, máy chủ trả về vì giờ dọn còn lấn sang ngày.
  final List<CalendarOrder> previous;

  /// Đơn Khách không đến trong ngày, không giữ phòng.
  final List<CalendarOrder> noShows;

  /// Việc cần xử lý, câu chữ như màn Lịch phòng của web. Khác web ở chỗ phòng
  /// ngừng bán cũng có.
  final String? issue;

  bool get occupied => slots.any((s) => s is OrderSlot || s is OverrunSlot);

  /// Bán được cả ngày.
  bool get freeAllDay =>
      !room.salesSuspended &&
      switch (slots) {
        [FreeSlot(:final guestStillIn)] => !guestStillIn,
        _ => false,
      };
}

/// Lịch một ngày của một cơ sở.
class FacilityDay {
  const FacilityDay({
    required this.facilityId,
    required this.rooms,
    required this.unassigned,
    required this.elsewhere,
  });

  final int facilityId;
  final List<RoomDay> rooms;

  /// Đơn ở "Phòng chưa xếp".
  final List<CalendarOrder> unassigned;

  /// Đơn ở phòng máy chủ không liệt kê, ví dụ phòng của cơ sở đã ngừng.
  final List<CalendarOrder> elsewhere;
}

/// Xếp lịch máy chủ trả thành từng phòng, giữ thứ tự cơ sở và phòng.
List<FacilityDay> buildDayPlan(RoomCalendar calendar, DateTime now) {
  final roomIds = {for (final r in calendar.rooms) r.id};
  final byRoom = <int, List<CalendarOrder>>{};
  final unassigned = <int, List<CalendarOrder>>{};
  final elsewhere = <int, List<CalendarOrder>>{};
  final orders = [
    for (final o in calendar.orders)
      if (o.status != OrderStatus.cancelled) o,
  ]..sort(_byCheckIn);
  for (final o in orders) {
    final (map, key) = o.unassigned
        ? (unassigned, o.facilityId)
        : roomIds.contains(o.roomId)
        ? (byRoom, o.roomId)
        : (elsewhere, o.facilityId);
    (map[key] ??= []).add(o);
  }
  return [
    for (final id in {
      for (final r in calendar.rooms) r.facilityId,
      ...unassigned.keys,
      ...elsewhere.keys,
    })
      FacilityDay(
        facilityId: id,
        rooms: [
          for (final r in calendar.rooms)
            if (r.facilityId == id)
              _roomDay(calendar, r, byRoom[r.id] ?? const [], now),
        ],
        unassigned: unassigned[id] ?? const [],
        elsewhere: elsewhere[id] ?? const [],
      ),
  ];
}

int _byCheckIn(CalendarOrder a, CalendarOrder b) {
  final byTime = a.checkInAt.compareTo(b.checkInAt);
  return byTime != 0 ? byTime : a.code.compareTo(b.code);
}

DateTime _later(DateTime a, DateTime b) => a.isAfter(b) ? a : b;
DateTime _earlier(DateTime a, DateTime b) => a.isBefore(b) ? a : b;

RoomDay _roomDay(
  RoomCalendar calendar,
  CalendarRoom room,
  List<CalendarOrder> orders,
  DateTime now,
) {
  final RoomCalendar(:from, :to) = calendar;
  bool inDay(DateTime start, DateTime end) =>
      start.isBefore(to) && end.isAfter(from);

  final staying = [
    for (final o in orders)
      if (o.status != OrderStatus.noShow) o,
  ];
  final today = [
    for (final o in staying)
      if (inDay(o.checkInAt, o.checkOutAt)) o,
  ];
  final previous = [
    for (final o in staying)
      if (!o.checkOutAt.isAfter(from)) o,
  ];
  final slots = <DaySlot>[
    for (final o in today)
      OrderSlot(_later(o.checkInAt, from), _earlier(o.checkOutAt, to), o),
    for (final o in staying)
      if (_isOverrun(o, now) && inDay(o.checkOutAt, now))
        OverrunSlot(_later(o.checkOutAt, from), _earlier(now, to), o),
    for (final l in calendar.locks)
      if (l.roomId == room.id && inDay(l.startsAt, l.endsAt))
        LockSlot(_later(l.startsAt, from), _earlier(l.endsAt, to), l),
  ]..sort(_byStart);
  if (!room.salesSuspended) {
    slots
      ..addAll(_gaps(slots, staying, from, to, now))
      ..sort(_byStart);
  }
  return RoomDay(
    room: room,
    slots: List.unmodifiable(slots),
    previous: previous,
    noShows: [
      for (final o in orders)
        if (o.status == OrderStatus.noShow && inDay(o.checkInAt, o.checkOutAt))
          o,
    ],
    issue: _issueOf([
      ...today,
      for (final o in previous)
        if (o.pastCheckout ||
            slots.any((s) => s is OverrunSlot && s.order == o))
          o,
    ], now),
  );
}

int _byStart(DaySlot a, DaySlot b) {
  final byStart = a.start.compareTo(b.start);
  return byStart != 0 ? byStart : a.end.compareTo(b.end);
}

/// Đơn [CalendarOrder.pastCheckout] có câu báo riêng như web, không kéo dài.
bool _isOverrun(CalendarOrder o, DateTime now) =>
    o.status == OrderStatus.inStay &&
    !o.pastCheckout &&
    o.checkOutAt.isBefore(now);

List<FreeSlot> _gaps(
  List<DaySlot> busy,
  List<CalendarOrder> orders,
  DateTime from,
  DateTime to,
  DateTime now,
) {
  final gaps = <FreeSlot>[];
  void add(DateTime start, DateTime end) => gaps.add(
    FreeSlot(
      start,
      end,
      guestStillIn: [
        for (final s in busy)
          if (s is OverrunSlot && !s.end.isAfter(start)) s.order,
        for (final o in orders)
          // Được gia hạn thì cờ vẫn còn mà giờ trả lại ở phía trước
          if (o.pastCheckout &&
              !o.checkOutAt.isAfter(now) &&
              !o.checkOutAt.isAfter(start))
            o,
      ].any((o) => !_replaced(o, orders, start)),
    ),
  );
  var cursor = from;
  for (final slot in busy) {
    if (slot.start.isAfter(cursor)) add(cursor, slot.start);
    cursor = _later(cursor, slot.end);
  }
  if (cursor.isBefore(to)) add(cursor, to);
  return gaps;
}

/// Tới [at] đã có khách khác vào phòng sau [order], nên khách của [order] chắc
/// đã đi dù đơn chưa đóng.
bool _replaced(CalendarOrder order, List<CalendarOrder> orders, DateTime at) =>
    orders.any(
      (o) =>
          o != order &&
          (o.status == OrderStatus.inStay ||
              o.status == OrderStatus.completed) &&
          !o.checkInAt.isBefore(order.checkOutAt) &&
          !o.checkInAt.isAfter(at),
    );

/// Cùng thứ tự ưu tiên và mốc 30 phút với web.
String? _issueOf(List<CalendarOrder> orders, DateTime now) {
  if (orders.any((o) => o.overlapping)) return 'Chồng giờ với đơn khác';
  if (orders.any((o) => o.pastCheckout)) {
    return 'Quá ngày trả: đơn GoHost chưa trả phòng';
  }
  final late = now.subtract(const Duration(minutes: 30));
  if (orders.any(
    (o) =>
        o.status == OrderStatus.isNew &&
        o.checkInAt.isBefore(late) &&
        o.checkOutAt.isAfter(now),
  )) {
    return 'Quá giờ nhận, chưa nhận phòng';
  }
  if (orders.any((o) => _isOverrun(o, now))) {
    return 'Quá giờ trả, chưa trả phòng';
  }
  return null;
}
