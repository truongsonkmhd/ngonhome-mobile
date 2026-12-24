import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../time/vietnam_time.dart';

/// Báo rỗng, lỗi hay thiếu quyền ở giữa màn.
class StateMessage extends StatelessWidget {
  const StateMessage({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final detail = this.detail;
    final action = this.action;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
      child: Column(
        children: [
          Icon(icon, size: 32, color: AppColors.textMuted),
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              title,
              style: text.titleMedium,
              textAlign: TextAlign.center,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 4),
            Text(
              detail,
              style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
              textAlign: TextAlign.center,
            ),
          ],
          if (action != null) ...[const SizedBox(height: 16), action],
        ],
      ),
    );
  }
}

/// Dải cảnh báo hết bề ngang, đặt trên danh sách.
class WarningBanner extends StatelessWidget {
  const WarningBanner({
    super.key,
    required this.text,
    this.icon = Icons.warning_amber_outlined,
  });

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    container: true,
    child: DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.warningBackground,
        border: Border(bottom: BorderSide(color: AppColors.warningBorder)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppColors.warningText),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(color: AppColors.warningText),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Tải lại bị lỗi, đang hiện dữ liệu tải lúc [since].
class StaleBanner extends StatelessWidget {
  const StaleBanner({super.key, required this.since});

  final DateTime since;

  @override
  Widget build(BuildContext context) => WarningBanner(
    icon: Icons.sync_problem_outlined,
    text: 'Chưa cập nhật được, dữ liệu lúc ${formatVietnamTime(since)}',
  );
}

/// Khung chờ của danh sách thẻ, đứng yên. [label] cho trình đọc màn hình.
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({super.key, required this.label, this.count = 4});

  final String label;
  final int count;

  static Widget _bar(double width) => Container(
    width: width,
    height: 14,
    decoration: BoxDecoration(
      color: AppColors.kim100,
      borderRadius: BorderRadius.circular(4),
    ),
  );

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    container: true,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < count; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [_bar(160), const SizedBox(height: 12), _bar(220)],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Nhóm chip tự xuống dòng, [label] là tên nhóm cho trình đọc màn hình.
class ChipGroup extends StatelessWidget {
  const ChipGroup({super.key, required this.label, required this.children});

  final String label;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    explicitChildNodes: true,
    label: label,
    child: Wrap(spacing: 8, runSpacing: 4, children: children),
  );
}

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

/// Cả màn khi người xem thiếu quyền.
class NotAllowedMessage extends StatelessWidget {
  const NotAllowedMessage(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: StateMessage(icon: Icons.lock_outline, title: title),
    ),
  );
}

/// Thẻ trong danh sách, cả thẻ là một nút và được đọc liền một lượt.
class TapCard extends StatelessWidget {
  const TapCard({super.key, required this.onTap, required this.children});

  /// Null thì thẻ chỉ để xem.
  final VoidCallback? onTap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: MergeSemantics(
      child: Semantics(
        button: onTap != null,
        child: Card(
          semanticContainer: false,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 4,
                children: children,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
