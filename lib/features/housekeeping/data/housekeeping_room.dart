import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';

enum HousekeepingStatus {
  clean('CLEAN'),
  dirty('DIRTY');

  const HousekeepingStatus(this.wire);

  /// Mã gửi và nhận qua API.
  final String wire;

  /// Mã lạ là phản hồi không đọc được: đoán sai sẽ hiện sai nút.
  static HousekeepingStatus fromWire(String wire) => values.firstWhere(
    (status) => status.wire == wire,
    orElse: () => throw const ApiException.badResponse(),
  );
}

/// Một phòng trong danh sách dọn. Không đọc tên khách, người báo đồ ăn: màn
/// này không cần.
class HousekeepingRoom {
  const HousekeepingRoom({
    required this.roomId,
    required this.roomCode,
    required this.facilityId,
    required this.status,
    required this.salesSuspended,
    required this.occupied,
    this.changedAt,
    this.foodNote,
    this.foodReportedAt,
  });

  factory HousekeepingRoom.fromJson(JsonObject o) => HousekeepingRoom(
    roomId: o.required<int>('roomId'),
    roomCode: o.required<String>('roomCode'),
    facilityId: o.required<int>('facilityId'),
    status: HousekeepingStatus.fromWire(
      o.required<String>('housekeepingStatus'),
    ),
    salesSuspended: o.required<bool>('salesSuspended'),
    occupied: o.required<bool>('occupied'),
    changedAt: o.optionalInstant('changedAt'),
    foodNote: o.optional<String>('foodNote'),
    foodReportedAt: o.optionalInstant('foodReportedAt'),
  );

  final int roomId;
  final String roomCode;
  final int facilityId;

  /// Trạng thái máy chủ lưu, chưa xét giờ trả phòng.
  final HousekeepingStatus status;

  /// Phòng khoá, ngừng bán.
  final bool salesSuspended;
  final bool occupied;

  /// Lần cuối báo sạch hoặc báo bẩn.
  final DateTime? changedAt;
  final String? foodNote;
  final DateTime? foodReportedAt;
}

/// Kết quả báo sạch, báo bẩn. Gửi lại cùng khoá thì đây là kết quả của lần ghi
/// đầu, có thể đã cũ: không dùng để vẽ trạng thái phòng.
class HousekeepingResult {
  const HousekeepingResult({
    required this.roomId,
    required this.status,
    required this.changed,
  });

  factory HousekeepingResult.fromJson(Object? json) {
    final o = JsonObject.of(json);
    return HousekeepingResult(
      roomId: o.required<int>('roomId'),
      status: HousekeepingStatus.fromWire(o.required<String>('status')),
      changed: o.required<bool>('changed'),
    );
  }

  final int roomId;
  final HousekeepingStatus status;

  /// false khi phòng đã ở trạng thái đích. Báo sạch lần nữa vẫn được máy chủ
  /// ghi nhận giờ dọn mới.
  final bool changed;
}
