import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/api/api_error.dart';

/// "45 giây", "2 phút", "1 phút 05 giây", giống formatWait của web.
String formatWait(int seconds) {
  final m = seconds ~/ 60;
  final s = seconds % 60;
  if (m == 0) return '$s giây';
  if (s == 0) return '$m phút';
  return '$m phút ${s.toString().padLeft(2, '0')} giây';
}

/// Khoá nút sau 429. Tính theo mốc giờ mở khoá nên app chạy nền không làm trôi.
class RetryLock extends ChangeNotifier {
  RetryLock({this._now = DateTime.now});

  static const _defaultWaitSeconds = 15 * 60;

  final DateTime Function() _now;
  Timer? _timer;
  DateTime? _until;
  int _wait = 0;

  /// Số giây còn phải chờ, 0 là bấm được.
  int get secondsLeft {
    final until = _until;
    if (until == null) return 0;
    final left = until.difference(_now()).inMilliseconds;
    // Chặn trên để người dùng chỉnh lùi đồng hồ không bị khoá lâu thêm
    return (left / 1000).ceil().clamp(0, _wait);
  }

  bool get locked => secondsLeft > 0;

  /// Khoá khi [error] là 429; lỗi khác thì bỏ qua.
  void lockFor(ApiException error) {
    if (error.status != 429) return;
    _wait = error.retryAfterSeconds ?? _defaultWaitSeconds;
    _until = _now().add(Duration(seconds: _wait));
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!locked) {
        timer.cancel();
        _until = null;
      }
      notifyListeners();
    });
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
