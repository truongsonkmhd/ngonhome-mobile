import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/idempotency_key.dart';

void main() {
  test('C16: khoá đúng mẫu máy chủ nhận, 32 ký tự hex', () {
    for (var i = 0; i < 200; i++) {
      final key = newIdempotencyKey();
      expect(key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
      expect(key, matches(RegExp(r'^[0-9a-f]{32}$')));
    }
  });

  test('C19: mỗi lần sinh một khoá khác', () {
    final keys = {for (var i = 0; i < 1000; i++) newIdempotencyKey()};
    expect(keys, hasLength(1000));
  });
}
