import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../features/guests/data/customer.dart';
import '../features/notifications/data/app_notification.dart';
import 'theme.dart';

/// Các màn của app, màn hay dùng trên điện thoại đứng trước.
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
  ),
  roomSearch('Tìm phòng', Icons.search_outlined, Icons.search),
  orders('Đặt phòng', Icons.receipt_long_outlined, Icons.receipt_long),
  overview('Tổng quan', Icons.dashboard_outlined, Icons.dashboard),
  roomCalendar(
    'Lịch phòng',
    Icons.calendar_view_day_outlined,
    Icons.calendar_view_day,
  ),
  guests('Khách lưu trú', Icons.bed_outlined, Icons.bed),
  customers('Khách hàng', Icons.people_outline, Icons.people),
  overdue('Đơn quá giờ', Icons.timer_off_outlined, Icons.timer_off),
  reports('Báo cáo', Icons.bar_chart_outlined, Icons.bar_chart),
  alerts('Cảnh báo', Icons.warning_amber_outlined, Icons.warning_amber),
  notifications('Thông báo', Icons.notifications_outlined, Icons.notifications),

  /// Danh sách các màn không đủ chỗ trên thanh dưới.
  more('Thêm', Icons.more_horiz, Icons.more_horiz);

  const AppTab(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Các màn người này được mở, có thể rỗng. Không kể [AppTab.more].
List<AppTab> screensFor(Set<String> permissions) => [
  if (permissions.contains('housekeeping.mark_clean') ||
      permissions.contains('housekeeping.mark_dirty'))
    AppTab.housekeeping,
  if (permissions.contains('checkout_schedule.view_short'))
    AppTab.checkoutSchedule,
  if (permissions.contains('booking.view'))
    // Quản lý nhóm dọn được xem lịch, các màn khác tạm ẩn chờ chủ chốt:
    // F003.md, F005.md
    if (_isCleaningLead(permissions))
      AppTab.roomCalendar
    else ...[
      AppTab.roomSearch,
      AppTab.orders,
      AppTab.overview,
      AppTab.roomCalendar,
      AppTab.guests,
      if (canViewCustomers(permissions)) AppTab.customers,
      AppTab.overdue,
      AppTab.alerts,
    ],
  // Như menu web, quản lý nhóm dọn không thấy
  if (permissions.contains('report.view') && !_isCleaningLead(permissions))
    AppTab.reports,
  // Đứng cuối để thanh dưới và màn mở đầu của các vai trò cũ không đổi
  if (canViewNotifications(permissions)) AppTab.notifications,
];

/// Mở được danh sách phòng ở Dọn phòng, phần này còn cần quyền xem lịch out.
bool canOpenRooms(Set<String> permissions) =>
    screensFor(permissions).contains(AppTab.housekeeping) &&
    permissions.contains('checkout_schedule.view_short');

/// Màn 360 dp chữ to chỉ đủ chỗ cho bốn thẻ.
const _maxTabs = 4;

/// Các thẻ trên thanh dưới. Không đủ chỗ thì thẻ cuối là [AppTab.more].
List<AppTab> tabsFor(Set<String> permissions) {
  final screens = screensFor(permissions);
  return screens.length <= _maxTabs
      ? screens
      : [...screens.take(_maxTabs - 1), AppTab.more];
}

/// Các màn phải mở từ [AppTab.more].
List<AppTab> overflowFor(Set<String> permissions) {
  final tabs = tabsFor(permissions);
  return [
    for (final screen in screensFor(permissions))
      if (!tabs.contains(screen)) screen,
  ];
}

/// Quản lý nhóm dọn: xem việc của mọi người nhưng không tạo đơn.
bool _isCleaningLead(Set<String> permissions) =>
    permissions.contains('housekeeping.view_all_tasks') &&
    !permissions.contains('booking.create');

/// Màn mở đầu. Không có thẻ nào thì là Lịch out, màn đó tự báo chưa được xem.
AppTab homeTabFor(Set<String> permissions) {
  final tabs = tabsFor(permissions);
  if (tabs.isEmpty) return AppTab.checkoutSchedule;
  if (!tabs.contains(AppTab.checkoutSchedule)) return tabs.first;
  if (!tabs.contains(AppTab.housekeeping)) return AppTab.checkoutSchedule;
  // Như web: người chuyên dọn không xem đơn, hoặc quản lý nhóm dọn
  final cleaner =
      !permissions.contains('booking.view') &&
      permissions.contains('housekeeping.mark_clean');
  return cleaner || _isCleaningLead(permissions)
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
    this.canReselect = false,
  });

  final List<AppTab> tabs;
  final AppTab current;

  /// Không gọi khi bấm lại thẻ đang mở, trừ khi [canReselect].
  final ValueChanged<AppTab> onSelected;

  /// Đang ở màn con của thẻ [current], bấm lại để về màn chính của thẻ.
  final bool canReselect;

  @override
  Widget build(BuildContext context) {
    // NavigationBar cao cố định và chỉ cho nhãn phóng tới 1,3 lần. Bù cỡ chữ để
    // nhãn đúng cỡ người dùng đặt, rồi nới thanh theo phần nhãn cao thêm.
    const maxLabelScale = 1.3;
    const defaultHeight = 80.0;
    final label = Theme.of(context).textTheme.labelMedium!;
    final size = label.fontSize!;
    final scaled = MediaQuery.textScalerOf(context).scale(size);
    final labelWidth =
        (MediaQuery.sizeOf(context).width -
            MediaQuery.paddingOf(context).horizontal) /
        tabs.length;
    // Màn hẹp, chữ to thì nhãn xuống dòng, nên phải đo thật
    double labelHeight(String text, double fontSize) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: label.copyWith(
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: labelWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    final extra = [
      0.0,
      for (final tab in tabs)
        labelHeight(tab.label, scaled) - (label.height ?? 1.4) * size,
    ].reduce(math.max);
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
          if (canReselect || tabs[i] != current) onSelected(tabs[i]);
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
