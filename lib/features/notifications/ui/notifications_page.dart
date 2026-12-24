import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/time/vietnam_time.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/auto_refresh_binding.dart';
import '../../../core/ui/state_widgets.dart';
import '../../auth/data/auth_repository.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../../housekeeping/ui/room_board_filter.dart';
import '../../housekeeping/ui/write_dialog.dart';
import '../data/app_notification.dart';
import '../data/notification_repository.dart';
import 'notification_detail_page.dart';
import 'notifications_controller.dart';

/// Màn Thông báo: danh sách, đánh dấu đã đọc.
class NotificationsPage extends StatelessWidget {
  const NotificationsPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    required this.onOpenOrder,
    required this.onOpenRooms,
    this.now = DateTime.now,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final NotificationRepository repository;
  final CheckoutScheduleRepository schedules;
  final NotificationFilterMemory memory;

  /// Null khi người này không có màn đơn.
  final void Function(BuildContext context, int code)? onOpenOrder;

  /// Null khi người này không có màn Dọn phòng.
  final void Function(RoomChip chip, int? facilityId)? onOpenRooms;
  final DateTime Function() now;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Thông báo',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => _Panel(page: this, user: user),
  );
}

class _Panel extends StatefulWidget {
  const _Panel({required this.page, required this.user});

  final NotificationsPage page;
  final CurrentUser user;

  @override
  State<_Panel> createState() => _PanelState();
}

class _PanelState extends State<_Panel>
    with WidgetsBindingObserver, AutoRefreshBinding {
  NotificationsController? _controller;

  @override
  NotificationsController? get liveController => _controller;

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void didUpdateWidget(_Panel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.id != oldWidget.user.id ||
        !setEquals(widget.user.permissions, oldWidget.user.permissions) ||
        widget.page.repository != oldWidget.page.repository) {
      _controller?.dispose();
      _open();
    }
  }

  void _open() {
    _controller = canViewNotifications(widget.user.permissions)
        ? NotificationsController(
            repository: widget.page.repository,
            facilitiesOf: widget.page.schedules.facilities,
            reloadPermissions: widget.page.session.reloadPermissions,
            user: widget.user,
            memory: widget.page.memory,
            now: widget.page.now,
          )
        : null;
    startLive();
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _openDetail(NotificationsController c, AppNotification item) =>
      openNotificationDetail(
        context,
        session: widget.page.session,
        controller: c,
        item: item,
        user: widget.user,
        onOpenOrder: widget.page.onOpenOrder,
        onOpenRooms: widget.page.onOpenRooms,
      );

  Future<void> _markAll(NotificationsController c, int upToId) async {
    // Chạm đúp chỉ mở một hộp
    if (ModalRoute.isCurrentOf(context) == false) return;
    var sent = false;
    final left = await showDialog<UnreadCount>(
      context: context,
      // Phiên kết thúc thì hộp mất theo Navigator của các màn sau đăng nhập
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) => WriteDialog<UnreadCount>(
        title: 'Đánh dấu tất cả đã đọc',
        facilityName: null,
        content: (_) => const Text(
          'Áp dụng cho mọi loại thông báo của bạn ở mọi cơ sở, kể cả thông báo '
          'cũ chưa hiện trong danh sách. Không chuyển lại thành chưa đọc được.\n\n'
          'Thông báo mới hơn danh sách bạn đang xem vẫn là chưa đọc.',
        ),
        submitLabel: 'Đánh dấu đã đọc',
        send: (key) {
          sent = true;
          return c.markAllRead(upToId, key);
        },
      ),
    );
    if (!mounted) return;
    // Đóng hộp khi chưa rõ kết quả cũng tải lại để biết
    if (sent) _controller?.loadNow();
    if (left == null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            left.count == 0
                ? 'Đã đánh dấu tất cả đã đọc'
                : 'Đã đánh dấu. Còn ${left.label} thông báo mới hơn chưa đọc',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    if (c == null) {
      return const NotAllowedMessage(
        'Tài khoản của bạn chưa có thông báo để xem',
      );
    }
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final staleSince = c.staleSince;
        final entries = _entriesOf(c);
        return SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (staleSince != null) StaleBanner(since: staleSince),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: c.refresh,
                  child: CustomScrollView(
                    // Rỗng hay lỗi vẫn kéo xuống để tải lại được
                    physics: const AlwaysScrollableScrollPhysics(),
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.all(16),
                        sliver: SliverToBoxAdapter(child: _header(c)),
                      ),
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverList.builder(
                          itemCount: entries.length,
                          itemBuilder: (_, i) => switch (entries[i]) {
                            final AppNotification item => _NotificationCard(
                              key: ValueKey(item.id),
                              controller: c,
                              item: item,
                              permissions: widget.user.permissions,
                              onTap: () => _openDetail(c, item),
                            ),
                            final day => _DayHeading('$day'),
                          },
                        ),
                      ),
                      if (entries.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          sliver: SliverToBoxAdapter(child: _more(c)),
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
  }

  /// Danh sách phẳng: tên ngày (chữ) rồi các thông báo của ngày đó.
  static List<Object> _entriesOf(NotificationsController c) {
    final items = c.items;
    final loadedAt = c.loadedAt;
    if (items == null || loadedAt == null) return const [];
    final today = vietnamToday(loadedAt);
    final entries = <Object>[];
    DateTime? day;
    for (final item in items) {
      final date = vietnamDateOf(item.occurredAt);
      if (date != day) {
        day = date;
        entries.add(switch (today.difference(date).inDays) {
          0 => 'Hôm nay',
          1 => 'Hôm qua',
          _ => formatDateDisplay(date),
        });
      }
      entries.add(item);
    }
    return entries;
  }

  Widget _header(NotificationsController c) {
    final summary = c.summary;
    final upToId = c.readAllUpTo;
    String labelOf(NotificationFilter filter) {
      final count = switch (filter) {
        NotificationFilter.all => summary == null ? null : '${summary.total}',
        NotificationFilter.action => summary?.action.label,
        NotificationFilter.unread => summary?.unread.label,
      };
      return count == null ? filter.label : '${filter.label} ($count)';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        ChipGroup(
          label: 'Lọc thông báo',
          children: [
            for (final filter in NotificationFilter.values)
              if (filter.visibleTo(widget.user.permissions))
                ChoiceChip(
                  label: Text(labelOf(filter)),
                  selected: filter == c.filter,
                  onSelected: (_) => c.setFilter(filter),
                ),
          ],
        ),
        // Lệnh này không theo bộ lọc, để ở Cần xử lý thì dễ hiểu nhầm
        if (upToId != null && c.filter != NotificationFilter.action)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () => _markAll(c, upToId),
              icon: const Icon(Icons.done_all),
              label: const Text('Đánh dấu tất cả đã đọc'),
            ),
          ),
        _state(c),
      ],
    );
  }

  Widget _state(NotificationsController c) {
    final error = c.error;
    if (error != null) {
      return StateMessage(
        icon: Icons.error_outline,
        title: error,
        action: OutlinedButton(
          onPressed: c.retry,
          child: const Text('Thử lại'),
        ),
      );
    }
    final items = c.items;
    final loadedAt = c.loadedAt;
    if (items == null || loadedAt == null) {
      return const ListSkeleton(label: 'Đang tải thông báo');
    }
    if (items.isEmpty) {
      return StateMessage(
        icon: Icons.notifications_none,
        title: 'Không có thông báo',
        detail: switch (c.filter) {
          NotificationFilter.all => 'Có việc mới sẽ hiện ở đây.',
          NotificationFilter.action => 'Không có việc cần xử lý.',
          NotificationFilter.unread => 'Bạn đã đọc hết thông báo.',
        },
      );
    }
    return MutedText('Cập nhật lúc ${formatVietnamTime(loadedAt)}');
  }

  /// Cuối danh sách.
  Widget _more(NotificationsController c) {
    final moreError = c.moreError;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        if (moreError != null)
          Semantics(
            liveRegion: true,
            child: Text(
              moreError,
              style: const TextStyle(color: AppColors.errorText),
            ),
          ),
        if (c.reachedMax)
          const MutedText(
            'Chỉ hiện ${NotificationsController.max} thông báo mới nhất. '
            'Xem thông báo cũ hơn trên web.',
          ),
        if (c.hasMore)
          OutlinedButton(
            onPressed: c.loadingMore || c.loading ? null : c.loadMore,
            child: Text(c.loadingMore ? 'Đang tải…' : 'Xem thêm thông báo'),
          ),
      ],
    );
  }
}

