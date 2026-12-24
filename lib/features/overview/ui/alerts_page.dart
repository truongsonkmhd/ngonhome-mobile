import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/state_widgets.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/overview.dart';
import '../data/overview_repository.dart';
import 'live_controller.dart';
import 'live_panel.dart';

/// Màn Cảnh báo đang mở. Chỉ đọc: cảnh báo tự mất khi nguyên nhân được xử lý.
class AlertsPage extends StatelessWidget {
  const AlertsPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.now = DateTime.now,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final OverviewRepository repository;
  final CheckoutScheduleRepository schedules;
  final OverviewFacilityMemory memory;
  final DateTime Function() now;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Cảnh báo',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => LivePanel<OpenAlerts>(
      fetch: (facilityId) => repository.alerts(facilityId: facilityId),
      schedules: schedules,
      user: user,
      memory: memory,
      now: now,
      loadingLabel: 'Đang tải cảnh báo',
      deniedText: 'Tài khoản của bạn chưa được xem cảnh báo',
      builder: (context, data, _) {
        final OpenAlerts(:items, :count) = data;
        if (items.isEmpty) {
          return const [
            StateMessage(
              icon: Icons.check_circle_outline,
              title: 'Không có cảnh báo',
              detail: 'Mọi việc đang ổn.',
            ),
          ];
        }
        return [
          Semantics(
            header: true,
            child: Text(
              'Đang mở: $count cảnh báo',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            [
              if (count > items.length)
                'Đang hiện ${items.length} cảnh báo mở sớm nhất.',
              'Cảnh báo tự mất khi nguyên nhân được xử lý.',
            ].join(' '),
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppColors.textMuted),
          ),
          const SizedBox(height: 12),
          for (final alert in items)
            _AlertCard(key: ValueKey(alert.id), alert: alert),
        ];
      },
    ),
  );
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({super.key, required this.alert});

  final OpenAlert alert;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final kind = alert.kind;
    final severe = kind?.severe ?? false;
    final color = severe ? AppColors.errorText : AppColors.warningText;
    final opened = alert.openedAt;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Card(
          semanticContainer: false,
          color: severe ? AppColors.errorBackground : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Icon(
                      severe
                          ? Icons.error_outline
                          : Icons.warning_amber_outlined,
                      size: 20,
                      color: color,
                    ),
                    Expanded(
                      child: Text(
                        kind?.label ?? alert.kindCode,
                        style: text.titleSmall?.copyWith(color: color),
                      ),
                    ),
                  ],
                ),
                Text(alert.message),
                Text(
                  'Từ ${formatVietnamTime(opened)} '
                  '${formatDateDisplay(vietnamDateOf(opened))}',
                  style: text.bodyMedium?.copyWith(color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
