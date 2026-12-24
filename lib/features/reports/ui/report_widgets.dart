import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/ui/state_widgets.dart';

/// Tiêu đề một phần của báo cáo.
class ReportHeading extends StatelessWidget {
  const ReportHeading(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

/// Thẻ một con số: tên, số, câu phụ, thanh tỷ lệ. Đọc liền một lượt.
class ReportFigure extends StatelessWidget {
  const ReportFigure({
    super.key,
    required this.label,
    required this.value,
    this.notes = const [],
    this.percent,
    this.large = false,
  });

  final String label;
  final String value;
  final List<String> notes;

  /// Từ 0 tới 100, chỉ để nhìn; số đã có trong [value] hoặc [notes].
  final double? percent;

  /// Số chính của báo cáo.
  final bool large;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final percent = this.percent;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Card(
          semanticContainer: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [
                // Số dài, chữ to thì số xuống dòng dưới
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  children: [
                    Text(label, style: text.bodyLarge),
                    Text(
                      value,
                      style: (large ? text.headlineSmall : text.titleMedium)
                          ?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                  ],
                ),
                if (percent != null)
                  ExcludeSemantics(
                    child: LinearProgressIndicator(
                      value: (percent / 100).clamp(0, 1),
                      minHeight: 6,
                      color: AppColors.accent,
                      backgroundColor: AppColors.kim100,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                for (final note in notes) MutedText(note),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
