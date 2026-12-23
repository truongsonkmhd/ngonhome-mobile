import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';

enum CheckoutScheduleView {
  full('FULL'),
  short('SHORT');

  const CheckoutScheduleView(this.wire);

  /// Mã gửi và nhận qua API.
  final String wire;
}

enum CheckoutRowStatus {
  checkedOut('CHECKED_OUT'),
  overdue('OVERDUE'),
  pending('PENDING');

  const CheckoutRowStatus(this.wire);

  final String wire;

  /// Mã lạ thì null để màn hình không hiện.
  static CheckoutRowStatus? fromWire(String? wire) {
    for (final status in values) {
      if (status.wire == wire) return status;
    }
    return null;
  }
}

/// Điều kiện xem lịch out. [date] là DateTime.utc(năm, tháng, ngày); giờ dạng
/// `HH:mm`. [toTime] nhỏ hơn [fromTime] là khung vắt qua nửa đêm.
class CheckoutScheduleQuery {
  const CheckoutScheduleQuery({
    required this.date,
    required this.fromTime,
    required this.toTime,
    required this.view,
    this.facilityId,
  });

  final DateTime date;
  final String fromTime;
  final String toTime;
  final CheckoutScheduleView view;
  final int? facilityId;

  @override
  bool operator ==(Object other) =>
      other is CheckoutScheduleQuery &&
      other.date == date &&
      other.fromTime == fromTime &&
      other.toTime == toTime &&
      other.view == view &&
      other.facilityId == facilityId;

  @override
  int get hashCode => Object.hash(date, fromTime, toTime, view, facilityId);
}

/// Một phòng trả. Bản rút gọn không có mã đơn, khách, tiền, ghi chú, trạng
/// thái; bản đầy đủ không có [balance] khi người xem thiếu quyền xem tiền.
class CheckoutScheduleRow {
  const CheckoutScheduleRow({
    required this.checkOutAt,
    required this.roomCode,
    required this.facilityId,
    required this.urgent,
    this.orderCode,
    this.guestName,
    this.balance,
    this.note,
    this.status,
    this.nextCheckInAt,
  });

  factory CheckoutScheduleRow.fromJson(JsonObject o) => CheckoutScheduleRow(
    checkOutAt: o.requiredInstant('checkOutAt'),
    roomCode: o.required<String>('roomCode'),
    facilityId: o.required<int>('facilityId'),
    urgent: o.required<bool>('urgent'),
    orderCode: o.optional<int>('orderCode'),
    guestName: o.optional<String>('guestName'),
    balance: o.optional<int>('balance'),
    note: o.optional<String>('note'),
    status: CheckoutRowStatus.fromWire(o.optional<String>('status')),
    nextCheckInAt: o.optionalInstant('nextCheckInAt'),
  );

  final DateTime checkOutAt;
  final String roomCode;
  final int facilityId;
  final bool urgent;
  final int? orderCode;
  final String? guestName;

  /// Đồng. Dương là còn thiếu, âm là phải hoàn.
  final int? balance;
  final String? note;
  final CheckoutRowStatus? status;
  final DateTime? nextCheckInAt;
}

class CheckoutSchedule {
  const CheckoutSchedule({
    required this.view,
    required this.rows,
    required this.roomCount,
    required this.text,
  });

  factory CheckoutSchedule.fromJson(Object? json) {
    final o = JsonObject.of(json);
    final view = o.required<String>('view');
    return CheckoutSchedule(
      view: CheckoutScheduleView.values.firstWhere(
        (v) => v.wire == view,
        orElse: () => throw const ApiException.badResponse(),
      ),
      rows: readJsonList(
        o.required<Object>('rows'),
        CheckoutScheduleRow.fromJson,
      ),
      roomCount: o.required<int>('roomCount'),
      text: o.required<String>('text'),
    );
  }

  final CheckoutScheduleView view;
  final List<CheckoutScheduleRow> rows;
  final int roomCount;

  /// Văn bản sao chép của máy chủ, dùng nguyên văn.
  final String text;
}

class Facility {
  const Facility({
    required this.id,
    required this.name,
    required this.shortName,
    required this.active,
  });

  factory Facility.fromJson(JsonObject o) => Facility(
    id: o.required<int>('id'),
    name: o.required<String>('name'),
    shortName: o.required<String>('shortName'),
    active: o.required<bool>('active'),
  );

  final int id;
  final String name;
  final String shortName;
  final bool active;
}
