import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/report.dart';
import '../data/report_repository.dart';
import 'report_sections.dart';
import 'reports_controller.dart';

/// Màn Báo cáo, chỉ xem. Cố ý không có xuất file.
class ReportsPage extends StatelessWidget {
  const ReportsPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.now = DateTime.now,
    required this.onOpenOrder,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final ReportRepository repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final ReportFilterMemory memory;
  final DateTime Function() now;

  /// Null khi người xem không mở được chi tiết đơn.
  final void Function(BuildContext context, int code)? onOpenOrder;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Báo cáo',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => _ReportsPanel(
      repository: repository,
      schedules: schedules,
      user: user,
      memory: memory,
      now: now,
      reloadPermissions: session.reloadPermissions,
      onOpenOrder: onOpenOrder,
    ),
  );
}

class _ReportsPanel extends StatefulWidget {
  const _ReportsPanel({
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    required this.now,
    required this.reloadPermissions,
    required this.onOpenOrder,
  });

  final ReportRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final ReportFilterMemory memory;
  final DateTime Function() now;
  final Future<Set<String>> Function() reloadPermissions;
  final void Function(BuildContext context, int code)? onOpenOrder;

  @override
  State<_ReportsPanel> createState() => _ReportsPanelState();
}

class _ReportsPanelState extends State<_ReportsPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late ReportsController _controller;

  @override
  ReportsController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_ReportsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.memory != oldWidget.memory) {
      _controller.dispose();
      _open();
    }
  }

  void _open() {
    _controller = ReportsController(
      repository: widget.repository,
      fetchFacilities: widget.schedules.facilities,
      user: widget.user,
      memory: widget.memory,
      now: widget.now,
      reloadPermissions: widget.reloadPermissions,
    );
    startLive();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final controller = _controller;
      if (!controller.allowed) {
        return const NotAllowedMessage(
          'Tài khoản của bạn chưa được xem báo cáo',
        );
      }
      final staleSince = controller.staleSince;
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) StaleBanner(since: staleSince),
            Expanded(
              child: RefreshIndicator(
                onRefresh: controller.refresh,
                child: ListView(
                  // Đổi báo cáo thì về đầu danh sách
                  key: ValueKey(controller.section),
                  // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  children: [..._filters(controller), ..._content(controller)],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  List<Widget> _filters(ReportsController controller) {
    final sections = controller.sections;
    final range = controller.range;
    return [
      if (sections.length > 1)
        ChipGroup(
          label: 'Loại báo cáo',
          children: [
            for (final s in sections)
              ChoiceChip(
                label: Text(s.label),
                selected: s == controller.section,
                onSelected: (_) => controller.setSection(s),
              ),
          ],
        )
      else
        for (final s in sections)
          Semantics(
            header: true,
            child: Text(s.label, style: Theme.of(context).textTheme.titleLarge),
          ),
      const Divider(height: 24),
      ChipGroup(
        label: 'Kỳ báo cáo',
        children: [
          for (final p in ReportPeriod.values)
            ChoiceChip(
              label: Text(p.label),
              selected: p == controller.period,
              onSelected: (_) => controller.setPeriod(p),
            ),
        ],
      ),
      const SizedBox(height: 8),
      if (controller.showFacilityPicker) ...[
        FacilityButton(
          selectedId: controller.facilityId,
          nameOf: controller.facilityName,
          activeFacilities: () => controller.activeFacilities,
          onSelected: controller.setFacility,
        ),
        const SizedBox(height: 8),
      ],
      Text(
        formatReportDates(range.from, range.to),
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 4),
    ];
  }

  List<Widget> _content(ReportsController controller) {
    final error = controller.error;
    if (error != null) {
      return [
        StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: controller.retry,
            child: const Text('Thử lại'),
          ),
        ),
      ];
    }
    final data = controller.data;
    final loadedAt = controller.loadedAt;
    if (data == null || loadedAt == null) {
      return const [
        SizedBox(height: 8),
        ListSkeleton(label: 'Đang tải báo cáo'),
      ];
    }
    return [
      MutedText(
        'Cập nhật lúc ${formatVietnamTime(loadedAt)}, kéo xuống để tải lại',
      ),
      const SizedBox(height: 8),
      ...switch (data) {
        OverviewReport() => overviewSection(data),
        CollectionReport() => collectionSection(
          data,
          group: controller.group,
          onGroup: controller.setGroup,
        ),
        OccupancyReport() => occupancySection(data),
        DebtReport() => [
          DebtSection(
            // Đổi kỳ hay cơ sở thì danh sách thu lại
            key: ValueKey(controller.range),
            report: data,
            onOpenOrder: widget.onOpenOrder,
          ),
        ],
      },
    ];
  }
}
