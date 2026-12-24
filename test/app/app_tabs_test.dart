import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/app/app_tabs.dart';

import '../features/auth/ui/ui_test_support.dart';

const _short = 'checkout_schedule.view_short';
const _full = 'checkout_schedule.view_full';
const _clean = 'housekeeping.mark_clean';
const _dirty = 'housekeeping.mark_dirty';
const _lead = 'housekeeping.view_all_tasks';
const _view = 'booking.view';
const _create = 'booking.create';
const _report = 'report.view';

const _rooms = AppTab.housekeeping;
const _schedule = AppTab.checkoutSchedule;
const _search = AppTab.roomSearch;
const _orders = AppTab.orders;
const _overview = AppTab.overview;
const _overdue = AppTab.overdue;
const _alerts = AppTab.alerts;
const _calendar = AppTab.roomCalendar;
const _guests = AppTab.guests;
const _customers = AppTab.customers;
const _reports = AppTab.reports;
const _notices = AppTab.notifications;
const _more = AppTab.more;

Future<List<AppTab>> _pumpBar(
  WidgetTester tester, {
  AppTab current = _rooms,
  List<AppTab> tabs = AppTab.values,
  bool canReselect = false,
}) async {
  final selected = <AppTab>[];
  await tester.pumpWidget(
    testApp(
      Scaffold(
        bottomNavigationBar: AppTabBar(
          tabs: tabs,
          current: current,
          canReselect: canReselect,
          onSelected: selected.add,
        ),
      ),
    ),
  );
  return selected;
}

