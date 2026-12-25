// Giờ Việt Nam cố định +07:00, không có giờ mùa hè. Không dùng múi giờ máy.
// Ngày (không có giờ) là DateTime.utc(năm, tháng, ngày).

const _vietnamOffset = Duration(hours: 7);

DateTime _inVietnam(DateTime instant) => instant.toUtc().add(_vietnamOffset);

String _two(int value) => value.toString().padLeft(2, '0');

String _four(int value) => value.toString().padLeft(4, '0');

/// Hôm nay theo giờ Việt Nam.
DateTime vietnamToday([DateTime? now]) => vietnamDateOf(now ?? DateTime.now());

/// Ngày Việt Nam của một thời điểm.
DateTime vietnamDateOf(DateTime instant) {
  final local = _inVietnam(instant);
  return DateTime.utc(local.year, local.month, local.day);
}

/// Thời điểm ứng với giờ Việt Nam [hour]:[minute] của ngày [date].
DateTime vietnamInstant(DateTime date, int hour, int minute) => DateTime.utc(
  date.year,
  date.month,
  date.day,
  hour,
  minute,
).subtract(_vietnamOffset);

/// `yyyy-MM-dd`, dạng gửi lên API.
String isoDate(DateTime date) =>
    '${_four(date.year)}-${_two(date.month)}-${_two(date.day)}';

/// `HH:mm` theo giờ Việt Nam.
String formatVietnamTime(DateTime instant) {
  final local = _inVietnam(instant);
  return '${_two(local.hour)}:${_two(local.minute)}';
}

/// `dd/MM/yyyy`, dạng hiện trên màn.
String formatDateDisplay(DateTime date) =>
    '${_two(date.day)}/${_two(date.month)}/${_four(date.year)}';

/// `dd/MM/yyyy HH:mm` theo giờ Việt Nam.
String formatStamp(DateTime instant) =>
    '${formatDateDisplay(vietnamDateOf(instant))} ${formatVietnamTime(instant)}';

/// `HH:mm dd/MM/yyyy` theo giờ Việt Nam.
String formatVietnamDateTime(DateTime instant) =>
    '${formatVietnamTime(instant)} ${formatDateDisplay(vietnamDateOf(instant))}';

/// Giờ trong ngày, 0 đến 23, theo giờ Việt Nam.
int vietnamHourOf(DateTime instant) => _inVietnam(instant).hour;
