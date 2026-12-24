import 'package:flutter/material.dart';

import '../api/api_error.dart';
import 'auto_refresh_binding.dart';

/// Bọc quanh lệnh ghi trong hộp.
typedef WriteCall = Future<R> Function<R>(Future<R> Function() call);

/// [reply] null khi hộp đóng mà máy chủ chưa nhận. [sent] là đã gửi ít nhất một
/// lần, [uncertain] là lần gửi sau cùng chưa rõ máy chủ đã ghi hay chưa.
typedef WriteOutcome<T> = ({T? reply, bool sent, bool uncertain});

class _OpenDialog {
  _OpenDialog({required this.uncertain});

  Route<Object?>? route;
  bool sent = false;
  bool uncertain;
}

/// Phần chung của màn mở hộp ghi: gỡ được hộp từ ngoài, và lệnh về sau khi hộp
/// đã bị gỡ thì vẫn báo cho các màn tải lại.
mixin WriteDialogHost<W extends StatefulWidget> on State<W> {
  _OpenDialog? _current;

  bool get writeDialogOpen => _current != null;

  /// Hộp đang mở đã gửi lần nào chưa.
  bool get writeSent => _current?.sent ?? false;

  /// Lệnh của hộp đã bị gỡ vừa có kết quả: tải lại màn này.
  void onLateWrite();

  /// [uncertain]: hộp này gửi tiếp một lệnh trước đó chưa rõ kết quả.
  Future<WriteOutcome<T>> openWriteDialog<T extends Object>(
    Widget Function(WriteCall write) build, {
    bool uncertain = false,
  }) async {
    final current = _OpenDialog(uncertain: uncertain);
    Future<R> write<R>(Future<R> Function() call) async {
      final unclear = current.uncertain;
      current.sent = current.uncertain = true;
      try {
        final result = await call();
        current.uncertain = false;
        return result;
      } on ApiException catch (e) {
        current.uncertain =
            e.status < 400 ||
            e.status >= 500 ||
            e.code == 'IN_PROGRESS' ||
            // Bị chặn trước khi xét khoá: không nói gì về lần gửi trước
            unclear && (e.status == 401 || e.status == 403);
        // Màn sắp bị gỡ, không tải lại bằng phiên đã đổi
        if (e.code == 'SESSION_CHANGED') current.sent = false;
        rethrow;
      } finally {
        // Dù người dùng đã mở hộp khác hay rời màn
        if (current.sent && current.route?.isActive != true) {
          orderWrites.changed();
          if (mounted) onLateWrite();
        }
      }
    }

    final dialog = build(write);
    final route = DialogRoute<T>(
      context: context,
      barrierDismissible: false,
      builder: (_) => dialog,
    );
    current.route = route;
    _current = current;
    // Phiên kết thúc thì hộp mất theo Navigator của các màn sau đăng nhập
    final reply = await Navigator.of(context).push(route);
    if (_current == current) _current = null;
    return (reply: reply, sent: current.sent, uncertain: current.uncertain);
  }

  /// Gỡ hộp đang mở, cùng bảng chọn ngày giờ đang đè lên nó.
  void closeWriteDialog() => _close(_current?.route);

  /// Như [closeWriteDialog] nhưng gọi được giữa lúc dựng màn.
  void closeWriteDialogAfterFrame() {
    final route = _current?.route;
    if (route == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _close(route));
  }

  void _close(Route<Object?>? route) {
    if (!mounted || route == null || !route.isActive) return;
    Navigator.of(context)
      ..popUntil((r) => r == route)
      ..removeRoute(route);
  }
}
