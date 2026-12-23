import 'dart:async';

import 'package:ngonhome_mobile/core/session/token_store.dart';

/// Kho token giả, chỉ dùng trong test.
class InMemoryTokenStore implements TokenStore {
  InMemoryTokenStore([this.token]);

  String? token;
  Object? readError;
  Object? writeError;

  /// Đặt để giữ lệnh ghi lại tới khi cho chạy tiếp.
  Completer<void>? writeGate;

  /// Các lệnh đã xong, theo thứ tự: `write:<token>`, `clear`.
  final List<String> log = [];

  @override
  Future<String?> readRefreshToken() async {
    if (readError case final error?) throw error;
    return token;
  }

  @override
  Future<void> writeRefreshToken(String token) async {
    await writeGate?.future;
    if (writeError case final error?) throw error;
    this.token = token;
    log.add('write:$token');
  }

  @override
  Future<void> clear() async {
    token = null;
    log.add('clear');
  }
}
