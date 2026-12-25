import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/session/session_controller.dart';
import '../features/auth/ui/change_password_page.dart';
import '../features/auth/ui/login_page.dart';
import '../features/checkout_schedule/ui/checkout_schedule_page.dart';
import '../features/guests/ui/customers_page.dart';
import '../features/guests/ui/guests_page.dart';
import '../features/housekeeping/ui/housekeeping_page.dart';
import '../features/housekeeping/ui/room_board_filter.dart';
import '../features/more/more_page.dart';
import '../features/notifications/ui/notifications_page.dart';
import '../features/orders/ui/new_order_page.dart';
import '../features/orders/ui/edit_order_page.dart';
import '../features/orders/ui/order_detail_page.dart';
import '../features/orders/ui/orders_page.dart';
import '../features/orders/ui/overdue_page.dart';
import '../features/overview/ui/alerts_page.dart';
import '../features/overview/ui/overview_page.dart';
import '../features/reports/ui/reports_page.dart';
import '../features/room_calendar/ui/room_calendar_page.dart';
import '../features/room_search/ui/room_search_page.dart';
import 'app_tabs.dart';
import 'dependencies.dart';
import 'startup_page.dart';

abstract final class AppRoutes {
  static const startup = '/khoi-dong';
  static const login = '/dang-nhap';
  static const changePassword = '/doi-mat-khau';
  static const housekeeping = '/don-phong';
  static const checkoutSchedule = '/lich-out';
  static const roomSearch = '/tim-phong';
  static const overview = '/tong-quan';
  static const alerts = '/canh-bao';
  static const more = '/them';
  static const orders = '/dat-phong';
  static const overdue = '/don-qua-gio';
  static const roomCalendar = '/lich-phong';
  static const guests = '/khach-luu-tru';
  static const customers = '/khach-hang';
  static const reports = '/bao-cao';
  static const notifications = '/thong-bao';

  /// Màn [tab] mở từ trong màn [origin], để Back về lại màn đó.
  static String from(AppTab origin, AppTab tab) =>
      '${ofTab(tab)}?$_from=${ofTab(origin).substring(1)}';
  static const _from = 'tu';

  static AppTab? originOf(Uri uri) {
    final path = '/${uri.queryParameters[_from]}';
    return AppTab.values.where((tab) => ofTab(tab) == path).firstOrNull;
  }

  static String ofTab(AppTab tab) => switch (tab) {
    AppTab.housekeeping => housekeeping,
    AppTab.checkoutSchedule => checkoutSchedule,
    AppTab.roomSearch => roomSearch,
    AppTab.orders => orders,
    AppTab.overview => overview,
    AppTab.overdue => overdue,
    AppTab.roomCalendar => roomCalendar,
    AppTab.guests => guests,
    AppTab.customers => customers,
    AppTab.reports => reports,
    AppTab.notifications => notifications,
    AppTab.alerts => alerts,
    AppTab.more => more,
  };
}

Set<AppTab> _reachable(Set<String> permissions) => {
  ...screensFor(permissions),
  ...tabsFor(permissions),
  // Không có quyền nào vẫn có một màn để đứng
  homeTabFor(permissions),
};

/// Nơi được tới khi đang ở [open] mà muốn sang [requested]. Đăng nhập rồi thì
/// chỉ vào được màn có quyền, không thì ở lại màn đang mở, chưa mở màn nào thì
/// về màn mở đầu. Ba trạng thái còn lại, mỗi trạng thái chỉ có đúng một màn.
String _locationFor(
  SessionController session, {
  required String requested,
  required String open,
}) {
  switch (session.status) {
    case SessionStatus.starting || SessionStatus.startFailed:
      return AppRoutes.startup;
    case SessionStatus.signedOut:
      return AppRoutes.login;
    case SessionStatus.mustChangePassword:
      return AppRoutes.changePassword;
    case SessionStatus.signedIn:
      final permissions = session.user?.permissions ?? const <String>{};
      final allowed = _reachable(permissions).map(AppRoutes.ofTab);
      if (allowed.contains(requested)) return requested;
      if (allowed.contains(open)) return open;
      return AppRoutes.ofTab(homeTabFor(permissions));
  }
}

