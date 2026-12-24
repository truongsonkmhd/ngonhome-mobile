import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/room_calendar/data/room_calendar_repository.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_calendar_controller.dart';
import 'package:ngonhome_mobile/features/room_calendar/ui/room_calendar_page.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'calendar_test_support.dart';

const _view = 'booking.view';
const _money = 'money.view';
const _down = ApiException(code: 'INTERNAL_ERROR', status: 503, message: 'Bận');

void main() {
  late FakeRoomCalendarRepository repo;
  late FakeScheduleRepository schedules;
  late RoomCalendarMemory memory;
  late DateTime now;
  late List<int> opened;

  setUpAll(loadRealFonts);

  setUp(() {
    repo = FakeRoomCalendarRepository();
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    memory = RoomCalendarMemory();
    now = at(23, 10);
    opened = [];
  });

  /// Màn cao để mọi phòng đều được dựng.
  Future<void> open(
    WidgetTester tester, {
    List<String> permissions = const [_view, _money],
    bool canOpen = true,
    bool tall = true,
  }) async {
    if (tall) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 4000);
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
        RoomCalendarPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: memory,
          now: () => now,
          onOpenOrder: canOpen ? (_, code) => opened.add(code) : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Map<String, Object?> busy() => calendarJson(
    rooms: [
      roomJson(301, housekeeping: 'DIRTY'),
      roomJson(302),
      roomJson(303, suspended: true),
      roomJson(501, facilityId: 2),
    ],
    orders: [
      orderJson(1, 301, at(22, 14), at(23, 8), status: 'IN_STAY'),
      orderJson(2, 301, at(23, 14), at(24, 12), balance: -50000),
      orderJson(3, 302, at(23, 9), at(23, 18), unassigned: true),
      orderJson(4, 501, at(22, 14), at(22, 23, 45), status: 'COMPLETED'),
    ],
    locks: [lockJson(5, 501, at(23, 6), at(25, 9), note: 'Ghi chú khoá')],
  );

  group('Gọi máy chủ:', () {
    test('L1: đúng đường dẫn, ngày, cơ sở; bỏ tiền khi thiếu quyền', () async {
      final server = FakeServer();
      await server.signIn();
      server.requests.clear();
      server.routes['/api/room-calendar'] = (_) => jsonResponse(busy());
      final repository = HttpRoomCalendarRepository(server.api);
      final date = DateTime.utc(2026, 12, 23);
      final full = await repository.day(date, fullAccess, facilityId: 2);
      final request = server.requests.single;
      expect(request.method, 'GET');
      expect(request.url.queryParameters, {
        'from': '2026-12-23',
        'days': '1',
        'facilityId': '2',
      });
      expect(full.orders.first.balance, 300000);
      expect(full.from, DateTime.utc(2026, 12, 22, 17));

      final hidden = await repository.day(date, OrderAccess.of({_view}));
      expect(
        server.requests.last.url.queryParameters.keys,
        isNot(contains('facilityId')),
      );
      expect(hidden.orders.map((o) => o.balance).toSet(), {null});
    });

    test('L2: thiếu trường tuỳ chọn, mã lạ vẫn đọc được; sai kiểu thì báo '
        'lỗi', () {
      final order = orderJson(1, 301, at(23, 8), at(23, 9), status: 'LA')
        ..remove('balance')
        ..remove('overlapping')
        ..remove('pastCheckout')
        ..remove('unassigned');
      final calendar = calendarOf(
        calendarJson(
          orders: [order],
          locks: [lockJson(1, 301, at(23, 1), at(23, 2), kind: 'LOAI_LA')],
        ),
      );
      expect(calendar.orders.single.status, isNull);
      expect(calendar.locks.single.kindLabel, 'LOAI_LA');
      expect(
        () => calendarOf({...calendarJson(), 'locks': null}),
        throwsA(isA<ApiException>()),
      );
    });
  });

  testWidgets('L10: hiện đủ từng loại khoảng, giờ vắt ngày nói rõ', (
    tester,
  ) async {
    repo.onDay = (_) => busy();
    await open(tester);
    for (final text in [
      'Từ hôm trước đến 08:00',
      '08:00 đến 10:00: đơn 1 chưa trả phòng',
      '10:00 đến 14:00: chỉ trống khi khách trả phòng',
      'Từ 14:00 đến hôm sau',
      'Nhận 14:00 23/12/2026',
      'Trả 12:00 24/12/2026',
      'Quá giờ trả, chưa trả phòng',
      'Phòng chưa xếp (1)',
      'Trước ở phòng 302',
      '09:00 đến 18:00',
      'Đang ngừng bán',
      'Hết giờ trước ngày này, giờ dọn lấn sang',
      '00:00 đến 06:00: trống',
      '06:00 đến 24:00: khoá, Sửa phòng',
      'Ghi chú khoá',
      'Chưa dọn',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    expect(find.text('Trống cả ngày'), findsOneWidget, reason: 'chỉ phòng 302');
    expect(find.textContaining('chưa trừ giờ dọn'), findsOneWidget);
    expect(find.textContaining('Phải hoàn khách: 50.000'), findsOneWidget);
  });

  Map<String, Object?> rare() => calendarJson(
    orders: [
      orderJson(6, 301, at(23, 8), at(23, 12), status: 'NO_SHOW'),
      orderJson(
        7,
        301,
        at(22, 14),
        at(23, 6),
        status: 'IN_STAY',
        pastCheckout: true,
      ),
      orderJson(8, 888, at(23, 8), at(23, 12), status: 'MA_LA'),
    ],
  );

  testWidgets('L10: khách không đến, đơn GoHost cũ, phòng ngoài lịch, trạng '
      'thái lạ', (tester) async {
    repo.onDay = (_) => rare();
    await open(tester);
    for (final text in [
      'Khách không đến, không giữ phòng',
      'Quá ngày trả: đơn GoHost chưa trả phòng',
      'Đơn ở phòng không có trên lịch (1)',
      'MA_LA',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
  });

  testWidgets('L11: lọc phòng, đếm đúng; phòng khoá hay ngừng bán không phải '
      'trống cả ngày', (tester) async {
    repo.onDay = (_) => busy();
    await open(tester);
    expect(find.text('Tất cả (4)'), findsOneWidget);
    await tester.tap(find.text('Trống cả ngày (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Phòng 302'), findsOneWidget);
    expect(find.text('Phòng 301'), findsNothing);
    expect(find.text('Phòng chưa xếp (1)'), findsNothing);
    expect(find.textContaining('Hỏi lại trước khi giao phòng'), findsOneWidget);
    await tester.tap(find.text('Cần xử lý (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(repo.calls, hasLength(1), reason: 'lọc không gọi lại máy chủ');
    expect(memory.read(1)!.show, RoomDayFilter.attention);
  });

  testWidgets('L12: đổi ngày, đổi cơ sở; bỏ dữ liệu cũ trong lúc chờ', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.byTooltip('Ngày sau'));
    await tester.pumpAndSettle();
    expect(repo.calls.last.date, DateTime.utc(2026, 12, 24));
    expect(find.text('24/12/2026'), findsOneWidget);
    await tester.tap(find.text('Tất cả cơ sở'));
    await tester.pumpAndSettle();
    final pending = Completer<Map<String, Object?>>();
    repo.onDay = (_) => pending.future;
    await tester.tap(find.text('Cơ sở Mẫu 2'));
    await tester.pump();
    expect(find.text('Phòng 301'), findsNothing);
    // Đổi tiếp trong lúc chờ: kết quả của câu hỏi cũ về muộn thì bỏ
    repo.onDay = (date) => calendarJson(day: date.day);
    await tester.tap(find.byTooltip('Ngày trước'));
    await tester.pumpAndSettle();
    expect(repo.calls.last.facilityId, 2);
    pending.complete(calendarJson(day: 24, rooms: [roomJson(999)]));
    await tester.pumpAndSettle();
    expect(find.text('Phòng 999'), findsNothing);
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);
    expect(memory.read(1)!.date, isNull);
  });

  testWidgets('L13: tự tải mỗi 30 giây; qua nửa đêm thì sang ngày mới', (
    tester,
  ) async {
    now = at(23, 23, 59);
    await open(tester);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(repo.calls.map((c) => c.date.day), [23, 23]);
    now = at(24, 0, 1);
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(repo.calls.last.date.day, 24);
    expect(find.text('Hôm nay, 24/12/2026'), findsOneWidget);
  });

  testWidgets('L13: lỗi khi tải lại giữ dữ liệu, 403 thì bỏ', (tester) async {
    await open(tester);
    repo.onDay = (_) => throw _down;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
    repo.onDay = (_) => throw const ApiException(
      code: 'FORBIDDEN',
      status: 403,
      message: 'Không có quyền',
    );
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Phòng 301'), findsNothing);
    expect(find.textContaining('Không có quyền'), findsOneWidget);
  });

  testWidgets('L14: thiếu booking.view thì không gọi máy chủ', (tester) async {
    await open(tester, permissions: [_money]);
    expect(
      find.text('Tài khoản của bạn chưa được xem lịch phòng'),
      findsOneWidget,
    );
    expect(repo.calls, isEmpty);
  });

  testWidgets('L14: thiếu quyền tiền thì không có số tiền nào', (tester) async {
    repo.onDay = (_) => busy();
    await open(tester, permissions: [_view]);
    expect(find.text('Khách Mẫu 1, đơn 1'), findsOneWidget);
    expect(find.textContaining('₫'), findsNothing);
    expect(find.textContaining('Phải hoàn khách'), findsNothing);
  });

  testWidgets('L15: bấm đơn thì mở; ai không được mở thì không có nút', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    repo.onDay = (_) => busy();
    await open(tester);
    await tester.tap(find.text('Khách Mẫu 2, đơn 2'));
    expect(opened, [2]);
    bool isButton() => tester
        .getSemantics(find.text('Khách Mẫu 2, đơn 2'))
        .getSemanticsData()
        .hasAction(SemanticsAction.tap);
    expect(isButton(), isTrue);
    await tester.pumpWidget(const SizedBox());
    await open(tester, canOpen: false);
    await tester.tap(find.text('Khách Mẫu 2, đơn 2'), warnIfMissed: false);
    expect(opened, [2]);
    expect(isButton(), isFalse);
    semantics.dispose();
  });

  test('L16: nhớ bộ lọc theo người, người khác thì xoá', () {
    memory.save(1, (
      date: DateTime.utc(2026, 12, 25),
      facilityId: 2,
      show: RoomDayFilter.occupied,
    ));
    expect(memory.read(1)!.facilityId, 2);
    expect(memory.read(2), isNull);
    expect(memory.read(1), isNull);
  });

  testWidgets('L17: 360 dp, chữ 200%: không cắt chữ, không kéo ngang', (
    tester,
  ) async {
    useSmallScreenLargeText(tester);
    repo.onDay = (_) => {
      ...busy(),
      'orders': [...busy()['orders']! as List, ...rare()['orders']! as List],
    };
    await open(tester, tall: false);
    for (var i = 0; i < 12; i++) {
      expectNoClippedText(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
      await tester.pumpAndSettle();
    }
    expect(
      tester
          .widgetList<Scrollable>(find.byType(Scrollable))
          .where(
            (s) => axisDirectionToAxis(s.axisDirection) == Axis.horizontal,
          ),
      isEmpty,
    );
  });
}
