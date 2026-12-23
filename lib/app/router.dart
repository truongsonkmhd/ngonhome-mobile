import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/session/session_controller.dart';
import '../features/auth/ui/change_password_page.dart';
import '../features/auth/ui/login_page.dart';
import '../features/checkout_schedule/ui/checkout_schedule_page.dart';
import 'dependencies.dart';
import 'startup_page.dart';

abstract final class AppRoutes {
  static const startup = '/khoi-dong';
  static const login = '/dang-nhap';
  static const changePassword = '/doi-mat-khau';
  static const checkoutSchedule = '/lich-out';
}

/// Mỗi trạng thái phiên chỉ có đúng một màn. Thêm màn sau đăng nhập thì sửa ở
/// đây, giữ ba trạng thái còn lại như cũ.
String _locationFor(SessionStatus status) => switch (status) {
  SessionStatus.starting || SessionStatus.startFailed => AppRoutes.startup,
  SessionStatus.signedOut => AppRoutes.login,
  SessionStatus.mustChangePassword => AppRoutes.changePassword,
  SessionStatus.signedIn => AppRoutes.checkoutSchedule,
};

/// Gọi một lần cho cả đời app. Chuyển màn chỉ bằng redirect theo phiên.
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

  return GoRouter(
    initialLocation: AppRoutes.startup,
    refreshListenable: session,
    redirect: (_, state) {
      final target = _locationFor(session.status);
      return state.matchedLocation == target ? null : target;
    },
    // Đường lạ không khớp route nào nên không qua redirect
    onException: (_, _, router) => router.go(_locationFor(session.status)),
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
          route(
            AppRoutes.checkoutSchedule,
            _CheckoutScheduleRoute(dependencies),
          ),
        ],
      ),
    ],
  );
}

/// Không còn người dùng thì gỡ hết ngay, không đợi router đổi trang.
class _SignedInShell extends StatelessWidget {
  const _SignedInShell({required this.session, required this.child});

  final SessionController session;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => session.user == null ? const Scaffold() : child,
  );
}

/// Mỗi phiên một [CheckoutSchedulePage] mới, không dùng lại State của người
/// trước.
class _CheckoutScheduleRoute extends StatelessWidget {
  const _CheckoutScheduleRoute(this.dependencies);

  final AppDependencies dependencies;

  @override
  Widget build(BuildContext context) {
    final session = dependencies.session;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) => CheckoutSchedulePage(
        key: ValueKey((session.user?.id, session.epoch)),
        session: session,
        repository: dependencies.checkoutSchedules,
        memory: dependencies.checkoutFilterMemory,
      ),
    );
  }
}
