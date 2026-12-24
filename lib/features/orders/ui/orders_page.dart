import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/guest_search_box.dart';
import '../../../core/ui/paged_list_view.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'edit_order_page.dart';
import 'order_detail_page.dart';
import 'order_widgets.dart';
import 'orders_controller.dart';
import 'stay_actions.dart';

/// Màn Đặt phòng: tìm và xem đơn.
class OrdersPage extends StatelessWidget {
  const OrdersPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.now = DateTime.now,
    this.onOpenRooms,
    this.edit,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final OrderRepository repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final OrderFilterMemory memory;
  final DateTime Function() now;
  final OpenRooms? onOpenRooms;
  final EditOrderTools? edit;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Đặt phòng',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (context, user) => user.permissions.contains('booking.view')
        ? _OrdersPanel(
            repository: repository,
            schedules: schedules,
            user: user,
            memory: memory,
            now: now,
            onOpen: (code) => openOrderDetail(
              context,
              session: session,
              repository: repository,
              schedules: schedules,
              code: code,
              now: now,
              onOpenRooms: onOpenRooms,
              edit: edit,
            ),
          )
        : const NotAllowedMessage(
            'Tài khoản của bạn chưa được xem đơn đặt phòng',
          ),
  );
}

class _OrdersPanel extends StatefulWidget {
  const _OrdersPanel({
    required this.repository,
    required this.schedules,
    required this.user,
    required this.memory,
    required this.now,
    required this.onOpen,
  });

  final OrderRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final OrderFilterMemory memory;
  final DateTime Function() now;
  final ValueChanged<int> onOpen;

  @override
  State<_OrdersPanel> createState() => _OrdersPanelState();
}

class _OrdersPanelState extends State<_OrdersPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late OrdersController _controller;
  final _keyword = TextEditingController();

  @override
  OrdersController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_OrdersPanel oldWidget) {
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
    _controller = OrdersController(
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

  /// Đổi bộ lọc thì áp dụng luôn chữ đang có trong ô, để danh sách luôn khớp
  /// với những gì thấy trên màn.
  void _filter(OrderQuery filter) =>
      _controller.setFilter(filter.copyWith(keyword: _keyword.text.trim()));

  void _clearFilter() {
    _keyword.clear();
    _controller.setFilter(const OrderQuery());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final c = _controller;
      return PagedListView(
        controller: c,
        unit: 'đơn',
        header: [
          GuestSearchBox(
            text: _keyword,
            label: 'Tìm đơn',
            helper: c.access.contact
                ? 'Mã đơn, tên khách, số điện thoại'
                : 'Mã đơn, tên khách',
            onCleared: () => c.setFilter(c.filter.copyWith(keyword: '')),
            onSearch: () =>
                c.search(c.filter.copyWith(keyword: _keyword.text.trim())),
          ),
          _Filters(controller: c, onChanged: _filter),
        ],
        emptyIcon: Icons.receipt_long_outlined,
        emptyTitle: 'Không có đơn nào',
        onClearFilter: c.filter.isEmpty ? null : _clearFilter,
        itemBuilder: (order) => OrderCard(
          key: ValueKey(order.code),
          order: order,
          facilityName: c.knownFacilityName(order.facilityId),
          onOpen: () => widget.onOpen(order.code),
        ),
      );
    },
  );
}

class _Filters extends StatelessWidget {
  const _Filters({required this.controller, required this.onChanged});

  final OrdersController controller;
  final ValueChanged<OrderQuery> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final filter = c.filter;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (c.showFacilityPicker)
          FacilityButton(
            selectedId: c.facilityId,
            nameOf: c.facilityName,
            activeFacilities: () => c.activeFacilities,
            onSelected: (id) =>
                onChanged(c.filter.copyWith(facilityId: () => id)),
          ),
        ChipGroup(
          label: 'Trạng thái đơn',
          children: [
            for (final (status, label) in [
              (null, 'Tất cả'),
              for (final s in OrderStatus.values) (s, s.label),
            ])
              ChoiceChip(
                label: Text(label),
                selected: filter.status == status,
                onSelected: (_) =>
                    onChanged(filter.copyWith(status: () => status)),
              ),
          ],
        ),
        ChipGroup(
          label: 'Lọc thêm',
          children: [
            _DateChip(
              label: 'Ngày nhận',
              date: filter.checkInDate,
              today: c.today,
              onChanged: (date) =>
                  onChanged(c.filter.copyWith(checkInDate: () => date)),
            ),
            _DateChip(
              label: 'Ngày trả',
              date: filter.checkOutDate,
              today: c.today,
              onChanged: (date) =>
                  onChanged(c.filter.copyWith(checkOutDate: () => date)),
            ),
            if (c.access.money)
              FilterChip(
                label: const Text('Chưa tất toán'),
                selected: filter.unsettledOnly,
                onSelected: (on) =>
                    onChanged(filter.copyWith(unsettledOnly: on)),
              ),
          ],
        ),
      ],
    );
  }
}

class _DateChip extends StatelessWidget {
  const _DateChip({
    required this.label,
    required this.date,
    required this.today,
    required this.onChanged,
  });

  final String label;
  final DateTime? date;
  final DateTime today;
  final ValueChanged<DateTime?> onChanged;

  Future<void> _pick(BuildContext context) async {
    // Hộp chọn ngày làm việc với ngày không có múi giờ
    DateTime plain(DateTime d) => DateTime(d.year, d.month, d.day);
    final picked = await showDatePicker(
      context: context,
      initialDate: plain(date ?? today),
      currentDate: plain(today),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100, 12, 31),
    );
    if (picked == null || !context.mounted) return;
    onChanged(DateTime.utc(picked.year, picked.month, picked.day));
  }

  @override
  Widget build(BuildContext context) {
    final date = this.date;
    return InputChip(
      avatar: const Icon(Icons.calendar_today_outlined, size: 18),
      label: Text(date == null ? label : '$label ${formatDateDisplay(date)}'),
      selected: date != null,
      showCheckmark: false,
      onPressed: () => _pick(context),
      onDeleted: date == null ? null : () => onChanged(null),
      deleteButtonTooltipMessage: 'Bỏ lọc ${label.toLowerCase()}',
    );
  }
}
