import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/session/session_controller.dart';
import '../features/auth/ui/change_password_page.dart';
import '../features/auth/ui/login_page.dart';
import '../features/checkout_schedule/ui/checkout_schedule_page.dart';
import '../features/housekeeping/ui/housekeeping_page.dart';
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

  static String ofTab(AppTab tab) => switch (tab) {
    AppTab.housekeeping => housekeeping,
    AppTab.checkoutSchedule => checkoutSchedule,
    AppTab.roomSearch => roomSearch,
  };
}

/// Nơi được tới khi đang ở [open] mà muốn sang [requested]. Đăng nhập rồi thì
/// chỉ vào được thẻ có quyền, không thì ở lại thẻ đang mở, chưa mở thẻ nào thì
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
      final allowed = tabsFor(permissions).map(AppRoutes.ofTab);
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

  GoRoute route(String path, Widget child) => GoRoute(
    path: path,
    pageBuilder: (_, state) =>
        NoTransitionPage<void>(key: state.pageKey, child: child),
  );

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
            route(AppRoutes.ofTab(tab), _TabRoute(dependencies, tab)),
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
  const _TabRoute(this.dependencies, this.tab);

  final AppDependencies dependencies;
  final AppTab tab;

  @override
  Widget build(BuildContext context) {
    final session = dependencies.session;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final key = ValueKey((session.user?.id, session.epoch));
        final tabs = tabsFor(session.user?.permissions ?? const {});
        final bottomBar = tabs.length < 2
            ? null
            : AppTabBar(
                tabs: tabs,
                current: tab,
                onSelected: (tab) => context.go(AppRoutes.ofTab(tab)),
              );
        return switch (tab) {
          AppTab.housekeeping => HousekeepingPage(
            key: key,
            session: session,
            repository: dependencies.housekeeping,
            schedules: dependencies.checkoutSchedules,
            memory: dependencies.roomBoardFilterMemory,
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
            bottomBar: bottomBar,
          ),
        };
      },
    );
  }
}
