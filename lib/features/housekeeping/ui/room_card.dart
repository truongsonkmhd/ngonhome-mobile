import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../data/room_state.dart';
import 'room_board_controller.dart';

/// Thẻ một phòng. Phần chữ đọc liền thành một, mỗi nút là một mục riêng. Hàm
/// nào null thì không có nút đó.
class RoomCard extends StatelessWidget {
  const RoomCard({
    super.key,
    required this.entry,
    required this.updating,
    this.onStart,
    this.onReport,
    this.onFood,
    this.onClearFood,
  });

  final RoomEntry entry;

  /// Đã gửi lệnh ghi, danh sách chưa tải lại xong: khoá mọi nút.
  final bool updating;
  final VoidCallback? onStart;

  /// Báo sạch hoặc báo bẩn, tuỳ trạng thái phòng.
  final VoidCallback? onReport;

  /// Báo hoặc sửa đồ ăn.
  final VoidCallback? onFood;
  final VoidCallback? onClearFood;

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
              ..._buttons(),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buttons() {
    final onStart = this.onStart;
    final onReport = this.onReport;
    final onFood = this.onFood;
    final onClearFood = this.onClearFood;
    VoidCallback? enabled(VoidCallback action) => updating ? null : action;
    return [
      if (onStart != null)
        OutlinedButton(
          onPressed: enabled(onStart),
          child: _label('Bắt đầu dọn'),
        ),
      if (onReport != null)
        if (entry.needsCleaning)
          FilledButton(
            onPressed: enabled(onReport),
            child: _label('Đã dọn xong', showsProgress: true),
          )
        else
          OutlinedButton(
            onPressed: enabled(onReport),
            child: _label('Báo bẩn', showsProgress: true),
          ),
      if (onFood != null || onClearFood != null)
        Wrap(
          spacing: 8,
          children: [
            if (onFood != null)
              TextButton.icon(
                onPressed: enabled(onFood),
                icon: const Icon(Icons.restaurant_outlined),
                label: _label(
                  entry.food == null ? 'Báo có đồ ăn' : 'Sửa đồ ăn',
                  // Chỉ một chỗ trên thẻ báo đang cập nhật
                  showsProgress: onReport == null,
                ),
              ),
            if (onClearFood != null)
              TextButton.icon(
                onPressed: enabled(onClearFood),
                icon: const Icon(Icons.check),
                label: _label('Đã xử lý đồ ăn'),
              ),
          ],
        ),
    ];
  }

  Widget _label(String action, {bool showsProgress = false}) {
    final label = updating && showsProgress ? 'Đang cập nhật…' : action;
    return Text(
      label,
      semanticsLabel: '$label, phòng ${entry.room.roomCode}',
      textAlign: TextAlign.center,
    );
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
      RoomState.cleaning => (
        'Đang dọn',
        AppColors.infoText,
        AppColors.infoBackground,
        AppColors.infoBorder,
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
