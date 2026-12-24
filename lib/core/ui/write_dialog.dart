import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../api/api_error.dart';
import '../api/idempotency_key.dart';

const uncertainWriteText =
    'Chưa rõ máy chủ đã ghi hay chưa. '
    'Bấm Gửi lại, lệnh không bị ghi hai lần.';

/// Khung chung của mọi hộp ghi. Mỗi hộp một khoá, mọi lần gửi trong hộp dùng
/// lại khoá đó nên nội dung gửi không được đổi sau lần đầu. Đóng kèm kết quả
/// khi máy chủ đã nhận, null khi không.
class WriteDialog<T extends Object> extends StatefulWidget {
  const WriteDialog({
    super.key,
    required this.title,
    required this.facilityName,
    required this.content,
    required this.submitLabel,
    this.closeLabel = 'Huỷ',
    this.idempotencyKey,
    this.validate,
    this.rejectionText,
    this.rejectionAction,
    required this.send,
  });

  final String title;

  /// Null khi chỉ có một cơ sở.
  final String? facilityName;

  /// Nhận true khi đã gửi ít nhất một lần: phải khoá ô nhập.
  final Widget Function(bool locked) content;
  final String submitLabel;

  /// Nút đóng mà không gửi. Đổi khi việc trong hộp cũng tên là huỷ.
  final String closeLabel;

  /// Khoá của lần gửi trước chưa rõ kết quả, chỉ truyền khi nội dung giống hệt.
  /// Null thì tạo khoá mới.
  final String? idempotencyKey;

  /// Gọi trước lần gửi đầu. Trả false thì không gửi.
  final bool Function()? validate;

  /// Câu thay cho câu của máy chủ khi lệnh bị từ chối, null thì giữ câu đó.
  final String? Function(ApiException error)? rejectionText;

  /// Nút thêm khi lệnh bị từ chối, bấm là đóng hộp rồi chạy.
  final ({String label, VoidCallback run})? Function(ApiException error)?
  rejectionAction;
  final Future<T> Function(String idempotencyKey) send;

  @override
  State<WriteDialog<T>> createState() => _WriteDialogState<T>();
}

class _WriteDialogState<T extends Object> extends State<WriteDialog<T>> {
  late final _key = widget.idempotencyKey ?? newIdempotencyKey();
  bool _locked = false;
  bool _sending = false;
  bool _canSend = true;
  String? _error;
  ({String label, VoidCallback run})? _action;

  /// Hộp có thể vừa bị gỡ mà còn trong cây: pop lúc đó là đóng nhầm màn bên
  /// dưới.
  void _close([T? result]) {
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    // Bảng chọn ngày giờ có thể đang đè lên
    Navigator.of(context)
      ..popUntil((r) => r == route)
      ..pop(result);
  }

  Future<void> _send() async {
    if (_sending) return;
    if (!_locked && !(widget.validate?.call() ?? true)) return;
    setState(() {
      _locked = true;
      _sending = true;
      _error = null;
    });
    final T result;
    try {
      result = await widget.send(_key);
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && e.code == 'SESSION_CHANGED') {
        _close();
        return;
      }
      final (canSend, message) = _outcomeOf(e);
      setState(() {
        _sending = false;
        _canSend = canSend;
        _error = message;
        _action = !canSend && e is ApiException
            ? widget.rejectionAction?.call(e)
            : null;
      });
      return;
    }
    if (mounted) _close(result);
  }

  /// Gửi lại được không, và câu hiện ra.
  (bool, String) _outcomeOf(Object error) {
    if (error is ApiException) {
      final ApiException(:status, :code) = error;
      if ((status == 503 && code == 'BUSY') ||
          (status == 409 && code == 'IN_PROGRESS')) {
        return (true, error.displayMessage);
      }
      if (status == 0 || code == 'BAD_RESPONSE' || status >= 500) {
        return (true, uncertainWriteText);
      }
      final text = widget.rejectionText?.call(error);
      if (text != null) return (false, text);
    }
    return (false, errorMessage(error));
  }

  @override
  Widget build(BuildContext context) {
    final facilityName = widget.facilityName;
    final error = _error;
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        scrollable: true,
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 12,
          children: [
            if (facilityName != null)
              Text(
                facilityName,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            widget.content(_locked),
            if (error != null) _ErrorText(error),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
            child: Text(error == null ? widget.closeLabel : 'Đóng'),
          ),
          if (_action case final action?)
            FilledButton(
              onPressed: () {
                Navigator.of(context).pop();
                action.run();
              },
              child: Text(action.label),
            ),
          if (_canSend)
            FilledButton(
              onPressed: _sending ? null : _send,
              child: Text(
                _sending
                    ? 'Đang gửi…'
                    : error != null
                    ? 'Gửi lại'
                    : widget.submitLabel,
              ),
            ),
        ],
      ),
    );
  }
}

/// Câu lỗi sau khi gửi. Nội dung dài thì cuộn tới để người dùng thấy.
class _ErrorText extends StatefulWidget {
  const _ErrorText(this.text);

  final String text;

  @override
  State<_ErrorText> createState() => _ErrorTextState();
}

class _ErrorTextState extends State<_ErrorText> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Scrollable.ensureVisible(context, alignment: 1);
    });
  }

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      widget.text,
      style: const TextStyle(color: AppColors.errorText),
    ),
  );
}
