import 'dart:math';

/// Khoá chống ghi trùng: 32 ký tự hex ngẫu nhiên. Mỗi lần người dùng mở một
/// lệnh ghi thì sinh một khoá, gửi lại lệnh đó thì dùng lại đúng khoá cũ.
String newIdempotencyKey() {
  final random = Random.secure();
  return [
    for (var i = 0; i < 16; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}
