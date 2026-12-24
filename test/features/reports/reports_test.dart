import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/facility_button.dart';
import 'package:ngonhome_mobile/core/ui/state_widgets.dart';
import 'package:ngonhome_mobile/features/reports/data/report.dart';
import 'package:ngonhome_mobile/features/reports/data/report_repository.dart';
import 'package:ngonhome_mobile/features/reports/ui/report_format.dart';
import 'package:ngonhome_mobile/features/reports/ui/reports_controller.dart';
import 'package:ngonhome_mobile/features/reports/ui/reports_page.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'report_test_support.dart';

const _report = 'report.view';
const _money = 'money.view';
const _view = 'booking.view';
const _owner = [_report, _money, _view];
const _forbidden = ApiException(
  code: 'FORBIDDEN',
  status: 403,
  message: 'Không có quyền',
);
const _down = ApiException(
  code: 'NETWORK_ERROR',
  status: 0,
  message: 'Mất mạng',
);

void main() {
  late FakeReportRepository repo;
  late FakeScheduleRepository schedules;
  late ReportFilterMemory memory;
  late DateTime now;
  late List<int> opened;

  setUpAll(loadRealFonts);

  setUp(() {
    repo = FakeReportRepository();
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    memory = ReportFilterMemory();
    // 10 giờ sáng 23/12 ở Việt Nam
    now = DateTime.utc(2026, 12, 23, 3);
    opened = [];
  });

  /// Màn cao để mọi dòng đều được dựng.
  Future<void> open(
    WidgetTester tester, {
    List<String> permissions = _owner,
    bool tall = true,
    bool canOpenOrder = true,
  }) async {
    if (tall) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 16000);
      addTearDown(tester.view.reset);
    }
    final server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(
      testApp(
        ReportsPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: memory,
          now: () => now,
          onOpenOrder: canOpenOrder ? (_, code) => opened.add(code) : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String chip) async {
    final target = find.widgetWithText(ChoiceChip, chip);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// Chữ trong thẻ có tên [label], theo thứ tự trên màn.
  List<String> figure(WidgetTester tester, String label) => [
    for (final t in tester.widgetList<Text>(
      find.descendant(
        of: find.widgetWithText(Card, label),
        matching: find.byType(Text),
      ),
    ))
      t.data!,
  ];

  group('Gọi máy chủ:', () {
    late FakeServer server;
    late ReportRepository http;
    final range = (
      from: DateTime.utc(2026, 12),
      to: DateTime.utc(2026, 12, 23),
      facilityId: 2,
    );
    const common = {'from': '2026-12-01', 'to': '2026-12-23'};

    setUp(() async {
      server = FakeServer();
      await server.signIn();
      server.requests.clear();
      http = HttpReportRepository(server.api);
    });

    void expectGet(String path, Map<String, String> query) {
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.url.path, path);
      expect(request.url.queryParameters, query);
    }

    for (final (sameWeekday, compare) in [
      (true, 'WEEK'),
      (false, 'PREVIOUS'),
    ]) {
      test('R1: tổng quan, so sánh $compare', () async {
        const path = '/api/reports/overview';
        server.routes[path] = (_) => jsonResponse(overviewJson());
        final report = await http.overview((
          from: range.from,
          to: range.to,
          facilityId: null,
        ), sameWeekday: sameWeekday);
        expectGet(path, {...common, 'compare': compare});
        expect(report.previousFrom, DateTime.utc(2026, 10, 25));
        expect(report.previous.occupancyRate, 50.0);
        expect(report.current.averagePerNight, 500000);
        expect(report.bySource.last.revenue, 3000000);
      });
    }

    test('R1: doanh thu', () async {
      const path = '/api/reports/collections';
      server.routes[path] = (_) => jsonResponse(collectionsJson());
      final report = await http.collections(range, CollectionGroup.method);
      expectGet(path, {...common, 'facilityId': '2', 'groupBy': 'METHOD'});
      expect(report.total.net, 8700000);
      expect(report.rows.first.reversed, 100000);
    });

    test('R1: công suất', () async {
      const path = '/api/reports/occupancy';
      server.routes[path] = (_) => jsonResponse(occupancyJson());
      final report = await http.occupancy(range);
      expectGet(path, {...common, 'facilityId': '2'});
      expect(report.total.rate, 75.0);
      expect(report.rooms.last.rate, 50.1);
    });

    test(
      'R1: công nợ theo ngày trả; thiếu quyền xem đơn chỉ đọc số tổng',
      () async {
        const path = '/api/reports/debts';
        server.routes[path] = (_) => jsonResponse(debtsJson(count: 9));
        ReportAccess access(bool orders) =>
            ReportAccess(view: true, money: true, orders: orders);
        final report = await http.debts(range, access(true));
        expectGet(path, {
          ...common,
          'facilityId': '2',
          'dateType': 'CHECK_OUT',
        });
        expect(report.orders!.first.code, 1);
        final totals = await http.debts(range, access(false));
        expect(totals.orders, isNull);
        expect((totals.count, totals.balance), (9, 8000000));
      },
    );

    test('R1: dữ liệu sai dạng là lỗi máy chủ, không hiện số 0', () async {
      server.routes['/api/reports/debts'] = (_) => jsonResponse({
        ...debtsJson(),
        'totals': {'count': 1},
      });
      await expectLater(
        http.debts(
          range,
          const ReportAccess(view: true, money: true, orders: true),
        ),
        throwsA(isA<ApiException>()),
      );
    });
  });

  group('R2: khoảng ngày như web,', () {
    for (final (today, expected) in [
      (
        DateTime.utc(2026, 12, 23),
        {
          ReportPeriod.today: ('23/12/2026', '23/12/2026'),
          ReportPeriod.yesterday: ('22/12/2026', '22/12/2026'),
          ReportPeriod.last7Days: ('17/12/2026', '23/12/2026'),
          ReportPeriod.last30Days: ('24/11/2026', '23/12/2026'),
          ReportPeriod.thisMonth: ('01/12/2026', '23/12/2026'),
          ReportPeriod.lastMonth: ('01/11/2026', '30/11/2026'),
        },
      ),
      (
        DateTime.utc(2027),
        {
          ReportPeriod.yesterday: ('31/12/2026', '31/12/2026'),
          ReportPeriod.last7Days: ('26/12/2026', '01/01/2027'),
          ReportPeriod.thisMonth: ('01/01/2027', '01/01/2027'),
          ReportPeriod.lastMonth: ('01/12/2026', '31/12/2026'),
        },
      ),
      (
        DateTime.utc(2028, 3, 31),
        {ReportPeriod.lastMonth: ('01/02/2028', '29/02/2028')},
      ),
    ]) {
      test('hôm nay $today', () {
        for (final MapEntry(key: period, value: (from, to))
            in expected.entries) {
          final range = period.rangeOn(today);
          String show(DateTime d) =>
              '${'${d.day}'.padLeft(2, '0')}/${'${d.month}'.padLeft(2, '0')}'
              '/${d.year}';
          expect((show(range.from), show(range.to)), (from, to));
        }
      });
    }
  });

  test('R3: số và phần so sánh viết như web', () {
    expect(formatPercent(45), '45,0%');
    expect(formatPercent(33.3), '33,3%');
    expect(formatHours(1234.5), '1.234,5');
    expect(formatHours(720), '720');
    expect(shareOf(1, 0), 0);
    for (final (current, previous, points, text) in [
      (12, 10, false, 'Tăng 20% so với kỳ trước'),
      (2, 3, false, 'Giảm 33,3% so với kỳ trước'),
      (30, 10, false, 'Tăng 200% so với kỳ trước'),
      (5, 5, false, 'Không đổi so với kỳ trước'),
      (5, 0, false, 'Kỳ trước chưa có số'),
      (0, 0, false, 'Kỳ trước chưa có số'),
      (45.5, 50, true, 'Giảm 4,5 điểm % so với kỳ trước'),
      (45.3, 45.1, true, 'Tăng 0,2 điểm % so với kỳ trước'),
      (10, 0, true, 'Tăng 10 điểm % so với kỳ trước'),
    ]) {
      expect(formatChange(current, previous, points: points), text);
    }
  });

  testWidgets('R4: tổng quan mặc định 30 ngày, đủ số và so sánh', (
    tester,
  ) async {
    await open(tester);
    expect(repo.calls, ['overview 24/11-23/12 null PREVIOUS']);
    expect(find.text('24/11/2026 đến 23/12/2026'), findsOneWidget);
    expect(find.text('Kỳ so sánh: 25/10/2026 đến 23/11/2026'), findsOneWidget);
    for (final expected in [
      ['Tổng doanh thu', '12.000.000 đ', 'Tăng 20% so với kỳ trước'],
      ['Doanh thu phòng', '11.000.000 đ', 'Không đổi so với kỳ trước'],
      ['Doanh thu dịch vụ', '1.000.000 đ', 'Không đổi so với kỳ trước'],
      ['Tỷ lệ lấp đầy', '45,5%', 'Giảm 4,5 điểm % so với kỳ trước'],
      ['Số lượng đặt phòng', '20', 'Kỳ trước chưa có số'],
      ['Giá trung bình/đêm', '500.000 đ', 'Không đổi so với kỳ trước'],
      ['Doanh thu/phòng/ngày', '366.667 đ', 'Không đổi so với kỳ trước'],
      ['Nguồn A', '9.000.000 đ', '75,0%, 15 đơn'],
      ['Nguồn B', '3.000.000 đ', '25,0%, 5 đơn'],
      ['Cơ sở Mẫu 1', '12.000.000 đ', '100,0%, 20 đơn'],
    ]) {
      expect(figure(tester, expected.first), expected);
    }
  });

  testWidgets('R4: một ngày so cùng thứ tuần trước', (tester) async {
    await open(tester);
    repo.calls.clear();
    await choose(tester, 'Hôm nay');
    expect(find.text('23/12/2026'), findsOneWidget);
    await choose(tester, 'Hôm qua');
    await choose(tester, 'Tháng trước');
    expect(repo.calls, [
      'overview 23/12-23/12 null WEEK',
      'overview 22/12-22/12 null WEEK',
      'overview 1/11-30/11 null PREVIOUS',
    ]);
  });

  testWidgets('R5: doanh thu lấy số tổng của máy chủ, đổi nhóm thì tải lại', (
    tester,
  ) async {
    await open(tester);
    repo.calls.clear();
    await choose(tester, 'Doanh thu');
    for (final expected in [
      ['Thực thu', '8.700.000 đ'],
      ['Đã thu', '9.000.000 đ'],
      ['Đã hoàn cọc', '200.000 đ'],
      ['Đã đảo', '100.000 đ'],
      ['Số lần thu', '6'],
      [
        '22/12/2026',
        '2.700.000 đ',
        '6 lần thu',
        'Đã thu 3.000.000 đ',
        'Đã hoàn cọc 200.000 đ',
        'Đã đảo 100.000 đ',
      ],
      ['23/12/2026', '400.000 đ', '6 lần thu'],
    ]) {
      expect(figure(tester, expected.first), expected);
    }
    await choose(tester, 'Phương thức');
    expect(repo.calls, [
      'collections 1/12-23/12 null DAY',
      'collections 1/12-23/12 null METHOD',
    ]);
  });

  testWidgets('R6: công suất theo cơ sở, theo phòng', (tester) async {
    await open(tester);
    await choose(tester, 'Công suất');
    expect(repo.calls.last, 'occupancy 1/12-23/12 null');
    for (final expected in [
      ['Công suất chung', '75,0%'],
      ['Giờ đã bán', '1.080,5'],
      ['Giờ có thể bán', '1.440'],
      ['Số phòng', '2'],
      ['Cơ sở Mẫu 1', '75,0%', '2 phòng, bán 1.080,5 trên 1.440 giờ'],
      ['Phòng 301', '100,0%', '4 đơn, bán 720 giờ'],
      ['Phòng 302', '50,1%', '4 đơn, bán 720 giờ'],
    ]) {
      expect(figure(tester, expected.first), expected);
    }
  });

  testWidgets('R7: công nợ hiện dần 20 đơn, bấm mở đơn', (tester) async {
    repo.onDebts = () => debtsJson(rows: 45, count: 1200, truncated: true);
    await open(tester);
    await choose(tester, 'Công nợ');
    expect(repo.calls.last, 'debts 1/12-23/12 null');
    for (final expected in [
      ['Dư nợ', '8.000.000 đ'],
      ['Số đơn còn nợ', '1.200'],
      ['Tổng phải thu', '50.000.000 đ'],
      ['Đã thanh toán', '42.000.000 đ'],
    ]) {
      expect(figure(tester, expected.first), expected);
    }
    expect(find.text('Dư nợ: 300.000 đ'), findsNWidgets(20));
    expect(find.text('Đang hiện 20 trên 45 đơn'), findsOneWidget);
    expect(find.textContaining('chỉ có 45 đơn đầu'), findsOneWidget);
    await tester.tap(find.text('Đơn 2'));
    expect(opened, [2]);
    for (final shown in [40, 45]) {
      await tester.tap(find.text('Xem thêm đơn'));
      await tester.pumpAndSettle();
      expect(find.text('Dư nợ: 300.000 đ'), findsNWidgets(shown));
    }
    expect(find.text('Xem thêm đơn'), findsNothing);
    // Đổi kỳ thì thu lại
    await choose(tester, 'Tháng trước');
    expect(find.text('Dư nợ: 300.000 đ'), findsNWidgets(20));
  });

  testWidgets('R7: không mở được đơn thì thẻ chỉ để xem', (tester) async {
    await open(tester, canOpenOrder: false);
    await choose(tester, 'Công nợ');
    await tester.tap(find.text('Đơn 1'));
    expect(opened, isEmpty);
    expect(tester.widget<TapCard>(find.byType(TapCard).first).onTap, isNull);
  });

  testWidgets('R8: chưa có số liệu thì nói rõ', (tester) async {
    repo
      ..onCollections = (() => collectionsJson(empty: true))
      ..onOccupancy = (() => occupancyJson(empty: true))
      ..onDebts = () => debtsJson(rows: 0);
    await open(tester);
    for (final (section, text) in [
      ('Doanh thu', 'Không có khoản thu nào'),
      ('Công suất', 'Chưa có phòng nào'),
      ('Công nợ', 'Không có đơn nào còn nợ'),
    ]) {
      await choose(tester, section);
      expect(find.text(text), findsOneWidget);
    }
  });

  group('R9: quyền,', () {
    testWidgets('thiếu report.view: không gọi gì', (tester) async {
      await open(tester, permissions: const [_money, _view]);
      expect(
        find.text('Tài khoản của bạn chưa được xem báo cáo'),
        findsOneWidget,
      );
      expect(repo.calls, isEmpty);
    });

    testWidgets('thiếu money.view: chỉ có công suất, không hiện tiền', (
      tester,
    ) async {
      // Bộ lọc cũ trỏ vào báo cáo tiền, từ lúc còn quyền
      memory.save(1, (
        section: ReportSection.debts,
        period: null,
        group: CollectionGroup.day,
        facilityId: null,
      ));
      await open(tester, permissions: const [_report, _view]);
      expect(repo.calls, ['occupancy 1/12-23/12 null']);
      for (final label in ['Tổng quan', 'Doanh thu', 'Công nợ']) {
        expect(find.text(label), findsNothing);
      }
      expect(find.text('Công suất'), findsOneWidget);
      expect(find.textContaining(RegExp(r'\d đ$')), findsNothing);
    });

    testWidgets('thiếu booking.view: công nợ chỉ có số tổng', (tester) async {
      await open(tester, permissions: const [_report, _money]);
      await choose(tester, 'Công nợ');
      expect(figure(tester, 'Dư nợ'), ['Dư nợ', '8.000.000 đ']);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      expect(
        find.text('Tài khoản của bạn chưa được xem từng đơn.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('R10: đổi báo cáo thì bỏ số cũ, kết quả về muộn bị bỏ', (
    tester,
  ) async {
    await open(tester);
    final slow = Completer<void>();
    repo.before = (call) => call.startsWith('collections') ? slow.future : null;
    await tester.tap(find.widgetWithText(ChoiceChip, 'Doanh thu'));
    await tester.pump();
    expect(find.text('Tổng doanh thu'), findsNothing);
    expect(find.byType(ListSkeleton), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Công suất'));
    await tester.pumpAndSettle();
    slow.complete();
    await tester.pumpAndSettle();
    expect(find.text('Thực thu'), findsNothing);
    expect(find.text('Công suất chung'), findsOneWidget);
  });

  testWidgets('R10: lỗi thì báo, thử lại được', (tester) async {
    repo.before = (_) => throw _down;
    await open(tester);
    expect(find.byType(StateMessage), findsOneWidget);
    repo.before = null;
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Tổng doanh thu'), findsOneWidget);
  });

  for (final (error, kept) in [(_down, true), (_forbidden, false)]) {
    testWidgets('R10: tải lại gặp ${error.code}', (tester) async {
      await open(tester, tall: false);
      repo.before = (_) => throw error;
      await tester.fling(find.byType(ListView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(repo.calls, hasLength(2));
      expect(find.byType(StaleBanner), kept ? findsOneWidget : findsNothing);
      expect(
        find.text('Tổng doanh thu', skipOffstage: false),
        kept ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('R11: không tự tải định kỳ; trở lại app thì tải, qua nửa đêm thì '
      'theo ngày mới', (tester) async {
    await open(tester);
    await tester.pump(const Duration(minutes: 5));
    expect(repo.calls, hasLength(1));
    now = DateTime.utc(2026, 12, 23, 17, 30);
    sendToBackground(tester);
    bringToFront(tester);
    await tester.pumpAndSettle();
    expect(repo.calls.last, 'overview 25/11-24/12 null PREVIOUS');
  });

  testWidgets('R12: nhớ báo cáo, kỳ, nhóm, cơ sở; người khác thì không', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, 'Doanh thu');
    await choose(tester, '7 ngày qua');
    await choose(tester, 'Nguồn khách');
    await tester.tap(find.byType(FacilityButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cơ sở Mẫu 2').last);
    await tester.pumpAndSettle();
    const last = 'collections 17/12-23/12 2 SOURCE';
    expect(repo.calls.last, last);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(repo.calls.last, last);
    expect(memory.read(2), isNull);
    expect(memory.read(1), isNull);
  });

  testWidgets('R13: chỉ xem: không xuất, chia sẻ, sao chép', (tester) async {
    await open(tester);
    for (final section in ['Tổng quan', 'Doanh thu', 'Công suất', 'Công nợ']) {
      await choose(tester, section);
      expect(
        find.textContaining(
          RegExp('xuất|chia sẻ|sao chép|tải về', caseSensitive: false),
        ),
        findsNothing,
      );
    }
  });

  testWidgets('R14: 360 dp, chữ 200%: không cắt chữ', (tester) async {
    await open(tester, tall: false);
    useSmallScreenLargeText(tester);
    tester.view.physicalSize = const Size(360, 20000);
    await tester.pumpAndSettle();
    for (final section in ['Tổng quan', 'Doanh thu', 'Công suất', 'Công nợ']) {
      await choose(tester, section);
      expectNoClippedText(tester);
    }
  });

  testWidgets('R14: mỗi con số đọc liền tên, số, câu phụ', (tester) async {
    final semantics = tester.ensureSemantics();
    await open(tester);
    final node = tester
        .getSemantics(find.text('Tổng doanh thu'))
        .getSemanticsData();
    expect(
      node.label,
      'Tổng doanh thu\n12.000.000 đ\nTăng 20% so với kỳ trước',
    );
    expect(node.hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });
}
