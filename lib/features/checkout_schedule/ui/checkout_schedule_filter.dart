import '../../../core/time/vietnam_time.dart';
import '../data/checkout_schedule.dart';

/// Khung giờ trả phòng. [to] nhỏ hơn [from] là vắt qua nửa đêm.
class CheckoutFrame {
  const CheckoutFrame({
    required this.label,
    required this.from,
    required this.to,
  });

  final String label;
  final String from;
  final String to;

  /// Ngày của khung khi người dùng để "Hôm nay". Khung vắt nửa đêm còn đang
  /// chạy sau 0 giờ thì vẫn là của ngày hôm trước, hết khung mới sang ngày mới.
  DateTime currentDate(DateTime now) {
    final today = vietnamToday(now);
    final inTail =
        to.compareTo(from) < 0 && formatVietnamTime(now).compareTo(to) <= 0;
    return inTail
        ? DateTime.utc(today.year, today.month, today.day - 1)
        : today;
  }
}

const checkoutFrames = [
  CheckoutFrame(label: '06:00–16:59', from: '06:00', to: '16:59'),
  CheckoutFrame(label: '17:00–22:29', from: '17:00', to: '22:29'),
  CheckoutFrame(label: '22:30–00:59', from: '22:30', to: '00:59'),
  CheckoutFrame(label: 'Cả ngày', from: '00:00', to: '23:59'),
];

/// Lựa chọn của người dùng, giữ nguyên ý định chứ không giữ giá trị đã tính.
class CheckoutScheduleFilter {
  CheckoutScheduleFilter({
    this.date,
    CheckoutFrame? frame,
    this.view,
    this.facilityId,
  }) : frame = frame ?? checkoutFrames.first;

  /// Null là luôn theo hôm nay, xem [CheckoutFrame.currentDate].
  final DateTime? date;
  final CheckoutFrame frame;

  /// Null là bản đầy đủ nếu có quyền.
  final CheckoutScheduleView? view;

  /// Null là tất cả cơ sở.
  final int? facilityId;
}

/// Nhớ bộ lọc của một người trong lúc app còn chạy, để đăng nhập lại sau khi
/// hết phiên thì về đúng chỗ đang xem.
class CheckoutScheduleFilterMemory {
  int? _userId;
  CheckoutScheduleFilter? _filter;

  /// Người khác hỏi thì xoá luôn bộ lọc của người trước.
  CheckoutScheduleFilter? read(int userId) {
    if (_userId != userId) clear();
    return _filter;
  }

  void save(int userId, CheckoutScheduleFilter filter) {
    _userId = userId;
    _filter = filter;
  }

  void clear() {
    _userId = null;
    _filter = null;
  }
}
