import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/session/session_controller.dart';
import '../data/checkout_schedule_repository.dart';
import 'checkout_schedule_filter.dart';
import 'checkout_schedule_view.dart';

/// Màn Lịch out: thanh trên, menu tài khoản và [CheckoutSchedulePanel].
class CheckoutSchedulePage extends StatefulWidget {
  const CheckoutSchedulePage({
    super.key,
    required this.session,
    required this.repository,
    required this.memory,
    this.now,
  });

  final SessionController session;
  final CheckoutScheduleRepository repository;
  final CheckoutScheduleFilterMemory memory;
  final DateTime Function()? now;

  @override
  State<CheckoutSchedulePage> createState() => _CheckoutSchedulePageState();
}

class _CheckoutSchedulePageState extends State<CheckoutSchedulePage> {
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
      return Scaffold(
        appBar: AppBar(
          title: const Text('Lịch out'),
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
                  CheckoutSchedulePanel(
                    repository: widget.repository,
                    user: user,
                    memory: widget.memory,
                    now: widget.now ?? DateTime.now,
                  ),
                  if (_loggingOut) const _LoggingOutOverlay(),
                ],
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
