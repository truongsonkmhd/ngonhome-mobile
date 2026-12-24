import 'package:flutter/material.dart';

import '../../../app/theme.dart';
import '../../../core/format/money.dart';
import '../../../core/session/session_controller.dart';
import '../../../core/ui/account_menu.dart';
import '../../checkout_schedule/data/checkout_schedule_repository.dart';
import '../data/overview.dart';
import '../data/overview_repository.dart';
import 'live_controller.dart';
import 'live_panel.dart';

/// Màn Tổng quan: các ô số hôm nay. Ô nào có màn tương ứng trong app mới bấm
/// được.
class OverviewPage extends StatelessWidget {
  const OverviewPage({
    super.key,
    required this.session,
    required this.repository,
    required this.schedules,
    required this.memory,
    required this.onOpenAlerts,
    required this.onOpenDirtyRooms,
    this.now = DateTime.now,
    this.onBack,
    this.bottomBar,
  });

  final SessionController session;
  final OverviewRepository repository;
  final CheckoutScheduleRepository schedules;
  final OverviewFacilityMemory memory;
  final VoidCallback onOpenAlerts;

  /// Null khi người xem không mở được màn Dọn phòng.
  final void Function(int? facilityId)? onOpenDirtyRooms;
  final DateTime Function() now;
  final VoidCallback? onBack;
  final Widget? bottomBar;

  @override
  Widget build(BuildContext context) => AccountScaffold(
    session: session,
    title: 'Tổng quan',
    onBack: onBack,
    bottomBar: bottomBar,
    body: (_, user) => LivePanel<Dashboard>(
      fetch: (facilityId) => repository.dashboard(facilityId: facilityId),
      schedules: schedules,
      user: user,
      memory: memory,
      now: now,
      loadingLabel: 'Đang tải tổng quan',
      deniedText: 'Tài khoản của bạn chưa được xem tổng quan',
      builder: (_, data, facilityId) {
        final onOpenDirtyRooms = this.onOpenDirtyRooms;
        // Máy chủ lỡ trả thừa cũng không hiện
        final outstanding = user.permissions.contains('money.view')
            ? data.outstandingTotal
            : null;
        return [
          _Tile(
            icon: Icons.bed_outlined,
            label: 'Phòng đang có khách',
            value: '${data.occupiedRooms}',
          ),
          _Tile(
            icon: Icons.login,
            label: 'Đơn sắp nhận hôm nay',
            value: '${data.arrivalsToday}',
          ),
          _Tile(
            icon: Icons.logout,
            label: 'Đơn sắp trả hôm nay',
            value: '${data.departuresToday}',
          ),
          _Tile(
            icon: Icons.cleaning_services_outlined,
            label: 'Phòng bẩn',
            value: '${data.dirtyRooms}',
            onTap: onOpenDirtyRooms == null
                ? null
                : () => onOpenDirtyRooms(facilityId),
          ),
          if (outstanding != null)
            _Tile(
              icon: Icons.account_balance_wallet_outlined,
              label: 'Tổng còn phải thu',
              value: formatDong(outstanding),
            ),
          _Tile(
            icon: Icons.warning_amber_outlined,
            label: 'Cảnh báo đang mở',
            value: '${data.openAlerts}',
            warn: data.openAlerts > 0,
            onTap: onOpenAlerts,
          ),
        ];
      },
    ),
  );
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.icon,
    required this.label,
    required this.value,
    this.warn = false,
    this.onTap,
  });

  final IconData icon;
  final String label;
  final String value;
  final bool warn;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final color = warn ? AppColors.warningText : AppColors.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: MergeSemantics(
        child: Semantics(
          button: onTap != null,
          child: Card(
            semanticContainer: false,
            clipBehavior: Clip.antiAlias,
            color: warn ? AppColors.warningBackground : null,
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  spacing: 12,
                  children: [
                    Icon(icon, color: color),
                    Expanded(
                      // Số dài, chữ to thì số xuống dòng dưới
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        children: [
                          Text(
                            label,
                            style: text.bodyLarge?.copyWith(color: color),
                          ),
                          Text(
                            value,
                            style: text.titleLarge?.copyWith(
                              color: color,
                              fontWeight: FontWeight.w700,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (onTap != null) Icon(Icons.chevron_right, color: color),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
