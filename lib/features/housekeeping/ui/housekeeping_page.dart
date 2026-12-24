import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/housekeeping_repository.dart';
import 'room_board_filter.dart';
import 'room_board_view.dart';

/// Màn Dọn phòng: [RoomBoardPanel] trong khung tài khoản chung.
class HousekeepingPage extends StatelessWidget {
  const HousekeepingPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.now,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final HousekeepingRepository repository;
  final CheckoutScheduleRepository schedules;
  final RoomBoardFilterMemory memory;
  final DateTime Function()? now;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Dọn phòng',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => RoomBoardPanel(
      repository: repository,
      schedules: schedules,
      user: user,
      memory: memory,
      now: now ?? DateTime.now,
    ),
  );
}
