import 'dart:async';

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../features/auth/data/auth_repository.dart';
import '../session/session_controller.dart';

/// Khung chung của các màn sau đăng nhập: thanh trên, menu tài khoản, đăng xuất.
///
/// Có [bottomBar] thì Scaffold tự bỏ phần đệm đáy của thân, nên SafeArea trong
/// [body] không đệm hai lần; [bottomBar] tự đệm phần đáy của nó.
class AccountScaffold extends StatefulWidget {
  const AccountScaffold({
    super.key,
    required this.session,
    required this.title,
    this.onBack,
    this.bottomBar,
    required this.body,
  });

  final SessionController session;
  final String title;

  /// Khác null thì thanh trên có nút quay lại, và Back của Android gọi hàm này
  /// thay vì thoát app. Màn được đẩy đè lên màn khác thì không cần: quay lại
  /// là đóng màn đó.
  final VoidCallback? onBack;
  final Widget? bottomBar;
  final Widget Function(BuildContext context, CurrentUser user) body;

  /// Đăng xuất từ trong thân của [AccountScaffold], như menu tài khoản.
  static void logout(BuildContext context) => unawaited(
    context.findAncestorStateOfType<_AccountScaffoldState>()?._logout(),
  );

  /// Đang đăng xuất: thân không được mở hộp hay đổi màn.
  static bool isLoggingOut(BuildContext context) =>
      context.findAncestorStateOfType<_AccountScaffoldState>()?._loggingOut ??
      false;

  @override
  State<AccountScaffold> createState() => _AccountScaffoldState();
}

class _AccountScaffoldState extends State<AccountScaffold> {
  bool _loggingOut = false;

  /// Vừa tới đây bằng nút quay lại của màn khác.
  static bool _arrivedByBack = false;
  Timer? _backGuard;

  @override
  void initState() {
    super.initState();
    if (!_arrivedByBack) return;
    _arrivedByBack = false;
    _backGuard = Timer(kDoubleTapTimeout, () {});
  }

  @override
  void dispose() {
    _backGuard?.cancel();
    super.dispose();
  }

  /// Màn thẻ đổi ngay, không hiệu ứng, nên lần chạm thứ hai của một cú chạm đúp
  /// rơi vào nút quay lại của màn vừa hiện.
  void _tapBack() {
    if (_backGuard?.isActive ?? false) return;
    final onBack = widget.onBack;
    leaveRoute(
      context,
      onBack == null
          ? null
          : () {
              _arrivedByBack = true;
              onBack();
            },
    );
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    await widget.session.logout();
    if (mounted) setState(() => _loggingOut = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      // Phiên vừa kết thúc mà màn chưa kịp đóng: không để lại dữ liệu
      final user = widget.session.user;
      final bottomBar = widget.bottomBar;
      final onBack = widget.onBack;
      final pushed = onBack == null && ModalRoute.canPopOf(context) == true;
      final scaffold = Scaffold(
        appBar: AppBar(
          leading: onBack == null && !pushed
              ? null
              : IgnorePointer(
                  ignoring: _loggingOut,
                  child: ExcludeSemantics(
                    excluding: _loggingOut,
                    child: BackButton(onPressed: _tapBack),
                  ),
                ),
          title: Text(widget.title),
          actions: [
            if (user != null)
              PopupMenuButton<void>(
                tooltip: 'Tài khoản',
                enabled: !_loggingOut,
                icon: const Icon(Icons.account_circle_outlined),
                itemBuilder: (context) => [
                  PopupMenuItem(
                    enabled: false,
                    child: Text(
                      user.displayName,
                      style: const TextStyle(
                        color: AppColors.text,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(onTap: _logout, child: const Text('Đăng xuất')),
                ],
              ),
          ],
        ),
        body: user == null
            ? null
            : Stack(
                children: [
                  widget.body(context, user),
                  if (_loggingOut) const _LoggingOutOverlay(),
                ],
              ),
        // Lớp phủ chỉ che thân, nên thanh dưới phải tự khoá
        bottomNavigationBar: user == null || bottomBar == null
            ? null
            : IgnorePointer(
                ignoring: _loggingOut,
                child: ExcludeSemantics(
                  excluding: _loggingOut,
                  child: bottomBar,
                ),
              ),
      );
      if (onBack == null && !pushed) return scaffold;
      return PopScope(
        canPop: pushed && !_loggingOut,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_loggingOut) onBack?.call();
        },
        child: scaffold,
      );
    },
  );
}

/// Rời màn chứa [context] bằng [onBack], không có thì đóng màn đó.
///
/// Chạm đúp chỉ lùi một màn: màn đang đóng không nhận chạm nữa, nên lần chạm
/// thứ hai rơi vào nút cùng chỗ của màn dưới. Màn dưới chỉ nhận khi màn trên đã
/// đóng xong.
void leaveRoute(BuildContext context, [VoidCallback? onBack]) {
  final route = ModalRoute.of(context);
  if (route == null || !route.isCurrent) return;
  if (route.secondaryAnimation?.isDismissed == false) return;
  if (onBack == null) {
    // Màn đang nhập dở có thể hỏi lại trước khi đóng
    unawaited(Navigator.of(context).maybePop());
  } else {
    onBack();
  }
}

class _LoggingOutOverlay extends StatelessWidget {
  const _LoggingOutOverlay();

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      ModalBarrier(
        dismissible: false,
        color: AppColors.background.withValues(alpha: 0.9),
      ),
      Center(
        child: Semantics(
          liveRegion: true,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Đang đăng xuất…'),
            ],
          ),
        ),
      ),
    ],
  );
}
