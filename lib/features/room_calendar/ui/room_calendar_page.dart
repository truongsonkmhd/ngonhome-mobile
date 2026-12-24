import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/date_stepper.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/room_calendar.dart';
import '../data/room_calendar_repository.dart';
import 'day_plan.dart';
import 'room_calendar_controller.dart';
import 'room_day_card.dart';

/// Màn Lịch phòng một ngày, tự tải lại mỗi 30 giây.
class RoomCalendarPage extends StatelessWidget {
  const RoomCalendarPage({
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
  final RoomCalendarRepository repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final RoomCalendarMemory memory;
  final DateTime Function() now;

  /// Null khi người xem không được mở chi tiết đơn.
  final void Function(BuildContext context, int code)? onOpenOrder;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Lịch phòng',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => _CalendarPanel(
      repository: repository,
      schedules: schedules,
      user: user,
      memory: memory,
      now: now,
      onOpenOrder: onOpenOrder,
    ),
  );
}

class _CalendarPanel extends StatefulWidget {
  const _CalendarPanel({
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    required this.now,
    required this.onOpenOrder,
  });

  final RoomCalendarRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final RoomCalendarMemory memory;
  final DateTime Function() now;
  final void Function(BuildContext context, int code)? onOpenOrder;

  @override
  State<_CalendarPanel> createState() => _CalendarPanelState();
}

class _CalendarPanelState extends State<_CalendarPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late RoomCalendarController _controller;

  @override
  RoomCalendarController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_CalendarPanel oldWidget) {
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
    _controller = RoomCalendarController(
      repository: widget.repository,
      fetchFacilities: widget.schedules.facilities,
      user: widget.user,
      memory: widget.memory,
      now: widget.now,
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
      final c = _controller;
      if (!c.allowed) {
        return const Center(
          child: SingleChildScrollView(
            child: StateMessage(
              icon: Icons.lock_outline,
              title: 'Tài khoản của bạn chưa được xem lịch phòng',
            ),
          ),
        );
      }
      final plan = c.plan;
      final rows = plan == null ? const <Widget>[] : _rows(context, c, plan);
      final staleSince = c.staleSince;
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) StaleBanner(since: staleSince),
            // Ghim trên cùng: lọc này là để tìm phòng bán ngay
            if (c.show == RoomDayFilter.freeAllDay && c.date == c.today)
              const WarningBanner(
                text:
                    'Có thể còn khách ở quá giờ từ hôm trước mà lịch không '
                    'hiện. Hỏi lại trước khi giao phòng.',
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: c.refresh,
                child: CustomScrollView(
                  // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.all(16),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 8,
                          children: [
                            _filters(c, plan),
                            ..._state(c, plan, rows),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      sliver: SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) => rows[i],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  static Widget _filters(RoomCalendarController c, List<FacilityDay>? plan) {
    int countOf(RoomDayFilter filter) => [
      for (final f in plan ?? const <FacilityDay>[])
        ...f.rooms.where(filter.matches),
    ].length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        DateStepper(
          date: c.date,
          today: c.today,
          firstDate: RoomCalendarController.firstDate,
          lastDate: RoomCalendarController.lastDate,
          onChanged: c.setDate,
        ),
        if (c.showFacilityPicker)
          FacilityButton(
            selectedId: c.facilityId,
            nameOf: c.facilityName,
            activeFacilities: () => c.activeFacilities,
            onSelected: c.setFacility,
          ),
        ChipGroup(
          label: 'Hiện phòng',
          children: [
            for (final filter in RoomDayFilter.values)
              ChoiceChip(
                label: Text(
                  plan == null
                      ? filter.label
                      : '${filter.label} (${countOf(filter)})',
                ),
                selected: filter == c.show,
                onSelected: (_) => c.setShow(filter),
              ),
          ],
        ),
      ],
    );
  }

  /// Phần giữa bộ lọc và danh sách phòng.
  static List<Widget> _state(
    RoomCalendarController c,
    List<FacilityDay>? plan,
    List<Widget> rows,
  ) {
    final error = c.error;
    if (error != null) {
      return [
        StateMessage(
          icon: Icons.error_outline,
          title: error,
          action: OutlinedButton(
            onPressed: c.retry,
            child: const Text('Thử lại'),
          ),
        ),
      ];
    }
    final loadedAt = c.loadedAt;
    if (plan == null || loadedAt == null) {
      return const [ListSkeleton(label: 'Đang tải lịch phòng')];
    }
    if (rows.isEmpty) {
      return [
        StateMessage(
          icon: Icons.meeting_room_outlined,
          title: plan.isEmpty ? 'Chưa có phòng nào' : 'Không có phòng khớp',
          detail: plan.isEmpty ? null : 'Chọn "Tất cả" để xem mọi phòng.',
        ),
      ];
    }
    return [
      OrderMutedText(
        'Cập nhật lúc ${formatVietnamTime(loadedAt)}, tự tải lại mỗi 30 giây',
      ),
      const OrderMutedText(
        'Khoảng trống chưa trừ giờ dọn sau khách. Khách ở quá giờ trả từ hôm '
        'trước không hiện ở đây.',
      ),
    ];
  }

  List<Widget> _rows(
    BuildContext context,
    RoomCalendarController c,
    List<FacilityDay> plan,
  ) {
    final (:from, :to) = c.period!;
    final open = widget.onOpenOrder;
    final onOpen = open == null ? null : (int code) => open(context, code);
    final codes = {
      for (final f in plan)
        for (final r in f.rooms) r.room.id: r.room.code,
    };
    final rows = <Widget>[];
    for (final facility in plan) {
      final all = c.show == RoomDayFilter.all;
      final rooms = facility.rooms.where(c.show.matches).toList();
      final loose = <(String, List<CalendarOrder>)>[
        if (all && facility.unassigned.isNotEmpty)
          ('Phòng chưa xếp', facility.unassigned),
        if (all && facility.elsewhere.isNotEmpty)
          ('Đơn ở phòng không có trên lịch', facility.elsewhere),
      ];
      if (rooms.isEmpty && loose.isEmpty) continue;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          child: Semantics(
            header: true,
            child: Text(
              c.facilityName(facility.facilityId),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      );
      for (final (title, orders) in loose) {
        rows.add(
          LooseOrdersCard(
            title: title,
            orders: orders,
            from: from,
            to: to,
            lastRoomOf: (o) => o.unassigned ? codes[o.roomId] : null,
            onOpen: onOpen,
          ),
        );
      }
      for (final day in rooms) {
        rows.add(
          RoomDayCard(
            key: ValueKey(day.room.id),
            day: day,
            from: from,
            to: to,
            onOpen: onOpen,
          ),
        );
      }
    }
    return rows;
  }
}
