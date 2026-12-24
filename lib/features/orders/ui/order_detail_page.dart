import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../../services/ui/add_services_page.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'bill_viewer.dart';
import 'edit_order_page.dart';
import 'order_widgets.dart';
import 'orders_controller.dart';
import 'stay_actions.dart';

/// Mở chi tiết đơn đè lên màn đang xem, nên Back về lại đúng chỗ cũ. Nằm trong
/// Navigator của màn sau đăng nhập: hết phiên là bị gỡ cùng.
///
/// [created]: đơn vừa tạo, thay luôn màn tạo đơn.
void openOrderDetail(
  BuildContext context, {
  required SessionController session,
  required OrderRepository repository,
  required CheckoutScheduleRepository schedules,
  required int code,
  required DateTime Function() now,
  OpenRooms? onOpenRooms,
  EditOrderTools? edit,
  bool created = false,
}) {
  // Chạm đúp chỉ mở một lần
  if (ModalRoute.of(context)?.isCurrent == false) return;
  final route = MaterialPageRoute<void>(
    builder: (_) => OrderDetailPage(
      session: session,
      repository: repository,
      schedules: schedules,
      code: code,
      now: now,
      onOpenRooms: onOpenRooms,
      edit: edit,
      created: created,
    ),
  );
  final navigator = Navigator.of(context);
  unawaited(
    created
        ? navigator.pushReplacement<void, void>(route)
        : navigator.push(route),
  );
}

/// Chi tiết đơn, cùng các nút của [StayActions].
class OrderDetailPage extends StatelessWidget {
  const OrderDetailPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.code,
    this.now = DateTime.now,
    this.onOpenRooms,
    this.edit,
    this.created = false,
  });

  final SessionController session;
  final OrderRepository repository;
  final CheckoutScheduleRepository schedules;
  final int code;
  final DateTime Function() now;
  final OpenRooms? onOpenRooms;
  final EditOrderTools? edit;
  final bool created;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Đơn $code',
    body: (_, user) => _DetailPanel(
      session: session,
      repository: repository,
      schedules: schedules,
      user: user,
      code: code,
      now: now,
      onOpenRooms: onOpenRooms,
      edit: edit,
      created: created,
    ),
  );
}

class _DetailPanel extends StatefulWidget {
  const _DetailPanel({
    required this.session,
    required this.repository,
    required this.schedules,
    required this.user,
    required this.code,
    required this.now,
    required this.onOpenRooms,
    required this.edit,
    required this.created,
  });

  final SessionController session;
  final OrderRepository repository;
  final CheckoutScheduleRepository schedules;
  final CurrentUser user;
  final int code;
  final DateTime Function() now;
  final OpenRooms? onOpenRooms;
  final EditOrderTools? edit;
  final bool created;

  @override
  State<_DetailPanel> createState() => _DetailPanelState();
}

