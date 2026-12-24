import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/room_search_repository.dart';
import 'room_search_form.dart';
import 'room_search_view.dart';

/// Màn Tìm phòng: [RoomSearchPanel] trong khung tài khoản chung.
class RoomSearchPage extends StatelessWidget {
  const RoomSearchPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.onBook,
    this.bottomBar,
  });

  final SessionController session;
  final RoomSearchRepository repository;
  final CheckoutScheduleRepository schedules;
  final RoomSearchMemory memory;
  final BookRoom? onBook;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Tìm phòng',
    bottomBar: bottomBar,
    body: (_, user) => RoomSearchPanel(
      repository: repository,
      schedules: schedules,
      user: user,
      memory: memory,
      onBook: onBook,
    ),
  );
}
