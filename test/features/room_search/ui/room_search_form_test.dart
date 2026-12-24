import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/features/room_search/ui/room_search_form.dart';

/// Giờ Việt Nam của tháng 12/2026.
DateTime _at(int day, int hour, [int minute = 0]) =>
    vietnamInstant(DateTime.utc(2026, 12, day), hour, minute);

void main() {
  test('G3: giờ Việt Nam đổi ra thời điểm đúng, kể cả sang ngày trước', () {
    expect(_at(23, 14), DateTime.utc(2026, 12, 23, 7));
    expect(_at(23, 2, 30), DateTime.utc(2026, 12, 22, 19, 30));
    expect(vietnamDateOf(_at(23, 2, 30)), DateTime.utc(2026, 12, 23));
    expect(formatStamp(_at(23, 2, 30)), '23/12/2026 02:30');
  });

  for (final (from, to, text) in [
    (_at(23, 14), _at(23, 14, 30), '30 phút'),
    (_at(23, 14), _at(23, 17), '3 giờ'),
    (_at(23, 14), _at(23, 16, 30), '2 giờ 30 phút'),
    (_at(23, 14), _at(24, 11), '21 giờ'),
    (_at(23, 14), _at(24, 14), '1 đêm'),
    (_at(23, 14), _at(25, 12), '2 đêm'),
    // Đếm theo ngày Việt Nam, không theo ngày UTC
    (_at(23, 1), _at(24, 23), '1 đêm'),
  ]) {
    test(
      'G3: thời lượng $text',
      () => expect(formatStayLength(from, to), text),
    );
  }

  test('G4: khoảng giờ sai hoặc thiếu thì chưa tìm được', () {
    const empty = RoomSearchForm();
    expect(empty.guests, 2);
    expect(empty.rangeError, isNull);
    expect(empty.query, isNull);
    expect(empty.copyWith(checkIn: _at(23, 14)).query, isNull);
    for (final out in [_at(23, 14), _at(23, 13)]) {
      final form = RoomSearchForm(checkIn: _at(23, 14), checkOut: out);
      expect(form.rangeError, 'Giờ trả phải sau giờ nhận');
      expect(form.query, isNull);
    }
  });

  test('G4: giới hạn 31 ngày như máy chủ, ngày lẻ giờ vẫn được', () {
    final start = _at(1, 14);
    RoomSearchForm lasting(Duration d) =>
        RoomSearchForm(checkIn: start, checkOut: start.add(d));
    expect(lasting(const Duration(days: 31, hours: 23)).query, isNotNull);
    expect(
      lasting(const Duration(days: 32)).rangeError,
      'Khoảng thời gian tối đa 31 ngày',
    );
  });

  test('G11: nhớ theo người, người khác hỏi thì xoá', () {
    final memory = RoomSearchMemory();
    final form = RoomSearchForm(checkIn: _at(23, 14), guests: 4);
    memory.save(1, form, showingResults: true);
    expect(memory.read(1), (form: form, showingResults: true));
    for (final id in [2, 1]) {
      final other = memory.read(id);
      expect(other.form.checkIn, isNull);
      expect(other.form.guests, 2);
      expect(other.showingResults, isFalse);
    }
  });
}
