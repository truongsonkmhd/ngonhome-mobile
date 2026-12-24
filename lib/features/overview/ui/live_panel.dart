import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import 'live_controller.dart';

/// Khung chung của Tổng quan và Cảnh báo: chọn cơ sở, giờ cập nhật, tải lại, báo
/// lỗi. Người thiếu `booking.view` thì không gọi máy chủ.
class LivePanel<T extends Object> extends StatefulWidget {
  const LivePanel({
    super.key,
    required this.fetch,
    required this.schedules,
    required this.user,
    required this.memory,
    required this.now,
    required this.loadingLabel,
    required this.deniedText,
    required this.builder,
  });

  final Future<T> Function(int? facilityId) fetch;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final OverviewFacilityMemory memory;
  final DateTime Function() now;
  final String loadingLabel;
  final String deniedText;

  /// Nội dung khi đã có dữ liệu.
  final List<Widget> Function(BuildContext context, T data, int? facilityId)
  builder;

  @override
  State<LivePanel<T>> createState() => _LivePanelState<T>();
}

class _LivePanelState<T extends Object> extends State<LivePanel<T>>
    with WidgetsBindingObserver {
  /// Null khi người xem không có quyền.
  LiveController<T>? _controller;

  /// App đã bị che hẳn, trở lại thì phải tải ngay.
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  @override
  void didUpdateWidget(LivePanel<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.schedules != oldWidget.schedules ||
        widget.memory != oldWidget.memory) {
      _controller?.dispose();
      _open();
    }
  }

  void _open() {
    if (!widget.user.permissions.contains('booking.view')) {
      _controller = null;
      return;
    }
    final controller = _controller = LiveController<T>(
      fetchData: (facilityId) => widget.fetch(facilityId),
      fetchFacilities: widget.schedules.facilities,
      userId: widget.user.id,
      memory: widget.memory,
      now: widget.now,
    );
    final state = WidgetsBinding.instance.lifecycleState;
    _wasHidden = _isHidden(state);
    if (!_wasHidden) controller.loadNow();
    controller.setAutoRefresh(
      state == null || state == AppLifecycleState.resumed,
    );
  }

  static bool _isHidden(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    AppLifecycleState.inactive || AppLifecycleState.resumed || null => false,
  };

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isHidden(state)) _wasHidden = true;
    final resumed = state == AppLifecycleState.resumed;
    final controller = _controller;
    controller?.setAutoRefresh(resumed);
    if (!resumed) return;
    if (_wasHidden) {
      _wasHidden = false;
      controller?.loadNow();
    } else if (controller != null && controller.isDue) {
      controller.refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return Center(
        child: SingleChildScrollView(
          child: StateMessage(
            icon: Icons.lock_outline,
            title: widget.deniedText,
          ),
        ),
      );
    }
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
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
                    // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (controller.showFacilityPicker) ...[
                        FacilityButton(
                          selectedId: controller.facilityId,
                          nameOf: controller.facilityName,
                          activeFacilities: () => controller.activeFacilities,
                          onSelected: controller.setFacility,
                        ),
                        const SizedBox(height: 12),
                      ],
                      ..._content(context, controller),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _content(BuildContext context, LiveController<T> controller) {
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
      return [ListSkeleton(label: widget.loadingLabel)];
    }
    return [
      Text(
        'Cập nhật lúc ${formatVietnamTime(loadedAt)}, tự tải lại mỗi 30 giây',
        style: Theme.of(context).textTheme.bodyMedium
            ?.copyWith(color: AppColors.textMuted),
      ),
      const SizedBox(height: 12),
      ...widget.builder(context, data, controller.facilityId),
    ];
  }
}
