import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/facility_button.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'order_detail_page.dart';
import 'order_widgets.dart';
import 'orders_controller.dart';

/// Màn Đặt phòng: tìm và xem đơn.
class OrdersPage extends StatelessWidget {
  const OrdersPage({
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
  final OrderRepository repository;

  /// Chỉ dùng để lấy danh sách cơ sở.
  final CheckoutScheduleRepository schedules;
  final OrderFilterMemory memory;
  final DateTime Function() now;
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
            ),
          )
        : const Center(
            child: SingleChildScrollView(
              child: StateMessage(
                icon: Icons.lock_outline,
                title: 'Tài khoản của bạn chưa được xem đơn đặt phòng',
              ),
            ),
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

  void _search() {
    // Bỏ hẳn khỏi ô tìm; chỉ bỏ ở phạm vi thì Back từ chi tiết lại bật bàn phím
    FocusManager.instance.primaryFocus?.unfocus();
    final c = _controller;
    final filter = c.filter.copyWith(keyword: _keyword.text.trim());
    if (filter != c.filter) {
      c.setFilter(filter);
    } else if (c.error != null) {
      c.retry();
    } else {
      unawaited(c.refresh());
    }
  }

  /// Đổi bộ lọc thì áp dụng luôn chữ đang có trong ô, để danh sách luôn khớp
  /// với những gì thấy trên màn.
  void _filter(OrderQuery filter) =>
      _controller.setFilter(filter.copyWith(keyword: _keyword.text.trim()));

  /// Xoá trắng ô tìm là bỏ từ khoá ngay, không để danh sách còn lọc theo chữ
  /// không còn trên màn.
  void _keywordChanged(String text) {
    if (text.isEmpty) {
      _controller.setFilter(_controller.filter.copyWith(keyword: ''));
    }
  }

  void _clearFilter() {
    _keyword.clear();
    _controller.setFilter(const OrderQuery());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (context, _) {
      final c = _controller;
      final staleSince = c.staleSince;
      final items = c.items ?? const <OrderSummary>[];
      return SafeArea(
        top: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (staleSince != null) StaleBanner(since: staleSince),
            if (c.changedWhilePaging)
              const WarningBanner(
                text: 'Danh sách vừa thay đổi nên đã được tải lại từ đầu',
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
                          spacing: 12,
                          children: [
                            _SearchBox(
                              text: _keyword,
                              canSearchPhone: c.access.contact,
                              onChanged: _keywordChanged,
                              onSearch: _search,
                            ),
                            _Filters(controller: c, onChanged: _filter),
                            ..._state(c),
                          ],
                        ),
                      ),
                    ),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverList.builder(
                        itemCount: items.length,
                        itemBuilder: (_, i) => OrderCard(
                          key: ValueKey(items[i].code),
                          order: items[i],
                          facilityName: c.knownFacilityName(
                            items[i].facilityId,
                          ),
                          onOpen: () => widget.onOpen(items[i].code),
                        ),
                      ),
                    ),
                    if (items.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        sliver: SliverToBoxAdapter(child: _More(controller: c)),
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

  /// Phần giữa bộ lọc và danh sách.
  List<Widget> _state(OrdersController c) {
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
    final items = c.items;
    final loadedAt = c.loadedAt;
    if (items == null || loadedAt == null) {
      return const [ListSkeleton(label: 'Đang tải đơn')];
    }
    if (items.isEmpty) {
      return [
        StateMessage(
          icon: Icons.receipt_long_outlined,
          title: 'Không có đơn nào',
          detail: c.filter.isEmpty
              ? null
              : 'Đổi bộ lọc hoặc từ khoá rồi tìm lại.',
          action: c.filter.isEmpty
              ? null
              : OutlinedButton(
                  onPressed: _clearFilter,
                  child: const Text('Bỏ hết bộ lọc'),
                ),
        ),
      ];
    }
    return [
      Semantics(
        liveRegion: true,
        child: OrderMutedText(
          '${c.total} đơn, cập nhật lúc ${formatVietnamTime(loadedAt)}',
        ),
      ),
    ];
  }
}

/// Ô tìm. Chỉ gửi khi bấm tìm, và tắt mọi chỗ bàn phím có thể nhớ chữ đã gõ, vì
/// đó có thể là tên hay số điện thoại khách.
class _SearchBox extends StatelessWidget {
  const _SearchBox({
    required this.text,
    required this.canSearchPhone,
    required this.onChanged,
    required this.onSearch,
  });

  final TextEditingController text;
  final bool canSearchPhone;
  final ValueChanged<String> onChanged;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) => TextField(
    controller: text,
    maxLength: 100,
    textInputAction: TextInputAction.search,
    onChanged: onChanged,
    onSubmitted: (_) => onSearch(),
    autocorrect: false,
    // Không tắt enableSuggestions: Android sẽ coi như ô mật khẩu, bàn phím có thể
    // không ghép dấu Telex, VNI
    enableIMEPersonalizedLearning: false,
    // Danh sách rỗng vẫn để dịch vụ tự điền đọc ô này, chỉ null mới tắt
    autofillHints: null,
    decoration: InputDecoration(
      labelText: 'Tìm đơn',
      helperText: canSearchPhone
          ? 'Mã đơn, tên khách, số điện thoại'
          : 'Mã đơn, tên khách',
      helperMaxLines: 3,
      counterText: '',
      suffixIcon: IconButton(
        tooltip: 'Tìm',
        onPressed: onSearch,
        icon: const Icon(Icons.search),
      ),
    ),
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

/// Cuối danh sách: đang hiện bao nhiêu, tải thêm.
class _More extends StatelessWidget {
  const _More({required this.controller});

  final OrdersController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final shown = c.items?.length ?? 0;
    final moreError = c.moreError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (c.hasMore) OrderMutedText('Đang hiện $shown trên ${c.total} đơn'),
        if (moreError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              moreError,
              style: const TextStyle(color: AppColors.errorText),
            ),
          ),
        if (c.hasMore)
          OutlinedButton(
            onPressed: c.loadingMore || c.loading ? null : c.loadMore,
            child: Text(c.loadingMore ? 'Đang tải…' : 'Xem thêm đơn'),
          ),
      ],
    );
  }
}