class _DayHeading extends StatelessWidget {
  const _DayHeading(this.label);

  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 8),
    child: Semantics(
      header: true,
      child: Text(label, style: Theme.of(context).textTheme.titleMedium),
    ),
  );
}

/// Trong hôm nay thì theo khoảng cách tới [now], ngày khác thì giờ phút.
String notificationTime(DateTime at, DateTime now) {
  if (vietnamDateOf(at) != vietnamDateOf(now)) return formatVietnamTime(at);
  final minutes = now.difference(at).inMinutes;
  if (minutes < 1) return 'Vừa xong';
  return minutes < 60 ? '$minutes phút trước' : '${minutes ~/ 60} giờ trước';
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    super.key,
    required this.controller,
    required this.item,
    required this.permissions,
    required this.onTap,
  });

  final NotificationsController controller;
  final AppNotification item;
  final Set<String> permissions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final read = controller.isRead(item);
    final severe = item.isSevereFor(permissions);
    final message = item.messageFor(permissions);
    final facilityId = item.facilityId;
    return TapCard(
      onTap: onTap,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            if (!read)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Icon(
                  Icons.circle,
                  size: 10,
                  color: AppColors.accent,
                  semanticLabel: 'Chưa đọc',
                ),
              ),
            if (severe)
              const Icon(
                Icons.error_outline,
                size: 20,
                color: AppColors.errorText,
              ),
            Expanded(
              child: Text(
                item.title,
                style: text.titleSmall?.copyWith(
                  fontWeight: read ? FontWeight.w500 : FontWeight.w700,
                  color: severe ? AppColors.errorText : null,
                ),
              ),
            ),
          ],
        ),
        if (message.isNotEmpty) Text(message),
        MutedText(
          [
            notificationTime(item.occurredAt, controller.loadedAt!),
            if (facilityId != null && controller.activeFacilities.length > 1)
              ?controller.knownFacilityName(facilityId),
          ].join(', '),
        ),
      ],
    );
  }
}