class _DetailPanelState extends State<_DetailPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late OrderDetailController _controller;
  final _actions = GlobalKey<StayActionsState>();

  @override
  OrderDetailController get liveController => _controller;

  /// Chính màn này báo, và đã tự tải lại.
  @override
  void onOrderWritten() {}

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_DetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository ||
        widget.code != oldWidget.code) {
      _controller.dispose();
      _open();
    }
  }

  void _open() {
    _controller = OrderDetailController(
      repository: widget.repository,
      fetchFacilities: widget.schedules.facilities,
      code: widget.code,
      reloadPermissions: widget.session.reloadPermissions,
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
      final staleSince = c.staleSince;
      return SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, area) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (staleSince != null) StaleBanner(since: staleSince),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: c.refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16),
                    children: [
                      // Đúng cả khi chưa tải được chi tiết
                      if (widget.created)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              'Đã tạo đơn ${widget.code}',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                          ),
                        ),
                      ..._content(c),
                    ],
                  ),
                ),
              ),
              // Tính theo chỗ còn lại: bàn phím của hộp có thể đang mở
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: area.maxHeight / 2),
                child: StayActions(
                  key: _actions,
                  controller: c,
                  repository: widget.repository,
                  user: widget.user,
                  now: widget.now,
                  onOpenRooms: widget.onOpenRooms,
                  session: widget.session,
                  edit: widget.edit,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );

  List<Widget> _content(OrderDetailController c) {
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
    final detail = c.detail;
    final loadedAt = c.loadedAt;
    if (detail == null || loadedAt == null) {
      return const [ListSkeleton(label: 'Đang tải chi tiết đơn')];
    }
    final order = detail.summary;
    final money = order.money;
    final payments = detail.payments;
    final serviceLines = detail.serviceLines;
    final managesServices =
        widget.edit != null &&
        canManageServices(order, widget.user.permissions);
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: OrderStatusBadge(statusCode: order.statusCode),
      ),
      const SizedBox(height: 4),
      MutedText('Cập nhật lúc ${formatVietnamTime(loadedAt)}'),
      const SizedBox(height: 12),
      if (money != null) _money(money),
      _guest(detail),
      _stay(detail, c.knownFacilityName(order.facilityId)),
      _Section(title: 'Ghi chú nội bộ', children: [Text(_orNone(detail.note))]),
      if (payments != null)
        _Section(
          title: 'Thanh toán',
          children: payments.isEmpty
              ? const [MutedText('Chưa có khoản thanh toán')]
              : [
                  for (final (i, p) in payments.indexed) ...[
                    if (i > 0) const Divider(),
                    _PaymentRow(
                      key: ValueKey(p.id),
                      payment: p,
                      onOpenBill: _openBill,
                    ),
                  ],
                ],
        ),
      if (serviceLines != null)
        _Section(
          title: 'Dịch vụ',
          children: serviceLines.isEmpty
              ? const [MutedText('Chưa có dịch vụ')]
              : [
                  for (final (i, line) in serviceLines.indexed) ...[
                    if (i > 0) const Divider(),
                    _ServiceRow(
                      key: ValueKey(line.id),
                      line: line,
                      managed: managesServices && !line.deleted,
                      onDelete: () =>
                          _actions.currentState?.deleteService(line.id),
                    ),
                  ],
                ],
        ),
    ];
  }

  void _openBill(String fileId, String label) => openBill(
    context,
    label: label,
    load: () => widget.repository.bill(fileId),
  );

  static String _orNone(String? text) =>
      text == null || text.trim().isEmpty ? 'Không có' : text;

  static Widget _money(OrderMoney money) {
    final balance = orderBalanceText(money.balance);
    return _Section(
      title: 'Tiền',
      children: [
        _Fact('Tiền phòng', formatDong(money.roomCharge)),
        _Fact('Dịch vụ', formatDong(money.serviceTotal)),
        _Fact('Tổng đơn', formatDong(money.orderTotal)),
        _Fact('Đã thanh toán', formatDong(money.paid)),
        if (money.refunded != 0) _Fact('Đã hoàn', formatDong(money.refunded)),
        _Fact(balance.label, balance.value, strong: true),
      ],
    );
  }

  static Widget _guest(OrderDetail detail) {
    final systemPrice = detail.systemPrice;
    final cancelReason = detail.cancelReason;
    final phone = detail.phone;
    return _Section(
      title: 'Khách và nguồn',
      children: [
        _Fact('Khách', _orNone(detail.summary.guestName)),
        if (phone != null && phone.isNotEmpty) _Fact('Điện thoại', phone),
        _Fact('Nguồn', _orNone(detail.summary.sourceName)),
        _Fact('Số người', '${detail.guestCount}'),
        if (detail.priceOverridden) ...[
          if (systemPrice != null)
            _Fact('Chốt giá tay, giá hệ thống', formatDong(systemPrice)),
          _Fact('Lý do chốt giá', _orNone(detail.priceOverrideReason)),
        ],
        if (cancelReason != null) _Fact('Lý do huỷ', cancelReason),
      ],
    );
  }

  static Widget _stay(OrderDetail detail, String? facilityName) {
    final order = detail.summary;
    final roomType = detail.roomTypeName;
    final actualIn = detail.actualCheckInAt;
    final actualOut = detail.actualCheckOutAt;
    final next = detail.nextOrder;
    final group = detail.sameBooking;
    return _Section(
      title: 'Lưu trú',
      children: [
        _Fact(
          'Phòng',
          order.unassigned
              ? 'Chưa xếp (trước ở ${order.roomCode})'
              : order.roomCode,
        ),
        if (roomType != null) _Fact('Loại phòng', roomType),
        if (facilityName != null) _Fact('Cơ sở', facilityName),
        _Fact('Giờ nhận', formatVietnamDateTime(order.checkInAt)),
        _Fact('Giờ trả', formatVietnamDateTime(order.checkOutAt)),
        if (actualIn != null)
          _Fact('Nhận thực tế', formatVietnamDateTime(actualIn)),
        if (actualOut != null)
          _Fact('Trả thực tế', formatVietnamDateTime(actualOut)),
        if (next != null)
          _Fact(
            'Khách sau',
            '${formatVietnamDateTime(next.checkInAt)} (đơn ${next.code})',
          ),
        if (group.isNotEmpty)
          _Fact(
            'Cùng lần đặt',
            [for (final m in group) '${m.roomCode} (đơn ${m.code})'].join(', '),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            ...children,
          ],
        ),
      ),
    ),
  );
}

