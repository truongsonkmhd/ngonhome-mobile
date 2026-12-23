import 'package:flutter/material.dart';

import 'theme.dart';

/// Các thẻ của app, theo thứ tự trên thanh dưới.
enum AppTab {
  housekeeping(
    'Dọn phòng',
    Icons.cleaning_services_outlined,
    Icons.cleaning_services,
  ),
  checkoutSchedule(
    'Lịch out',
    Icons.event_available_outlined,
    Icons.event_available,
  );

  const AppTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Các thẻ người này được mở, có thể rỗng.
List<AppTab> tabsFor(Set<String> permissions) => [
  if (permissions.contains('housekeeping.mark_clean') ||
      permissions.contains('housekeeping.mark_dirty'))
    AppTab.housekeeping,
  if (permissions.contains('checkout_schedule.view_short'))
    AppTab.checkoutSchedule,
];

/// Màn mở đầu. Không có thẻ nào thì là Lịch out, màn đó tự báo chưa được xem.
AppTab homeTabFor(Set<String> permissions) {
  final tabs = tabsFor(permissions);
  if (tabs.isEmpty) return AppTab.checkoutSchedule;
  if (tabs.length == 1) return tabs.single;
  // Như web: người chuyên dọn không xem đơn, hoặc quản lý nhóm dọn
  final cleaner =
      !permissions.contains('booking.view') &&
      permissions.contains('housekeeping.mark_clean');
  final cleaningLead =
      permissions.contains('housekeeping.view_all_tasks') &&
      !permissions.contains('booking.create');
  return cleaner || cleaningLead
      ? AppTab.housekeeping
      : AppTab.checkoutSchedule;
}

/// Thanh dưới. Chỉ dựng khi có từ hai thẻ.
class AppTabBar extends StatelessWidget {
  const AppTabBar({
    super.key,
    required this.tabs,
    required this.current,
    required this.onSelected,
  });

  final List<AppTab> tabs;
  final AppTab current;

  /// Không gọi khi bấm lại thẻ đang mở.
  final ValueChanged<AppTab> onSelected;

  @override
  Widget build(BuildContext context) {
    // NavigationBar cao cố định và chỉ cho nhãn phóng tới 1,3 lần. Bù cỡ chữ để
    // nhãn đúng cỡ người dùng đặt, rồi nới thanh theo phần nhãn cao thêm.
    const maxLabelScale = 1.3;
    const defaultHeight = 80.0;
    final label = Theme.of(context).textTheme.labelMedium!;
    final size = label.fontSize!;
    final scaled = MediaQuery.textScalerOf(context).scale(size);
    final extra = scaled > size ? (scaled - size) * (label.height ?? 1.4) : 0.0;
    final style = scaled > size * maxLabelScale
        ? label.copyWith(fontSize: scaled / maxLabelScale)
        : label;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: NavigationBar(
        height: defaultHeight + extra,
        backgroundColor: AppColors.surface,
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? style.copyWith(
                  color: AppColors.text,
                  fontWeight: FontWeight.w700,
                )
              : style.copyWith(color: AppColors.textMuted),
        ),
        selectedIndex: tabs.indexOf(current),
        onDestinationSelected: (i) {
          if (tabs[i] != current) onSelected(tabs[i]);
        },
        destinations: [
          for (final tab in tabs)
            NavigationDestination(
              icon: Icon(tab.icon),
              selectedIcon: Icon(tab.selectedIcon),
              label: tab.label,
            ),
        ],
      ),
    );
  }
}
