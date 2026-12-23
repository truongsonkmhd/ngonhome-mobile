import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule_repository.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/ui/checkout_schedule_filter.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/ui/checkout_schedule_page.dart';

import '../../../core/support/fake_server.dart';
import '../../auth/ui/ui_test_support.dart';
import 'schedule_test_support.dart';

const _path = '/api/checkout-schedule';
const _all = [viewShort, viewFull];
const _empty = 'Không có phòng trả trong khung này';

Future<FakeServer> _signIn(
  WidgetTester tester, [
  List<String> permissions = _all,
]) async {
  final server = FakeServer();
  server.routes[FakeServer.me] = (_) =>
      jsonResponse({...meJson(), 'permissions': permissions});
  final done = server.signIn();
  await tester.pump();
  await done;
  expect(server.session.status, SessionStatus.signedIn);
  return server;
}

Future<FakeServer> _open(
  WidgetTester tester,
  CheckoutScheduleRepository repo, {
  List<String> permissions = _all,
  CheckoutScheduleFilterMemory? memory,
  DateTime Function()? now,
}) async {
  final server = await _signIn(tester, permissions);
  await tester.pumpWidget(
    testApp(
      CheckoutSchedulePage(
        session: server.session,
        repository: repo,
        memory: memory ?? CheckoutScheduleFilterMemory(),
        now: now ?? () => morning,
      ),
    ),
  );
  await tester.pump();
  return server;
}

final _list = find.byType(CustomScrollView);