/// Gọi một lần cho cả đời app. Chuyển màn chỉ bằng redirect theo phiên và
/// thanh dưới.
///
/// Mọi trang không có hiệu ứng: hiệu ứng sẽ giữ màn cũ, cùng dữ liệu của người
/// vừa đăng xuất, thêm một lúc.
GoRouter createAppRouter(AppDependencies dependencies) {
  final session = dependencies.session;

  GoRoute routeOf(String path, Widget Function(Uri uri) child) => GoRoute(
    path: path,
    pageBuilder: (_, state) =>
        NoTransitionPage<void>(key: state.pageKey, child: child(state.uri)),
  );
  GoRoute route(String path, Widget child) => routeOf(path, (_) => child);

  late final GoRouter router;
  // Đường lạ không khớp route nào cũng qua redirect
  String locationFor(String requested) => _locationFor(
    session,
    requested: requested,
    open: router.routerDelegate.currentConfiguration.uri.path,
  );

  return router = GoRouter(
    initialLocation: AppRoutes.startup,
    refreshListenable: session,
    redirect: (_, state) {
      final requested = state.matchedLocation;
      final target = locationFor(requested);
      return requested == target ? null : target;
    },
    onException: (_, state, router) =>
        router.go(locationFor(state.matchedLocation)),
    routes: [
      route(AppRoutes.startup, StartupPage(session: session)),
      route(AppRoutes.login, LoginPage(session: session)),
      route(AppRoutes.changePassword, ChangePasswordPage(session: session)),
      // Navigator riêng cho các màn sau đăng nhập: phiên kết thúc thì gỡ cả
      // Navigator, nên menu hay bảng chọn đang mở cũng mất ngay.
      ShellRoute(
        pageBuilder: (_, state, child) => NoTransitionPage<void>(
          key: state.pageKey,
          child: _SignedInShell(session: session, child: child),
        ),
        routes: [
          for (final tab in AppTab.values)
            routeOf(
              AppRoutes.ofTab(tab),
              (uri) =>
                  _TabRoute(dependencies, tab, origin: AppRoutes.originOf(uri)),
            ),
        ],
      ),
    ],
  );
}

/// Không còn người dùng thì gỡ hết ngay, không đợi router đổi trang. Có
/// [ScaffoldMessenger] riêng để thanh báo nêu số phòng cũng mất theo.
class _SignedInShell extends StatelessWidget {
  const _SignedInShell({required this.session, required this.child});

  final SessionController session;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => session.user == null
        ? const Scaffold()
        : ScaffoldMessenger(child: child),
  );
}

/// Màn của một thẻ. Mỗi phiên một màn mới, không dùng lại State của người
/// trước.
class _TabRoute extends StatelessWidget {
  const _TabRoute(this.dependencies, this.tab, {required this.origin});

  final AppDependencies dependencies;
  final AppTab tab;

  /// Màn đã mở màn này, null khi mở từ thanh dưới hay từ Thêm.
  final AppTab? origin;

