import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../data/room_state.dart';
import 'room_board_controller.dart';

/// Thẻ một phòng. Phần chữ đọc liền thành một, nút là một mục riêng.
class RoomCard extends StatelessWidget {
  const RoomCard({
    super.key,
    required this.entry,
    required this.showButton,
    required this.updating,
    required this.onReport,
  });

  final RoomEntry entry;
  final bool showButton;

  /// Đã gửi lệnh ghi, danh sách chưa tải lại xong.
  final bool updating;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final room = entry.room;
    final food = entry.food;
    final reportedAt = room.foodReportedAt;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Phòng ${room.roomCode}',
                          style: text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        _StateBadge(state: entry.state),
                      ],
                    ),
                    Text(entry.reason, style: text.bodyMedium),
                    if (food != null) ...[
                      Text(
                        'Khách có đồ ăn',
                        style: text.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(food, style: text.bodyMedium),
                      if (reportedAt != null)
                        Text(
                          'Báo lúc ${formatVietnamTime(reportedAt)} '
                          '${formatDateDisplay(vietnamToday(reportedAt))}',
                          style: text.bodyMedium?.copyWith(
                            color: AppColors.textMuted,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              if (showButton) _button(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _button() {
    final dirty = entry.state == RoomState.dirty;
    final label = updating
        ? 'Đang cập nhật…'
        : dirty
        ? 'Đã dọn xong'
        : 'Báo bẩn';
    final child = Text(
      label,
      semanticsLabel: '$label, phòng ${entry.room.roomCode}',
      textAlign: TextAlign.center,
    );
    final onPressed = updating ? null : onReport;
    return dirty
        ? FilledButton(onPressed: onPressed, child: child)
        : OutlinedButton(onPressed: onPressed, child: child);
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge({required this.state});

  final RoomState state;

  @override
  Widget build(BuildContext context) {
    final (label, color, background, border) = switch (state) {
      RoomState.dirty => (
        'Bẩn',
        AppColors.errorText,
        AppColors.errorBackground,
        AppColors.errorBorder,
      ),
      RoomState.soon => (
        'Sắp bẩn',
        AppColors.warningText,
        AppColors.warningBackground,
        AppColors.warningBorder,
      ),
      RoomState.occupied => (
        'Có khách',
        AppColors.neutralText,
        AppColors.neutralBackground,
        AppColors.neutralBorder,
      ),
      RoomState.clean => (
        'Sạch',
        AppColors.okText,
        AppColors.okBackground,
        AppColors.okBorder,
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: background,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelLarge
              ?.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
      ),
    );
  }
}
