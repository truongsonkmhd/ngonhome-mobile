import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../housekeeping/data/housekeeping_room.dart';

/// Chữ phụ, màu nhạt.
class MutedText extends StatelessWidget {
  const MutedText(this.data, {super.key});

  final String data;

  @override
  Widget build(BuildContext context) => Text(
    data,
    style: Theme.of(context).textTheme.bodyMedium
        ?.copyWith(color: AppColors.textMuted),
  );
}

TextStyle? _strong(BuildContext context) => Theme.of(context)
    .textTheme
    .titleMedium
    ?.copyWith(
      fontWeight: FontWeight.w700,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

/// Số phòng và tình trạng dọn.
class RoomHeading extends StatelessWidget {
  const RoomHeading({super.key, required this.code, required this.status});

  final String code;
  final HousekeepingStatus status;

  @override
  Widget build(BuildContext context) => Wrap(
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: 12,
    runSpacing: 4,
    children: [
      Text('Phòng $code', style: _strong(context)),
      _CleanBadge(status: status),
    ],
  );
}

/// Giá cho cả khung giờ. [length] ghi cạnh giá, để không ai hiểu nhầm là giá
/// một đêm.
class StayPrice extends StatelessWidget {
  const StayPrice({super.key, required this.price, required this.length});

  final int? price;
  final String length;

  @override
  Widget build(BuildContext context) {
    final price = this.price;
    if (price == null) return const MutedText('Chưa có giá');
    return Wrap(
      spacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(formatDong(price), style: _strong(context)),
        MutedText('/ $length'),
      ],
    );
  }
}

class QuoteButton extends StatelessWidget {
  const QuoteButton({
    super.key,
    required this.roomCode,
    required this.onPressed,
  });

  final String roomCode;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: onPressed,
    child: Text('Báo giá phòng $roomCode'),
  );
}

/// Khác nhau ở cả chữ lẫn biểu tượng, không chỉ ở màu.
class _CleanBadge extends StatelessWidget {
  const _CleanBadge({required this.status});

  final HousekeepingStatus status;

  @override
  Widget build(BuildContext context) {
    final (label, icon, color) = switch (status) {
      HousekeepingStatus.clean => (
        'Sạch',
        Icons.check_circle_outline,
        AppColors.okText,
      ),
      HousekeepingStatus.dirty => (
        'Chưa dọn',
        Icons.cleaning_services_outlined,
        AppColors.warningText,
      ),
    };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Icon(icon, size: 18, color: color),
        Text(
          label,
          style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color),
        ),
      ],
    );
  }
}