  @override
  Widget build(BuildContext context) {
    final session = dependencies.session;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final key = ValueKey((session.user?.id, session.epoch));
        final permissions = session.user?.permissions ?? const <String>{};
        // Vừa mất quyền vào màn này: gỡ ngay, router sẽ chuyển màn
        if (!_reachable(permissions).contains(tab)) return const Scaffold();
        final tabs = tabsFor(permissions);
        final isTab = tabs.contains(tab);
        void open(AppTab tab) => context.go(AppRoutes.ofTab(tab));
        // Như web: mở đúng danh sách phòng, cùng cơ sở
        final openRooms = canOpenRooms(permissions)
            ? (RoomChip chip, int? facilityId) {
                final user = session.user;
                if (user == null) return;
                dependencies.roomBoardFilterMemory.save(
                  user.id,
                  RoomBoardFilter(chip: chip, facilityId: facilityId),
                );
                context.go(AppRoutes.from(tab, AppTab.housekeeping));
              }
            : null;
        late final EditOrderTools editTools;
        void openOrder(
          BuildContext context,
          int code, {
          bool created = false,
        }) => openOrderDetail(
          context,
          created: created,
          session: session,
          repository: dependencies.orders,
          schedules: dependencies.checkoutSchedules,
          code: code,
          now: DateTime.now,
          onOpenRooms: openRooms,
          edit: editTools,
        );
        editTools = (
          bookings: dependencies.bookings,
          rooms: dependencies.roomSearch,
          services: dependencies.services,
          payments: dependencies.payments,
          openOrder: openOrder,
        );
        final origin = this.origin;
        final onBack =
            origin != null &&
                origin != tab &&
                screensFor(permissions).contains(origin)
            ? () => open(origin)
            : isTab
            ? null
            : () => open(AppTab.more);
        final bottomBar = tabs.length < 2
            ? null
            : AppTabBar(
                tabs: tabs,
                current: isTab ? tab : AppTab.more,
                canReselect: !isTab,
                onSelected: open,
              );
        return switch (tab) {
          AppTab.housekeeping => HousekeepingPage(
            key: key,
            session: session,
            repository: dependencies.housekeeping,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.roomBoardFilterMemory,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.checkoutSchedule => CheckoutSchedulePage(
            key: key,
            session: session,
            repository: dependencies.checkoutSchedules,
            memory: dependencies.checkoutFilterMemory,
            bottomBar: bottomBar,
          ),
          AppTab.roomSearch => RoomSearchPage(
            key: key,
            session: session,
            repository: dependencies.roomSearch,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.roomSearchMemory,
            onBook: canBook(permissions)
                ? (context, room, query) => openNewOrder(
                    context,
                    session: session,
                    repository: dependencies.bookings,
                    room: room,
                    query: query,
                    now: DateTime.now,
                    onOpenOrder: openOrder,
                  )
                : null,
            bottomBar: bottomBar,
          ),
          AppTab.orders => OrdersPage(
            key: key,
            session: session,
            repository: dependencies.orders,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.orderFilterMemory,
            onOpenRooms: openRooms,
            edit: editTools,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.roomCalendar => RoomCalendarPage(
            key: key,
            session: session,
            repository: dependencies.roomCalendar,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.roomCalendarMemory,
            // Ai không có màn Đặt phòng thì lịch chỉ để xem
            onOpenOrder: screensFor(permissions).contains(AppTab.orders)
                ? openOrder
                : null,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.guests => GuestsPage(
            key: key,
            session: session,
            repository: dependencies.guests,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.guestFilterMemory,
            onOpenOrder: openOrder,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.customers => CustomersPage(
            key: key,
            session: session,
            repository: dependencies.guests,
            onOpenOrder: openOrder,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.reports => ReportsPage(
            key: key,
            session: session,
            repository: dependencies.reports,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.reportFilterMemory,
            onOpenOrder: screensFor(permissions).contains(AppTab.orders)
                ? openOrder
                : null,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.notifications => NotificationsPage(
            key: key,
            session: session,
            repository: dependencies.notifications,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.notificationFilterMemory,
            onOpenOrder: screensFor(permissions).contains(AppTab.orders)
                ? openOrder
                : null,
            onOpenRooms: openRooms,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.overdue => OverduePage(
            key: key,
            session: session,
            repository: dependencies.orders,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.overviewFacilityMemory,
            onOpenRooms: openRooms,
            edit: editTools,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.overview => OverviewPage(
            key: key,
            session: session,
            repository: dependencies.overview,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.overviewFacilityMemory,
            onOpenAlerts: () => context.go(AppRoutes.from(tab, AppTab.alerts)),
            onOpenDirtyRooms: openRooms == null
                ? null
                : (facilityId) => openRooms(RoomChip.dirty, facilityId),
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.alerts => AlertsPage(
            key: key,
            session: session,
            repository: dependencies.overview,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.overviewFacilityMemory,
            onBack: onBack,
            bottomBar: bottomBar,
          ),
          AppTab.more => MorePage(
            key: key,
            session: session,
            screens: overflowFor(permissions),
            onOpen: open,
            bottomBar: bottomBar,
          ),
        };
      },
    );
  }
}
