import '../../../core/api/json_read.dart';
import '../../housekeeping/data/housekeeping_room.dart';

/// Điều kiện tìm phòng. [checkInAt], [checkOutAt] là thời điểm.
class RoomSearchQuery {
  const RoomSearchQuery({
    required this.checkInAt,
    required this.checkOutAt,
    required this.guestCount,
    this.facilityId,
  });

  final DateTime checkInAt;
  final DateTime checkOutAt;

  /// Chỉ để máy chủ tính giá. Máy chủ không lọc phòng theo sức chứa.
  final int guestCount;
  final int? facilityId;
}

/// Một phòng còn trống trong khung giờ đã tìm.
class AvailableRoom {
  const AvailableRoom({
    required this.roomId,
    required this.roomCode,
    required this.facilityId,
    required this.facilityName,
    required this.roomTypeName,
    required this.standardCapacity,
    required this.status,
    this.quotedPrice,
  });

  factory AvailableRoom.fromJson(JsonObject o) => AvailableRoom(
    roomId: o.required<int>('roomId'),
    roomCode: o.required<String>('roomCode'),
    facilityId: o.required<int>('facilityId'),
    facilityName: o.required<String>('facilityName'),
    roomTypeName: o.required<String>('roomTypeName'),
    standardCapacity: o.required<int>('standardCapacity'),
    status: HousekeepingStatus.fromWire(
      o.required<String>('housekeepingStatus'),
    ),
    quotedPrice: o.optional<int>('quotedPrice'),
  );

  final int roomId;
  final String roomCode;
  final int facilityId;
  final String facilityName;
  final String roomTypeName;
  final int standardCapacity;
  final HousekeepingStatus status;

  /// Đồng, cho cả khung giờ. Null khi người xem thiếu quyền xem tiền, hoặc khi
  /// máy chủ không tự tính được giá.
  final int? quotedPrice;
}
