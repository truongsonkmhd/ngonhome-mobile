import '../../../core/api/json_read.dart';
import '../../housekeeping/data/housekeeping_room.dart';

/// Một căn máy chủ gợi ý để gửi khách.
class RoomSuggestion {
  const RoomSuggestion({
    required this.roomId,
    required this.roomCode,
    required this.facilityName,
    required this.roomTypeName,
    required this.standardCapacity,
    required this.status,
    required this.reason,
    required this.photoIds,
    this.price,
  });

  factory RoomSuggestion.fromJson(JsonObject o) => RoomSuggestion(
    roomId: o.required<int>('roomId'),
    roomCode: o.required<String>('roomCode'),
    facilityName: o.required<String>('facilityName'),
    roomTypeName: o.required<String>('roomTypeName'),
    standardCapacity: o.required<int>('standardCapacity'),
    status: HousekeepingStatus.fromWire(
      o.required<String>('housekeepingStatus'),
    ),
    reason: o.required<String>('reason'),
    photoIds: o.requiredStrings('photoIds'),
    price: o.optional<int>('price'),
  );

  final int roomId;
  final String roomCode;
  final String facilityName;
  final String roomTypeName;
  final int standardCapacity;
  final HousekeepingStatus status;

  /// Câu của máy chủ, có so sánh giá.
  final String reason;
  final List<String> photoIds;

  /// Đồng, cho cả khung giờ. Null như `AvailableRoom.quotedPrice`.
  final int? price;
}

/// Tin báo giá. Giá, cọc, tài khoản nhận và chuỗi QR đều do máy chủ tính và
/// ghép sẵn; app chỉ hiện và sao chép nguyên văn.
class QuoteMessage {
  const QuoteMessage({
    required this.price,
    required this.deposit,
    required this.text,
    required this.shift,
    required this.warnings,
    this.methodName,
    this.transfer,
  });

  factory QuoteMessage.fromJson(JsonObject o) {
    final account = o.optional<Map<String, Object?>>('account');
    final payload = o.optional<String>('qrPayload');
    return QuoteMessage(
      price: o.required<int>('price'),
      deposit: o.required<int>('deposit'),
      text: o.required<String>('text'),
      shift: o.required<String>('currentShift'),
      warnings: o.requiredStrings('warnings'),
      methodName: account == null
          ? null
          : JsonObject.of(account).required<String>('methodName'),
      transfer: payload == null
          ? null
          : (
              qrPayload: payload,
              amount: o.required<int>('qrAmount'),
              note: o.required<String>('transferNote'),
            ),
    );
  }

  final int price;
  final int deposit;

  /// Tin gửi khách.
  final String text;

  /// Mã ca lúc máy chủ trả lời, dùng để chọn tài khoản nhận.
  final String shift;

  /// Điều người gửi cần biết, không nằm trong [text].
  final List<String> warnings;

  /// Tên phương thức nhận tiền. Null khi chưa có phương thức chuyển khoản nào.
  final String? methodName;

  /// Null khi phương thức nhận chưa có mã ngân hàng và số tài khoản.
  final ({String qrPayload, int amount, String note})? transfer;
}
