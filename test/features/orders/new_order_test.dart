import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/time/vietnam_time.dart';
import 'package:ngonhome_mobile/core/ui/auto_refresh_binding.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/orders/data/booking_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/new_order_page.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart'
    show bringToFront, morning, sendToBackground;

const _pricePath = '/api/price-quote';
const _sourcePath = '/api/booking-sources';
const _orderPath = '/api/orders';
const _review = 'Xem lại';
const _create = 'Tạo đơn';

final _dialog = find.byType(AlertDialog);

/// F014b: tạo đơn từ Tìm phòng.
void main() {
  late FakeServer server;
  late List<String> permissions;
  late int userId;
  late int? price;
  late List<Map<String, Object?>> sources;
  late List<({int code, bool created})> opened;
  late FutureOr<http.Response> Function() onCreate;

  Map<String, Object?> source(int id, String name, {bool active = true}) => {
    'id': id,
    'name': name,
    'sortOrder': id,
    'active': active,
    'version': 0,
  };

  setUp(() {
    permissions = [
      'booking.view',
      'money.view',
      'booking.create',
      'booking.override_price',
    ];
    userId = 1;
    price = 900000;
    sources = [
      source(1, 'Nguồn A'),
      source(2, 'Nguồn B'),
      source(3, 'Nguồn cũ', active: false),
    ];
    opened = [];
    onCreate = () => jsonResponse({'code': 77}, status: 201);
  });

  Future<void> open(WidgetTester tester) async {
    // Tạo trong thân test để mọi việc chạy theo đồng hồ giả
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(id: userId), 'permissions': permissions});
    server.routes[_pricePath] = (r) => price == null
        ? errorResponse(422, 'INVALID', 'Loại phòng chưa có bảng giá mẫu.')
        : jsonResponse({
            'roomId': int.parse(r.url.queryParameters['roomId']!),
            'price': price,
            'priceBeforeRounding': '$price',
            'deposit': 300000,
            'formula': <String>[],
            'warnings': <String>['Cảnh báo giá mẫu'],
          });
    server.routes[_sourcePath] = (_) => jsonResponse({'items': sources});
    server.routes[_orderPath] = (_) => onCreate();
    final done = server.signIn();
    await tester.pump();
    await done;
    await tester.pumpWidget(
      testApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => openNewOrder(
              context,
              session: server.session,
              repository: HttpBookingRepository(server.api),
              room: const AvailableRoom(
                roomId: 301,
                roomCode: '301',
                facilityId: 1,
                facilityName: 'Cơ sở Mẫu 1',
                roomTypeName: 'Loại Mẫu',
                standardCapacity: 2,
                status: HousekeepingStatus.clean,
                quotedPrice: 1,
              ),
              query: RoomSearchQuery(
                checkInAt: vietnamInstant(DateTime.utc(2026, 12, 23), 14, 0),
                checkOutAt: vietnamInstant(DateTime.utc(2026, 12, 24), 12, 0),
                guestCount: 3,
                facilityId: null,
              ),
              now: () => morning,
              onOpenOrder: (_, code, {required created}) =>
                  opened.add((code: code, created: created)),
            ),
            child: const Text('Mở form'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Mở form'));
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
    of: find.text(label),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  Finder field(String label) => find.widgetWithText(TextField, label);
  Finder inDialog(String text) =>
      find.descendant(of: _dialog, matching: find.textContaining(text));

  bool enabled(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).enabled;

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(button(label));
    await tester.pumpAndSettle();
    await tester.tap(button(label));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String label, String text) async {
    await tester.ensureVisible(field(label));
    await tester.enterText(field(label), text);
    await tester.pumpAndSettle();
  }

  Future<void> pickSource(
    WidgetTester tester, [
    String name = 'Nguồn A',
  ]) async {
    await tester.ensureVisible(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).last);
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester) async {
    await type(tester, 'Tên khách', '  Khách Mẫu  ');
    await pickSource(tester);
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
  }

  List<Map<String, Object?>> sent() => [
    for (final r in server.to(_orderPath)) bodyOf(r),
  ];
  List<String?> keys() => [
    for (final r in server.to(_orderPath)) r.headers['Idempotency-Key'],
  ];

  http.Response overlap([int? code]) => jsonResponse({
    'code': 'ORDER_OVERLAP',
    'message': 'Phòng 301 đã có đơn mẫu.',
    'details': code == null ? null : {'orderCode': code},
  }, status: 409);

  group('Gửi đi', () {
    testWidgets('đúng cái đã thấy ở bước xem lại, một khoá, mở đơn mới', (
      tester,
    ) async {
      var refreshed = 0;
      void count() => refreshed++;
      orderWrites.addListener(count);
      addTearDown(() => orderWrites.removeListener(count));

      await open(tester);
      expect(find.text('Giá hệ thống 900.000 đ'), findsOneWidget);
      expect(find.text('Cảnh báo giá mẫu'), findsOneWidget);
      await fill(tester);
      await type(tester, 'Số điện thoại', ' 000 000 0000 ');
      await type(tester, 'Ghi chú', 'Ghi chú mẫu');
      await tap(tester, _review);

      for (final text in [
        'Tạo đơn phòng 301',
        'Cơ sở Mẫu 1',
        'Giờ nhận 14:00 23/12/2026',
        'Giờ trả 12:00 24/12/2026',
        '3 khách',
        'Khách Khách Mẫu',
        'Điện thoại 000 000 0000',
        'Nguồn Nguồn A',
        'Tiền phòng 900.000 đ',
        'Ghi chú: Ghi chú mẫu',
        'chưa thu tiền',
      ]) {
        expect(inDialog(text), findsOneWidget, reason: text);
      }
      expect(sent(), isEmpty);
      await tap(tester, _create);

      expect(sent(), [
        {
          'roomId': 301,
          'checkInAt': '2026-12-23T07:00:00.000Z',
          'checkOutAt': '2026-12-24T05:00:00.000Z',
          'guestCount': 3,
          'bookingSourceId': 1,
          'guestName': 'Khách Mẫu',
          'phone': '000 000 0000',
          'roomCharge': 900000,
          'priceOverrideReason': null,
          'note': 'Ghi chú mẫu',
          'initialPayment': null,
        },
      ]);
      expect(keys().single, isNotEmpty);
      expect(opened, [(code: 77, created: true)]);
      expect(refreshed, 1);
      final quote = server.to(_pricePath).last.url.queryParameters;
      expect(quote, {
        'roomId': '301',
        'checkInAt': '2026-12-23T07:00:00.000Z',
        'checkOutAt': '2026-12-24T05:00:00.000Z',
        'guestCount': '3',
      });
    });

    testWidgets('bấm đúp Xem lại và Tạo đơn: một hộp, một lệnh', (
      tester,
    ) async {
      final reply = Completer<http.Response>();
      onCreate = () => reply.future;
      await open(tester);
      await fill(tester);
      await tester.ensureVisible(button(_review));
      await tester.pumpAndSettle();
      await tester.tap(button(_review));
      await tester.tap(button(_review));
      await tester.pumpAndSettle();
      expect(_dialog, findsOneWidget);
      await tester.tap(button(_create));
      await tester.tap(button(_create));
      await tester.pump();
      expect(sent(), hasLength(1));
      // Đang gửi thì không rời được
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_dialog, findsOneWidget);
      reply.complete(jsonResponse({'code': 77}, status: 201));
      await tester.pumpAndSettle();
      expect(sent(), hasLength(1));
      expect(opened, hasLength(1));
    });

    testWidgets('thiếu tên, nguồn, số điện thoại sai: không gửi', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Số điện thoại', 'abc');
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(find.text('Hãy nhập tên khách'), findsOneWidget);
      expect(find.text('Hãy chọn nguồn khách'), findsOneWidget);
      expect(find.textContaining('chỉ gồm chữ số'), findsOneWidget);
      await type(tester, 'Số điện thoại', '0900 000');
      expect(find.textContaining('phải có 8 đến 15 chữ số'), findsOneWidget);
      expect(sent(), isEmpty);
    });

    testWidgets('chỉ chọn được nguồn đang dùng', (tester) async {
      await open(tester);
      await tester.ensureVisible(find.byType(DropdownButton<int>));
      await tester.tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      expect(find.text('Nguồn B'), findsWidgets);
      expect(find.text('Nguồn cũ'), findsNothing);
    });
  });

  group('Giá', () {
    testWidgets('xoá lùi ngay sau dấu chấm thì xoá chữ số đứng trước', (
      tester,
    ) async {
      await open(tester);
      await type(tester, 'Tiền phòng', '1234000');
      await tester.showKeyboard(field('Tiền phòng'));
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '1.234.000',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      await tester.pump();
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '1.234000',
          selection: TextSelection.collapsed(offset: 5),
        ),
      );
      await tester.pump();
      expect(find.text('123.000'), findsOneWidget);
    });

    testWidgets('chốt tay: bắt buộc lý do, gửi giá và lý do', (tester) async {
      await open(tester);
      await fill(tester);
      expect(field('Lý do chốt giá'), findsNothing);
      await type(tester, 'Tiền phòng', '850000');
      expect(find.text('850.000'), findsOneWidget);
      await tap(tester, _review);
      expect(find.textContaining('hãy ghi lý do'), findsOneWidget);
      expect(_dialog, findsNothing);
      await type(tester, 'Lý do chốt giá', 'Khách quen');
      await tap(tester, _review);
      expect(inDialog('Tiền phòng 850.000 đ'), findsOneWidget);
      expect(inDialog('giá hệ thống 900.000 đ'), findsOneWidget);
      expect(inDialog('Khách quen'), findsOneWidget);
      await tap(tester, _create);
      expect(sent().single['roomCharge'], 850000);
      expect(sent().single['priceOverrideReason'], 'Khách quen');
    });

    testWidgets('sửa lại đúng giá hệ thống thì không gửi lý do', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await type(tester, 'Tiền phòng', '850000');
      await type(tester, 'Lý do chốt giá', 'Khách quen');
      await type(tester, 'Tiền phòng', '900000');
      await tap(tester, _review);
      expect(inDialog('Khách quen'), findsNothing);
      await tap(tester, _create);
      expect(sent().single['priceOverrideReason'], isNull);
    });

    testWidgets('không có quyền chốt giá: chỉ đọc', (tester) async {
      permissions.remove('booking.override_price');
      await open(tester);
      expect(field('Tiền phòng'), findsNothing);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(sent().single['roomCharge'], 900000);
    });

    testWidgets(
      'chưa có bảng giá: có quyền thì tự nhập, lý do không bắt buộc',
      (tester) async {
        price = null;
        await open(tester);
        expect(find.text('Chưa có giá hệ thống'), findsOneWidget);
        expect(find.text('Loại phòng chưa có bảng giá mẫu.'), findsOneWidget);
        await fill(tester);
        await tap(tester, _review);
        expect(find.text('Hãy nhập tiền phòng'), findsOneWidget);
        await type(tester, 'Tiền phòng', '700000');
        await tap(tester, _review);
        expect(inDialog('chưa có giá hệ thống'), findsOneWidget);
        await tap(tester, _create);
        expect(sent().single['roomCharge'], 700000);
        expect(sent().single['priceOverrideReason'], isNull);
      },
    );

    testWidgets('chưa có bảng giá mà thiếu quyền: không tạo được', (
      tester,
    ) async {
      price = null;
      permissions.remove('booking.override_price');
      await open(tester);
      expect(find.textContaining('Nhờ người được chốt giá'), findsOneWidget);
      expect(enabled(tester, _review), isFalse);
    });

    testWidgets('giá đổi trước lúc xem lại: dừng, hiện giá mới', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      price = 950000;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(find.text('Giá hệ thống 950.000 đ'), findsOneWidget);
      expect(find.text('950.000'), findsOneWidget);
      expect(find.textContaining('vừa thay đổi'), findsOneWidget);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(sent().single['roomCharge'], 950000);
    });

    testWidgets('giá chốt tay giữ nguyên khi giá hệ thống đổi, nhưng phải '
        'xem lại', (tester) async {
      await open(tester);
      await fill(tester);
      await type(tester, 'Tiền phòng', '850000');
      await type(tester, 'Lý do chốt giá', 'Khách quen');
      price = 950000;
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(find.text('850.000'), findsOneWidget);
      expect(find.text('Giá hệ thống 950.000 đ'), findsOneWidget);
    });

    testWidgets('giá đổi khi hộp đang mở, chưa gửi: gỡ hộp', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      expect(_dialog, findsOneWidget);
      price = 950000;
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('vừa thay đổi'), findsOneWidget);
      expect(sent(), isEmpty);
    });

    testWidgets('giá về muộn bị bỏ', (tester) async {
      await open(tester);
      await fill(tester);
      final late = Completer<void>();
      final normal = server.routes[_pricePath]!;
      server.routes[_pricePath] = (r) async {
        await late.future;
        price = 100000;
        final reply = await normal(r);
        price = 950000;
        return reply;
      };
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pump();
      server.routes[_pricePath] = normal;
      price = 950000;
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      late.complete();
      await tester.pumpAndSettle();
      expect(find.text('Giá hệ thống 950.000 đ'), findsOneWidget);
      expect(find.text('950.000'), findsOneWidget);
    });

    testWidgets('không lấy lại được giá thì không mở hộp', (tester) async {
      await open(tester);
      await fill(tester);
      server.routes[_pricePath] = (_) => errorResponse(500, 'INTERNAL');
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(find.textContaining('Chưa lấy lại được giá'), findsOneWidget);
      expect(enabled(tester, _review), isFalse);
      expect(button('Thử lại'), findsOneWidget);
    });
  });

  group('Chưa rõ kết quả', () {
    setUp(() => onCreate = () => throw http.ClientException('mất mạng'));

    testWidgets('gửi lại trong hộp: cùng khoá, cùng nội dung', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      onCreate = () => jsonResponse({'code': 77}, status: 201);
      await tap(tester, 'Gửi lại');
      expect(keys(), hasLength(2));
      expect(keys().toSet(), hasLength(1));
      expect(sent().first, sent().last);
      expect(opened, [(code: 77, created: true)]);
    });

    testWidgets('đóng hộp rồi gửi lại nguyên nội dung: vẫn cùng khoá', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      await tap(tester, 'Đóng');
      expect(find.textContaining('chưa rõ kết quả'), findsOneWidget);
      onCreate = () => jsonResponse({'code': 77}, status: 201);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(keys(), hasLength(2));
      expect(keys().toSet(), hasLength(1));
    });

    testWidgets('sửa nội dung rồi gửi: khoá mới; trùng đơn thì nói có thể là '
        'đơn vừa tạo, không khẳng định, mở được đơn', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      await tap(tester, 'Đóng');
      await type(tester, 'Ghi chú', 'Thêm');
      onCreate = () => overlap(55);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(keys().toSet(), hasLength(2));
      expect(inDialog('Phòng 301 đã có đơn mẫu.'), findsOneWidget);
      expect(inDialog('có thể là đơn bạn vừa tạo'), findsOneWidget);
      expect(inDialog('của người khác'), findsOneWidget);
      await tap(tester, 'Mở đơn 55');
      expect(opened, [(code: 55, created: false)]);
      // Form còn nguyên bên dưới
      expect(find.text('Thêm'), findsOneWidget);
    });

    testWidgets('mở lại hộp rồi Sửa lại thì vẫn nhớ lần gửi chưa rõ', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      await tap(tester, 'Đóng');
      await tap(tester, _review);
      await tap(tester, 'Sửa lại');
      expect(find.textContaining('chưa rõ kết quả'), findsOneWidget);
      // 403 ở lần sau không nói gì về lần trước
      onCreate = () => errorResponse(403, 'FORBIDDEN');
      await tap(tester, _review);
      await tap(tester, _create);
      await tap(tester, 'Đóng');
      onCreate = () => jsonResponse({'code': 77}, status: 201);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(keys(), hasLength(3));
      expect(keys().toSet(), hasLength(1));
    });

    testWidgets('giá đổi trong lúc đó thì nói cả hai việc', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      price = 950000;
      await tap(tester, 'Đóng');
      expect(find.text('950.000'), findsOneWidget);
      expect(find.textContaining('Giá hệ thống vừa thay đổi'), findsOneWidget);
      expect(find.textContaining('chưa rõ kết quả'), findsOneWidget);
    });

    testWidgets('rời màn thì nhắc đơn có thể đã được tạo', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      await tap(tester, 'Đóng');
      await back(tester);
      expect(inDialog('có thể đã được tạo'), findsOneWidget);
    });
  });

  group('Máy chủ từ chối', () {
    testWidgets('trùng đơn lần đầu: câu máy chủ, không nói là đơn của mình; '
        'giữ nội dung, gửi lại bằng khoá mới', (tester) async {
      onCreate = overlap;
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(inDialog('Phòng 301 đã có đơn mẫu.'), findsOneWidget);
      expect(inDialog('bạn vừa tạo'), findsNothing);
      expect(find.textContaining('Mở đơn'), findsNothing);
      await tap(tester, 'Đóng');
      expect(find.text('  Khách Mẫu  '), findsOneWidget);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(keys().toSet(), hasLength(2));
    });

    for (final status in [403, 422]) {
      testWidgets('$status: không hiện số tiền trong câu máy chủ', (
        tester,
      ) async {
        onCreate = () => errorResponse(
          status,
          'X',
          'Giá chốt khác giá hệ thống 123.456 đồng.',
        );
        await open(tester);
        await fill(tester);
        await tap(tester, _review);
        await tap(tester, _create);
        expect(find.textContaining('123.456'), findsNothing);
        expect(inDialog('Đóng để xem lại'), findsOneWidget);
        final before = server.to(_pricePath).length;
        await tap(tester, 'Đóng');
        expect(server.to(_pricePath).length, greaterThan(before));
      });
    }

    testWidgets('nguồn vừa ngừng dùng: bỏ lựa chọn, phải chọn lại', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      sources.first['active'] = false;
      onCreate = () => errorResponse(404, 'NOT_FOUND', 'Không còn nguồn mẫu.');
      await tap(tester, _create);
      expect(inDialog('Không còn nguồn mẫu.'), findsOneWidget);
      await tap(tester, 'Đóng');
      await tap(tester, _review);
      expect(find.text('Hãy chọn nguồn khách'), findsOneWidget);
      expect(sent(), hasLength(1));
    });
  });

  group('Rời màn, đổi quyền', () {
    testWidgets('chưa nhập thì về luôn; đã nhập thì hỏi', (tester) async {
      await open(tester);
      await back(tester);
      expect(find.text('Mở form'), findsOneWidget);

      await tester.tap(find.text('Mở form'));
      await tester.pumpAndSettle();
      await type(tester, 'Tên khách', 'Khách Mẫu');
      await back(tester);
      expect(find.text('Bỏ đơn đang nhập?'), findsOneWidget);
      await tap(tester, 'Ở lại');
      expect(find.text('Khách Mẫu'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, 'Bỏ');
      expect(find.text('Mở form'), findsOneWidget);
      expect(find.byType(NewOrderPage), findsNothing);
    });

    testWidgets('mất quyền tạo đơn khi hộp đang mở: gỡ hộp, xoá thông tin '
        'khách', (tester) async {
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      permissions.remove('booking.create');
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('chưa được tạo đơn'), findsOneWidget);
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      permissions.add('booking.create');
      final done = server.session.reloadPermissions();
      await tester.pumpAndSettle();
      await done;
      await tester.pumpAndSettle();
      expect(find.textContaining('Khách Mẫu'), findsNothing);
      expect(find.textContaining('900.000'), findsWidgets);
    });

    testWidgets('được cấp lại quyền thì trở lại app là dùng tiếp', (
      tester,
    ) async {
      permissions.remove('booking.create');
      await open(tester);
      expect(find.textContaining('chưa được tạo đơn'), findsOneWidget);
      permissions.add('booking.create');
      sendToBackground(tester);
      bringToFront(tester);
      await tester.pumpAndSettle();
      expect(find.text('Giá hệ thống 900.000 đ'), findsOneWidget);
    });

    testWidgets('mất quyền chốt giá: về giá hệ thống, phải xem lại', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      await type(tester, 'Tiền phòng', '850000');
      await type(tester, 'Lý do chốt giá', 'Khách quen');
      permissions.remove('booking.override_price');
      await tap(tester, _review);
      expect(_dialog, findsNothing);
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
      await tap(tester, _review);
      await tap(tester, _create);
      expect(sent().single['roomCharge'], 900000);
      expect(sent().single['priceOverrideReason'], isNull);
    });

    testWidgets('bấm Back khi đang đăng xuất thì không hỏi', (tester) async {
      await open(tester);
      await fill(tester);
      final wait = Completer<http.Response>();
      server.routes[FakeServer.logout] = (_) => wait.future;
      await tester.tap(find.byTooltip('Tài khoản'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đăng xuất'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Đang đăng xuất…'), findsOneWidget);
      expect(_dialog, findsNothing);
      wait.complete(http.Response('', 204));
      await tester.pumpAndSettle();
    });

    testWidgets('đăng xuất trong lúc kiểm lại giá: không mở hộp', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      final normal = server.routes[_pricePath]!;
      final late = Completer<void>();
      final out = Completer<http.Response>();
      server.routes[_pricePath] = (r) async {
        await late.future;
        return normal(r);
      };
      server.routes[FakeServer.logout] = (_) => out.future;
      await tester.ensureVisible(button(_review));
      await tester.pumpAndSettle();
      await tester.tap(button(_review));
      await tester.pump();
      await tester.tap(find.byTooltip('Tài khoản'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Đăng xuất'));
      await tester.pump(const Duration(milliseconds: 500));
      late.complete();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Đang đăng xuất…'), findsOneWidget);
      expect(_dialog, findsNothing);
      out.complete(http.Response('', 204));
      await tester.pumpAndSettle();
    });

    testWidgets('đơn tạo xong sau khi hộp bị gỡ: báo đã tạo, mở được', (
      tester,
    ) async {
      final reply = Completer<http.Response>();
      onCreate = () => reply.future;
      await open(tester);
      await fill(tester);
      await tap(tester, _review);
      await tester.tap(button(_create));
      await tester.pump();
      permissions.remove('booking.override_price');
      final done = server.session.reloadPermissions();
      await tester.pumpAndSettle();
      await done;
      await tester.pumpAndSettle();
      expect(_dialog, findsNothing);
      expect(find.textContaining('chưa rõ kết quả'), findsOneWidget);
      reply.complete(jsonResponse({'code': 77}, status: 201));
      await tester.pumpAndSettle();
      expect(find.text('Đã tạo đơn 77'), findsOneWidget);
      expect(button(_review), findsNothing);
      await tap(tester, 'Mở đơn');
      expect(opened, [(code: 77, created: true)]);
    });

    testWidgets('đổi người: không còn thông tin khách của người trước', (
      tester,
    ) async {
      await open(tester);
      await fill(tester);
      userId = 2;
      final out = server.session.logout();
      await tester.pumpAndSettle();
      await out;
      final login = server.signIn();
      await tester.pumpAndSettle();
      await login;
      await tester.pumpAndSettle();
      expect(find.textContaining('Khách Mẫu'), findsNothing);
    });
  });

  group('Khổ màn', () {
    setUpAll(loadRealFonts);

    testWidgets('360 dp chữ 200%: form báo lỗi và hộp xem lại không cắt chữ', (
      tester,
    ) async {
      useSmallScreenLargeText(tester);
      sources.first['name'] = 'Nguồn A';
      await open(tester);
      await type(tester, 'Tiền phòng', '850000');
      await tap(tester, _review);
      expectNoClippedText(tester);
      await fill(tester);
      await type(tester, 'Lý do chốt giá', 'Khách quen');
      await tap(tester, _review);
      expect(_dialog, findsOneWidget);
      expectNoClippedText(tester);
    });

    testWidgets('màn ngang, bàn phím mở: không tràn', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(640, 360);
      tester.view.viewInsets = const FakeViewPadding(bottom: 200);
      addTearDown(tester.view.reset);
      await open(tester);
      await type(tester, 'Tên khách', 'Khách Mẫu');
      await tester.ensureVisible(button(_review));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