Future<void> _pull(WidgetTester tester) async {
  await tester.fling(_list, const Offset(0, 400), 1000);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('B1, B6: gửi đúng tham số, giữ ngày khi đổi khung', (
    tester,
  ) async {
    late FakeServer server;
    server = await _signIn(tester);
    server.routes[_path] = (_) => jsonResponse({
      'view': 'FULL',
      'rows': <Object>[],
      'roomCount': 0,
      'text': '',
    });
    await tester.pumpWidget(
      testApp(
        CheckoutSchedulePage(
          session: server.session,
          repository: HttpCheckoutScheduleRepository(server.api),
          memory: CheckoutScheduleFilterMemory(),
          now: () => morning,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(server.to(_path).single.url.queryParameters, {
      'date': '2026-12-23',
      'fromTime': '06:00',
      'toTime': '16:59',
      'view': 'FULL',
    });
    expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Ngày sau'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('22:30–00:59'));
    await tester.pumpAndSettle();
    expect(server.to(_path).last.url.queryParameters, {
      'date': '2026-12-24',
      'fromTime': '22:30',
      'toTime': '00:59',
      'view': 'FULL',
    });
    expect(find.text('24/12/2026'), findsOneWidget);
  });

  testWidgets('B2: chỉ có view_short: bản rút gọn, nhóm theo cơ sở', (
    tester,
  ) async {
    final repo = FakeScheduleRepository()
      ..onFacilities = (() => [facility(1), facility(2, active: false)])
      ..onGet = (_) => schedule(view: CheckoutScheduleView.short, [
        // Máy chủ lỡ trả thừa thì bản rút gọn vẫn không hiện
        row(
          '301',
          guestName: 'Khách Mẫu A',
          balance: 350000,
          orderCode: 901,
          note: 'ghi chú mẫu',
          status: CheckoutRowStatus.pending,
        ),
        row('501', facilityId: 2, urgent: true),
        row('302'),
        row('701', facilityId: 9),
      ]);
    await _open(tester, repo, permissions: [viewShort]);
    await tester.pumpAndSettle();
    expect(repo.queries.single.view, CheckoutScheduleView.short);
    expect(find.text('Bản đầy đủ'), findsNothing);
    expect(find.text('Bản rút gọn'), findsNothing);
    for (final text in [
      'Cơ sở Mẫu 1',
      '1. 301: 14:00',
      '2. 302: 14:00',
      'Cơ sở Mẫu 2',
      '1. 501: 14:00',
      'DỌN GẤP',
      'Cơ sở 9',
      '1. 701: 14:00',
    ]) {
      await tester.scrollUntilVisible(
        find.text(text),
        80,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(text), findsOneWidget, reason: text);
    }
    for (final hidden in ['Khách Mẫu', '350', '901', 'ghi chú', 'Chưa tới']) {
      expect(find.textContaining(hidden), findsNothing);
    }
  });

  testWidgets('B3: không có quyền: báo câu, không gọi API nào', (tester) async {
    final repo = FakeScheduleRepository();
    await _open(tester, repo, permissions: [viewFull]);
    await tester.pump(const Duration(minutes: 2));
    expect(
      find.text('Tài khoản của bạn chưa được xem lịch out'),
      findsOneWidget,
    );
    expect(repo.queries, isEmpty);
    expect(repo.facilityCalls, 0);
    expect(find.byTooltip('Tài khoản'), findsOneWidget);
  });

  testWidgets('B4, B5: thẻ bản đầy đủ hiện đúng trường có thật', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4500);
    addTearDown(tester.view.reset);
    final next = DateTime.utc(2026, 12, 23, 7, 30);
    final repo = FakeScheduleRepository()
      ..onGet = (_) => schedule(roomCount: 40, [
        row(
          '301',
          urgent: true,
          nextCheckInAt: next,
          orderCode: 901,
          guestName: 'Khách Mẫu A',
          balance: 350000,
          note: 'thêm khăn',
          status: CheckoutRowStatus.overdue,
        ),
        row(
          '302',
          nextCheckInAt: next,
          balance: 0,
          status: CheckoutRowStatus.checkedOut,
        ),
        row('303', balance: -50000, status: CheckoutRowStatus.pending),
        row('304'),
      ]);
    await _open(tester, repo);
    await tester.pumpAndSettle();
    for (final text in [
      'Phòng 301',
      'Đơn 901',
      'DỌN GẤP, khách sau vào 14:30',
      'Khách Mẫu A',
      'còn 350 k',
      'Quá giờ chưa trả',
      'Ghi chú: thêm khăn',
      'khách sau vào 14:30',
      'đã TT',
      'Đã trả phòng',
      'phải hoàn 50 k',
      'Chưa tới giờ',
      'Phòng 304',
      'Tổng số phòng: 40',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.textContaining('Đơn '), findsOneWidget);
    expect(find.textContaining('Ghi chú'), findsOneWidget);
    expect(find.textContaining('null'), findsNothing);
  });

  testWidgets('B18: thẻ đầy đủ ghi tên cơ sở, chưa có tên thì bỏ trống', (
    tester,
  ) async {
    final names = Completer<List<Facility>>();
    final repo = FakeScheduleRepository()
      ..onFacilities = (() => names.future)
      ..onGet = (_) => schedule([
        row('301'),
        row('301', facilityId: 2),
        row('701', facilityId: 987),
        row('801', facilityId: 3),
      ]);
    await _open(tester, repo);
    await tester.pump();
    expect(find.text('Phòng 301'), findsNWidgets(2));
    expect(find.textContaining('Cơ sở'), findsNothing);
    names.complete([
      facility(1),
      facility(2, active: false),
      facility(3, name: ' ', active: false),
    ]);
    await tester.pumpAndSettle();
    expect(find.text(' '), findsNothing);
    // Một cơ sở đang dùng nên không có bộ chọn, chữ tìm thấy là ở thẻ
    expect(find.text('Cơ sở Mẫu 1'), findsOneWidget);
    expect(find.text('Cơ sở Mẫu 2'), findsOneWidget);
    expect(find.textContaining('Cơ sở'), findsNWidgets(2));
    expect(find.textContaining('987'), findsNothing);
  });

  testWidgets('B7: chọn ngày bằng lịch, "hôm nay" theo giờ Việt Nam', (
    tester,
  ) async {
    final repo = FakeScheduleRepository();
    // 17:30 UTC ngày 23 là 00:30 ngày 24 ở Việt Nam
    await _open(tester, repo, now: () => DateTime.utc(2026, 12, 23, 17, 30));
    expect(repo.queries.single.date, DateTime.utc(2026, 12, 24));
    await tester.tap(find.text('Hôm nay, 24/12/2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('20'));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(repo.queries.last.date, DateTime.utc(2026, 12, 20));
    expect(find.text('20/12/2026'), findsOneWidget);
  });

  testWidgets('B8: đổi ngày nhanh, màn hiện ngày chọn sau cùng', (
    tester,
  ) async {
    final gates = <int, Completer<CheckoutSchedule>>{};
    final repo = FakeScheduleRepository()
      ..onGet = (q) => (gates[q.date.day] = Completer()).future;
    await _open(tester, repo);
    expect(find.bySemanticsLabel('Đang tải lịch out'), findsOneWidget);
    await tester.tap(find.byTooltip('Ngày sau'));
    await tester.pump();
    await tester.tap(find.byTooltip('Ngày sau'));
    await tester.pump();
    gates[25]!.complete(schedule([row('250')]));
    await tester.pump();
    gates[24]!.complete(schedule([row('240')]));
    await tester.pump();
    expect(find.text('Phòng 250'), findsOneWidget);
    expect(find.text('Phòng 240'), findsNothing);
  });

  testWidgets('B9: rỗng thì không có nút sao chép, vẫn kéo tải lại được', (
    tester,
  ) async {
    final repo = FakeScheduleRepository()..onGet = (_) => schedule([]);
    await _open(tester, repo);
    expect(find.text(_empty), findsOneWidget);
    expect(find.text('Sao chép văn bản'), findsNothing);
    await _pull(tester);
    expect(repo.queries, hasLength(2));
  });

  testWidgets('B10: sao chép đúng từng ký tự và báo', (tester) async {
    const text = ' Lịch out 23/12\r\n1. 301: 14:00\tthừa 50 k \n\n';
    final copied = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied.add(call.arguments);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final repo = FakeScheduleRepository()
      ..onGet = (_) => schedule([row('301')], text: text);
    await _open(tester, repo);
    await tester.tap(find.text('Sao chép văn bản'));
    await tester.pump();
    expect(copied, [
      {'text': text},
    ]);
    expect(find.text('Đã sao chép'), findsOneWidget);
    await tester.pumpAndSettle();
  });

  testWidgets('B11: tải lại lỗi giữ danh sách, báo giờ; 403 thì bỏ', (
    tester,
  ) async {
    final repo = FakeScheduleRepository();
    await _open(tester, repo);
    repo.onGet = (_) => throw const ApiException.network();
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(find.text('Chưa cập nhật được, dữ liệu lúc 10:00'), findsOneWidget);
    repo.onGet = (_) => throw const ApiException(
      status: 403,
      code: 'FORBIDDEN',
      message: 'Bạn không có quyền.',
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(find.text('Phòng 301'), findsNothing);
    expect(find.text('Sao chép văn bản'), findsNothing);
    expect(find.text('Bạn không có quyền.'), findsOneWidget);
  });

  testWidgets('Lỗi lần đầu: Thử lại và kéo xuống đều tải lại', (tester) async {
    final repo = FakeScheduleRepository()
      ..onGet = (_) => throw const ApiException.network();
    await _open(tester, repo);
    expect(find.text(networkErrorMessage), findsOneWidget);
    expect(find.text(_empty), findsNothing);
    await _pull(tester);
    expect(repo.queries, hasLength(2));
    expect(find.text(networkErrorMessage), findsOneWidget);
    repo.onGet = (_) => schedule([row('301')]);
    await tester.tap(find.text('Thử lại'));
    await tester.pumpAndSettle();
    expect(find.text('Phòng 301'), findsOneWidget);
  });

  group('Tự tải', () {
    testWidgets('30 giây một lần, không chồng khi lần trước chưa xong', (
      tester,
    ) async {
      final repo = FakeScheduleRepository();
      await _open(tester, repo);
      await tester.pump(const Duration(seconds: 29));
      expect(repo.queries, hasLength(1));
      final gate = Completer<CheckoutSchedule>();
      repo.onGet = (_) => gate.future;
      await tester.pump(const Duration(seconds: 1));
      expect(repo.queries, hasLength(2));
      await tester.pump(const Duration(seconds: 90));
      expect(repo.queries, hasLength(2));
      expect(find.text('Phòng 301'), findsOneWidget);
      gate.complete(schedule([row('302')]));
      await tester.pump();
      await tester.pump();
      expect(find.text('Phòng 302'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      expect(repo.queries, hasLength(3));
    });

    testWidgets('Qua nửa đêm thì sang ngày mới', (tester) async {
      var now = DateTime.utc(2026, 12, 23, 16, 59, 50);
      final repo = FakeScheduleRepository();
      await _open(tester, repo, now: () => now);
      expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);
      now = now.add(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text('Hôm nay, 24/12/2026'), findsOneWidget);
      expect(repo.queries.last.date, DateTime.utc(2026, 12, 24));
    });

    testWidgets('B14: ca đêm qua 0 giờ giữ đêm, nhãn không ghi Hôm nay', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 23, 16, 59, 50);
      final repo = FakeScheduleRepository();
      await _open(tester, repo, now: () => now);
      await tester.tap(find.text('22:30–00:59'));
      await tester.pump();
      expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);

      now = DateTime.utc(2026, 12, 23, 17, 0, 20);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(repo.queries.last.date, DateTime.utc(2026, 12, 23));
      expect(find.text('Đêm đang trực, 23/12/2026'), findsOneWidget);
      expect(find.textContaining('Hôm nay'), findsNothing);

      now = DateTime.utc(2026, 12, 23, 18, 0, 5);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(repo.queries.last.date, DateTime.utc(2026, 12, 24));
      expect(find.text('Hôm nay, 24/12/2026'), findsOneWidget);

      // Tự chọn hôm qua thì nhãn chỉ ghi ngày
      now = DateTime.utc(2026, 12, 23, 17, 30);
      await tester.pump(const Duration(seconds: 30));
      await tester.pump();
      expect(find.text('Đêm đang trực, 23/12/2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pump();
      expect(find.text('Hôm nay, 24/12/2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Ngày trước'));
      await tester.pump();
      expect(find.text('23/12/2026'), findsOneWidget);
    });

    testWidgets('B17: mở lại app từ nền trong ca đêm và sau 01:00', (
      tester,
    ) async {
      var now = DateTime.utc(2026, 12, 23, 16, 50);
      final repo = FakeScheduleRepository();
      await _open(tester, repo, now: () => now);
      await tester.tap(find.text('22:30–00:59'));
      await tester.pump();
      for (final (time, day, label) in [
        (
          DateTime.utc(2026, 12, 23, 17, 59, 59),
          23,
          'Đêm đang trực, 23/12/2026',
        ),
        (DateTime.utc(2026, 12, 23, 18), 24, 'Hôm nay, 24/12/2026'),
      ]) {
        sendToBackground(tester);
        now = time;
        await tester.pump(const Duration(minutes: 5));
        bringToFront(tester);
        await tester.pump();
        expect(repo.queries.last.date, DateTime.utc(2026, 12, day));
        expect(find.text(label), findsOneWidget);
      }
    });

    testWidgets('B12: chạy nền thì ngừng, mở lại tải ngay', (tester) async {
      final repo = FakeScheduleRepository();
      await _open(tester, repo);
      sendToBackground(tester);
      await tester.pump(const Duration(minutes: 5));
      expect(repo.queries, hasLength(1));
      bringToFront(tester);
      expect(repo.queries, hasLength(2));
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));
      expect(repo.queries, hasLength(3));
    });

    testWidgets('B12: inactive thoáng qua thì không tải lại', (tester) async {
      final repo = FakeScheduleRepository();
      await _open(tester, repo);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(seconds: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(repo.queries, hasLength(1));
      await tester.pump(const Duration(seconds: 30));
      expect(repo.queries, hasLength(2));
    });

    testWidgets('Đóng màn thì không còn gọi, kể cả khi app mở lại', (
      tester,
    ) async {
      final repo = FakeScheduleRepository();
      await _open(tester, repo);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 1));
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pump();
      expect(repo.queries, hasLength(1));
    });
  });

  testWidgets('Chọn cơ sở và loại bản', (tester) async {
    final repo = FakeScheduleRepository()
      ..onFacilities = () => [
        facility(1),
        facility(2),
        facility(3, active: false),
      ];
    await _open(tester, repo);
    await tester.tap(find.text('Tất cả cơ sở'));
    await tester.pumpAndSettle();
    expect(find.text('Cơ sở Mẫu 3'), findsNothing);
    await tester.tap(find.text('Cơ sở Mẫu 2'));
    await tester.pumpAndSettle();
    expect(repo.queries.last.facilityId, 2);
    expect(find.text('Cơ sở Mẫu 2'), findsOneWidget);
    await tester.tap(find.text('Bản rút gọn'));
    await tester.pumpAndSettle();
    expect(repo.queries.last.view, CheckoutScheduleView.short);
    expect(repo.queries.last.facilityId, 2);
  });

  testWidgets('Một cơ sở đang dùng thì ẩn bộ chọn', (tester) async {
    final repo = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2, active: false)];
    await _open(tester, repo);
    expect(find.text('Tất cả cơ sở'), findsNothing);
  });

  testWidgets('A7: mở lại màn cùng người thì giữ bộ lọc', (tester) async {
    final repo = FakeScheduleRepository();
    final memory = CheckoutScheduleFilterMemory();
    await _open(tester, repo, memory: memory);
    await tester.tap(find.text('Cả ngày'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await _open(tester, repo, memory: memory);
    expect(repo.queries.last.fromTime, '00:00');
    expect(repo.queries.last.toTime, '23:59');
  });

  testWidgets('A10: đăng xuất khoá thao tác, xong thì không còn dữ liệu', (
    tester,
  ) async {
    final repo = FakeScheduleRepository();
    final server = await _open(tester, repo);
    final gate = Completer<http.Response>();
    server.routes[FakeServer.logout] = (_) => gate.future;
    await tester.tap(find.byTooltip('Tài khoản'));
    await tester.pumpAndSettle();
    expect(find.text('Nhân Viên Mẫu 1'), findsOneWidget);
    await tester.tap(find.text('Đăng xuất'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Đang đăng xuất…'), findsOneWidget);
    await tester.tap(find.text('Cả ngày'), warnIfMissed: false);
    await tester.tap(find.byTooltip('Tài khoản'), warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
    expect(repo.queries, hasLength(1));
    expect(server.to(FakeServer.logout), hasLength(1));
    expect(find.text('Đăng xuất'), findsNothing);
    gate.complete(http.Response('', 204));
    await tester.pumpAndSettle();
    expect(server.session.status, SessionStatus.signedOut);
    expect(find.text('Phòng 301'), findsNothing);
    await tester.pump(const Duration(minutes: 1));
    expect(repo.queries, hasLength(1));
  });

  testWidgets('Trình đọc màn hình: nhãn nút, trạng thái chọn, vùng chạm', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final repo = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    await _open(tester, repo);
    await tester.pumpAndSettle();
    for (final (text, selected) in [
      ('06:00–16:59', true),
      ('Cả ngày', false),
      ('Bản đầy đủ', true),
    ]) {
      expect(
        tester.getSemantics(find.text(text)),
        isSemantics(label: text, isButton: true, isSelected: selected),
      );
    }
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    semantics.dispose();
  });

  group('B13: chữ 200% trên 360 dp', () {
    List<CheckoutScheduleRow> longRows() => [
      for (var i = 0; i < 30; i++)
        row(
          'VIP-10$i-A',
          facilityId: 1 + i % 2,
          urgent: i.isEven,
          nextCheckInAt: DateTime.utc(2026, 12, 23, 7, 30),
          orderCode: 9000000 + i,
          guestName: 'Khách Mẫu Tên Rất Là Dài Để Thử Xuống Dòng Số $i',
          balance: -1234567000,
          note: 'ghi chú dài để thử xuống dòng ' * 4,
          status: CheckoutRowStatus.overdue,
        ),
    ];

    Future<void> scrollThrough(WidgetTester tester) async {
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      while (true) {
        expectNoClippedText(tester);
        if (position.pixels >= position.maxScrollExtent) break;
        position.jumpTo(
          (position.pixels + 300).clamp(0, position.maxScrollExtent),
        );
        await tester.pump();
      }
    }

    for (final view in CheckoutScheduleView.values) {
      testWidgets('${view.wire}: cuộn hết danh sách', (tester) async {
        await tester.runAsync(loadRealFonts);
        useSmallScreenLargeText(tester);
        final repo = FakeScheduleRepository()
          ..onFacilities = (() => [
            for (final id in [1, 2])
              facility(id, name: 'Cơ sở Mẫu Có Tên Rất Dài Trên Đường Số $id'),
          ])
          ..onGet = (_) => schedule(longRows(), view: view);
        await _open(tester, repo);
        await tester.pumpAndSettle();
        await scrollThrough(tester);
        expect(
          find.textContaining(
            view == CheckoutScheduleView.full ? 'Số 29' : '15. VIP-1029-A',
          ),
          findsOneWidget,
        );
        // Dải báo dữ liệu cũ
        repo.onGet = (_) => throw const ApiException.network();
        await tester.pump(const Duration(seconds: 30));
        await tester.pump();
        expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
        expectNoClippedText(tester);
      });
    }

    testWidgets('B14: nhãn đêm đang trực không bị cắt', (tester) async {
      await tester.runAsync(loadRealFonts);
      useSmallScreenLargeText(tester);
      final memory = CheckoutScheduleFilterMemory()
        ..save(1, CheckoutScheduleFilter(frame: checkoutFrames[2]));
      await _open(
        tester,
        FakeScheduleRepository(),
        memory: memory,
        now: () => DateTime.utc(2026, 12, 23, 17, 30),
      );
      await tester.pumpAndSettle();
      expect(find.text('Đêm đang trực, 23/12/2026'), findsOneWidget);
      expectNoClippedText(tester);
    });

    testWidgets('khung chờ, rỗng, lỗi, bảng chọn cơ sở, menu, lịch', (
      tester,
    ) async {
      await tester.runAsync(loadRealFonts);
      useSmallScreenLargeText(tester);
      final gate = Completer<CheckoutSchedule>();
      final repo = FakeScheduleRepository()
        ..onFacilities = (() => [
          for (final id in [1, 2])
            facility(id, name: 'Cơ sở Mẫu Có Tên Rất Dài Trên Đường Số $id'),
        ])
        ..onGet = (_) => gate.future;
      await _open(tester, repo);
      await scrollThrough(tester);
      gate.complete(schedule([]));
      await tester.pumpAndSettle();
      await scrollThrough(tester);
      repo.onGet = (_) => throw const ApiException.network();
      await tester.ensureVisible(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      await scrollThrough(tester);

      await tester.ensureVisible(find.text('Tất cả cơ sở'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tất cả cơ sở'));
      await tester.pumpAndSettle();
      expectNoClippedText(tester);
      await tester.tap(find.textContaining('Đường Số 2'));
      await tester.pumpAndSettle();
      expectNoClippedText(tester);

      await tester.tap(find.byTooltip('Tài khoản'));
      await tester.pumpAndSettle();
      expectNoClippedText(tester);
      await tester.tapAt(const Offset(10, 700));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('24/12/2026'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('24/12/2026'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
