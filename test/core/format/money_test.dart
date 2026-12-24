import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/format/money.dart';

void main() {
  for (final (amount, text) in [
    (0, '0 đ'),
    (999, '999 đ'),
    (1000, '1.000 đ'),
    (550000, '550.000 đ'),
    (1234567890, '1.234.567.890 đ'),
    (-50000, '-50.000 đ'),
  ]) {
    test('$amount thành $text', () => expect(formatDong(amount), text));
  }
}
