import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/guest_search_box.dart';
import '../../../core/ui/paged_list_view.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../data/customer.dart';
import '../data/guest_repository.dart';
import 'customer_history_page.dart';
import 'guest_controllers.dart';

/// Màn Khách hàng: danh bạ khách, chỉ xem. Cố ý không có gọi, nhắn, sao chép,
/// xuất hay lưu vào danh bạ máy.
class CustomersPage extends StatelessWidget {
  const CustomersPage({
    super.key,
    required this.session,
    required this.repository,
    this.now = DateTime.now,
    required this.onOpenOrder,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final GuestRepository repository;
  final DateTime Function() now;
  final void Function(BuildContext context, int code) onOpenOrder;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Khách hàng',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (context, user) => _CustomersPanel(
      repository: repository,
      user: user,
      reloadPermissions: session.reloadPermissions,
      now: now,
      onOpen: (id) => openCustomerHistory(
        context,
        session: session,
        repository: repository,
        customerId: id,
        now: now,
        onOpenOrder: onOpenOrder,
      ),
    ),
  );
}

class _CustomersPanel extends StatefulWidget {
  const _CustomersPanel({
    required this.repository,
    required this.user,
    required this.reloadPermissions,
    required this.now,
    required this.onOpen,
  });

  final GuestRepository repository;
  final CurrentUser user;
  final ReloadPermissions reloadPermissions;
  final DateTime Function() now;
  final ValueChanged<int> onOpen;

  @override
  State<_CustomersPanel> createState() => _CustomersPanelState();
}

class _CustomersPanelState extends State<_CustomersPanel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  late CustomersController _controller;
  final _keyword = TextEditingController();

  @override
  CustomersController get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_CustomersPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.repository != oldWidget.repository) {
      _controller.dispose();
      _keyword.clear();
      _open();
    }
  }

  void _open() {
    _controller = CustomersController(
      repository: widget.repository,
      user: widget.user,
      reloadPermissions: widget.reloadPermissions,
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

  void _clear() {
    _keyword.clear();
    _controller.setFilter('');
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
      return PagedListView(
        controller: c,
        unit: 'khách',
        header: [
          GuestSearchBox(
            text: _keyword,
            label: 'Tìm khách',
            helper: 'Tên khách, số điện thoại',
            onCleared: () => c.setFilter(''),
            onSearch: () => c.search(_keyword.text.trim()),
          ),
        ],
        emptyIcon: Icons.people_outline,
        emptyTitle: c.filter.isEmpty
            ? 'Chưa có khách nào'
            : 'Không thấy khách nào',
        onClearFilter: c.filter.isEmpty ? null : _clear,
        itemBuilder: (customer) => _CustomerCard(
          key: ValueKey(customer.id),
          customer: customer,
          onOpen: () => widget.onOpen(customer.id),
        ),
      );
    },
  );
}

/// Bấm để xem lịch sử đặt.
class _CustomerCard extends StatelessWidget {
  const _CustomerCard({
    super.key,
    required this.customer,
    required this.onOpen,
  });

  final Customer customer;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final Customer(:name, :phone, :contactChannel, :note) = customer;
    return TapCard(
      onTap: onOpen,
      children: [
        Text(name, style: Theme.of(context).textTheme.titleMedium),
        Text(phone ?? 'Không có số điện thoại'),
        if (contactChannel != null && contactChannel.isNotEmpty)
          MutedText('Kênh liên hệ: $contactChannel'),
        if (note != null && note.isNotEmpty) MutedText('Ghi chú: $note'),
      ],
    );
  }
}