void main() {
  for (final (name, permissions, tabs, home) in [
    ('C28: chỉ báo sạch', {_clean}, [_rooms, _notices], _rooms),
    (
      'C28: chỉ báo bẩn',
      {_dirty, _view, _create},
      [_rooms, _search, _orders, _more],
      _rooms,
    ),
    (
      'G10: chỉ xem đơn',
      {_view},
      [_search, _orders, _overview, _more],
      _search,
    ),
    (
      'G10: xem đơn và lịch out',
      {_short, _view},
      [_schedule, _search, _orders, _more],
      _schedule,
    ),
    ('C29: chỉ xem lịch out', {_short, _full}, [_schedule], _schedule),
    ('C29: thêm quyền xem việc', {_short, _lead}, [_schedule], _schedule),
    (
      'C1: vai trò Dọn phòng',
      {_short, _clean, _dirty},
      [_rooms, _schedule, _notices],
      _rooms,
    ),
    (
      'C30: lễ tân',
      {_short, _full, _clean, _dirty, _view, _create},
      [_rooms, _schedule, _search, _more],
      _schedule,
    ),
    (
      'C1: quản lý nhóm dọn xem đơn, không tạo đơn',
      {_short, _clean, _dirty, _view, _lead},
      [_rooms, _schedule, _calendar, _notices],
      _rooms,
    ),
    (
      'C30: chủ có mọi quyền',
      {_short, _full, _clean, _dirty, _view, _create, _lead},
      [_rooms, _schedule, _search, _more],
      _schedule,
    ),
    (
      'C30: xem đơn, không tạo đơn, không quản lý nhóm dọn',
      {_short, _clean, _view},
      [_rooms, _schedule, _search, _more],
      _schedule,
    ),
    (
      'C30: không xem đơn nhưng chỉ báo bẩn',
      {_short, _dirty},
      [_rooms, _schedule],
      _schedule,
    ),
    ('C31: không có quyền nào', <String>{}, <AppTab>[], _schedule),
    ('C31: chỉ quyền khác', {_full, _lead}, <AppTab>[], _schedule),
    (
      'F007: quản lý nhóm dọn chỉ xem lịch',
      {_full, _view, _lead},
      [_calendar, _notices],
      _calendar,
    ),
    ('F009: chỉ xem báo cáo', {_report}, [_reports], _reports),
    (
      'F009: quản lý nhóm dọn không thấy báo cáo',
      {_short, _view, _lead, _report},
      [_schedule, _calendar, _notices],
      _schedule,
    ),
    ('F010: chỉ quản lý giá', {'price.manage'}, [_notices], _notices),
  ]) {
    test('$name: thẻ và màn mở đầu', () {
      expect(tabsFor(permissions), tabs);
      expect(homeTabFor(permissions), home);
    });
  }

  testWidgets('C30: bấm thẻ khác thì báo, bấm thẻ đang mở thì không', (
    tester,
  ) async {
    final selected = await _pumpBar(tester);
    await tester.tap(find.text('Dọn phòng'));
    expect(selected, isEmpty);
    await tester.tap(find.text('Lịch out'));
    expect(selected, [_schedule]);
  });

  test('T11: màn không đủ chỗ nằm trong Thêm, không màn nào mất', () {
    const receptionist = {_short, _clean, _view, _create};
    expect(overflowFor(receptionist), [
      _orders,
      _overview,
      _calendar,
      _guests,
      _overdue,
      _alerts,
      _notices,
    ]);
    expect(overflowFor({...receptionist, 'guest.contact_view'}), [
      _orders,
      _overview,
      _calendar,
      _guests,
      _customers,
      _overdue,
      _alerts,
      _notices,
    ]);
    // Thu ngân có thêm Báo cáo, thanh dưới không đổi
    expect(overflowFor({...receptionist, _report}), [
      ...overflowFor(receptionist).where((t) => t != _notices),
      _reports,
      _notices,
    ]);
    expect(tabsFor({...receptionist, _report}), tabsFor(receptionist));
    for (final permissions in [
      receptionist,
      {...receptionist, _report},
      {_report, _view},
      {_view},
      {_short, _view},
      {_short, _clean},
      {_short, _clean, _view, _lead},
      <String>{},
    ]) {
      final tabs = tabsFor(permissions);
      expect(tabs.length, lessThanOrEqualTo(4));
      expect([
        ...tabs.where((t) => t != _more),
        ...overflowFor(permissions),
      ], screensFor(permissions));
      expect(tabs.contains(_more), overflowFor(permissions).isNotEmpty);
    }
  });

  testWidgets('T11: đang ở màn con thì bấm lại thẻ có báo', (tester) async {
    final selected = await _pumpBar(tester, current: _more, canReselect: true);
    await tester.tap(find.text('Thêm'));
    expect(selected, [_more]);
  });

  testWidgets('C35: thanh dưới đọc tên thẻ và thẻ đang mở', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpBar(tester, current: _schedule);
    for (final (label, selected) in [
      ('Dọn phòng', false),
      ('Lịch out', true),
      ('Tìm phòng', false),
    ]) {
      final data = find.semantics
          .byLabel(RegExp(label))
          .evaluate()
          .single
          .getSemanticsData();
      expect(data.role, SemanticsRole.tab, reason: label);
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: label);
      expect(
        data.flagsCollection.isSelected,
        selected ? Tristate.isTrue : Tristate.isFalse,
        reason: label,
      );
    }
    semantics.dispose();
  });

  group('C34: thanh dưới trên 360 dp,', () {
    setUpAll(loadRealFonts);

    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      testWidgets('chữ ${(scale * 100).round()}%', (tester) async {
        useSmallScreenLargeText(tester);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        // Các thanh dưới dài nhất có thật
        for (final (tabs, current) in [
          for (final tabs in [
            tabsFor({_short, _clean, _view, _create}),
            tabsFor({_short, _view}),
            tabsFor({_dirty, _view, _create}),
            tabsFor({_view}),
            tabsFor({_short, _clean, _view, _lead}),
          ])
            for (final tab in tabs) (tabs, tab),
        ]) {
          await _pumpBar(tester, tabs: tabs, current: current);
          await tester.pumpAndSettle();
          expectNoClippedText(tester);
          final bar = tester.getRect(find.byType(NavigationBar));
          for (final tab in tabs) {
            final destination = find.widgetWithText(
              NavigationDestination,
              tab.label,
            );
            final icon = tester.getRect(
              find.descendant(of: destination, matching: find.byType(Icon)),
            );
            final label = find.descendant(
              of: find.text(tab.label),
              matching: find.byType(RichText),
            );
            final text = tester.widget<RichText>(label);
            // Đúng cỡ người dùng đặt, không bị NavigationBar giới hạn
            expect(
              text.textScaler.scale(text.text.style!.fontSize!),
              closeTo(12 * scale, 0.01),
            );
            final box = tester.getRect(label);
            expect(box.top, greaterThanOrEqualTo(icon.bottom));
            expect(box.bottom, lessThanOrEqualTo(bar.bottom - 8));
            expect(icon.top, greaterThanOrEqualTo(bar.top + 8));
            final touch = tester.getSize(destination);
            expect(touch.height, greaterThanOrEqualTo(48));
            expect(touch.width, greaterThanOrEqualTo(48));
          }
        }
      });
    }
  });
}
