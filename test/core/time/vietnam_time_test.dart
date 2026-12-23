import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/time/vietnam_time.dart';

/// Thời điểm chỉ cho đổi sang UTC: hàm nào đọc giờ theo máy sẽ nổ ngay, nên
/// test bắt được lỗi cả trên máy đặt sẵn giờ Việt Nam.
class _UtcOnly implements DateTime {
  _UtcOnly(this._utc);

  final DateTime _utc;

  @override
  DateTime toUtc() => _utc;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('Đã dùng múi giờ máy: ${invocation.memberName}');
}

void main() {
  test('B7: hôm nay sang ngày mới đúng 17:00Z', () {
    expect(
      vietnamToday(_UtcOnly(DateTime.utc(2026, 12, 31, 16, 59, 59))),
      DateTime.utc(2026, 12, 31),
    );
    expect(
      vietnamToday(_UtcOnly(DateTime.utc(2026, 12, 31, 17))),
      DateTime.utc(2027),
    );
  });

  test('B7: giờ hiện luôn theo +07:00', () {
    expect(formatVietnamTime(_UtcOnly(DateTime.utc(2026, 1, 1, 7))), '14:00');
    expect(
      formatVietnamTime(_UtcOnly(DateTime.utc(2026, 1, 1, 16, 59))),
      '23:59',
    );
    expect(formatVietnamTime(_UtcOnly(DateTime.utc(2026, 1, 1, 17))), '00:00');
    expect(
      formatVietnamTime(DateTime.parse('2026-01-01T14:30:00+07:00')),
      '14:30',
    );
  });

  test('B7: thời điểm dạng giờ máy cho cùng kết quả', () {
    final instant = DateTime.utc(2026, 6, 30, 17, 5);
    expect(vietnamToday(instant.toLocal()), DateTime.utc(2026, 7));
    expect(formatVietnamTime(instant.toLocal()), '00:05');
  });

  test('isoDate và formatDateDisplay', () {
    final date = DateTime.utc(2026, 2, 3);
    expect(isoDate(date), '2026-02-03');
    expect(formatDateDisplay(date), '03/02/2026');
  });
}
