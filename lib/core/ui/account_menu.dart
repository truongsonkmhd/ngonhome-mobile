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
    this.bottomBar,
    required this.body,
  });

  final SessionController session;
  final String title;
  final Widget? bottomBar;
  final Widget Function(BuildContext context, CurrentUser user) body;

  @override
  State<AccountScaffold> createState() => _AccountScaffoldState();
}

class _AccountScaffoldState extends State<AccountScaffold> {
  bool _loggingOut = false;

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
      return Scaffold(
        appBar: AppBar(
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
    },
  );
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
