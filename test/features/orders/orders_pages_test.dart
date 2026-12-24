import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_detail_page.dart';
import 'package:ngonhome_mobile/features/orders/ui/orders_controller.dart';
import 'package:ngonhome_mobile/features/orders/ui/orders_page.dart';
import 'package:ngonhome_mobile/features/orders/ui/overdue_page.dart';
import 'package:ngonhome_mobile/features/overview/ui/live_controller.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'order_test_support.dart';

const _view = 'booking.view';
const _money = 'money.view';
const _contact = 'guest.contact_view';
const _pay = 'payment.create';
const _down = ApiException(code: 'INTERNAL_ERROR', status: 503, message: 'Bận');

void main() {
  late FakeOrderRepository repo;
  late FakeScheduleRepository schedules;
  late OrderFilterMemory memory;

  setUp(() {
    repo = FakeOrderRepository(45);
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    memory = OrderFilterMemory();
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

  Future<void> openList(
    WidgetTester tester, [
    List<String> permissions = const [_view, _money, _contact],
  ]) async {
    final server = await signIn(tester, permissions);
    await tester.pumpWidget(
      testApp(
        OrdersPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: memory,
          now: () => morning,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openDetail(
    WidgetTester tester, [
    List<String> permissions = const [_view, _money, _contact, _pay],
  ]) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 3000);
    addTearDown(tester.view.reset);
    final server = await signIn(tester, permissions);
    await tester.pumpWidget(
      testApp(
        OrderDetailPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          code: 1,
          now: () => morning,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openOverdue(
    WidgetTester tester, [
    List<String> permissions = const [_view, _money],
  ]) async {
    final server = await signIn(tester, permissions);
    await tester.pumpWidget(
      testApp(
        OverduePage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: OverviewFacilityMemory(),
          now: () => morning,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('Danh sách:', () {
    testWidgets('D14: thẻ đơn đủ thông tin; thiếu quyền tiền thì không có tiền '
        'và lọc tiền', (tester) async {
      await openList(tester);
      expect(find.text('45 đơn, cập nhật lúc 10:00'), findsOneWidget);
      expect(find.text('Khách Mẫu 1'), findsOneWidget);
      expect(find.text('Phòng 301 · Cơ sở Mẫu 1'), findsWidgets);
      expect(find.text('Nhận 14:00 22/12/2026'), findsWidgets);
      expect(find.textContaining('Còn lại: 300.000'), findsWidgets);
      expect(find.text('Chưa tất toán'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await openList(tester, [_view]);
      expect(find.text('Khách Mẫu 1'), findsOneWidget);
      expect(find.textContaining('Còn lại'), findsNothing);
      expect(find.text('Chưa tất toán'), findsNothing);
      expect(find.text('Mã đơn, tên khách'), findsOneWidget);
    });

    testWidgets('D15: chỉ tìm khi bấm tìm, cắt khoảng trắng; xoá trắng là bỏ '
        'từ khoá; bàn phím không nhớ chữ', (tester) async {
      await openList(tester);
      repo.lists.clear();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.autocorrect, isFalse);
      expect(field.enableSuggestions, isTrue);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.autofillHints, isNull);
      await tester.enterText(find.byType(TextField), '  Khách Mẫu ');
      await tester.pumpAndSettle();
      expect(repo.lists, isEmpty);
      await tester.tap(find.byTooltip('Tìm'));
      await tester.pumpAndSettle();
      expect(repo.lists.single.query.keyword, 'Khách Mẫu');
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(repo.lists.last.query.keyword, isEmpty);
    });

    testWidgets('D15: bấm Tìm lại cùng từ khoá thì tải lại, kể cả sau lỗi', (
      tester,
    ) async {
      await openList(tester);
      repo.beforeList = (_) => throw _down;
      await tester.enterText(find.byType(TextField), 'Khách');
      await tester.tap(find.byTooltip('Tìm'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bận'), findsOneWidget);
      repo.beforeList = null;
      repo.lists.clear();
      await tester.tap(find.byTooltip('Tìm'));
      await tester.pumpAndSettle();
      expect(find.text('Đơn 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Tìm'));
      await tester.pumpAndSettle();
      expect(repo.lists.map((l) => l.query.keyword), ['Khách', 'Khách']);
    });

    testWidgets('D15: đổi bộ lọc thì áp dụng luôn chữ đang có trong ô', (
      tester,
    ) async {
      await openList(tester);
      await tester.enterText(find.byType(TextField), 'chữ mới');
      await tester.tap(find.text('Mới'));
      await tester.pumpAndSettle();
      expect(repo.lists.last.query.keyword, 'chữ mới');
      expect(repo.lists.last.query.status?.wire, 'NEW');
    });

    testWidgets('D16: chọn trạng thái, ngày; bỏ ngày', (tester) async {
      await openList(tester);
      await tester.tap(find.text('Đang lưu trú').first);
      await tester.pumpAndSettle();
      expect(repo.lists.last.query.status?.wire, 'IN_STAY');
      await tester.tap(find.text('Ngày nhận'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('25'));
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(repo.lists.last.query.checkInDate, DateTime.utc(2026, 12, 25));
      expect(find.text('Ngày nhận 25/12/2026'), findsOneWidget);
      await tester.tap(find.byTooltip('Bỏ lọc ngày nhận'));
      await tester.pumpAndSettle();
      expect(repo.lists.last.query.checkInDate, isNull);
      expect(repo.lists.last.query.status?.wire, 'IN_STAY');
    });

    testWidgets('D16: rỗng khi đang lọc thì bỏ hết lọc được', (tester) async {
      repo.codes = [];
      await openList(tester);
      expect(find.text('Không có đơn nào'), findsOneWidget);
      expect(find.text('Bỏ hết bộ lọc'), findsNothing);
      await tester.enterText(find.byType(TextField), 'không có');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bỏ hết bộ lọc'));
      await tester.pumpAndSettle();
      expect(repo.lists.last.query.isEmpty, isTrue);
      expect(find.text('không có'), findsNothing);
    });

    testWidgets('D8: Xem thêm tới hết', (tester) async {
      await openList(tester);
      final more = find.text('Xem thêm đơn');
      await tester.scrollUntilVisible(
        more,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Đang hiện 20 trên 45 đơn'), findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        more,
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Đang hiện 40 trên 45 đơn'), findsOneWidget);
      await tester.tap(more);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -9000));
      await tester.pumpAndSettle();
      expect(find.text('Đơn 45'), findsOneWidget);
      expect(more, findsNothing);
    });

    testWidgets('D17: lỗi lần đầu, thử lại; lỗi khi tải lại giữ dữ liệu', (
      tester,
    ) async {
      repo.beforeList = (_) => throw _down;
      await openList(tester);
      expect(find.textContaining('Bận'), findsOneWidget);
      repo.beforeList = null;
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(find.text('Đơn 1'), findsOneWidget);
      repo.beforeList = (_) => throw _down;
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(find.text('Đơn 1'), findsOneWidget);
      expect(find.textContaining('10:00'), findsWidgets);
    });

    testWidgets('D19: thiếu booking.view thì không gọi máy chủ', (
      tester,
    ) async {
      await openList(tester, [_money, _contact]);
      expect(
        find.text('Tài khoản của bạn chưa được xem đơn đặt phòng'),
        findsOneWidget,
      );
      expect(repo.lists, isEmpty);
    });

    testWidgets('D18: thẻ đơn đọc thành một nút', (tester) async {
      final semantics = tester.ensureSemantics();
      await openList(tester);
      final data = tester.getSemantics(find.text('Đơn 1')).getSemanticsData();
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(data.label, contains('Khách Mẫu 1'));
      expect(data.label, contains('Đang lưu trú'));
      semantics.dispose();
    });
  });

  group('Chi tiết:', () {
    testWidgets('D22: đủ quyền: khách, tiền, thanh toán, dịch vụ', (
      tester,
    ) async {
      await openDetail(tester);
      for (final text in [
        '0900000000',
        'Khách Mẫu 1',
        'Loại Mẫu',
        'Cơ sở Mẫu 1',
        'Ghi chú mẫu',
        'Lý do giá mẫu',
        '15:00 23/12/2026 (đơn 77)',
        '302 (đơn 78)',
        'Thu · khoản 9',
        'Dịch vụ mẫu × 2',
        'Xem ảnh bill 1',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('Ghi bởi nhanvien.mau'), findsOneWidget);
      expect(find.text('Đã hoàn'), findsNothing);
    });

    testWidgets(
      'D22: chỉ booking.view: không số điện thoại, không gì về tiền',
      (tester) async {
        await openDetail(tester, [_view]);
        expect(find.text('Khách Mẫu 1'), findsOneWidget);
        for (final text in [
          '0900000000',
          'Điện thoại',
          'Tiền',
          'Thanh toán',
          'Dịch vụ',
          'Lý do giá mẫu',
          'Xem ảnh bill 1',
        ]) {
          expect(find.text(text), findsNothing, reason: text);
        }
        expect(find.textContaining('₫'), findsNothing);
        expect(find.textContaining(RegExp(r'\d{3}\.\d{3}')), findsNothing);
      },
    );

    testWidgets('D23: không có nút ghi nào', (tester) async {
      await openDetail(tester);
      final buttons = find.descendant(
        of: find.byType(ListView),
        matching: find.byWidgetPredicate(
          (w) =>
              w is ButtonStyleButton ||
              w is IconButton ||
              w is InkResponse && w.onTap != null ||
              w is GestureDetector && w.onTap != null,
        ),
      );
      expect(
        find.descendant(
          of: find.widgetWithText(OutlinedButton, 'Xem ảnh bill 1'),
          matching: buttons,
          matchRoot: true,
        ),
        findsNWidgets(buttons.evaluate().length),
        reason: 'chỉ có nút xem ảnh bill',
      );
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('D22: chưa xếp phòng, phải hoàn khách, khoản đảo, dịch vụ đã '
        'xoá', (tester) async {
      repo.onDetail = (code) {
        final json = detailJson(code);
        return {
          ...json,
          'unassigned': true,
          'cancelReason': 'Lý do huỷ mẫu',
          'money': moneyJson(balance: -200000, refunded: 50000),
          'payments': [
            {...(json['payments']! as List).first as Map, 'reversed': true},
            {
              ...(json['payments']! as List).first as Map,
              'id': 10,
              'kind': 'REVERSAL',
              'reversesPaymentId': 9,
              'billFileIds': <String>[],
              'missingBill': true,
              'recordedBy': 'api_key:mau',
            },
          ],
          'serviceLines': [
            {
              ...(json['serviceLines']! as List).first as Map,
              'deleted': true,
              'reason': 'khách ở thêm',
              'extraHourFrom': '2026-12-23T05:00:00Z',
              'extraHourTo': '2026-12-23T07:00:00Z',
            },
          ],
        };
      };
      await openDetail(tester);
      for (final text in [
        'Chưa xếp (trước ở 301)',
        'Lý do huỷ mẫu',
        'Phải hoàn khách',
        'Đã hoàn',
        'Đã đảo, không còn tính',
        'Đảo khoản · khoản 10',
        'Đảo khoản 9',
        'Chưa có bill',
        'Đã xoá, không tính tiền',
        'Lý do thêm giờ: khách ở thêm',
        'Thêm giờ từ 12:00 23/12/2026 đến 14:00 23/12/2026',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.textContaining('mau (khoá API)'), findsOneWidget);
    });

    testWidgets('D24: ảnh bill chỉ tải khi bấm; lỗi thì thử lại; đóng là gỡ '
        'khỏi bộ nhớ đệm', (tester) async {
      await openDetail(tester);
      expect(repo.bills, isEmpty);
      repo.onBill = (_) => throw _down;
      await tester.tap(find.text('Xem ảnh bill 1'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Bận'), findsOneWidget);
      repo.onBill = (_) => samplePng;
      await tester.runAsync(() async {
        await tester.tap(find.text('Thử lại'));
        await tester.pump();
        await tester.pump();
        await precacheImage(
          tester.widget<Image>(find.byType(Image)).image,
          tester.element(find.byType(Image)),
        );
      });
      await tester.pump();
      expect(repo.bills, ['bill-mau-1', 'bill-mau-1']);
      final cache = PaintingBinding.instance.imageCache;
      expect(cache.currentSize + cache.liveImageCount, greaterThan(0));
      await tester.tap(find.byType(CloseButton));
      await tester.pumpAndSettle();
      expect(cache.currentSize, 0);
      expect(cache.liveImageCount, 0);
    });

    testWidgets('D17: không tìm thấy đơn, và 403 khi tải lại thì bỏ dữ liệu', (
      tester,
    ) async {
      await openDetail(tester);
      repo.onDetail = (_) => throw const ApiException(
        code: 'FORBIDDEN',
        status: 403,
        message: 'Không có quyền',
      );
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(find.text('0900000000'), findsNothing);
      expect(find.textContaining('Không có quyền'), findsOneWidget);
    });
  });

  group('Đơn quá giờ:', () {
    Map<String, Object?> data() => {
      'withBalance': [
        {...summaryJson(1), 'money': moneyJson()},
      ],
      'paidAwaitingCheckout': [
        {...summaryJson(2), 'money': moneyJson(balance: 0)},
      ],
      'notCheckedIn': <Object>[],
    };

    testWidgets('D25: ba nhóm, đếm đúng, tự tải mỗi 30 giây', (tester) async {
      repo.onOverdue = data;
      await openOverdue(tester);
      expect(find.text('Quá giờ trả, còn tiền (1)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      expect(repo.overdueCalls, hasLength(2));
      await tester.scrollUntilVisible(
        find.text('Quá giờ nhận, chưa nhận phòng (0)'),
        200,
      );
      expect(find.text('Quá giờ trả, đã thu đủ (1)'), findsOneWidget);
    });

    testWidgets('D25: thiếu quyền tiền: một nhóm quá giờ trả, không lộ đơn nào '
        'còn tiền', (tester) async {
      repo.onOverdue = data;
      await openOverdue(tester, [_view]);
      expect(find.text('Quá giờ trả, chưa trả phòng (2)'), findsOneWidget);
      expect(find.textContaining('còn tiền'), findsNothing);
      expect(find.textContaining('đã thu đủ'), findsNothing);
      expect(find.textContaining('Còn lại'), findsNothing);
    });

    testWidgets('D25: rỗng; thiếu booking.view', (tester) async {
      await openOverdue(tester);
      expect(find.text('Không có đơn quá giờ'), findsOneWidget);
      repo.overdueCalls.clear();
      await tester.pumpWidget(const SizedBox());
      await openOverdue(tester, [_money]);
      expect(repo.overdueCalls, isEmpty);
    });

    testWidgets('D25: đủ 300 đơn thì báo có thể còn nữa', (tester) async {
      repo.onOverdue = () => {
        ...data(),
        'notCheckedIn': [for (var i = 10; i < 308; i++) summaryJson(i)],
      };
      await openOverdue(tester);
      expect(find.textContaining('Danh sách bị giới hạn'), findsOneWidget);
    });
  });

  group('D26: 360 dp, chữ 200%,', () {
    setUpAll(loadRealFonts);

    testWidgets('danh sách', (tester) async {
      useSmallScreenLargeText(tester);
      await openList(tester);
      expectNoClippedText(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await tester.pumpAndSettle();
      expectNoClippedText(tester);
    });

    testWidgets('quá giờ', (tester) async {
      useSmallScreenLargeText(tester);
      repo.onOverdue = () => {
        'withBalance': [
          {...summaryJson(900001), 'money': moneyJson(), 'unassigned': true},
        ],
        'paidAwaitingCheckout': <Object>[],
        'notCheckedIn': <Object>[],
      };
      await openOverdue(tester);
      expectNoClippedText(tester);
    });

    testWidgets('chi tiết', (tester) async {
      useSmallScreenLargeText(tester);
      final server = await signIn(tester, [_view, _money, _contact, _pay]);
      await tester.pumpWidget(
        testApp(
          OrderDetailPage(
            session: server.session,
            repository: repo,
            schedules: schedules,
            code: 1,
            now: () => morning,
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (var i = 0; i < 8; i++) {
        expectNoClippedText(tester);
        await tester.drag(find.byType(ListView), const Offset(0, -500));
        await tester.pumpAndSettle();
      }
    });
  });
}
