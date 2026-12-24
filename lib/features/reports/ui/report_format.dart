import '../../../core/format/money.dart';

/// Số một chữ số lẻ kiểu Việt Nam, ví dụ `1.234,5`. [value] không âm.
String _oneDecimal(double value) {
  final [whole, fraction] = value.toStringAsFixed(1).split('.');
  return '${groupThousands(int.parse(whole))},$fraction';
}

/// `45,0%`.
String formatPercent(double value) => '${_oneDecimal(value)}%';

/// Số giờ, bỏ phần lẻ bằng 0: `1.234,5` hoặc `720`.
String formatHours(num value) {
  final text = _oneDecimal(value.toDouble());
  return text.endsWith(',0') ? text.substring(0, text.length - 2) : text;
}

/// Phần của [value] trong [total], tính bằng phần trăm như web.
double shareOf(int value, int total) => total > 0 ? value * 100 / total : 0;

/// So với kỳ trước, cùng phép tính và câu chữ với web. [points] là hiệu của hai
/// tỷ lệ; không thì là mức thay đổi tương đối, kỳ trước bằng 0 thì không so.
String formatChange(num current, num previous, {bool points = false}) {
  // Nửa thì làm tròn lên phía dương như Math.round của web
  int round(double v) => (v + 0.5).floor();
  if (!points && previous == 0) return 'Kỳ trước chưa có số';
  final change =
      (points
          ? round((current - previous) * 10.0)
          : round((current - previous) / previous.abs() * 1000)) /
      10;
  if (change == 0) return 'Không đổi so với kỳ trước';
  return '${change > 0 ? 'Tăng' : 'Giảm'} ${formatHours(change.abs())}'
      '${points ? ' điểm %' : '%'} so với kỳ trước';
}
