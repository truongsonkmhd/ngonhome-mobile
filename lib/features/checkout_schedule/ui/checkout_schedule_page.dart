import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../data/checkout_schedule_repository.dart';
import 'checkout_schedule_filter.dart';
import 'checkout_schedule_view.dart';

/// Màn Lịch out: [CheckoutSchedulePanel] trong khung tài khoản chung.
class CheckoutSchedulePage extends StatelessWidget {
  const CheckoutSchedulePage({
    super.key,
    required this.session,
    required this.repository,
    required this.memory,
    this.now,
    this.bottomBar,
  });

  final SessionController session;
  final CheckoutScheduleRepository repository;
  final CheckoutScheduleFilterMemory memory;
  final DateTime Function()? now;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Lịch out',
    bottomBar: bottomBar,
    body: (_, user) => CheckoutSchedulePanel(
      repository: repository,
      user: user,
      memory: memory,
      now: now ?? DateTime.now,
    ),
  );
}