/// Một dòng nhãn và giá trị; không đủ chỗ thì giá trị xuống dòng.
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.strong = false});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Wrap(
      alignment: WrapAlignment.spaceBetween,
      spacing: 12,
      children: [
        MutedText(label),
        Text(
          value,
          style: strong
              ? Theme.of(context).textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700)
              : null,
        ),
      ],
    ),
  );
}

class _PaymentRow extends StatelessWidget {
  const _PaymentRow({
    super.key,
    required this.payment,
    required this.onOpenBill,
  });

  final OrderPayment payment;
  final void Function(String fileId, String label) onOpenBill;

  @override
  Widget build(BuildContext context) {
    final p = payment;
    final kind = switch (p.kind) {
      'PAYMENT' => 'Thu',
      'REFUND' => 'Hoàn',
      'REVERSAL' => 'Đảo khoản',
      final other => other,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        _Fact('$kind · khoản ${p.id}', formatDong(p.amount), strong: true),
        MutedText(
          '${p.methodName}, nhận ${formatVietnamDateTime(p.receivedAt)}',
        ),
        MutedText(
          'Ghi bởi ${actorName(p.recordedBy)} lúc '
          '${formatVietnamDateTime(p.recordedAt)}',
        ),
        if (p.bankRef case final ref?) Text('Mã giao dịch: $ref'),
        if (p.note case final note?) Text('Ghi chú: $note'),
        if (p.reason case final reason?) Text('Lý do: $reason'),
        if (p.reversesId case final id?) Text('Đảo khoản $id'),
        if (p.reversed)
          const Text(
            'Đã đảo, không còn tính',
            style: TextStyle(color: AppColors.warningText),
          ),
        if (p.missingBill)
          const Text(
            'Chưa có bill',
            style: TextStyle(color: AppColors.warningText),
          ),
        for (final (i, id) in p.billIds.indexed)
          OutlinedButton.icon(
            onPressed: () => onOpenBill(id, 'Ảnh bill ${i + 1}, khoản ${p.id}'),
            icon: const Icon(Icons.image_outlined),
            label: Text('Xem ảnh bill ${i + 1}'),
          ),
      ],
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({
    super.key,
    required this.line,
    required this.managed,
    required this.onDelete,
  });

  final OrderServiceLine line;

  /// Người xem được sửa dịch vụ của đơn này.
  final bool managed;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final note = line.note;
    final reason = line.reason;
    final from = line.extraHourFrom;
    final to = line.extraHourTo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 4,
      children: [
        _Fact(
          '${line.name} × ${line.quantity}',
          formatDong(line.lineTotal),
          strong: !line.deleted,
        ),
        MutedText(
          'Đơn giá ${formatDong(line.unitPrice)}, '
          'ngày ${formatDateDisplay(line.serviceDate)}, '
          'ghi bởi ${actorName(line.createdBy)}',
        ),
        if (from != null && to != null)
          Text(
            'Thêm giờ từ ${formatVietnamDateTime(from)} '
            'đến ${formatVietnamDateTime(to)}',
          ),
        if (reason != null) Text('Lý do thêm giờ: $reason'),
        if (note != null) Text('Ghi chú: $note'),
        if (line.deleted)
          const Text(
            'Đã xoá, không tính tiền',
            style: TextStyle(color: AppColors.warningText),
          ),
        if (managed)
          if (line.isExtraHour)
            const MutedText(
              'Phí này đi cùng giờ trả đã dời, bỏ thì làm trên web.',
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                label: Text(
                  'Xoá dòng',
                  semanticsLabel:
                      'Xoá dòng ${line.name} × ${line.quantity}, '
                      'ngày ${formatDateDisplay(line.serviceDate)}',
                ),
              ),
            ),
      ],
    );
  }
}
