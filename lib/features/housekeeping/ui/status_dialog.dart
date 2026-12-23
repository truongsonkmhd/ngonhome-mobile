import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/idempotency_key.dart';
import '../data/housekeeping_room.dart';

const uncertainWriteText =
    'Chưa rõ máy chủ đã ghi hay chưa. '
    'Bấm Gửi lại, lệnh không bị ghi hai lần.';

/// Câu báo ngắn sau khi ghi xong.
String statusResultText(String roomCode, HousekeepingResult result) => switch ((
  result.changed,
  result.status,
)) {
  (true, HousekeepingStatus.clean) => 'Phòng $roomCode đã chuyển sang Sạch',
  (true, HousekeepingStatus.dirty) => 'Phòng $roomCode đã chuyển sang Bẩn',
  (false, HousekeepingStatus.clean) => 'Đã ghi nhận phòng $roomCode dọn xong',
  (false, HousekeepingStatus.dirty) =>
    'Phòng $roomCode đã ở trạng thái Bẩn, không đổi gì',
};

/// Hộp xác nhận báo sạch, báo bẩn. Mỗi hộp một khoá, mọi lần gửi trong hộp
/// dùng lại khoá đó. Đóng kèm kết quả khi máy chủ đã nhận, null khi không.
class StatusDialog extends StatefulWidget {
  const StatusDialog({
    super.key,
    required this.room,
    required this.target,
    required this.facilityName,
    required this.send,
  });

  /// Phòng lúc mở hộp; danh sách tải lại sau đó không đổi nội dung hộp.
  final HousekeepingRoom room;
  final HousekeepingStatus target;

  /// Null khi chỉ có một cơ sở.
  final String? facilityName;
  final Future<HousekeepingResult> Function(String idempotencyKey) send;

  @override
  State<StatusDialog> createState() => _StatusDialogState();
}

class _StatusDialogState extends State<StatusDialog> {
  final _key = newIdempotencyKey();
  bool _sending = false;
  bool _canSend = true;
  String? _error;

  Future<void> _send() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final HousekeepingResult result;
    try {
      result = await widget.send(_key);
    } catch (e) {
      if (!mounted) return;
      if (e is ApiException && e.code == 'SESSION_CHANGED') {
        Navigator.of(context).pop();
        return;
      }
      final (canSend, message) = _outcomeOf(e);
      setState(() {
        _sending = false;
        _canSend = canSend;
        _error = message;
      });
      return;
    }
    if (mounted) Navigator.of(context).pop(result);
  }

  /// Gửi lại được không, và câu hiện ra.
  static (bool, String) _outcomeOf(Object error) {
    if (error is ApiException) {
      final ApiException(:status, :code) = error;
      if ((status == 503 && code == 'BUSY') ||
          (status == 409 && code == 'IN_PROGRESS')) {
        return (true, error.displayMessage);
      }
      if (status == 0 || code == 'BAD_RESPONSE' || status >= 500) {
        return (true, uncertainWriteText);
      }
    }
    return (false, errorMessage(error));
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.room.roomCode;
    final toClean = widget.target == HousekeepingStatus.clean;
    final facilityName = widget.facilityName;
    final error = _error;
    return PopScope(
      canPop: !_sending,
      child: AlertDialog(
        scrollable: true,
        title: Text(toClean ? 'Xác nhận đã dọn xong' : 'Xác nhận báo bẩn'),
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
            Text(
              !toClean
                  ? 'Phòng $code sẽ chuyển từ Sạch sang Bẩn.'
                  : widget.room.status == HousekeepingStatus.dirty
                  ? 'Phòng $code sẽ chuyển từ Bẩn sang Sạch.'
                  : 'Phòng $code đã tới giờ out. '
                        'Ghi nhận đã dọn xong sau khi khách đi.',
            ),
            if (error != null)
              Semantics(
                liveRegion: true,
                child: Text(
                  error,
                  style: const TextStyle(color: AppColors.errorText),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _sending ? null : () => Navigator.of(context).pop(),
            child: Text(error == null ? 'Huỷ' : 'Đóng'),
          ),
          if (_canSend)
            FilledButton(
              onPressed: _sending ? null : _send,
              child: Text(
                _sending
                    ? 'Đang gửi…'
                    : error != null
                    ? 'Gửi lại'
                    : toClean
                    ? 'Đã dọn xong'
                    : 'Báo bẩn',
              ),
            ),
        ],
      ),
    );
  }
}
