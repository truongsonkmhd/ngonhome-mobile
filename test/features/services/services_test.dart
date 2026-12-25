import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/features/orders/data/booking_repository.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_detail_page.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search_repository.dart';
import 'package:ngonhome_mobile/features/services/data/service_repository.dart';
import 'package:ngonhome_mobile/features/services/ui/add_services_page.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import '../orders/order_test_support.dart';

const _path = '/api/orders/1';
const _linesPath = '$_path/service-lines';
const _itemsPath = '/api/service-items';
const _add = 'Thêm dịch vụ';
const _review = 'Xem lại';
const _write = 'Ghi dịch vụ';
const _merge = 'Cộng vào dòng cũ';
const _newLine = 'Thêm dòng mới';
const _deleteLine = 'Xoá dòng';

final _dialog = find.byType(AlertDialog);
final _page = find.byType(AddServicesPage);

/// Mất mạng trước hoặc sau khi máy chủ ghi.
enum _Loss { request, reply }

/// F015a. Đơn mẫu 1: đang ở phòng 301, còn thiếu 300.000. Máy chủ giả theo
/// ServiceLineService: cả lệnh một giao dịch, trùng xét từng dòng.
void main() {
  late FakeServer server;
  late Map<String, Object?> order;
  late List<String> permissions;
  late List<Map<String, Object?>> items;
  late List<Map<String, Object?>> lines;
  late Map<String, (String, http.Response)> keys;
  late int balance;
  late DateTime now;
  late List<_Loss?> losses;
  Completer<void>? hold;

  Map<String, Object?> item(
    int id,
    String name,
    int price, {
    String category = 'DRINK',
    bool active = true,
  }) => {
    'id': id,
    'name': name,
    'category': category,
    'unitPrice': price,
    'active': active,
  };

  Map<String, Object?> line(
    int id,
    int itemId, {
    int quantity = 1,
    int? price,
    String date = '2026-12-23',
    String by = 'user:nhanvien.mau',
    String? note,
    bool extraHour = false,
  }) {
    final of = items.firstWhere((i) => i['id'] == itemId);
    final unit = price ?? of['unitPrice']! as int;
    return {
      'id': id,
      'serviceItemId': itemId,
      'serviceName': of['name'],
      'quantity': quantity,
      'unitPrice': unit,
      'lineTotal': unit * quantity,
      'serviceDate': date,
      'note': note,
      'deleted': false,
      'createdBy': by,
      'createdAt': '2026-12-23T02:05:00Z',
      if (extraHour) ...{
        'extraHourFrom': '2026-12-23T05:00:00Z',
        'extraHourTo': '2026-12-23T07:00:00Z',
      },
    };
  }

  setUp(() {
    order = {...detailJson(1), 'version': 7};
    permissions = ['booking.view', 'booking_service.manage', 'money.view'];
    items = [
      item(1, 'Nước suối', 10000),
      item(2, 'Mì tôm', 15000, category: 'FOOD'),
      item(3, 'Bánh ngừng', 9000, category: 'FOOD', active: false),
      item(4, 'Phụ thu giờ', 50000, category: 'EXTRA_HOUR'),
      item(5, 'Giặt đồ', 40000, category: 'OTHER'),
    ];
    lines = [];
    keys = {};
    balance = 300000;
    now = morning;
    losses = [];
    hold = null;
  });

  int nextId() =>
      lines.fold(
        10,
        (max, l) => l['id']! as int > max ? l['id']! as int : max,
      ) +
      1;

  http.Response reject(int status, String code, [Object? details]) =>
      jsonResponse({
        'code': code,
        'message': 'Câu máy chủ 77.777đ',
        'details': ?details,
      }, status: status);

  http.Response addLines(Map<String, Object?> body) {
    if (order['status'] != 'NEW' && order['status'] != 'IN_STAY') {
      return reject(409, 'ORDER_CLOSED');
    }
    final before = [
      for (final l in lines) {...l},
    ];
    final beforeBalance = balance;
    http.Response undo(http.Response reply) {
      lines = before;
      balance = beforeBalance;
      return reply;
    }

    for (final input in (body['lines']! as List).cast<Map<String, Object?>>()) {
      final of = items.firstWhere((i) => i['id'] == input['serviceItemId']);
      if (of['active'] != true) return undo(reject(422, 'VALIDATION'));
      final price = input['unitPrice']! as int;
      final quantity = input['quantity']! as int;
      final old = lines
          .where(
            (l) =>
                l['serviceItemId'] == of['id'] &&
                l['deleted'] != true &&
                l['extraHourFrom'] == null &&
                l['serviceDate'] == '2026-12-23',
          )
          .lastOrNull;
      final how = input['onExisting'];
      if (old != null && how == null) {
        return undo(
          reject(409, 'SERVICE_LINE_EXISTS', {
            'lineId': old['id'],
            'serviceItemId': of['id'],
            'quantity': old['quantity'],
            'unitPrice': old['unitPrice'],
          }),
        );
      }
      var total = quantity;
      if (old != null && how == 'MERGE') {
        if (old['unitPrice'] != price) return undo(reject(422, 'VALIDATION'));
        total += old['quantity']! as int;
        old['deleted'] = true;
      }
      lines.add(
        line(
          nextId(),
          of['id']! as int,
          quantity: total,
          price: price,
          note: input['note'] as String?,
        ),
      );
      balance += quantity * price;
    }
    return jsonResponse({'lines': <Object>[], 'balance': null}, status: 201);
  }

  http.Response deleteLine(int id, String? reason) {
    final found = lines.where((l) => l['id'] == id).firstOrNull;
    if (found == null) return reject(404, 'NOT_FOUND');
    if (found['deleted'] != true) {
      if (order['status'] == 'COMPLETED') return reject(409, 'ORDER_CLOSED');
      if (reason == null || reason.trim().isEmpty) {
        return reject(422, 'VALIDATION');
      }
      // Máy chủ lưu lý do xoá mà không trả ra
      found['deleted'] = true;
      balance -= found['lineTotal']! as int;
    }
    return jsonResponse({'lines': <Object>[], 'balance': null});
  }

  Future<http.Response> once(
    http.Request r,
    http.Response Function() run,
  ) async {
    if (hold case final wait?) await wait.future;
    final loss = losses.isEmpty ? null : losses.removeAt(0);
    if (loss == _Loss.request) throw http.ClientException('mất mạng');
    final key = r.headers['Idempotency-Key']!;
    final content = '${r.body}${r.url.query}';
    final http.Response reply;
    if (keys[key] case (final old, final saved)?) {
      reply = old == content ? saved : reject(422, 'IDEMPOTENCY_KEY_REUSED');
    } else if (!permissions.contains('booking_service.manage')) {
      reply = reject(403, 'FORBIDDEN');
    } else {
      reply = run();
      if (reply.statusCode < 300) keys[key] = (content, reply);
    }
    if (loss == _Loss.reply) throw http.ClientException('mất mạng');
    return reply;
  }

  void route(int id) =>
      server.routes['$_linesPath/$id'] = (r) =>
          once(r, () => deleteLine(id, r.url.queryParameters['reason']));

  Future<void> openDetail(WidgetTester tester, {bool small = false}) async {
    if (small) {
      useSmallScreenLargeText(tester);
    } else {
      // Đủ cao để thấy mục Dịch vụ ở cuối chi tiết đơn
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(500, 2400);
      addTearDown(tester.view.reset);
    }
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    server.routes[_path] = (_) {
      final sees = permissions.contains('money.view');
      return jsonResponse({
        ...order,
        'money': sees ? moneyJson(balance: balance) : null,
        'serviceLines': sees ? lines : <Object>[],
      });
    };
    server.routes[_linesPath] = (r) => once(r, () => addLines(bodyOf(r)));
    for (var id = 1; id < 30; id++) {
      route(id);
    }
    server.routes[_itemsPath] = (_) => jsonResponse({'items': items});
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(
      testApp(
        OrderDetailPage(
          session: server.session,
          repository: HttpOrderRepository(server.api),
          schedules: FakeScheduleRepository()
            ..onFacilities = () => [facility(1), facility(2)],
          code: 1,
          now: () => now,
          edit: (
            bookings: HttpBookingRepository(server.api),
            rooms: HttpRoomSearchRepository(server.api),
            services: HttpServiceRepository(server.api),
            payments: null,
            openOrder: (_, _) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Finder inDialog(String text) =>
      find.descendant(of: _dialog, matching: find.textContaining(text));
  Finder onPage(String text) =>
      find.descendant(of: _page, matching: find.textContaining(text));

  Future<void> tap(WidgetTester tester, String label) async {
    final target = button(label).last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> more(WidgetTester tester, String name, [int times = 1]) async {
    final target = find.byTooltip('Thêm $name');
    await tester.ensureVisible(target);
    for (var i = 0; i < times; i++) {
      await tester.tap(target);
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, {bool small = false}) async {
    await openDetail(tester, small: small);
    await tap(tester, _add);
    expect(_page, findsOneWidget);
  }

  List<http.Request> posts() => server.to(_linesPath);
  List<List<Object?>> sent() => [
    for (final r in posts()) bodyOf(r)['lines']! as List,
  ];
  String keyOf(http.Request r) => r.headers['Idempotency-Key']!;
  List<(Object?, Object?)> live() => [
    for (final l in lines)
      if (l['deleted'] != true) (l['serviceName'], l['quantity']),
  ];

  Future<void> hideAndResume(WidgetTester tester) async {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pumpAndSettle();
  }

  group('nút Thêm dịch vụ', () {
    for (final (status, shown) in [
      ('NEW', true),
      ('IN_STAY', true),
      ('COMPLETED', false),
      ('CANCELLED', false),
      ('NO_SHOW', false),
    ]) {
      testWidgets('$status: ${shown ? 'có' : 'không'}', (tester) async {
        order['status'] = status;
        lines = [line(4, 1)];
        await openDetail(tester);
        expect(button(_add), shown ? findsOneWidget : findsNothing);
        expect(button(_deleteLine), shown ? findsOneWidget : findsNothing);
      });
    }

    for (final missing in ['booking_service.manage', 'money.view']) {
      testWidgets('thiếu $missing: không có nút', (tester) async {
        permissions.remove(missing);
        lines = [line(4, 1)];
        await openDetail(tester);
        expect(button(_add), findsNothing);
        expect(button(_deleteLine), findsNothing);
      });
    }

    testWidgets('đơn vừa trả phòng: bấm thì báo, không mở màn', (tester) async {
      await openDetail(tester);
      order['status'] = 'COMPLETED';
      await tap(tester, _add);
      expect(_page, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
    });
  });

  group('chọn và ghi', () {
    testWidgets('danh mục: bỏ mục ngừng bán và phí thêm giờ, tìm không dấu', (
      tester,
    ) async {
      await open(tester);
      expect(onPage('Nước suối'), findsOneWidget);
      expect(onPage('Giặt đồ'), findsOneWidget);
      expect(onPage('Bánh ngừng'), findsNothing);
      expect(onPage('Phụ thu giờ'), findsNothing);
      await more(tester, 'Mì tôm');
      await tester.enterText(find.byType(TextField), 'NUOC');
      await tester.pumpAndSettle();
      expect(onPage('Nước suối'), findsOneWidget);
      expect(onPage('Mì tôm'), findsNothing);
      expect(onPage('1 dịch vụ, tổng 15.000 đ'), findsOneWidget);
    });

    testWidgets('nhiều dịch vụ: một lệnh, một khoá, đúng giá đã thấy', (
      tester,
    ) async {
      await open(tester);
      await more(tester, 'Nước suối', 3);
      await tester.tap(find.byTooltip('Bớt Nước suối'));
      await more(tester, 'Mì tôm');
      expect(onPage('2 dịch vụ, tổng 35.000 đ'), findsOneWidget);
      await tap(tester, _review);
      expect(inDialog('Nước suối: 2 × 10.000 đ = 20.000 đ'), findsOneWidget);
      expect(inDialog('Mì tôm: 1 × 15.000 đ = 15.000 đ'), findsOneWidget);
      expect(inDialog('Tổng thêm 35.000 đ'), findsOneWidget);
      expect(inDialog('Còn lại sau khi lưu 335.000 đ'), findsOneWidget);
      expect(posts(), isEmpty);
      await tap(tester, _write);
      expect(sent(), [
        [
          {'serviceItemId': 1, 'quantity': 2, 'unitPrice': 10000},
          {'serviceItemId': 2, 'quantity': 1, 'unitPrice': 15000},
        ],
      ]);
      expect(_page, findsNothing);
      expect(find.textContaining('Đã thêm dịch vụ vào đơn 1'), findsOneWidget);
      expect(find.text('Nước suối × 2'), findsOneWidget);
      expect(find.text('335.000 đ'), findsOneWidget);
    });

    testWidgets('bấm đúp Ghi dịch vụ: một lệnh', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      await tester.tap(button(_write));
      await tester.tap(button(_write), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(posts(), hasLength(1));
      expect(live(), [('Nước suối', 1)]);
    });

    testWidgets('giá vừa đổi: dừng trước bước xem lại, hiện giá mới', (
      tester,
    ) async {
      await open(tester);
      await more(tester, 'Nước suối');
      items[0]['unitPrice'] = 12000;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('vừa đổi từ 10.000 đ thành 12.000 đ'), findsOneWidget);
      expect(onPage('tổng 12.000 đ'), findsOneWidget);
      await tap(tester, _review);
      await tap(tester, _write);
      expect((sent().single.single! as Map)['unitPrice'], 12000);
    });

    testWidgets('danh mục chỉ đổi tên, thứ tự: vẫn mở bước xem lại', (
      tester,
    ) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await more(tester, 'Mì tôm');
      items[0]['name'] = 'Nước khoáng';
      items = items.reversed.toList();
      await tap(tester, _review);
      expect(inDialog('Nước khoáng: 1 ×'), findsOneWidget);
    });

    testWidgets('dịch vụ vừa ngừng bán: bỏ chọn và nói', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await more(tester, 'Mì tôm');
      items[0]['active'] = false;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('Nước suối đã ngừng bán'), findsOneWidget);
      expect(onPage('1 dịch vụ, tổng 15.000 đ'), findsOneWidget);
    });

    testWidgets('ngừng bán ngay lúc gửi: không ghi dòng nào, không lộ câu máy '
        'chủ', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await more(tester, 'Mì tôm');
      await tap(tester, _review);
      items[1]['active'] = false;
      await tap(tester, _write);
      expect(inDialog('có thể vì dịch vụ vừa ngừng bán'), findsOneWidget);
      expect(inDialog('77.777'), findsNothing);
      expect(live(), isEmpty);
      await tap(tester, 'Đóng');
      expect(onPage('Mì tôm đã ngừng bán'), findsOneWidget);
    });

    testWidgets('đơn trả phòng ngay lúc gửi: không ghi, khoá màn', (
      tester,
    ) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      order['status'] = 'COMPLETED';
      await tap(tester, _write);
      expect(live(), isEmpty);
      await tap(tester, 'Đóng');
      expect(onPage('Không thêm dịch vụ vào đơn này được nữa'), findsOneWidget);
    });

    testWidgets('danh mục lỗi: nói, thử lại được', (tester) async {
      await openDetail(tester);
      final good = server.routes[_itemsPath]!;
      server.routes[_itemsPath] = (_) => errorResponse(500, 'X');
      await tap(tester, _add);
      server.routes[_itemsPath] = good;
      await tap(tester, 'Thử lại');
      expect(onPage('Nước suối'), findsOneWidget);
    });

    testWidgets('Back khi đang chọn: hỏi trước', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(inDialog('Bỏ các dịch vụ đang chọn'), findsOneWidget);
      await tap(tester, 'Ở lại');
      expect(_page, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Bỏ');
      expect(_page, findsNothing);
      expect(posts(), isEmpty);
    });
  });

  group('đơn đã có dịch vụ cùng ngày', () {
    testWidgets('hỏi trước khi xem lại; thôi thì không gửi', (tester) async {
      lines = [line(4, 1, quantity: 3, by: 'user:nguoi.khac')];
      await open(tester);
      await more(tester, 'Nước suối', 2);
      await tap(tester, _review);
      expect(inDialog('Đơn đã có Nước suối'), findsOneWidget);
      expect(
        inDialog('Ghi bởi nguoi.khac lúc 09:05 23/12/2026'),
        findsOneWidget,
      );
      expect(inDialog('người khác vừa ghi hộ'), findsOneWidget);
      await tap(tester, 'Thôi');
      expect(_dialog, findsNothing);
      expect(posts(), isEmpty);
      expect(onPage('1 dịch vụ, tổng 20.000 đ'), findsOneWidget);
    });

    testWidgets('cộng: gửi MERGE, giữ ghi chú cũ', (tester) async {
      lines = [line(4, 1, quantity: 3, note: 'Ghi chú cũ')];
      await open(tester);
      await more(tester, 'Nước suối', 2);
      await tap(tester, _review);
      await tap(tester, _merge);
      expect(inDialog('từ 3 thành 5'), findsOneWidget);
      expect(inDialog('Tổng thêm 20.000 đ'), findsOneWidget);
      await tap(tester, _write);
      expect(sent().single.single, {
        'serviceItemId': 1,
        'quantity': 2,
        'unitPrice': 10000,
        'note': 'Ghi chú cũ',
        'onExisting': 'MERGE',
      });
      expect(live(), [('Nước suối', 5)]);
    });

    testWidgets('người khác vừa cộng khi hộp đang mở: không gửi, gỡ hộp', (
      tester,
    ) async {
      lines = [line(4, 1, quantity: 2)];
      await open(tester);
      await more(tester, 'Nước suối', 3);
      await tap(tester, _review);
      await tap(tester, _merge);
      lines = [
        {...line(4, 1, quantity: 2), 'deleted': true},
        line(5, 1, quantity: 5, by: 'user:nguoi.khac'),
      ];
      balance = 330000;
      await tap(tester, _write);
      expect(posts(), isEmpty);
      expect(_dialog, findsNothing);
      expect(onPage('Đơn vừa thay đổi'), findsOneWidget);
    });

    testWidgets('giá đổi làm gỡ hộp trong lúc kiểm lại dòng cũ: không gửi', (
      tester,
    ) async {
      lines = [line(4, 1)];
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      await tap(tester, _merge);
      final readOrder = server.routes[_path]!,
          readItems = server.routes[_itemsPath]!;
      final orderGate = Completer<void>(), itemsGate = Completer<void>();
      server.routes[_path] = (r) async {
        await orderGate.future;
        return readOrder(r);
      };
      server.routes[_itemsPath] = (r) async {
        await itemsGate.future;
        return readItems(r);
      };
      items[0]['unitPrice'] = 12000;
      await hideAndResume(tester);
      await tester.tap(button(_write));
      await tester.pump();
      itemsGate.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      orderGate.complete();
      await tester.pumpAndSettle();
      expect(posts(), isEmpty);
      expect(onPage('thành 12.000 đ'), findsOneWidget);
    });

    testWidgets('sang ngày mới khi hộp Cộng đang mở: không gửi, nói rõ', (
      tester,
    ) async {
      lines = [line(4, 1)];
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      await tap(tester, _merge);
      now = morning.add(const Duration(days: 1));
      await tap(tester, _write);
      expect(posts(), isEmpty);
      expect(inDialog('Vừa sang ngày mới'), findsOneWidget);
    });

    testWidgets('mất mạng khi kiểm lại dòng cũ: không gửi', (tester) async {
      lines = [line(4, 1)];
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      await tap(tester, _newLine);
      server.routes[_path] = (_) => throw http.ClientException('mất mạng');
      await tap(tester, _write);
      expect(posts(), isEmpty);
      expect(inDialog('nên chưa gửi'), findsOneWidget);
    });

    testWidgets('dòng mới: dòng cũ giữ nguyên', (tester) async {
      lines = [line(4, 1, quantity: 3)];
      await open(tester);
      await more(tester, 'Nước suối', 2);
      await tap(tester, _review);
      await tap(tester, _newLine);
      await tap(tester, _write);
      expect(live(), [('Nước suối', 3), ('Nước suối', 2)]);
    });

    testWidgets('khác đơn giá, hoặc quá 1000: không cho cộng', (tester) async {
      lines = [line(4, 1, price: 8000), line(5, 2, quantity: 1000)];
      await open(tester);
      await more(tester, 'Nước suối');
      await more(tester, 'Mì tôm');
      await tap(tester, _review);
      expect(inDialog('khác đơn giá'), findsOneWidget);
      expect(button(_merge), findsNothing);
      await tap(tester, _newLine);
      expect(inDialog('quá 1000'), findsOneWidget);
      expect(button(_merge), findsNothing);
    });

    testWidgets('dòng đã xoá, ngày khác, phí thêm giờ: không hỏi', (
      tester,
    ) async {
      lines = [
        {...line(4, 1), 'deleted': true},
        line(5, 1, date: '2026-12-22'),
        line(6, 1, extraHour: true),
      ];
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      expect(button(_write), findsOneWidget);
    });

    testWidgets('một trong nhiều dòng vừa bị trùng: cả lệnh không ghi, hỏi '
        'riêng dòng đó, gửi khoá mới', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await more(tester, 'Mì tôm');
      await tap(tester, _review);
      lines = [line(4, 2, quantity: 2, by: 'user:nguoi.khac')];
      await tap(tester, _write);
      expect(live(), [('Mì tôm', 2)]);
      expect(inDialog('Đơn đã có Mì tôm'), findsOneWidget);
      expect(inDialog('77.777'), findsNothing);
      await tap(tester, _merge);
      await tap(tester, _write);
      expect(posts(), hasLength(2));
      expect(keyOf(posts()[0]), isNot(keyOf(posts()[1])));
      expect(sent()[1], [
        {'serviceItemId': 1, 'quantity': 1, 'unitPrice': 10000},
        {
          'serviceItemId': 2,
          'quantity': 1,
          'unitPrice': 15000,
          'onExisting': 'MERGE',
        },
      ]);
      expect(live(), [('Nước suối', 1), ('Mì tôm', 3)]);
    });
  });

  group('chưa rõ kết quả', () {
    testWidgets('gửi lại trong hộp: cùng khoá, một lần ghi', (tester) async {
      losses = [_Loss.reply];
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      await tap(tester, _write);
      await tap(tester, 'Gửi lại');
      expect(keyOf(posts()[0]), keyOf(posts()[1]));
      expect(live(), [('Nước suối', 1)]);
      expect(_page, findsNothing);
    });

    for (final loss in _Loss.values) {
      testWidgets('đóng hộp ($loss): khoá nội dung, gửi lại cùng khoá', (
        tester,
      ) async {
        losses = [loss];
        await open(tester);
        await more(tester, 'Nước suối', 2);
        await tap(tester, _review);
        await tap(tester, _write);
        await tap(tester, 'Đóng');
        expect(onPage('chưa rõ kết quả, dịch vụ có thể'), findsOneWidget);
        expect(onPage('Nước suối: 2 × 10.000 đ'), findsOneWidget);
        expect(find.byTooltip('Thêm Nước suối'), findsNothing);
        // Giá đổi cũng không đổi lần gửi cũ
        items[0]['unitPrice'] = 12000;
        await hideAndResume(tester);
        await tap(tester, 'Gửi lại');
        expect(inDialog('Đây là lần gửi trước'), findsOneWidget);
        expect(inDialog('Còn lại sau'), findsNothing);
        await tap(tester, 'Gửi lại');
        expect(posts(), hasLength(2));
        expect(posts()[0].body, posts()[1].body);
        expect(keyOf(posts()[0]), keyOf(posts()[1]));
        expect(live(), [('Nước suối', 2)]);
        expect(_page, findsNothing);
      });
    }

    testWidgets('chưa ghi, người khác ghi trước: gửi lại bị trùng thì mở khoá '
        'và hỏi', (tester) async {
      losses = [_Loss.request];
      await open(tester);
      await more(tester, 'Nước suối', 2);
      await tap(tester, _review);
      await tap(tester, _write);
      await tap(tester, 'Đóng');
      lines = [line(4, 1, by: 'user:nguoi.khac')];
      await tap(tester, 'Gửi lại');
      await tap(tester, 'Gửi lại');
      expect(inDialog('Đơn đã có Nước suối'), findsOneWidget);
      await tap(tester, 'Thôi');
      expect(live(), [('Nước suối', 1)]);
      expect(button(_review), findsOneWidget);
      expect(find.byTooltip('Thêm Nước suối'), findsOneWidget);
    });

    testWidgets('chưa ghi, rồi có món ngừng bán: gửi lại bị từ chối thì nói', (
      tester,
    ) async {
      losses = [_Loss.request];
      await open(tester);
      await more(tester, 'Nước suối');
      await more(tester, 'Mì tôm');
      await tap(tester, _review);
      await tap(tester, _write);
      await tap(tester, 'Đóng');
      items[0]['active'] = false;
      await hideAndResume(tester);
      expect(onPage('Nước suối: 1 ×'), findsOneWidget);
      await tap(tester, 'Gửi lại');
      await tap(tester, 'Gửi lại');
      await tap(tester, 'Đóng');
      expect(live(), isEmpty);
      expect(onPage('Nước suối đã ngừng bán'), findsOneWidget);
      expect(onPage('1 dịch vụ, tổng 15.000 đ'), findsOneWidget);
    });

    testWidgets('đơn trả phòng khi đang gửi mà máy chủ đã ghi: màn khoá nói '
        'đã ghi', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      final gate = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      order['status'] = 'COMPLETED';
      await hideAndResume(tester);
      expect(onPage('Không thêm dịch vụ'), findsOneWidget);
      order['status'] = 'IN_STAY';
      gate.complete();
      await tester.pump();
      order['status'] = 'COMPLETED';
      await tester.pumpAndSettle();
      expect(live(), [('Nước suối', 1)]);
      expect(onPage('đã được ghi vào đơn'), findsOneWidget);
    });

    testWidgets('đã ghi, rời màn rồi thêm nội dung khác: hỏi và nói có thể là '
        'lần vừa gửi', (tester) async {
      losses = [_Loss.reply];
      await open(tester);
      await more(tester, 'Nước suối', 2);
      await tap(tester, _review);
      await tap(tester, _write);
      await tap(tester, 'Đóng');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(inDialog('có thể đã được ghi'), findsOneWidget);
      await tap(tester, 'Bỏ');
      expect(find.text('Nước suối × 2'), findsOneWidget);
      await tap(tester, _add);
      await more(tester, 'Nước suối', 3);
      await tap(tester, _review);
      expect(inDialog('Ghi bởi bạn lúc 09:05'), findsOneWidget);
      expect(inDialog('chính là lần đó'), findsOneWidget);
      await tap(tester, 'Thôi');
      expect(live(), [('Nước suối', 2)]);
      expect(posts(), hasLength(1));
    });
  });

  group('quyền và phiên', () {
    testWidgets('mất quyền khi hộp đang mở: gỡ hộp, khoá màn', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      permissions.remove('money.view');
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('Không thêm dịch vụ vào đơn này được nữa'), findsOneWidget);
      expect(onPage('10.000'), findsNothing);
      expect(posts(), isEmpty);
    });

    testWidgets('mất quyền khi đang gửi, máy chủ đã ghi: báo rõ, không ghi '
        'lần hai', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      final gate = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      permissions.add('booking.update');
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('có thể đã được ghi'), findsOneWidget);
      gate.complete();
      await tester.pumpAndSettle();
      expect(onPage('Lần gửi trước đã được ghi vào đơn'), findsOneWidget);
      expect(onPage('Chưa chọn dịch vụ nào'), findsOneWidget);
      expect(live(), [('Nước suối', 1)]);
    });

    testWidgets('lệnh cũ về trong lúc bấm Gửi lại: nói đã ghi, không gửi nữa', (
      tester,
    ) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      final gate = hold = Completer<void>();
      await tester.tap(button(_write));
      await tester.pump();
      permissions.add('booking.update');
      await hideAndResume(tester);
      final readOrder = server.routes[_path]!;
      final orderGate = Completer<void>();
      server.routes[_path] = (r) async {
        await orderGate.future;
        return readOrder(r);
      };
      await tester.tap(button('Gửi lại'));
      await tester.pump();
      gate.complete();
      await tester.pump();
      orderGate.complete();
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(onPage('Lần gửi trước đã được ghi vào đơn'), findsOneWidget);
      expect(posts(), hasLength(1));
    });

    testWidgets('hết phiên: không còn màn, hộp', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      server.routes[_linesPath] = (_) => errorResponse(401, 'UNAUTHORIZED');
      server.routes[FakeServer.refresh] = (_) =>
          errorResponse(401, 'SESSION_EXPIRED');
      await tap(tester, _write);
      expect(server.session.user, isNull);
      expect(_dialog, findsNothing);
      expect(live(), isEmpty);
    });

    testWidgets('đơn hoặc giá đổi khi hộp chưa gửi: gỡ hộp', (tester) async {
      await open(tester);
      await more(tester, 'Nước suối');
      await tap(tester, _review);
      balance = 100000;
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('Đơn vừa thay đổi'), findsOneWidget);
      await tap(tester, _review);
      items[0]['unitPrice'] = 12000;
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(onPage('thành 12.000 đ'), findsOneWidget);
    });
  });

  group('xoá dòng', () {
    Future<void> openDelete(WidgetTester tester) async {
      await openDetail(tester);
      await tap(tester, _deleteLine);
      expect(_dialog, findsOneWidget);
    }

    Future<void> reason(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pumpAndSettle();
    }

    setUp(() => lines = [line(4, 1, quantity: 2)]);

    testWidgets('bắt buộc lý do; gửi đúng lý do có dấu và ký tự lạ', (
      tester,
    ) async {
      await openDelete(tester);
      expect(inDialog('Nước suối: 2 × 10.000 đ = 20.000 đ'), findsOneWidget);
      expect(inDialog('Còn lại sau khi lưu 280.000 đ'), findsOneWidget);
      expect(inDialog('Không gõ tên hay số điện thoại khách'), findsOneWidget);
      await tap(tester, _deleteLine);
      expect(inDialog('Hãy ghi lý do xoá'), findsOneWidget);
      const text = 'Ghi nhầm & thừa 50% #2 a+b=c?/đ';
      await reason(tester, '  $text ');
      await tap(tester, _deleteLine);
      final request = server.to('$_linesPath/4').single;
      expect(request.method, 'DELETE');
      expect(request.url.queryParameters, {'reason': text});
      expect(request.url.fragment, isEmpty);
      expect(keyOf(request), isNotEmpty);
      expect(find.text('Dòng Nước suối đã được xoá'), findsOneWidget);
      expect(find.text('280.000 đ'), findsOneWidget);
      expect(button(_deleteLine), findsNothing);
    });

    testWidgets('quá 500 ký tự: không gửi', (tester) async {
      await openDelete(tester);
      await reason(tester, 'a' * 501);
      await tap(tester, _deleteLine);
      expect(server.to('$_linesPath/4'), isEmpty);
    });

    testWidgets('khách thành trả thừa: nói trước khi bấm', (tester) async {
      balance = 5000;
      await openDelete(tester);
      expect(inDialog('Khách trả thừa 15.000 đ'), findsOneWidget);
    });

    testWidgets('phí thêm giờ: không có nút, nói vì sao', (tester) async {
      lines = [line(4, 4, extraHour: true)];
      await openDetail(tester);
      expect(button(_deleteLine), findsNothing);
      expect(find.textContaining('bỏ thì làm trên web'), findsOneWidget);
    });

    testWidgets('người khác vừa xoá: báo, không gửi', (tester) async {
      await openDetail(tester);
      lines.single['deleted'] = true;
      await tap(tester, _deleteLine);
      expect(_dialog, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
    });

    testWidgets('người khác xoá ngay lúc bấm: nói đã xoá, không trừ hai lần', (
      tester,
    ) async {
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      lines.single['deleted'] = true;
      await tap(tester, _deleteLine);
      expect(find.text('Dòng Nước suối đã được xoá'), findsOneWidget);
      expect(balance, 300000);
    });

    testWidgets('dòng vừa đổi khi đang gõ lý do: không gửi, gỡ hộp', (
      tester,
    ) async {
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      lines = [
        {...line(4, 1, quantity: 2), 'deleted': true},
        line(5, 1, quantity: 5),
      ];
      balance = 330000;
      await tap(tester, _deleteLine);
      expect(server.to('$_linesPath/4'), isEmpty);
      expect(_dialog, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
    });

    testWidgets('mất câu trả lời rồi đóng hộp: đọc lại thấy đã xoá', (
      tester,
    ) async {
      losses = [_Loss.reply];
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      await tap(tester, _deleteLine);
      await tap(tester, 'Đóng');
      expect(find.text('Dòng Nước suối đã được xoá'), findsOneWidget);
      expect(balance, 280000);
    });

    testWidgets('lệnh không tới máy chủ: nói chưa thấy xoá', (tester) async {
      losses = [_Loss.request];
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      await tap(tester, _deleteLine);
      await tap(tester, 'Đóng');
      expect(find.textContaining('Chưa thấy dòng Nước suối'), findsOneWidget);
      expect(button(_deleteLine), findsOneWidget);
    });

    testWidgets('lệnh không tới, người khác thêm dòng mới cùng món: không nói '
        'dòng cũ đã mất', (tester) async {
      losses = [_Loss.request];
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      await tap(tester, _deleteLine);
      lines.add(line(5, 1));
      await tap(tester, 'Đóng');
      expect(find.textContaining('Chưa thấy dòng Nước suối'), findsOneWidget);
      expect(find.textContaining('không còn,'), findsNothing);
    });

    testWidgets('mất mạng khi đọc lại đơn trước khi xoá: không gửi', (
      tester,
    ) async {
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      server.routes[_path] = (_) => throw http.ClientException('mất mạng');
      await tap(tester, _deleteLine);
      expect(server.to('$_linesPath/4'), isEmpty);
      expect(inDialog('nên chưa gửi lệnh'), findsOneWidget);
    });

    testWidgets('đơn vừa trả phòng khi đang gõ: không xoá', (tester) async {
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      order['status'] = 'COMPLETED';
      await tap(tester, _deleteLine);
      expect(live(), hasLength(1));
      await tap(tester, 'Đóng');
      expect(button(_deleteLine), findsNothing);
    });

    testWidgets('xoá xong rồi mất quyền xem tiền: không còn số tiền nào', (
      tester,
    ) async {
      await openDelete(tester);
      await reason(tester, 'Ghi nhầm');
      await tap(tester, _deleteLine);
      expect(find.text('Dòng Nước suối đã được xoá'), findsOneWidget);
      permissions.remove('money.view');
      await hideAndResume(tester);
      expect(find.textContaining('0 đ'), findsNothing);
    });

    testWidgets('mất quyền khi đang gõ: gỡ hộp', (tester) async {
      await openDelete(tester);
      permissions.remove('booking_service.manage');
      await hideAndResume(tester);
      expect(_dialog, findsNothing);
      expect(button(_deleteLine), findsNothing);
    });
  });

  testWidgets('360 dp, chữ 200%: không tràn, vẫn bấm được', (tester) async {
    await tester.runAsync(loadRealFonts);
    lines = [line(4, 1, quantity: 3)];
    await open(tester, small: true);
    await tester.scrollUntilVisible(
      find.byTooltip('Thêm Nước suối'),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await more(tester, 'Nước suối');
    await tap(tester, _review);
    await tap(tester, _merge);
    await tap(tester, _write);
    expect(live(), [('Nước suối', 4)]);
    await tester.scrollUntilVisible(
      button(_deleteLine),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tap(tester, _deleteLine);
    expect(_dialog, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
