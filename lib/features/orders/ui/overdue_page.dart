import 'package:flutter/material.dart';

import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../../core/ui/state_widgets.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../../overview/ui/live_controller.dart';
import '../../overview/ui/live_panel.dart';
import '../data/order.dart';
import '../data/order_repository.dart';
import 'edit_order_page.dart';
import 'order_detail_page.dart';
import 'order_widgets.dart';
import 'stay_actions.dart';

/// Màn Đơn quá giờ, tự tải lại mỗi 30 giây.
class OverduePage extends StatelessWidget {
  const OverduePage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    this.now = DateTime.now,
    this.onOpenRooms,
    this.edit,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final OrderRepository repository;
  final CheckoutScheduleRepository schedules;

  /// Cơ sở đang lọc, dùng chung với Tổng quan và Cảnh báo.
  final OverviewFacilityMemory memory;
  final DateTime Function() now;
  final OpenRooms? onOpenRooms;
  final EditOrderTools? edit;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Đơn quá giờ',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (context, user) {
      final access = OrderAccess.of(user.permissions);
      return LivePanel<OverdueOrders>(
        fetch: (facilityId) =>
            repository.overdue(access, facilityId: facilityId),
        schedules: schedules,
        user: user,
        memory: memory,
        now: now,
        loadingLabel: 'Đang tải đơn quá giờ',
        deniedText: 'Tài khoản của bạn chưa được xem đơn quá giờ',
        builder: (_, data, _) {
          if (data.count == 0) {
            return const [
              StateMessage(
                icon: Icons.check_circle_outline,
                title: 'Không có đơn quá giờ',
                detail: 'Mọi đơn đều đúng giờ.',
              ),
            ];
          }
          return [
            if (data.count >= OverdueOrders.limit)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: MutedText(
                  'Danh sách bị giới hạn nên có thể còn đơn khác. '
                  'Hãy lọc theo cơ sở.',
                ),
              ),
            for (final (title, orders) in [
              if (access.money) ...[
                ('Quá giờ trả, còn tiền', data.withBalance),
                ('Quá giờ trả, đã thu đủ', data.paid),
              ] else
                ('Quá giờ trả, chưa trả phòng', data.lateCheckOut),
              ('Quá giờ nhận, chưa nhận phòng', data.notCheckedIn),
            ]) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 8),
                child: Semantics(
                  header: true,
                  child: Text(
                    '$title (${orders.length})',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              if (orders.isEmpty)
                const MutedText('Không có đơn nào.')
              else
                for (final order in orders)
                  OrderCard(
                    key: ValueKey(order.code),
                    order: order,
                    onOpen: () => openOrderDetail(
                      context,
                      session: session,
                      repository: repository,
                      schedules: schedules,
                      code: order.code,
                      now: now,
                      onOpenRooms: onOpenRooms,
                      edit: edit,
                    ),
                  ),
            ],
          ];
        },
      );
    },
  );
}
