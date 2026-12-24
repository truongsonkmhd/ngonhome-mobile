import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/format/money.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../orders/ui/order_widgets.dart';
import '../data/customer.dart';
import '../data/guest_repository.dart';
import 'guest_controllers.dart';

/// Mở lịch sử đặt đè lên danh bạ. Hết phiên là bị gỡ cùng.
void openCustomerHistory(
  BuildContext context, {
  required SessionController session,
  required GuestRepository repository,
  required int customerId,
  required DateTime Function() now,
  required void Function(BuildContext context, int code) onOpenOrder,
}) {
  // Chạm đúp chỉ mở một lần
  if (ModalRoute.isCurrentOf(context) == false) return;
  unawaited(
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CustomerHistoryPage(
          session: session,
          repository: repository,
          customerId: customerId,
          now: now,
          onOpenOrder: onOpenOrder,
        ),
      ),
    ),
  );
}

/// Lịch sử đặt của một khách, chỉ xem.
class CustomerHistoryPage extends StatelessWidget {
  const CustomerHistoryPage({
    super.key,
    required this.session,
    required this.repository,
    required this.customerId,
    this.now = DateTime.now,
    required this.onOpenOrder,
  });

  final SessionController session;
  final GuestRepository repository;
  final int customerId;
  final DateTime Function() now;
  final void Function(BuildContext context, int code) onOpenOrder;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Lịch sử đặt',
    body: (_, user) => _HistoryPanel(
      repository: repository,
      user: user,
      reloadPermissions: session.reloadPermissions,
      customerId: customerId,
      now: now,
      onOpenOrder: onOpenOrder,
    ),
  );
}

class _HistoryPanel extends StatefulWidget {
  const _HistoryPanel({
    required this.repository,
    required this.user,
    required this.reloadPermissions,
    required this.customerId,
    required this.now,
    required this.onOpenOrder,
  });

  final GuestRepository repository;
  final CurrentUser user;
  final ReloadPermissions reloadPermissions;
  final int customerId;
  final DateTime Function() now;
  final void Function(BuildContext context, int code) onOpenOrder;

  @override
  State<_HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends State<_HistoryPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late CustomerHistoryController _controller;

  @override
  CustomerHistoryController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_HistoryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.customerId != oldWidget.customerId) {
      _controller.dispose();
      _open();
    }
  }

  void _open() {
    _controller = CustomerHistoryController(
      repository: widget.repository,
      user: widget.user,
      reloadPermissions: widget.reloadPermissions,
      customerId: widget.customerId,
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
        return const NotAllowedMessage(
          'Tài khoản của bạn chưa được xem danh bạ khách',
        );
      }
      final staleSince = c.staleSince;
      final rows = _rows(c);
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) StaleBanner(since: staleSince),
            Expanded(
              child: RefreshIndicator(
                onRefresh: c.refresh,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  itemCount: rows.length,
                  itemBuilder: (_, i) => rows[i],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  List<Widget> _rows(CustomerHistoryController c) {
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
    final history = c.history;
    if (history == null) {
      return const [ListSkeleton(label: 'Đang tải lịch sử đặt')];
    }
    final items = history.items;
    return [
      _Summary(history: history),
      if (items.isEmpty)
        const StateMessage(
          icon: Icons.receipt_long_outlined,
          title: 'Khách chưa có đơn nào',
        )
      else
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: MutedText(
            history.orderCount > items.length
                ? '${items.length} lần đặt gần nhất trên '
                      '${history.orderCount}, mới nhất trước'
                : '${items.length} lần đặt, mới nhất trước',
          ),
        ),
      for (final stay in items)
        _StayCard(
          key: ValueKey(stay.code),
          stay: stay,
          onOpen: () => widget.onOpenOrder(context, stay.code),
        ),
    ];
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.history});

  final CustomerStays history;

  @override
  Widget build(BuildContext context) {
    final CustomerStays(:note, :lastCheckInAt, :totalSpent) = history;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 4,
          children: [
            Text(
              history.customerName,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text('Đã ở: ${history.completedCount} lần'),
            Text('Đã huỷ hoặc không đến: ${history.cancelledCount} lần'),
            Text(
              'Lần gần nhất: '
              '${lastCheckInAt == null ? 'chưa có' : formatDateDisplay(vietnamDateOf(lastCheckInAt))}',
            ),
            if (totalSpent != null)
              Text('Tổng đã chi: ${formatDong(totalSpent)}'),
            if (note != null && note.isNotEmpty)
              MutedText('Ghi chú về khách: $note'),
          ],
        ),
      ),
    );
  }
}

class _StayCard extends StatelessWidget {
  const _StayCard({super.key, required this.stay, required this.onOpen});

  final CustomerStay stay;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final orderTotal = stay.orderTotal;
    return TapCard(
      onTap: onOpen,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 4,
          children: [
            Text(
              'Đơn ${stay.code}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            OrderStatusBadge(statusCode: stay.statusCode),
          ],
        ),
        Text('Phòng ${stay.roomCode} · ${stay.facilityName}'),
        MutedText('Nhận ${formatVietnamDateTime(stay.checkInAt)}'),
        MutedText('Trả ${formatVietnamDateTime(stay.checkOutAt)}'),
        if (orderTotal != null) Text('Tổng đơn: ${formatDong(orderTotal)}'),
      ],
    );
  }
}
