import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/app/app_tabs.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/more/more_page.dart';
import 'package:ngonhome_mobile/features/overview/data/overview.dart';
import 'package:ngonhome_mobile/features/overview/ui/alerts_page.dart';
import 'package:ngonhome_mobile/features/overview/ui/live_controller.dart';
import 'package:ngonhome_mobile/features/overview/ui/overview_page.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'overview_test_support.dart';

const _view = 'booking.view';
const _money = 'money.view';
const _down = ApiException(code: 'INTERNAL_ERROR', status: 503, message: 'Bận');

void main() {
  late FakeOverviewRepository repo;
  late FakeScheduleRepository schedules;
  late OverviewFacilityMemory memory;
  late DateTime now;
  late List<String> opened;

  setUp(() {
    repo = FakeOverviewRepository();
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    memory = OverviewFacilityMemory();
    now = morning;
    opened = [];
  });

  Future<FakeServer> signIn(
    WidgetTester tester,
    List<String> permissions,
  ) async {
    final server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    final done = server.signIn();
    await tester.pump();
    await done;
    return server;
  }

  Future<FakeServer> openOverview(
    WidgetTester tester, {
    List<String> permissions = const [_view, _money],
    bool canOpenRooms = true,
  }) async {
    final server = await signIn(tester, permissions);
    await tester.pumpWidget(
      testApp(
        OverviewPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: memory,
          now: () => now,
          onOpenAlerts: () => opened.add('cảnh báo'),
          onOpenDirtyRooms: canOpenRooms
              ? (facilityId) => opened.add('phòng bẩn $facilityId')
              : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return server;
  }

  Future<FakeServer> openAlerts(
    WidgetTester tester, {
    List<String> permissions = const [_view],
  }) async {
    final server = await signIn(tester, permissions);
    await tester.pumpWidget(
      testApp(
        AlertsPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: memory,
          now: () => now,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return server;
  }

  Finder tile(String label) =>
      find.ancestor(of: find.text(label), matching: find.byType(Card));
  Finder valueIn(String label, String value) =>
      find.descendant(of: tile(label), matching: find.text(value));

  testWidgets('T2: đủ sáu ô, đúng số vào đúng ô, giờ Việt Nam', (tester) async {
    repo.onDashboard = (_) => dashboardWith(outstanding: 1500000);
    await openOverview(tester);
    for (final (label, value) in [
      ('Phòng đang có khách', '5'),
      ('Đơn sắp nhận hôm nay', '3'),
      ('Đơn sắp trả hôm nay', '4'),
      ('Phòng bẩn', '2'),
      ('Cảnh báo đang mở', '1'),
    ]) {
      expect(valueIn(label, value), findsOneWidget, reason: label);
    }
    expect(
      find.descendant(
        of: tile('Tổng còn phải thu'),
        matching: find.textContaining('1.500.000'),
      ),
      findsOneWidget,
    );
    expect(
      find.text('Cập nhật lúc 10:00, tự tải lại mỗi 30 giây'),
      findsOneWidget,
    );
  });

  testWidgets('T4: thiếu money.view thì không có ô tiền dù máy chủ lỡ trả', (
    tester,
  ) async {
    repo.onDashboard = (_) => dashboardWith(outstanding: 1500000);
    await openOverview(tester, permissions: [_view]);
    expect(find.text('Phòng bẩn'), findsOneWidget);
    expect(find.textContaining('phải thu'), findsNothing);
    expect(find.textContaining('1.500.000'), findsNothing);
  });

  testWidgets(
    'T4: có money.view mà máy chủ không trả thì ẩn ô, còn 0 thì hiện',
    (tester) async {
      await openOverview(tester);
      expect(find.textContaining('phải thu'), findsNothing);
      repo.onDashboard = (_) => dashboardWith(outstanding: 0);
      await tester.pump(LiveController.refreshInterval);
      await tester.pumpAndSettle();
      expect(find.text('Tổng còn phải thu'), findsOneWidget);
    },
  );

  testWidgets('T9: chỉ ô Phòng bẩn và Cảnh báo bấm được, giữ cơ sở đang lọc', (
    tester,
  ) async {
    memory.save(1, 2);
    repo.onDashboard = (_) => dashboardWith(outstanding: 1);
    await openOverview(tester);
    expect(repo.dashboardCalls, [2]);
    for (final label in [
      'Phòng đang có khách',
      'Đơn sắp nhận hôm nay',
      'Đơn sắp trả hôm nay',
      'Tổng còn phải thu',
    ]) {
      await tester.tap(find.text(label));
    }
    expect(opened, isEmpty);
    await tester.tap(find.text('Phòng bẩn'));
    await tester.tap(find.text('Cảnh báo đang mở'));
    expect(opened, ['phòng bẩn 2', 'cảnh báo']);
  });

  testWidgets('T9: không mở được Dọn phòng thì ô Phòng bẩn chỉ để xem', (
    tester,
  ) async {
    await openOverview(tester, canOpenRooms: false);
    await tester.tap(find.text('Phòng bẩn'));
    expect(opened, isEmpty);
    expect(find.byIcon(Icons.chevron_right), findsOneWidget);
  });

  testWidgets('T10: thiếu booking.view thì báo câu, không gọi API nào', (
    tester,
  ) async {
    await openOverview(tester, permissions: [_money]);
    expect(
      find.text('Tài khoản của bạn chưa được xem tổng quan'),
      findsOneWidget,
    );
    await openAlerts(tester, permissions: [_money]);
    expect(
      find.text('Tài khoản của bạn chưa được xem cảnh báo'),
      findsOneWidget,
    );
    await tester.pump(LiveController.refreshInterval);
    expect(repo.dashboardCalls, isEmpty);
    expect(repo.alertCalls, isEmpty);
    expect(schedules.facilityCalls, 0);
  });

  testWidgets('T7: 30 giây một lần; dưới nền thì ngừng, trở lại tải ngay', (
    tester,
  ) async {
    await openOverview(tester);
    expect(repo.dashboardCalls, hasLength(1));
    await tester.pump(LiveController.refreshInterval);
    expect(repo.dashboardCalls, hasLength(2));
    sendToBackground(tester);
    await tester.pump(const Duration(minutes: 5));
    expect(repo.dashboardCalls, hasLength(2));
    bringToFront(tester);
    await tester.pumpAndSettle();
    expect(repo.dashboardCalls, hasLength(3));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
    expect(repo.dashboardCalls, hasLength(3));
  });

  testWidgets('T7: kéo xuống thì tải lại, kể cả khi không có cảnh báo', (
    tester,
  ) async {
    await openAlerts(tester);
    expect(find.text('Không có cảnh báo'), findsOneWidget);
    await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
    await tester.pumpAndSettle();
    expect(repo.alertCalls, hasLength(2));
  });

  testWidgets('T6: lỗi lần đầu thì Thử lại; tải lại lỗi thì giữ số cũ', (
    tester,
  ) async {
    repo.onDashboard = (_) => throw _down;
    await openOverview(tester);
    expect(find.text('Phòng bẩn'), findsNothing);
    repo.onDashboard = (_) => dashboardWith();
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Phòng bẩn'), findsOneWidget);
    repo.onDashboard = (_) => throw _down;
    await tester.pump(LiveController.refreshInterval);
    await tester.pumpAndSettle();
    expect(find.text('Phòng bẩn'), findsOneWidget);
    expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
  });

  testWidgets('T8: chọn cơ sở thì tải theo cơ sở đó', (tester) async {
    await openAlerts(tester);
    await tester.tap(find.text('Tất cả cơ sở'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cơ sở Mẫu 2').last);
    await tester.pumpAndSettle();
    expect(repo.alertCalls, [null, 2]);
    expect(memory.read(1), 2);
  });

  testWidgets(
    'T3: cảnh báo hiện nhãn, câu nguyên văn, giờ mở; loại lạ hiện mã; '
    'không có nút nào ghi hay mở đơn',
    (tester) async {
      repo.onAlerts = (_) => OpenAlerts(
        items: [
          alert(1, 'LOAI_MOI'),
          alert(2, 'OVERLAP', message: 'Đơn 101 chồng giờ đơn 102.'),
          alert(3, 'NO_SHOW'),
        ],
        count: 3,
      );
      await openAlerts(tester);
      expect(find.text('Đang mở: 3 cảnh báo'), findsOneWidget);
      expect(find.text('LOAI_MOI'), findsOneWidget);
      expect(find.text('Chồng giờ'), findsOneWidget);
      expect(find.text('Đơn 101 chồng giờ đơn 102.'), findsOneWidget);
      expect(find.text('Quá giờ nhận, khách chưa đến'), findsOneWidget);
      expect(find.text('Từ 09:15 23/12/2026'), findsNWidgets(3));
      expect(find.textContaining('mở sớm nhất'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(Card),
          matching: find.byWidgetPredicate(
            (w) => w is ButtonStyleButton || w is IconButton || w is InkWell,
          ),
        ),
        findsNothing,
      );
      expect(find.textContaining('Xem đơn'), findsNothing);
    },
  );

  testWidgets('T3: máy chủ cắt bớt thì nói rõ đang hiện bao nhiêu', (
    tester,
  ) async {
    repo.onAlerts = (_) => OpenAlerts(items: [alert(1, 'NO_SHOW')], count: 120);
    await openAlerts(tester);
    expect(find.text('Đang mở: 120 cảnh báo'), findsOneWidget);
    expect(
      find.textContaining('Đang hiện 1 cảnh báo mở sớm nhất.'),
      findsOneWidget,
    );
  });

  testWidgets('T13: trình đọc màn hình đọc nhãn cùng số, ô bấm được là nút', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await openOverview(tester);
    // Nút gộp mà trình đọc màn hình thật sự nhận
    SemanticsData read(String label) =>
        tester.getSemantics(tile(label)).getSemanticsData();
    final plain = read('Phòng đang có khách');
    expect(plain.label, contains('5'));
    expect(plain.flagsCollection.isButton, isFalse);
    expect(plain.hasAction(SemanticsAction.tap), isFalse);
    final dirty = read('Phòng bẩn');
    expect(dirty.label, contains('2'));
    expect(dirty.flagsCollection.isButton, isTrue);
    expect(dirty.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('T12: Thêm: mở màn, tên người, đăng xuất khoá thao tác', (
    tester,
  ) async {
    final server = await signIn(tester, const [_view]);
    final gate = Completer<void>();
    server.routes[FakeServer.logout] = (_) async {
      await gate.future;
      return jsonResponse(null, status: 204);
    };
    final screens = <AppTab>[];
    await tester.pumpWidget(
      testApp(
        MorePage(
          session: server.session,
          screens: const [AppTab.overview, AppTab.alerts],
          onOpen: screens.add,
        ),
      ),
    );
    expect(find.text('Nhân Viên Mẫu 1'), findsOneWidget);
    await tester.tap(find.text('Cảnh báo'));
    expect(screens, [AppTab.alerts]);
    await tester.tap(find.text('Đăng xuất'));
    await tester.pump();
    expect(find.text('Đang đăng xuất…'), findsOneWidget);
    await tester.tap(find.text('Tổng quan'), warnIfMissed: false);
    expect(screens, [AppTab.alerts]);
    gate.complete();
    await tester.pumpAndSettle();
    expect(server.to(FakeServer.logout), hasLength(1));
    expect(find.text('Nhân Viên Mẫu 1'), findsNothing);
  });

  group('T13: 360 dp, chữ 200%:', () {
    setUpAll(loadRealFonts);

    Future<void> scrollThrough(WidgetTester tester) async {
      for (var i = 0; i < 12; i++) {
        expectNoClippedText(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('Tổng quan', (tester) async {
      useSmallScreenLargeText(tester);
      repo.onDashboard = (_) => dashboardWith(outstanding: 1234567890);
      await openOverview(tester);
      await scrollThrough(tester);
      expect(find.text('Cảnh báo đang mở'), findsOneWidget);
    });

    testWidgets('Cảnh báo', (tester) async {
      useSmallScreenLargeText(tester);
      repo.onAlerts = (_) => OpenAlerts(
        items: [
          for (final (i, kind) in AlertKind.values.indexed)
            alert(i, kind.wire, message: 'Câu mẫu khá dài của máy chủ ' * 3),
        ],
        count: 120,
      );
      await openAlerts(tester);
      await scrollThrough(tester);
    });

    testWidgets('Thêm', (tester) async {
      useSmallScreenLargeText(tester);
      final server = await signIn(tester, const [_view]);
      await tester.pumpWidget(
        testApp(
          MorePage(
            session: server.session,
            screens: const [AppTab.overview, AppTab.alerts],
            onOpen: (_) {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await scrollThrough(tester);
    });
  });
}
