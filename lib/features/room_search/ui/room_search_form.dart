import '../../../core/time/vietnam_time.dart';
import '../data/room_search.dart';

/// Những gì người dùng đã nhập, có thể còn thiếu giờ.
class RoomSearchForm {
  const RoomSearchForm({
    this.checkIn,
    this.checkOut,
    this.guests = 2,
    this.facilityId,
  });

  static const minGuests = 1;
  static const maxGuests = 50;
  static const maxDays = 31;

  final DateTime? checkIn;
  final DateTime? checkOut;
  final int guests;

  /// Null là tất cả cơ sở.
  final int? facilityId;

  RoomSearchForm copyWith({
    DateTime? checkIn,
    DateTime? checkOut,
    int? guests,
    int? Function()? facilityId,
  }) => RoomSearchForm(
    checkIn: checkIn ?? this.checkIn,
    checkOut: checkOut ?? this.checkOut,
    guests: guests ?? this.guests,
    facilityId: facilityId == null ? this.facilityId : facilityId(),
  );

  /// Lỗi của khoảng giờ khi đã đủ hai đầu, cùng giới hạn với máy chủ.
  String? get rangeError {
    final checkIn = this.checkIn, checkOut = this.checkOut;
    if (checkIn == null || checkOut == null) return null;
    if (!checkOut.isAfter(checkIn)) return 'Giờ trả phải sau giờ nhận';
    // Như máy chủ: chỉ đếm ngày tròn, 31 ngày lẻ vài giờ vẫn được
    return checkOut.difference(checkIn).inDays > maxDays
        ? 'Khoảng thời gian tối đa $maxDays ngày'
        : null;
  }

  /// Null khi chưa tìm được.
  RoomSearchQuery? get query {
    final checkIn = this.checkIn, checkOut = this.checkOut;
    if (checkIn == null || checkOut == null || rangeError != null) return null;
    return RoomSearchQuery(
      checkInAt: checkIn,
      checkOutAt: checkOut,
      guestCount: guests,
      facilityId: facilityId,
    );
  }
}

/// Độ dài lượt ở, chỉ để xem: dưới 24 giờ tính giờ, từ 24 giờ đếm đêm theo
/// ngày Việt Nam. Giống formatStayLength của web.
String formatStayLength(DateTime checkIn, DateTime checkOut) {
  final length = checkOut.difference(checkIn);
  if (length < const Duration(days: 1)) {
    final hours = length.inHours, minutes = length.inMinutes % 60;
    return [
      if (hours > 0) '$hours giờ',
      if (minutes > 0) '$minutes phút',
    ].join(' ');
  }
  final nights = vietnamDateOf(checkOut).difference(vietnamDateOf(checkIn));
  return '${nights.inDays} đêm';
}

/// `dd/MM/yyyy HH:mm` theo giờ Việt Nam.
String formatStamp(DateTime instant) =>
    '${formatDateDisplay(vietnamDateOf(instant))} ${formatVietnamTime(instant)}';

/// Nhớ điều kiện tìm của một người trong lúc app còn chạy, để đổi thẻ hay đăng
/// nhập lại sau khi hết phiên thì về đúng chỗ. Không giữ kết quả.
class RoomSearchMemory {
  int? _userId;
  RoomSearchForm _form = const RoomSearchForm();
  bool _showingResults = false;

  /// Người khác hỏi thì xoá luôn điều kiện của người trước.
  ({RoomSearchForm form, bool showingResults}) read(int userId) {
    if (_userId != userId) clear();
    return (form: _form, showingResults: _showingResults);
  }

  void save(int userId, RoomSearchForm form, {required bool showingResults}) {
    _userId = userId;
    _form = form;
    _showingResults = showingResults;
  }

  void clear() {
    _userId = null;
    _form = const RoomSearchForm();
    _showingResults = false;
  }
}
