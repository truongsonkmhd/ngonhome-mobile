import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/core/ui/auto_refresh_binding.dart';
import 'package:ngonhome_mobile/core/ui/stamp_field.dart';
import 'package:ngonhome_mobile/features/orders/data/booking_repository.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/edit_order_page.dart';
import 'package:ngonhome_mobile/features/orders/ui/order_detail_page.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search_repository.dart';
import 'package:ngonhome_mobile/features/services/data/service_repository.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';
import 'order_test_support.dart';

const _path = '/api/orders/1';
const _pricePath = '/api/price-quote';
const _roomPath = '/api/availability';
const _edit = 'Sửa đơn';
const _review = 'Xem lại';
const _save = 'Lưu thay đổi';

final _dialog = find.byType(AlertDialog);

DateTime _at(int day, int hour) =>
    vietnamInstant(DateTime.utc(2026, 12, day), hour, 0);

/// F014c: sửa đơn, đổi phòng, gia hạn.
///
/// Đơn mẫu: phòng 301 (id 10), nhận 14:00 24/12, trả 12:00 25/12, 2 khách, giá
/// hệ thống 950.000, chốt tay 900.000, dịch vụ 100.000, đã thu 700.000.
void main() {
  late FakeServer server;
  late Map<String, Object?> order;
  late List<String> permissions;
  late int? price;
  late List<Map<String, Object?>> rooms;
  late List<int> opened;

  /// Null thì máy chủ ghi thật vào [order].
  http.Response? Function(Map<String, Object?> body)? onSave;

  Map<String, Object?> room(int id, String code, {int facility = 1}) => {
    'roomId': id,
    'roomCode': code,
    'facilityId': facility,
    'facilityName': 'Cơ sở Mẫu $facility',
    'roomTypeName': 'Loại Mẫu',
    'standardCapacity': 2,
    'housekeepingStatus': 'CLEAN',
    'quotedPrice': 1,
  };

  setUp(() {
    order = {
      ...detailJson(1),
      'status': 'NEW',
      'version': 7,
      'checkInAt': '2026-12-24T07:00:00Z',
      'checkOutAt': '2026-12-25T05:00:00Z',
      'nextOrder': null,
    };
    permissions = [
      'booking.view',
      'booking.update',
      'money.view',
      'guest.contact_view',
      'booking.override_price',
    ];
    price = 1500000;
    rooms = [room(11, '302'), room(12, '401', facility: 2)];
    opened = [];
    onSave = null;
  });

  void apply(Map<String, Object?> body) {
    const direct = {
      'roomId': 'roomId',
      'checkInAt': 'checkInAt',
      'checkOutAt': 'checkOutAt',
      'guestCount': 'guestCount',
      'bookingSourceId': 'bookingSourceId',
      'guestName': 'guestName',
      'phone': 'customerPhone',
      'note': 'note',
    };
    for (final MapEntry(:key, :value) in body.entries) {
      if (direct[key] case final name?) order[name] = value;
    }
    if (body['roomCharge'] case final int charge) {
      final money = order['money']! as Map<String, Object?>;
      order['money'] = {
        ...money,
        'roomCharge': charge,
        'orderTotal': charge + 100000,
        'balance': charge + 100000 - (money['paid']! as int),
      };
    }
    order['version'] = (order['version']! as int) + 1;
  }

  Future<void> openDetail(WidgetTester tester) async {
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    server.routes[_path] = (r) {
      if (r.method == 'GET') {
        return jsonResponse({
          ...order,
          if (!permissions.contains('guest.contact_view'))
            'customerPhone': null,
          if (!permissions.contains('money.view')) 'money': null,
        });
      }
      final body = bodyOf(r);
      final special = onSave?.call(body);
      if (special != null) return special;
      if (body['version'] != order['version']) {
        return errorResponse(409, 'VERSION_CONFLICT', 'Đã có bản mới mẫu.');
      }
      apply(body);
      return jsonResponse(order);
    };
    server.routes[_pricePath] = (r) => price == null
        ? errorResponse(422, 'INVALID', 'Chưa có bảng giá mẫu.')
        : jsonResponse({
            'roomId': int.parse(r.url.queryParameters['roomId']!),
            'price': price,
            'warnings': <String>[],
          });
    server.routes[_roomPath] = (_) => jsonResponse({'rooms': rooms});
    server.routes['/api/booking-sources'] = (_) => jsonResponse({
      'items': [
        for (final (id, name) in [(2, 'Nguồn Mẫu'), (3, 'Nguồn B')])
          {'id': id, 'name': name, 'active': true},
      ],
    });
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
          now: () => morning,
          edit: (
            bookings: HttpBookingRepository(server.api),
            rooms: HttpRoomSearchRepository(server.api),
            services: HttpServiceRepository(server.api),
            payments: null,
            openOrder: (_, code) => opened.add(code),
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
  Finder field(String label) => find.widgetWithText(TextField, label);
  Finder inDialog(String text) =>
      find.descendant(of: _dialog, matching: find.textContaining(text));
  final page = find.byType(EditOrderPage);
  Finder onPage(String text) =>
      find.descendant(of: page, matching: find.textContaining(text));

  bool enabled(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).enabled;

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(button(label));
    await tester.pumpAndSettle();
    await tester.tap(button(label));
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await openDetail(tester);
    await tap(tester, _edit);
    expect(page, findsOneWidget);
  }

  Future<void> type(WidgetTester tester, String label, String text) async {
    await tester.ensureVisible(field(label));
    await tester.enterText(field(label), text);
    await tester.pumpAndSettle();
  }

  Future<void> setTime(WidgetTester tester, String label, DateTime at) async {
    tester
        .widget<StampField>(
          find.byWidgetPredicate((w) => w is StampField && w.label == label),
        )
        .onPicked(at);
    await tester.pumpAndSettle();
  }

  Future<void> pickRoom(WidgetTester tester, String name) async {
    final box = find.byType(DropdownButton<int>).first;
    await tester.ensureVisible(box);
    await tester.pumpAndSettle();
    await tester.tap(box);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining(name).last);
    await tester.pumpAndSettle();
  }

  String charge(WidgetTester tester) =>
      tester.widget<TextField>(field('Tiền phòng')).controller!.text;

  List<http.Request> patches() => [
    for (final r in server.to(_path))
      if (r.method == 'PATCH') r,
  ];
  List<Map<String, Object?>> sent() => [for (final r in patches()) bodyOf(r)];

  Future<void> save(WidgetTester tester) async {
    await tap(tester, _review);
    expect(_dialog, findsOneWidget);
    await tap(tester, _save);
  }

  void reopen(WidgetTester tester) {
    sendToBackground(tester);
    bringToFront(tester);
  }

  group('Nút', () {
    for (final (status, shown) in [
      ('NEW', true),
      ('IN_STAY', true),
      ('COMPLETED', false),
      ('CANCELLED', false),
      ('NO_SHOW', false),
    ]) {
      testWidgets('$status: ${shown ? 'có' : 'không'}', (tester) async {
        order['status'] = status;
        await openDetail(tester);
        expect(button(_edit), shown ? findsOneWidget : findsNothing);
      });
    }

    testWidgets('thiếu booking.update thì không có', (tester) async {
      permissions.remove('booking.update');
      await openDetail(tester);
      expect(button(_edit), findsNothing);
    });

    testWidgets('đơn vừa bị huỷ: không mở màn sửa', (tester) async {
      await openDetail(tester);
      order['status'] = 'CANCELLED';
      await tap(tester, _edit);
      expect(page, findsNothing);
      expect(find.textContaining('Đơn vừa thay đổi'), findsOneWidget);
    });
  });

  group('Chỉ gửi trường đã đổi', () {
    testWidgets('không đổi gì: không gửi, về luôn không hỏi', (tester) async {
      await open(tester);
      await tap(tester, _review);
      expect(onPage('Chưa có gì thay đổi'), findsOneWidget);
      expect(_dialog, findsNothing);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(sent(), isEmpty);
    });

    testWidgets('sửa tên đơn chốt tay: thân chỉ có tên, tiền và lý do giữ '
        'nguyên, không hỏi giá', (tester) async {
      var refreshed = 0;
      void count() => refreshed++;
      orderWrites.addListener(count);
      addTearDown(() => orderWrites.removeListener(count));
      await open(tester);
      await type(tester, 'Tên khách', ' Khách Mới ');
      await tap(tester, _review);
      expect(inDialog('Tên khách Khách Mẫu 1 → Khách Mới'), findsOneWidget);
      expect(inDialog('Tiền phòng giữ nguyên 900.000 đ'), findsOneWidget);
      expect(inDialog('Còn lại sau khi lưu 300.000 đ'), findsOneWidget);
      expect(inDialog('Giờ'), findsNothing);
      expect(inDialog('Ghi chú'), findsNothing);
      await tap(tester, _save);
      expect(sent(), [
        {'version': 7, 'guestName': 'Khách Mới'},
      ]);
      expect(patches().single.headers['Idempotency-Key'], isNotEmpty);
      expect(server.to(_pricePath), isEmpty);
      expect(refreshed, 1);
      expect(page, findsNothing);
      expect(find.text('Đã lưu thay đổi của đơn 1'), findsOneWidget);
      expect(find.text('Khách Mới'), findsOneWidget);
    });

    testWidgets('điện thoại, nguồn, ghi chú', (tester) async {
      await open(tester);
      await type(tester, 'Số điện thoại', '000 000 0111');
      await type(tester, 'Ghi chú', 'Ghi chú khác');
      await tester.ensureVisible(find.byType(DropdownButton<int>));
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nguồn B').last);
      await tester.pumpAndSettle();
      await tap(tester, _review);
      expect(inDialog('0900000000 → 000 000 0111'), findsOneWidget);
      expect(inDialog('hồ sơ khách của số mới'), findsOneWidget);
      expect(inDialog('Nguồn Nguồn Mẫu → Nguồn B'), findsOneWidget);
      expect(inDialog('Ghi chú cũ: Ghi chú mẫu'), findsOneWidget);
      expect(inDialog('Ghi chú mới: Ghi chú khác'), findsOneWidget);
      await tap(tester, _save);
      expect(sent(), [
        {
          'version': 7,
          'bookingSourceId': 3,
          'phone': '000 000 0111',
          'note': 'Ghi chú khác',
        },
      ]);
    });

    testWidgets('xoá ghi chú gửi chuỗi rỗng', (tester) async {
      await open(tester);
      await type(tester, 'Ghi chú', '  ');
      await tap(tester, _review);
      expect(inDialog('Ghi chú sẽ bị xoá'), findsOneWidget);
      await tap(tester, _save);
      expect(sent(), [
        {'version': 7, 'note': ''},
      ]);
    });

    testWidgets('số điện thoại máy chủ không nhận: báo, không gửi', (
      tester,
    ) async {
      await open(tester);
      for (final phone in ['0900 000', '+1 415 000 0000', '---']) {
        await type(tester, 'Số điện thoại', phone);
        await tap(tester, _review);
        expect(onPage('phải có 8 đến 15 chữ số'), findsOneWidget);
        expect(_dialog, findsNothing);
      }
    });

    testWidgets('xoá trống số điện thoại: báo, không gửi', (tester) async {
      await open(tester);
      await type(tester, 'Số điện thoại', '');
      await tap(tester, _review);
      expect(onPage('không bỏ trống được'), findsOneWidget);
      expect(_dialog, findsNothing);
    });

    testWidgets('chọn lại đúng giờ cũ: như chưa đổi', (tester) async {
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 15));
      expect(charge(tester), '1.500.000');
      await setTime(tester, 'Giờ trả', _at(25, 12));
      expect(charge(tester), '900.000');
      expect(onPage('Giá cũ'), findsNothing);
      await type(tester, 'Ghi chú', 'Khác');
      await save(tester);
      expect(sent().single.keys, ['version', 'note']);
    });
  });

  group('Tiền', () {
    testWidgets('gia hạn đơn chốt tay: thấy giá cũ, giá mới ở form và hộp; '
        'gửi đúng số đã thấy', (tester) async {
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      for (final text in [
        'Giá cũ của đơn 900.000 đ',
        'Giá chốt tay, lý do: Lý do giá mẫu',
        'Giá mới của hệ thống 1.500.000 đ',
        'không tự mang sang',
        'Còn lại sau khi lưu 900.000 đ',
      ]) {
        expect(onPage(text), findsOneWidget, reason: text);
      }
      await tap(tester, _review);
      for (final text in [
        'Giờ trả 12:00 25/12/2026 → 18:00 25/12/2026',
        'Tiền phòng 900.000 đ → 1.500.000 đ',
        'Giá cũ là giá chốt tay (Lý do giá mẫu)',
        'Còn lại sau khi lưu 900.000 đ',
      ]) {
        expect(inDialog(text), findsOneWidget, reason: text);
      }
      await tap(tester, _save);
      expect(sent(), [
        {
          'version': 7,
          'checkOutAt': '2026-12-25T11:00:00.000Z',
          'roomCharge': 1500000,
        },
      ]);
    });

    testWidgets('gõ lại giá cũ: phải có lý do', (tester) async {
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      await type(tester, 'Tiền phòng', '900000');
      await tap(tester, _review);
      expect(onPage('hãy ghi lý do'), findsOneWidget);
      expect(_dialog, findsNothing);
      await type(tester, 'Lý do chốt giá', 'Đã hứa khách');
      await tap(tester, _review);
      expect(inDialog('Tiền phòng giữ nguyên 900.000 đ'), findsOneWidget);
      expect(inDialog('giá hệ thống 1.500.000 đ'), findsOneWidget);
      expect(inDialog('sẽ thay bằng giá hệ thống'), findsNothing);
      await tap(tester, _save);
      expect(sent().single['roomCharge'], 900000);
      expect(sent().single['priceOverrideReason'], 'Đã hứa khách');
    });

    testWidgets('thiếu quyền chốt giá: chỉ đọc, đúng giá mới, nói rõ mất giá '
        'cũ', (tester) async {
      permissions.remove('booking.override_price');
      await open(tester);
      expect(field('Tiền phòng'), findsNothing);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      expect(onPage('mất giá đã chốt tay'), findsOneWidget);
      await save(tester);
      expect(sent().single['roomCharge'], 1500000);
      expect(sent().single.containsKey('priceOverrideReason'), isFalse);
    });

    testWidgets('chỉ sửa tiền: về giá hệ thống thì không cần lý do', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Tiền phòng', '950000');
      expect(field('Lý do chốt giá'), findsNothing);
      await tap(tester, _review);
      expect(inDialog('sẽ thay bằng giá hệ thống'), findsOneWidget);
      await tap(tester, _save);
      expect(sent(), [
        {'version': 7, 'roomCharge': 950000},
      ]);
      expect(server.to(_pricePath), isEmpty);
    });

    testWidgets('giá mới thấp hơn đã thu: nói khách trả thừa, không số âm', (
      tester,
    ) async {
      price = 400000;
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 8));
      expect(onPage('Khách trả thừa 200.000 đ'), findsOneWidget);
      await tap(tester, _review);
      expect(inDialog('Khách trả thừa 200.000 đ, phải hoàn'), findsOneWidget);
      expect(find.textContaining('-200'), findsNothing);
      await tap(tester, _save);
      expect(sent().single['roomCharge'], 400000);
      expect(find.text('Phải hoàn khách'), findsOneWidget);
    });

    testWidgets('giá đổi giữa lúc xem và lúc bấm: dừng, không gửi số khác', (
      tester,
    ) async {
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      price = 1600000;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('Giá hệ thống vừa thay đổi'), findsOneWidget);
      expect(charge(tester), '1.600.000');
      await save(tester);
      expect(sent().single['roomCharge'], 1600000);
    });

    testWidgets('chưa có bảng giá: có quyền thì gõ, không thì khoá', (
      tester,
    ) async {
      price = null;
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      expect(onPage('chưa có giá hệ thống'), findsOneWidget);
      expect(charge(tester), '');
      await tap(tester, _review);
      expect(onPage('Hãy nhập tiền phòng'), findsOneWidget);
      await type(tester, 'Tiền phòng', '800000');
      await save(tester);
      expect(sent().single['roomCharge'], 800000);
    });

    testWidgets('chưa có bảng giá, thiếu quyền: không bấm được', (
      tester,
    ) async {
      price = null;
      permissions.remove('booking.override_price');
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      expect(onPage('Nhờ người được chốt giá'), findsWidgets);
      expect(enabled(tester, _review), isFalse);
    });

    testWidgets('đổi giờ liên tục, giá về ngược thứ tự: lấy giá của giờ sau '
        'cùng', (tester) async {
      await open(tester);
      final waits = <Completer<http.Response>>[];
      server.routes[_pricePath] = (r) {
        waits.add(Completer());
        return waits.last.future;
      };
      http.Response reply(int p) =>
          jsonResponse({'roomId': 10, 'price': p, 'warnings': <String>[]});
      await setTime(tester, 'Giờ trả', _at(25, 18));
      expect(enabled(tester, _review), isFalse);
      await setTime(tester, 'Giờ trả', _at(25, 20));
      waits[1].complete(reply(2000000));
      await tester.pumpAndSettle();
      waits[0].complete(reply(1800000));
      await tester.pumpAndSettle();
      expect(charge(tester), '2.000.000');
      // Về giờ cũ khi giá còn đang tính
      await setTime(tester, 'Giờ trả', _at(25, 21));
      await setTime(tester, 'Giờ trả', _at(25, 12));
      waits[2].complete(reply(2100000));
      await tester.pumpAndSettle();
      expect(charge(tester), '900.000');
      expect(enabled(tester, _review), isTrue);
    });
  });

  group('Phòng và giờ', () {
    testWidgets('đổi phòng đơn đang lưu trú: gửi phòng và tiền, nhắc chuyển '
        'khách', (tester) async {
      order['status'] = 'IN_STAY';
      await open(tester);
      expect(server.to(_roomPath), isEmpty);
      await tap(tester, 'Đổi phòng');
      await pickRoom(tester, '302');
      await tap(tester, _review);
      expect(inDialog('Phòng 301 → 302, Cơ sở Mẫu 1'), findsOneWidget);
      expect(inDialog('phải chuyển khách'), findsOneWidget);
      await tap(tester, _save);
      expect(sent(), [
        {'version': 7, 'roomId': 11, 'roomCharge': 1500000},
      ]);
      expect(server.to(_pricePath).last.url.queryParameters['roomId'], '11');
    });

    testWidgets('đổi giờ mà phòng đã chọn hết trống: bỏ chọn, nói rõ', (
      tester,
    ) async {
      await open(tester);
      await tap(tester, 'Đổi phòng');
      await pickRoom(tester, '302');
      rooms.removeAt(0);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      expect(onPage('Phòng 302 không còn trống'), findsOneWidget);
      expect(onPage('Giữ phòng 301'), findsOneWidget);
      await save(tester);
      expect(sent().single.containsKey('roomId'), isFalse);
      expect(server.to(_pricePath).last.url.queryParameters['roomId'], '10');
    });

    testWidgets('đổi khách rồi đổi lại khi phòng còn đang tìm: vẫn có danh '
        'sách', (tester) async {
      await open(tester);
      await tap(tester, 'Đổi phòng');
      final normal = server.routes[_roomPath]!;
      final late = Completer<void>();
      server.routes[_roomPath] = (r) async {
        await late.future;
        return normal(r);
      };
      await tester.tap(find.byTooltip('Thêm khách'));
      await tester.pump();
      await tester.tap(find.byTooltip('Bớt khách'));
      await tester.pump();
      late.complete();
      await tester.pumpAndSettle();
      expect(onPage('Đang tìm phòng trống'), findsNothing);
      await pickRoom(tester, '302');
      expect(enabled(tester, _review), isTrue);
    });

    testWidgets('giờ trả trước giờ nhận: báo ngay, không hỏi giá', (
      tester,
    ) async {
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(24, 10));
      expect(onPage('Giờ trả phải sau giờ nhận'), findsOneWidget);
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(server.to(_pricePath), isEmpty);
    });

    testWidgets('gia hạn đè đơn sau: nhắc trên form; máy chủ từ chối thì mở '
        'được đơn kia', (tester) async {
      order['nextOrder'] = {'code': 77, 'checkInAt': '2026-12-25T07:00:00Z'};
      onSave = (_) => jsonResponse({
        'code': 'ORDER_OVERLAP',
        'message': 'Phòng 301 đã có đơn mẫu.',
        'details': {'orderCode': 77},
      }, status: 409);
      await open(tester);
      await setTime(tester, 'Giờ trả', _at(25, 18));
      expect(onPage('đè lên đơn 77'), findsOneWidget);
      await save(tester);
      expect(inDialog('Phòng 301 đã có đơn mẫu.'), findsOneWidget);
      await tap(tester, 'Mở đơn 77');
      expect(opened, [77]);
      expect(page, findsOneWidget);
    });
  });

  group('Phòng chưa xếp', () {
    setUp(() {
      order['unassigned'] = true;
      rooms.insert(0, room(10, '301'));
    });

    testWidgets('về phòng cũ: chỉ gửi phòng, giữ tiền', (tester) async {
      permissions.add('stay.check_in');
      await openDetail(tester);
      expect(find.textContaining('Bấm Sửa đơn để xếp phòng'), findsOneWidget);
      await tap(tester, _edit);
      expect(find.byType(StampField), findsNothing);
      await pickRoom(tester, '301');
      await save(tester);
      expect(sent(), [
        {'version': 7, 'roomId': 10},
      ]);
      expect(server.to(_pricePath), isEmpty);
    });

    testWidgets('sang phòng khác có giá: tính giá mới', (tester) async {
      await open(tester);
      await pickRoom(tester, '302');
      await save(tester);
      expect(sent(), [
        {'version': 7, 'roomId': 11, 'roomCharge': 1500000},
      ]);
    });

    testWidgets('sang phòng chưa có giá, thiếu quyền chốt giá: giữ tiền', (
      tester,
    ) async {
      price = null;
      permissions.remove('booking.override_price');
      await open(tester);
      await pickRoom(tester, '302');
      await tap(tester, _review);
      expect(inDialog('Tiền phòng giữ nguyên 900.000 đ'), findsOneWidget);
      expect(inDialog('sẽ thay bằng giá hệ thống'), findsNothing);
      await tap(tester, _save);
      expect(sent(), [
        {'version': 7, 'roomId': 11, 'roomCharge': 900000},
      ]);
    });
  });

  group('Quyền', () {
    testWidgets('thiếu xem tiền, xem liên hệ: không hiện, không gửi', (
      tester,
    ) async {
      permissions = ['booking.view', 'booking.update'];
      await open(tester);
      expect(field('Số điện thoại'), findsNothing);
      expect(field('Tiền phòng'), findsNothing);
      expect(find.byType(StampField), findsNothing);
      expect(button('Đổi phòng'), findsNothing);
      expect(find.textContaining(RegExp(r'\d đ')), findsNothing);
      await type(tester, 'Ghi chú', 'Khác');
      await tap(tester, _review);
      expect(inDialog('Tiền'), findsNothing);
      expect(inDialog('Còn lại'), findsNothing);
      await tap(tester, _save);
      expect(sent(), [
        {'version': 7, 'note': 'Khác'},
      ]);
      expect(server.to(_pricePath), isEmpty);
      expect(server.to(_roomPath), isEmpty);
    });

    testWidgets('mất quyền xem tiền, liên hệ khi hộp đang mở: gỡ hộp, bỏ phần '
        'không được xem, giữ ghi chú', (tester) async {
      await open(tester);
      await type(tester, 'Ghi chú', 'Khác');
      await type(tester, 'Số điện thoại', '000 000 0111');
      await setTime(tester, 'Giờ trả', _at(25, 18));
      await tap(tester, _review);
      permissions = ['booking.view', 'booking.update'];
      reopen(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('900.000'), findsNothing);
      expect(find.textContaining('000 000 0111'), findsNothing);
      await save(tester);
      expect(sent(), [
        {'version': 7, 'note': 'Khác'},
      ]);
    });

    testWidgets('được thêm quyền xem liên hệ: hiện số của đơn', (tester) async {
      permissions.remove('guest.contact_view');
      await open(tester);
      permissions.add('guest.contact_view');
      reopen(tester);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, '0900000000'), findsOneWidget);
      await tap(tester, _review);
      expect(onPage('Chưa có gì thay đổi'), findsOneWidget);
    });

    testWidgets('không còn được đọc đơn: gỡ form, không để lại thông tin', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Ghi chú', 'Khác');
      await tap(tester, _review);
      server.routes[_path] = (_) => errorResponse(403, 'FORBIDDEN');
      reopen(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(onPage('Không sửa được đơn này nữa'), findsOneWidget);
      expect(onPage('900.000'), findsNothing);
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('mất quyền sửa: không còn form', (tester) async {
      await open(tester);
      permissions.remove('booking.update');
      reopen(tester);
      await tester.pumpAndSettle();
      expect(onPage('Không sửa được đơn này nữa'), findsOneWidget);
      expect(button(_review), findsNothing);
    });
  });

  group('Hai người cùng sửa', () {
    testWidgets('bản mới trước khi xem lại: ô chưa đụng theo bản mới, ô đã '
        'đổi giữ nguyên', (tester) async {
      await open(tester);
      await type(tester, 'Tên khách', 'Khách Mới');
      order['note'] = 'Ghi chú người khác';
      order['version'] = 8;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('vừa được sửa ở nơi khác'), findsOneWidget);
      expect(onPage('Ghi chú người khác'), findsOneWidget);
      await save(tester);
      expect(sent(), [
        {'version': 8, 'guestName': 'Khách Mới'},
      ]);
      expect(order['note'], 'Ghi chú người khác');
    });

    testWidgets('bản mới lúc gửi: từ chối, tải lại, gửi lại bằng khoá mới', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Tên khách', 'Khách Mới');
      await tap(tester, _review);
      order['version'] = 8;
      await tap(tester, _save);
      expect(inDialog('Đơn vừa được sửa ở nơi khác'), findsOneWidget);
      expect(button('Gửi lại'), findsNothing);
      await tap(tester, 'Đóng');
      expect(onPage('vừa được sửa ở nơi khác'), findsOneWidget);
      await save(tester);
      expect([for (final b in sent()) b['version']], [7, 8]);
      expect({
        for (final r in patches()) r.headers['Idempotency-Key'],
      }, hasLength(2));
    });

    testWidgets('đơn vừa trả phòng: nói không sửa được nữa', (tester) async {
      await open(tester);
      await type(tester, 'Tên khách', 'Khách Mới');
      order['status'] = 'COMPLETED';
      order['version'] = 8;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(onPage('Không sửa được đơn này nữa'), findsOneWidget);
      expect(sent(), isEmpty);
    });
  });

  group('Chưa rõ kết quả', () {
    testWidgets('gửi lại trong hộp dùng cùng khoá, cùng thân', (tester) async {
      var first = true;
      onSave = (body) {
        if (!first) return jsonResponse(order);
        first = false;
        apply(body);
        return errorResponse(502, 'X');
      };
      await open(tester);
      await type(tester, 'Tên khách', 'Khách Mới');
      await save(tester);
      expect(inDialog('Chưa rõ máy chủ'), findsOneWidget);
      await tap(tester, 'Gửi lại');
      expect(page, findsNothing);
      expect({
        for (final r in patches()) (r.headers['Idempotency-Key'], r.body),
      }, hasLength(1));
      expect(order['version'], 8);
    });

    testWidgets(
      'đóng hộp khi máy chủ đã ghi: thấy bản mới, không gửi lần hai',
      (tester) async {
        onSave = (body) {
          apply(body);
          return errorResponse(502, 'X');
        };
        await open(tester);
        await setTime(tester, 'Giờ trả', _at(25, 18));
        await save(tester);
        await tap(tester, 'Đóng');
        expect(
          onPage('có thể là thay đổi của bạn đã được lưu'),
          findsOneWidget,
        );
        expect(onPage('Tiền phòng của đơn 1.500.000 đ'), findsOneWidget);
        await tap(tester, _review);
        expect(onPage('Chưa có gì thay đổi'), findsOneWidget);
        expect(sent(), hasLength(1));
      },
    );

    testWidgets('đóng hộp khi máy chủ chưa ghi: gửi lại đúng nội dung thì '
        'cùng khoá, đổi nội dung thì khoá mới', (tester) async {
      onSave = (_) => errorResponse(502, 'X');
      await open(tester);
      await type(tester, 'Tên khách', 'Khách Mới');
      await save(tester);
      await tap(tester, 'Đóng');
      expect(onPage('chưa rõ kết quả'), findsOneWidget);
      await save(tester);
      await tap(tester, 'Đóng');
      await type(tester, 'Tên khách', 'Khách Khác');
      onSave = null;
      await save(tester);
      final keys = [for (final r in patches()) r.headers['Idempotency-Key']];
      expect(keys[0], keys[1]);
      expect(keys[2], isNot(keys[0]));
    });
  });

  testWidgets('tự đổi chỗ ở sau khi gõ giá: nói giá đã bỏ', (tester) async {
    await open(tester);
    await type(tester, 'Tiền phòng', '1000000');
    await setTime(tester, 'Giờ trả', _at(25, 18));
    expect(charge(tester), '1.500.000');
    expect(onPage('tiền phòng bạn nhập đã bỏ'), findsOneWidget);
  });

  testWidgets('bị từ chối sau khi bản mới đã làm mất giá gõ tay: nói đã bỏ', (
    tester,
  ) async {
    await open(tester);
    await type(tester, 'Tiền phòng', '1000000');
    await type(tester, 'Lý do chốt giá', 'Lý do mẫu');
    await tap(tester, _review);
    order['guestCount'] = 3;
    order['version'] = 8;
    await tap(tester, _save);
    reopen(tester);
    await tester.pumpAndSettle();
    await tap(tester, 'Đóng');
    expect(charge(tester), '900.000');
    expect(onPage('bạn nhập không còn hợp nên đã bỏ'), findsOneWidget);
  });

  testWidgets('gửi lại bị từ chối rõ ràng: không còn nói có thể đã lưu', (
    tester,
  ) async {
    onSave = (_) => errorResponse(502, 'X');
    await open(tester);
    await type(tester, 'Tên khách', 'Khách Mới');
    await save(tester);
    await tap(tester, 'Đóng');
    await tap(tester, _review);
    order['status'] = 'COMPLETED';
    onSave = (_) => errorResponse(409, 'ORDER_CLOSED', 'Đơn đã đóng mẫu.');
    await tap(tester, _save);
    await tap(tester, 'Đóng');
    expect(onPage('Không sửa được đơn này nữa'), findsOneWidget);
    expect(onPage('có thể đã được lưu'), findsNothing);
  });

  testWidgets('403 về muộn, sau lượt đã đọc được: không khoá màn', (
    tester,
  ) async {
    await open(tester);
    final normal = server.routes[_path]!;
    final late = Completer<void>();
    // Chi tiết đơn nằm dưới cũng tải lại, nên giữ cả lượt đầu
    var firstRound = true;
    var held = 0;
    server.routes[_path] = (r) async {
      if (!firstRound) return normal(r);
      held++;
      await late.future;
      return errorResponse(403, 'FORBIDDEN');
    };
    reopen(tester);
    await tester.pumpAndSettle();
    expect(held, greaterThan(0));
    firstRound = false;
    reopen(tester);
    await tester.pumpAndSettle();
    late.complete();
    await tester.pumpAndSettle();
    expect(onPage('Không sửa được đơn này nữa'), findsNothing);
    expect(field('Tên khách'), findsOneWidget);
  });

  testWidgets('đã đổi mà bấm Back thì hỏi', (tester) async {
    await open(tester);
    await type(tester, 'Tên khách', 'Khách Mới');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Bỏ thay đổi đang nhập?'), findsOneWidget);
    await tap(tester, 'Ở lại');
    expect(page, findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(tester, 'Bỏ');
    expect(page, findsNothing);
    expect(sent(), isEmpty);
  });

  testWidgets('bấm đúp mọi nút: một màn, một hộp, một lệnh', (tester) async {
    await openDetail(tester);
    await tester.tap(button(_edit));
    await tester.tap(button(_edit));
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    await type(tester, 'Tên khách', 'Khách Mới');
    await tester.ensureVisible(button(_review));
    await tester.pumpAndSettle();
    await tester.tap(button(_review));
    await tester.tap(button(_review));
    await tester.pumpAndSettle();
    expect(_dialog, findsOneWidget);
    await tester.tap(button(_save));
    await tester.tap(button(_save));
    await tester.pumpAndSettle();
    expect(sent(), hasLength(1));
    expect(find.byType(OrderDetailPage), findsOneWidget);
  });

  group('Khổ màn', () {
    setUpAll(loadRealFonts);

    testWidgets('360 dp chữ 200%: form và hộp không cắt chữ', (tester) async {
      useSmallScreenLargeText(tester);
      await open(tester);
      await tap(tester, 'Đổi phòng');
      expectNoClippedText(tester);
      price = 400000;
      await setTime(tester, 'Giờ trả', _at(25, 18));
      await type(tester, 'Ghi chú', 'Khác');
      expectNoClippedText(tester);
      await tap(tester, _review);
      expect(_dialog, findsOneWidget);
      expectNoClippedText(tester);
    });
  });
}
