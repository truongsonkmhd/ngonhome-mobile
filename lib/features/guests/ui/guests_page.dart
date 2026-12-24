import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/date_stepper.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/guest_search_box.dart';
import '../../../core/ui/paged_list_view.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/guest_filter.dart';
import '../data/guest_repository.dart';
import 'guest_controllers.dart';

/// Màn Khách lưu trú: ai ở, ai đến, ai đi trong một ngày.
class GuestsPage extends StatelessWidget {
  const GuestsPage({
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
  final GuestRepository repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final GuestFilterMemory memory;
  final DateTime Function() now;
  final void Function(BuildContext context, int code) onOpenOrder;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Khách lưu trú',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => _GuestsPanel(
      repository: repository,
      schedules: schedules,
      user: user,
      memory: memory,
      now: now,
      onOpenOrder: onOpenOrder,
    ),
  );
}

class _GuestsPanel extends StatefulWidget {
  const _GuestsPanel({
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    required this.now,
    required this.onOpenOrder,
  });

  final GuestRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final GuestFilterMemory memory;
  final DateTime Function() now;
  final void Function(BuildContext context, int code) onOpenOrder;

  @override
  State<_GuestsPanel> createState() => _GuestsPanelState();
}

class _GuestsPanelState extends State<_GuestsPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late GuestsController _controller;
  final _keyword = TextEditingController();

  @override
  GuestsController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_GuestsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.memory != oldWidget.memory) {
      _controller.dispose();
      _keyword.clear();
      _open();
    }
  }

  void _open() {
    _controller = GuestsController(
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
    _keyword.dispose();
    super.dispose();
  }

  String get _typed => _keyword.text.trim();

  /// Đổi bộ lọc thì áp dụng luôn chữ đang có trong ô, để danh sách luôn khớp
  /// với những gì thấy trên màn.
  void _filter(GuestFilter filter) =>
      _controller.setFilter(filter.copyWith(keyword: _typed));

  void _clearFilter() {
    _keyword.clear();
    _controller.setFilter(const GuestFilter());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final c = _controller;
      if (!c.allowed) {
        return const NotAllowedMessage(
          'Tài khoản của bạn chưa được xem khách lưu trú',
        );
      }
      return PagedListView(
        controller: c,
        unit: 'khách lưu trú',
        header: [
          GuestSearchBox(
            text: _keyword,
            label: 'Tìm khách lưu trú',
            helper: c.canSearchPhone
                ? 'Mã đơn, tên khách, số điện thoại'
                : 'Mã đơn, tên khách',
            onCleared: () => c.setFilter(c.filter.copyWith(keyword: '')),
            onSearch: () => c.search(c.filter.copyWith(keyword: _typed)),
          ),
          DateStepper(
            date: c.date,
            today: c.today,
            firstDate: GuestsController.firstDate,
            lastDate: GuestsController.lastDate,
            onChanged: (date) => c.setDate(date, keyword: _typed),
          ),
          ChipGroup(
            label: 'Loại ngày',
            children: [
              for (final kind in GuestDateKind.values)
                ChoiceChip(
                  label: Text(kind.label),
                  selected: kind == c.filter.kind,
                  onSelected: (_) => _filter(c.filter.copyWith(kind: kind)),
                ),
            ],
          ),
          ChipGroup(
            label: 'Trạng thái lưu trú',
            children: [
              for (final group in GuestGroup.values)
                ChoiceChip(
                  label: Text(group.label),
                  selected: group == c.filter.group,
                  onSelected: (_) => _filter(c.filter.copyWith(group: group)),
                ),
            ],
          ),
          if (c.showFacilityPicker)
            FacilityButton(
              selectedId: c.facilityId,
              nameOf: c.facilityName,
              activeFacilities: () => c.activeFacilities,
              onSelected: (id) =>
                  _filter(c.filter.copyWith(facilityId: () => id)),
            ),
        ],
        emptyIcon: Icons.bed_outlined,
        emptyTitle: 'Không có khách lưu trú',
        onClearFilter: c.filter == const GuestFilter() ? null : _clearFilter,
        itemBuilder: (order) => OrderCard(
          key: ValueKey(order.code),
          order: order,
          facilityName: c.knownFacilityName(order.facilityId),
          onOpen: () => widget.onOpenOrder(context, order.code),
        ),
      );
    },
  );
}
