import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/state_widgets.dart';
import 'package:ngonhome_mobile/features/guests/data/customer.dart';
import 'package:ngonhome_mobile/features/guests/data/guest_filter.dart';
import 'package:ngonhome_mobile/features/guests/data/guest_repository.dart';
import 'package:ngonhome_mobile/features/guests/ui/customers_page.dart';
import 'package:ngonhome_mobile/features/guests/ui/guest_controllers.dart';
import 'package:ngonhome_mobile/features/guests/ui/guests_page.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import '../orders/order_test_support.dart';
import 'guest_test_support.dart';

const _view = 'booking.view';
const _contact = 'guest.contact_view';
const _money = 'money.view';
const _forbidden = ApiException(
  code: 'FORBIDDEN',
  status: 403,
  message: 'Không có quyền',
);

void main() {
  late FakeGuestRepository repo;
  late FakeScheduleRepository schedules;
  late GuestFilterMemory memory;
  late DateTime now;
  late List<int> opened;

  setUpAll(loadRealFonts);

  setUp(() {
    repo = FakeGuestRepository();
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    memory = GuestFilterMemory();
    now = morning;
    opened = [];
  });

  /// Màn cao để mọi dòng đều được dựng.
  Future<void> pump(
    WidgetTester tester,
    Widget Function(FakeServer server) page, {
    required List<String> permissions,
    bool tall = true,
  }) async {
    if (tall) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 8000);
      addTearDown(tester.view.reset);
    }
    final server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(testApp(page(server)));
    await tester.pumpAndSettle();
  }

  Future<void> openGuests(
    WidgetTester tester, {
    List<String> permissions = const [_view, _contact, _money],
    bool tall = true,
  }) => pump(
    tester,
    (server) => GuestsPage(
      session: server.session,
      repository: repo,
      schedules: schedules,
      memory: memory,
      now: () => now,
      onOpenOrder: (_, code) => opened.add(code),
    ),
    permissions: permissions,
    tall: tall,
  );

  Future<void> openCustomers(
    WidgetTester tester, {
    List<String> permissions = const [_view, _contact, _money],
    bool tall = true,
  }) => pump(
    tester,
    (server) => CustomersPage(
      session: server.session,
      repository: repo,
      now: () => now,
      onOpenOrder: (_, code) => opened.add(code),
    ),
    permissions: permissions,
    tall: tall,
  );

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  group('Gọi máy chủ:', () {
    late FakeServer server;
    late GuestRepository http;
    final date = DateTime.utc(2026, 12, 23);

    setUp(() async {
      server = FakeServer();
      await server.signIn();
      server.requests.clear();
      http = HttpGuestRepository(server.api);
    });

    test(
      'K1: khách lưu trú: ngày Việt Nam, nhóm, thứ tự; không đọc tiền',
      () async {
        server.routes['/api/orders'] = (_) => jsonResponse({
          'items': [
            {...summaryJson(1), 'money': moneyJson()},
          ],
          'total': 1,
          'totals': {'orderTotal': 1, 'paid': 1, 'balance': 0},
        });
        const start = '2026-12-22T17:00:00.000Z';
        const end = '2026-12-23T17:00:00.000Z';
        for (final (kind, dates) in [
          (GuestDateKind.stay, {'checkInTo': end, 'checkOutFrom': start}),
          (GuestDateKind.checkIn, {'checkInFrom': start, 'checkInTo': end}),
          (GuestDateKind.checkOut, {'checkOutFrom': start, 'checkOutTo': end}),
        ]) {
          final page = await http.stays(
            GuestFilter(kind: kind, facilityId: 2, keyword: 'mẫu'),
            date,
            page: 1,
            size: 20,
          );
          expect(page.items.single.money, isNull);
          expect(server.requests.last.method, 'GET');
          expect(server.requests.last.url.queryParameters, {
            'q': 'mẫu',
            'facilityId': '2',
            'status': 'NEW,IN_STAY,COMPLETED',
            ...dates,
            'sort': 'checkInAt',
            'page': '1',
            'size': '20',
          });
        }
        await http.stays(
          const GuestFilter(group: GuestGroup.staying),
          date,
          page: 0,
          size: 20,
        );
        final query = server.requests.last.url.queryParameters;
        expect(query['status'], 'IN_STAY');
        expect(query.keys, isNot(contains('q')));
      },
    );

    test(
      'K2: danh bạ và lịch sử: đúng đường dẫn, bỏ tiền khi thiếu quyền',
      () async {
        server.routes['/api/customers'] = (_) => jsonResponse({
          'items': [
            customerJson(5),
            {'id': 6, 'name': 'Khách Mẫu 6'},
          ],
          'total': 2,
        });
        server.routes['/api/customers/5/stays'] = (_) =>
            jsonResponse(historyJson());
        final page = await http.customers('', page: 0, size: 20);
        expect(page.items.last.phone, isNull);
        expect(server.requests.last.url.queryParameters, {
          'page': '0',
          'size': '20',
        });
        await http.customers(samplePhone, page: 0, size: 20);
        expect(server.requests.last.url.queryParameters['q'], samplePhone);

        final full = await http.history(5, money: true);
        expect(full.totalSpent, 7500000);
        expect(full.items.single.orderTotal, 1250000);
        final hidden = await http.history(5, money: false);
        expect(hidden.totalSpent, isNull);
        expect(hidden.items.single.orderTotal, isNull);
        expect(server.requests.map((r) => r.method).toSet(), {'GET'});
      },
    );

    test('K3: lỗi mạng, phản hồi sai: câu lỗi không có từ khoá', () async {
      server.routes['/api/customers'] = (_) => jsonResponse({'items': 'sai'});
      for (final keyword in ['Khách Bí Mật', samplePhone]) {
        try {
          await http.customers(keyword, page: 0, size: 20);
          fail('phải lỗi');
        } catch (e) {
          expect('$e ${errorMessage(e)}', isNot(contains(keyword)));
        }
      }
    });
  });

  test('K4: danh bạ cần cả hai quyền', () {
    expect(canViewCustomers({_view, _contact}), isTrue);
    expect(canViewCustomers({_view}), isFalse);
    expect(canViewCustomers({_contact}), isFalse);
  });

  group('Khách hàng:', () {
    testWidgets('K4: thiếu một quyền thì không gọi máy chủ', (tester) async {
      for (final permissions in [
        [_view, _money],
        [_contact, _money],
      ]) {
        await tester.pumpWidget(const SizedBox());
        await openCustomers(tester, permissions: permissions);
        expect(
          find.text('Tài khoản của bạn chưa được xem danh bạ khách'),
          findsOneWidget,
        );
      }
      expect(repo.customerCalls, isEmpty);
    });

    testWidgets('K5: chỉ tải một phần, bấm mới tải thêm', (tester) async {
      repo.customerIds = [for (var i = 1; i <= 45; i++) i];
      await openCustomers(tester);
      expect(repo.customerCalls, [(keyword: '', page: 0, size: 20)]);
      expect(find.text('Khách Mẫu 20'), findsOneWidget);
      expect(find.text('Khách Mẫu 21'), findsNothing);
      expect(find.text('Đang hiện 20 trên 45 khách'), findsOneWidget);
      await tester.pump(const Duration(minutes: 5));
      expect(repo.customerCalls, hasLength(1), reason: 'không tự tải');
      while (find.text('Xem thêm khách').evaluate().isNotEmpty) {
        await tester.tap(find.text('Xem thêm khách'));
        await tester.pumpAndSettle();
      }
      for (final id in repo.customerIds) {
        expect(find.text('Khách Mẫu $id'), findsOneWidget);
      }
    });

    testWidgets('K6: khách mới chen vào giữa hai lần tải: tải lại và báo', (
      tester,
    ) async {
      repo.customerIds = [for (var i = 1; i <= 45; i++) i];
      await openCustomers(tester);
      repo.customerIds = [99, ...repo.customerIds];
      await tester.tap(find.text('Xem thêm khách'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Danh sách vừa thay đổi'), findsOneWidget);
      expect(find.text('Khách Mẫu 99'), findsOneWidget);
    });

    testWidgets('K7: tìm khi bấm; xoá trắng là bỏ từ khoá', (tester) async {
      await openCustomers(tester);
      await tester.enterText(find.byType(TextField), samplePhone);
      await tester.pumpAndSettle();
      expect(repo.customerCalls, hasLength(1));
      await search(tester, ' $samplePhone ');
      expect(repo.customerCalls.last.keyword, samplePhone);
      repo.customerIds = [];
      await search(tester, 'Khách lạ');
      expect(find.text('Không thấy khách nào'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(repo.customerCalls.last.keyword, '');
      expect(find.text('Chưa có khách nào'), findsOneWidget);
    });

    testWidgets('K7: ô tìm không để máy nhớ chữ, vẫn gõ được dấu', (
      tester,
    ) async {
      await openCustomers(tester);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.autocorrect, isFalse);
      expect(field.enableIMEPersonalizedLearning, isFalse);
      expect(field.enableSuggestions, isTrue);
      expect(field.autofillHints, isNull);
    });

    testWidgets('K8: không có gọi, nhắn, sao chép, xuất, thêm, sửa', (
      tester,
    ) async {
      await openCustomers(tester);
      expect(find.text(samplePhone), findsNWidgets(2));
      expect(find.byType(SelectableText), findsNothing);
      expect(find.byType(SelectionArea), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(
        find.textContaining(
          RegExp('Gọi|Nhắn|Sao chép|Xuất|Thêm khách|Sửa|Xoá|Gộp|Lưu'),
        ),
        findsNothing,
      );
      for (final icon in [
        Icons.call,
        Icons.phone,
        Icons.copy,
        Icons.share,
        Icons.download,
        Icons.add,
        Icons.edit,
      ]) {
        expect(find.byIcon(icon), findsNothing);
      }
    });

    testWidgets('K9: 403 khi tải lại hay tải thêm thì bỏ hết', (tester) async {
      repo.customerIds = [for (var i = 1; i <= 45; i++) i];
      await openCustomers(tester);
      repo.before = () => throw _forbidden;
      await tester.tap(find.text('Xem thêm khách'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      expect(find.text(samplePhone), findsNothing);
      expect(find.textContaining('Không có quyền'), findsOneWidget);
    });

    testWidgets('K10: kết quả tìm về muộn bị bỏ', (tester) async {
      await openCustomers(tester);
      final gate = Completer<void>();
      repo
        ..customerIds = [7]
        ..before = () => gate.future;
      await tester.enterText(find.byType(TextField), 'cũ');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      repo.before = null;
      await search(tester, 'mới');
      repo.customerIds = [8];
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('Khách Mẫu 7'), findsOneWidget);
      expect(find.text('Khách Mẫu 8'), findsNothing);
    });

    testWidgets('K11: lịch sử đặt: số tổng, mở đơn, Back về danh bạ', (
      tester,
    ) async {
      repo.onHistory = () => historyJson(
        orderCount: 130,
        items: [
          stayJson(11),
          stayJson(12, status: 'CANCELLED'),
        ],
      );
      await openCustomers(tester);
      await search(tester, 'mẫu');
      await tester.tap(find.text('Khách Mẫu 2'));
      await tester.pumpAndSettle();
      expect(repo.historyCalls, [(id: 2, money: true)]);
      for (final text in [
        'Đã ở: 3 lần',
        'Đã huỷ hoặc không đến: 2 lần',
        // 18:00 UTC là đã sang ngày 21 ở Việt Nam
        'Lần gần nhất: 21/12/2026',
        'Tổng đã chi: 7.500.000 đ',
        'Ghi chú về khách: Ghi chú hồ sơ',
        '2 lần đặt gần nhất trên 130, mới nhất trước',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text('Tổng đơn: 1.250.000 đ'), findsNWidgets(2));
      await tester.tap(find.text('Đơn 12'));
      expect(opened, [12]);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Khách Mẫu 2'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'mẫu'), findsOneWidget);
    });

    testWidgets('K11: thiếu quyền tiền thì lịch sử không có số tiền', (
      tester,
    ) async {
      await openCustomers(tester, permissions: [_view, _contact]);
      await tester.tap(find.text('Khách Mẫu 1'));
      await tester.pumpAndSettle();
      expect(repo.historyCalls.single.money, isFalse);
      expect(find.text('Đơn 11'), findsOneWidget);
      expect(find.textContaining('Tổng'), findsNothing);
      expect(find.textContaining(RegExp(r'\d đ$')), findsNothing);
    });

    testWidgets('K11: lịch sử: tải lại lỗi thì giữ kèm dải báo, 403 thì bỏ', (
      tester,
    ) async {
      await openCustomers(tester);
      await tester.tap(find.text('Khách Mẫu 1'));
      await tester.pumpAndSettle();
      Future<void> reopen() async {
        sendToBackground(tester);
        bringToFront(tester);
        await tester.pumpAndSettle();
      }

      repo.before = () => throw const ApiException.network();
      await reopen();
      expect(find.text('Đơn 11'), findsOneWidget);
      expect(find.byType(StaleBanner), findsOneWidget);
      repo.before = () => throw _forbidden;
      await reopen();
      expect(find.text('Đơn 11'), findsNothing);
      expect(find.textContaining('Không có quyền'), findsOneWidget);
    });
  });

  group('Khách lưu trú:', () {
    testWidgets('K12: mở là hôm nay, đang ở trong ngày; không hiện tiền', (
      tester,
    ) async {
      await openGuests(tester);
      final call = repo.stayCalls.single;
      expect(call.date, DateTime.utc(2026, 12, 23));
      expect(call.filter.kind, GuestDateKind.stay);
      expect(call.filter.group, GuestGroup.all);
      expect(find.text('Hôm nay, 23/12/2026'), findsOneWidget);
      expect(find.text('Khách Mẫu 1'), findsOneWidget);
      expect(find.textContaining('Còn lại'), findsNothing);
      await tester.tap(find.text('Đơn 1'));
      expect(opened, [1]);
    });

    testWidgets('K13: đổi ngày, loại ngày, nhóm, cơ sở kèm chữ trong ô', (
      tester,
    ) async {
      await openGuests(tester);
      await tester.enterText(find.byType(TextField), 'mẫu');
      await tester.tap(find.text('Ngày trả phòng'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ngày sau'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đang ở'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tất cả cơ sở'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cơ sở Mẫu 2'));
      await tester.pumpAndSettle();
      final call = repo.stayCalls.last;
      expect(call.date, DateTime.utc(2026, 12, 24));
      expect(call.filter.kind, GuestDateKind.checkOut);
      expect(call.filter.group, GuestGroup.staying);
      expect(call.filter.facilityId, 2);
      expect(call.filter.keyword, 'mẫu');
      final saved = memory.read(1)!;
      expect(saved.keyword, '');
      expect(saved.facilityId, 2);
      expect(memory.read(2), isNull);
      expect(memory.read(1), isNull);
    });

    testWidgets('K14: qua nửa đêm: tải thêm vẫn của ngày đang xem, tìm lại '
        'thì sang ngày mới', (tester) async {
      now = DateTime.utc(2026, 12, 23, 16, 59);
      repo.codes = [for (var i = 1; i <= 45; i++) i];
      await openGuests(tester);
      now = DateTime.utc(2026, 12, 23, 17, 1);
      await tester.tap(find.text('Xem thêm khách lưu trú'));
      await tester.pumpAndSettle();
      expect(repo.stayCalls.last.date.day, 23);
      expect(find.text('23/12/2026'), findsOneWidget);
      await search(tester, '');
      expect(repo.stayCalls.last.date.day, 24);
      expect(find.text('Hôm nay, 24/12/2026'), findsOneWidget);
    });

    testWidgets('K15: rỗng thì bỏ được bộ lọc', (tester) async {
      repo.codes = [];
      await openGuests(tester);
      expect(find.text('Không có khách lưu trú'), findsOneWidget);
      expect(find.text('Bỏ hết bộ lọc'), findsNothing);
      await tester.tap(find.text('Đã trả phòng'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bỏ hết bộ lọc'));
      await tester.pumpAndSettle();
      expect(repo.stayCalls.last.filter.group, GuestGroup.all);
    });

    testWidgets('K16: quyền: gợi ý tìm theo số, thiếu quyền xem đơn', (
      tester,
    ) async {
      await openGuests(tester, permissions: [_view]);
      expect(find.text('Mã đơn, tên khách'), findsOneWidget);
      expect(find.textContaining('số điện thoại'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      repo.stayCalls.clear();
      await openGuests(tester, permissions: [_contact, _money]);
      expect(
        find.text('Tài khoản của bạn chưa được xem khách lưu trú'),
        findsOneWidget,
      );
      expect(repo.stayCalls, isEmpty);
    });
  });

  testWidgets('K17: 360 dp, chữ 200%: không cắt chữ', (tester) async {
    useSmallScreenLargeText(tester);
    Future<void> scrollAll(Type list) async {
      for (var i = 0; i < 8; i++) {
        expectNoClippedText(tester);
        await tester.drag(find.byType(list).last, const Offset(0, -400));
        await tester.pumpAndSettle();
      }
    }

    await openGuests(tester, tall: false);
    await scrollAll(CustomScrollView);
    await tester.pumpWidget(const SizedBox());
    await openCustomers(tester, tall: false);
    await tester.scrollUntilVisible(
      find.text('Khách Mẫu 1'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Khách Mẫu 1'));
    await tester.pumpAndSettle();
    await scrollAll(ListView);
  });

  testWidgets('K18: thẻ khách đọc liền một lượt và là nút', (tester) async {
    final semantics = tester.ensureSemantics();
    await openCustomers(tester);
    final data = tester
        .getSemantics(find.text('Khách Mẫu 1'))
        .getSemanticsData();
    expect(data.label, contains(samplePhone));
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });
}
