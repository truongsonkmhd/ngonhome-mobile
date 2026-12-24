import 'package:flutter/material.dart';

import '../../../core/ui/write_dialog.dart';
import '../data/housekeeping_room.dart';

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

/// Hộp xác nhận báo sạch, báo bẩn.
class StatusDialog extends StatelessWidget {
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
  final String? facilityName;
  final Future<HousekeepingResult> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) {
    final code = room.roomCode;
    final toClean = target == HousekeepingStatus.clean;
    return WriteDialog(
      title: toClean ? 'Xác nhận đã dọn xong' : 'Xác nhận báo bẩn',
      facilityName: facilityName,
      submitLabel: toClean ? 'Đã dọn xong' : 'Báo bẩn',
      send: send,
      content: (_) => Text(
        !toClean
            ? 'Phòng $code sẽ chuyển từ Sạch sang Bẩn.'
            : room.status == HousekeepingStatus.dirty
            ? 'Phòng $code sẽ chuyển từ Bẩn sang Sạch.'
            : 'Phòng $code đã tới giờ out. '
                  'Ghi nhận đã dọn xong sau khi khách đi.',
      ),
    );
  }
}

/// Hộp xác nhận bắt đầu dọn. Kết quả luôn là true.
class StartCleaningDialog extends StatelessWidget {
  const StartCleaningDialog({
    super.key,
    required this.roomCode,
    required this.facilityName,
    required this.send,
  });

  final String roomCode;
  final String? facilityName;
  final Future<bool> Function(String idempotencyKey) send;

  @override
  Widget build(BuildContext context) => WriteDialog(
    title: 'Xác nhận bắt đầu dọn',
    facilityName: facilityName,
    submitLabel: 'Bắt đầu dọn',
    // Câu của máy chủ cho hai lỗi này có mã đơn
    rejectionText: (error) =>
        error.status == 404 || error.code == 'CLEANING_TASK_ORDER_CANCELLED'
        ? 'Việc dọn phòng $roomCode không còn nữa. '
              'Đóng để xem danh sách mới.'
        : null,
    send: send,
    content: (_) => Text(
      'Phòng $roomCode sẽ chuyển sang Đang dọn '
      'để cả nhóm biết đã có người làm.',
    ),
  );
}
