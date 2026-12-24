import 'package:flutter/material.dart';

import '../time/vietnam_time.dart';

/// Chọn ngày: lùi, tiến một ngày, hoặc bấm vào ngày để mở lịch.
class DateStepper extends StatelessWidget {
  const DateStepper({
    super.key,
    required this.date,
    required this.today,
    required this.firstDate,
    required this.lastDate,
    this.label,
    required this.onChanged,
  });

  final DateTime date;
  final DateTime today;
  final DateTime firstDate;
  final DateTime lastDate;

  /// Chữ thay cho ngày, mặc định là ngày kèm "Hôm nay".
  final String? label;

  /// Có thể nhận ngày ngoài giới hạn khi lùi, tiến.
  final ValueChanged<DateTime> onChanged;

  void _step(int days) =>
      onChanged(DateTime.utc(date.year, date.month, date.day + days));

  Future<void> _pick(BuildContext context) async {
    // Hộp chọn ngày làm việc với ngày không có múi giờ
    DateTime plain(DateTime d) => DateTime(d.year, d.month, d.day);
    final picked = await showDatePicker(
      context: context,
      useRootNavigator: false,
      initialDate: plain(date),
      currentDate: plain(today),
      firstDate: plain(firstDate),
      lastDate: plain(lastDate),
    );
    if (picked == null || !context.mounted) return;
    onChanged(DateTime.utc(picked.year, picked.month, picked.day));
  }

  @override
  Widget build(BuildContext context) {
    final day = formatDateDisplay(date);
    final label = this.label ?? (date == today ? 'Hôm nay, $day' : day);
    return Row(
      children: [
        IconButton(
          tooltip: 'Ngày trước',
          onPressed: () => _step(-1),
          icon: const Icon(Icons.chevron_left),
        ),
        Expanded(
          child: OutlinedButton(
            onPressed: () => _pick(context),
            child: Text(
              label,
              semanticsLabel: '$label. Chọn ngày',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Ngày sau',
          onPressed: () => _step(1),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}
