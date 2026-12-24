import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../time/vietnam_time.dart';

/// Nút ngày giờ Việt Nam: bấm thì chọn ngày rồi chọn giờ. Bỏ dở bước nào cũng
/// giữ nguyên giá trị cũ.
class StampField extends StatelessWidget {
  const StampField({
    super.key,
    required this.label,
    required this.value,
    required this.suggested,
    required this.today,
    required this.error,
    this.enabled = true,
    required this.onPicked,
  });

  static final _firstDate = DateTime(2020);
  static final _lastDate = DateTime(2100, 12, 31);

  final String label;
  final DateTime? value;

  /// Giá trị mở sẵn trong bảng chọn khi chưa có [value].
  final DateTime suggested;
  final DateTime today;
  final String? error;
  final bool enabled;
  final ValueChanged<DateTime> onPicked;

  Future<void> _pick(BuildContext context) async {
    // Hộp chọn ngày làm việc với ngày không có múi giờ
    DateTime plain(DateTime d) => DateTime(d.year, d.month, d.day);
    final initial = value ?? suggested;
    // Không dùng Navigator gốc: hết phiên thì bảng chọn phải mất theo màn
    final date = await showDatePicker(
      context: context,
      useRootNavigator: false,
      helpText: '$label: chọn ngày',
      initialDate: plain(vietnamDateOf(initial)),
      currentDate: plain(today),
      firstDate: _firstDate,
      lastDate: _lastDate,
    );
    if (date == null || !context.mounted) return;
    final [hour, minute] = [
      for (final part in formatVietnamTime(initial).split(':')) int.parse(part),
    ];
    final time = await showTimePicker(
      context: context,
      useRootNavigator: false,
      helpText: '$label: chọn giờ',
      initialTime: TimeOfDay(hour: hour, minute: minute),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (time == null || !context.mounted) return;
    // Bị khoá trong lúc bảng chọn đang mở
    if (!(context.widget as StampField).enabled) return;
    onPicked(vietnamInstant(date, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final value = this.value;
    final error = this.error;
    final stamp = value == null ? 'Chọn ngày và giờ' : formatStamp(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ExcludeSemantics(
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: enabled ? () => _pick(context) : null,
          style: error == null
              ? null
              : OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.error),
                ),
          icon: const Icon(Icons.schedule),
          label: Text(stamp, semanticsLabel: '$label: $stamp'),
        ),
        if (error != null) ...[
          const SizedBox(height: 4),
          Semantics(
            liveRegion: true,
            child: Text(error, style: const TextStyle(color: AppColors.error)),
          ),
        ],
      ],
    );
  }
}
