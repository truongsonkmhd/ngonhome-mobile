// QA F004: báo giá, gợi ý 2 căn, ảnh phòng. Chạy cả app thật với máy chủ giả
// đúng luật báo giá. Ngân hàng, số tài khoản, tên tài khoản đều là giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'qa_app.dart';
import 'qa_server.dart';

const _suggestPath = '/api/room-suggestions';
const _quotePath = '/api/quote-message';
const _forbidden = 'Bạn không có quyền thực hiện thao tác này.';
const _receptionist = {permShort, permBooking, permMoney};
const _noMoney = {permShort, permBooking};

final _searchBar = find.widgetWithText(AppBar, 'Tìm phòng');
final _searchButton = find.widgetWithText(FilledButton, 'Tìm phòng trống');
final _emptyFields = find.text('Chọn ngày và giờ');
final _suggest = find.text('Gợi ý 2 căn để gửi khách');
final _sheet = find.byType(BottomSheet);
final _copy = find.text('Sao chép tin');
final _copied = find.text('Đã sao chép tin');
final _copyQr = find.text('Sao chép chuỗi VietQR');
final _updating = find.text('Đang cập nhật');
final _payFull = find.byType(Switch);

/// Chữ chỉ có trong tin báo giá.
const _dayAccount = '0000000001';
const _eveningAccount = '0000000002';

/// Ảnh PNG một điểm, thêm đuôi để mỗi ảnh một nội dung.
Uint8List _png(int n) => Uint8List.fromList([
  ...base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhg'
    'GAWjR9awAAAABJRU5ErkJggg==',
  ),
  n,
]);

String _photoId(int n) => '00000000-0000-4000-8000-00000000000$n';

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// Máy chủ đang ở 16:50, ca sáng chiều. Gợi ý là 302 rồi 501.
QaServer _server({
  Set<String> permissions = _receptionist,
  List<QaUser> others = const [],
}) => QaServer(users: [_user(1, permissions), ...others])
  ..wallClock = (() => _day('16:50'))
  ..banks = [
    QaBank(
      1,
      'CK giả ca ngày',
      accountName: 'TAI KHOAN GIA CA NGAY',
      bin: '000001',
      accountNumber: _dayAccount,
      shift: 'MORNING_AFTERNOON',
    ),
    QaBank(
      2,
      'CK giả ca tối',
      accountName: 'TAI KHOAN GIA CA TOI',
      bin: '000002',
      accountNumber: _eveningAccount,
      shift: 'EVENING',
    ),
  ]
  ..photos.addAll({for (var i = 1; i <= 5; i++) _photoId(i): _png(i)})
  ..rooms = [
    QaRoom(11, '301', 'DIRTY', price: 731000),
    QaRoom(
      12,
      '302',
      'CLEAN',
      price: 842000,
      photoIds: [_photoId(1), _photoId(2), _photoId(3)],
    ),
    QaRoom(
      21,
      '501',
      'CLEAN',
      facilityId: 2,
      price: 953000,
      photoIds: [_photoId(4), _photoId(5)],
    ),
    QaRoom(22, '502', 'DIRTY', facilityId: 2),
  ];

/// Giờ Việt Nam [time] của một ngày cố định.
DateTime _day(String time) => DateTime.parse('2026-12-23T$time:00+07:00');

/// Giờ Việt Nam [time] của hôm nay cộng [addDays].
DateTime _at(String time, [int addDays = 0]) =>
    DateTime.parse('${todayInVietnam(addDays)}T$time:00+07:00');

String _shownDay(int addDays) =>
    todayInVietnam(addDays).split('-').reversed.join('/');

/// Tin của phòng 302, 2 khách, 14:00 hôm nay tới 12:00 hôm sau, viết tay theo
/// GuestMessageService.
String _text302({
  required String amount,
  String bank = 'Ngân hàng 000001 $_dayAccount (TAI KHOAN GIA CA NGAY)',
}) {
  final [_, month, day] = todayInVietnam().split('-');
  return 'NGON HOME báo giá\n'
      'Phòng 302 (Loại mẫu), Cơ sở Mẫu Một\n'
      'Nhận 14:00 ${_shownDay(0)}, trả 12:00 ${_shownDay(1)} (22 giờ), '
      '2 người\n'
      'Giá: 842.000 đ\n'
      'Cọc giữ phòng: 421.000 đ\n'
      'Chuyển khoản: $bank\n'
      'Số tiền: $amount, nội dung: NGON 302 $day$month\n'
      'Bạn xác nhận giúp em để giữ phòng nhé.';
}

Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

/// Nút ở thẻ gợi ý, chưa mở gợi ý thì ở danh sách phòng.
Finder _quoteButton(String code) =>
    find.widgetWithText(OutlinedButton, 'Báo giá phòng $code').first;

Future<void> _goSearch(QaApp app) async {
  await app.tap(_tab('Tìm phòng'));
  expect(_searchBar, findsOneWidget);
}

/// Mở app, tìm phòng 14:00 hôm nay tới 12:00 hôm sau.
Future<QaApp> _openResults(
  WidgetTester tester,
  QaServer server, {
  int extraGuests = 0,
}) async {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = await QaApp.signedIn(tester, server);
  await _goSearch(app);
  await _search(app, extraGuests: extraGuests);
  return app;
}

Future<void> _search(QaApp app, {int extraGuests = 0}) async {
  for (var i = 0; i < 2; i++) {
    await app.tap(_emptyFields.first);
    await app.tap(find.text('OK'));
    await app.tap(find.text('OK'));
  }
  for (var i = 0; i < extraGuests; i++) {
    await app.tap(find.byTooltip('Thêm khách'));
  }
  await app.tap(_searchButton);
  expect(find.text('Phòng 302'), findsWidgets);
}

Future<QaApp> _openQuote(WidgetTester tester, QaServer server) async {
  final app = await _openResults(tester, server);
  await app.tap(_quoteButton('302'));
  expect(_sheet, findsOneWidget);
  return app;
}

/// Mọi thứ app chép ra bộ nhớ tạm. [gate] giữ máy chưa trả lời.
List<String> _recordCopies(
  WidgetTester tester, {
  Completer<void>? Function()? gate,
}) {
  final copies = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      copies.add((call.arguments as Map)['text'] as String);
      await gate?.call()?.future;
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copies;
}

/// Giữ câu trả lời kế tiếp của [path], các lần sau vẫn về ngay.
Completer<void> _holdNext(QaServer server, String path) {
  final gate = Completer<void>();
  var held = false;
  final others = server.holdReply;
  server.holdReply = (c) {
    if (held || c.path != path) return others?.call(c);
    held = true;
    return gate;
  };
  return gate;
}

void _reopen(QaApp app) => app
  ..background()
  ..foreground();

/// Bấm cả hai nút sao chép, dù đang hiện chữ gì.
Future<void> _tryCopy(QaApp app) async {
  for (final button in [
    find.descendant(of: _sheet, matching: find.byType(FilledButton)),
    find.descendant(of: _sheet, matching: find.byType(OutlinedButton)),
  ]) {
    if (button.evaluate().isEmpty) continue;
    await app.tester.tap(button);
    await app.tester.pump(const Duration(milliseconds: 100));
  }
}

/// Không còn tiền, tài khoản, tin báo giá nào, cả ở chữ cho trình đọc màn hình.
void _expectNoQuote(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final secret in [
      ...['731', '842', '421', '953', '476', '00000000'],
      ...['Chuyển khoản', 'TAI KHOAN', 'CK giả', 'VietQR', 'báo giá'],
      ...['Báo giá', 'giá tốt', 'cao cấp', 'tiết kiệm', 'Cọc'],
      RegExp(r'\d\s*đ(?!\p{L})', unicode: true),
    ]) {
      expect(text, isNot(contains(secret)));
    }
  }
}

/// Ngoài đăng nhập, app chỉ được đọc.
void _expectReadOnly(QaServer server) {
  final business = server.calls.where(
    (c) => !c.path.startsWith('/api/auth/app/'),
  );
  expect(business.map((c) => c.method).toSet(), {'GET'});
  expect(business.map((c) => c.key), everyElement(isNull));
  expect(business.map((c) => c.raw), everyElement(isEmpty));
}

/// Thân câu trả lời thật của máy chủ cho đúng lần gọi [call].
Map<String, Object?> _replyTo(QaServer server, QaCall call) =>
    server.act(server.users.first, 'GET', call.path, query: call.query).$2!
        as Map<String, Object?>;

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    const from = '2026-12-23T07:00:00.000Z', to = '2026-12-24T05:00:00.000Z';
    const stay = {'checkInAt': from, 'checkOutAt': to};
    late QaServer server;
    setUp(() => server = _server());

    (int, Map<String, Object?>) ask(
      String path, [
      Map<String, String> more = const {},
    ]) {
      final (status, json) = server.act(
        server.users.first,
        'GET',
        path,
        query: {...stay, ...more},
      );
      return (status, json! as Map<String, Object?>);
    }

    Map<String, Object?> quote([Map<String, String> more = const {}]) {
      final (status, json) = ask(_quotePath, {'roomId': '12', ...more});
      expect(status, 200, reason: '$json');
      return json;
    }

    (int, Object?) refusal(String path, Map<String, String> more) {
      final (status, json) = ask(path, more);
      return (status, json['code']);
    }

    test('báo giá: số tiền, cọc, tài khoản theo ca, QR', () {
      final deposit = quote();
      expect(deposit['price'], 842000);
      expect(deposit['deposit'], 421000);
      expect(deposit['qrAmount'], 421000);
      expect(deposit['transferNote'], 'NGON 302 2312');
      expect(
        deposit['text'],
        contains('trả 12:00 24/12/2026 (22 giờ), 2 người'),
      );
      expect(qaCrc16('123456789'), '29B1');
      expect(
        deposit['qrPayload'],
        startsWith(
          '00020101021238540010A00000072701240006000001011000000000010208'
          'QRIBFTTA530370454064210005802VN62170813NGON 302 23126304',
        ),
      );
      final full = quote({'payFull': 'true'});
      expect(full['qrAmount'], 842000);
      expect(full['text'], contains('Số tiền: 842.000 đ'));
      expect(full['qrPayload'], contains('5406842000'));

      // Đơn nhỏ: cọc ít nhất 100.000, không vượt giá
      server.room(12).price = 150000;
      expect(quote()['deposit'], 100000);
      server.room(12).price = 90000;
      expect(quote()['deposit'], 90000);
      expect(quote()['text'], isNot(contains('Cọc')));

      String? account() => (quote()['account'] as Map?)?['accountNumber'];
      for (final (time, shift, number) in const [
        ('05:59', 'NIGHT', _dayAccount),
        ('06:00', 'MORNING_AFTERNOON', _dayAccount),
        ('16:59', 'MORNING_AFTERNOON', _dayAccount),
        ('17:00', 'EVENING', _eveningAccount),
        ('22:59', 'EVENING', _eveningAccount),
        ('23:00', 'NIGHT', _dayAccount),
      ]) {
        server.wallClock = () => _day(time);
        expect((quote()['currentShift'], account()), (shift, number));
      }
      server.banks.add(QaBank(3, 'Tiền giả mọi ca', accountName: 'KHONG SO'));
      final noQr = quote();
      expect(noQr['text'], contains('Chuyển khoản: KHONG SO\nBạn'));
      expect(noQr.keys, isNot(contains('qrPayload')));
      expect(noQr.keys, isNot(contains('transferNote')));
      expect(noQr['warnings'], hasLength(1));
      for (final b in server.banks) {
        b.active = false;
      }
      expect(quote().keys, isNot(contains('account')));
      expect(quote()['text'], isNot(contains('Chuyển khoản')));
    });

    test('gợi ý: sạch trước, rẻ trước, căn hai khác giá hoặc cơ sở', () {
      List<(Object?, Object?, Object?)> suggest([
        Map<String, String> more = const {},
      ]) => [
        for (final i in ask(_suggestPath, more).$2['items']! as List)
          ((i as Map)['roomCode'], i['price'], i['reason']),
      ];
      const best = 'Căn sạch, giá tốt nhất cho khung giờ này';
      expect(suggest(), [
        ('302', 842000, best),
        ('501', 953000, 'Lựa chọn ở cơ sở khác: Cơ sở Mẫu Hai'),
      ]);
      expect(suggest({'facilityId': '1'}), [
        ('302', 842000, best),
        ('301', 731000, 'Lựa chọn tiết kiệm hơn'),
      ]);
      server.rooms.insert(0, QaRoom(13, '303', 'CLEAN', price: 842000));
      expect(suggest({'facilityId': '1'}).map((s) => s.$1), ['302', '301']);
      server.rooms.removeWhere((r) => r.code == '301');
      expect(suggest({'facilityId': '1'}).last, (
        '303',
        842000,
        'Lựa chọn thứ hai (chỉ còn căn cùng giá, cùng cơ sở)',
      ));
      server.rooms.clear();
      expect(suggest(), isEmpty);
    });

    test('quyền và lỗi', () {
      final user = server.users.first;
      const invalid = (400, 'VALIDATION_FAILED');
      expect(refusal(_quotePath, {}), invalid);
      expect(refusal(_quotePath, {'roomId': '12', 'checkInAt': to}), invalid);
      expect(refusal(_quotePath, {'roomId': 'x'}), (400, 'BAD_REQUEST'));
      expect(refusal(_quotePath, {'roomId': '99'}), (404, 'NOT_FOUND'));
      expect(refusal(_quotePath, {'roomId': '22'}), (422, 'INVALID'));
      expect(refusal(_suggestPath, {'guestCount': '51'}), invalid);
      expect(refusal(_suggestPath, {'facilityId': '0'}), (400, 'BAD_REQUEST'));
      final photo = '/api/room-photos/${_photoId(1)}';
      expect(refusal('/api/room-photos/la', {}), (404, 'NOT_FOUND'));
      const no = (403, 'FORBIDDEN');
      user.permissions = {..._noMoney};
      expect(refusal(_quotePath, {}), no);
      final items = ask(_suggestPath).$2['items']! as List;
      expect(items.map((i) => (i as Map).containsKey('price')), [false, false]);
      user.permissions = {permShort, permMoney};
      for (final path in [_quotePath, _suggestPath, photo]) {
        expect(refusal(path, {}), no);
      }
    });
  });

  group('R1: chép đúng nguyên văn,', () {
    qaTest('mở ra không tự chép; tin và QR đúng từng chữ; chỉ GET', (
      tester,
    ) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      expect(copies, isEmpty);
      final call = server.quotes.single;
      expect(call.query, {
        ...server.searches.single.query,
        'roomId': '12',
        'payFull': 'false',
      });
      await app.tap(_copy);
      expect(copies, [_text302(amount: '421.000 đ')]);
      expect(_copied, findsOneWidget);
      await app.tap(_copyQr);
      expect(copies.last, _replyTo(server, call)['qrPayload']);
      expect(copies, hasLength(2));

      await tester.binding.handlePopRoute();
      await app.settle();
      expect(_sheet, findsNothing);
      expect(find.text('Phòng 302'), findsOneWidget);
      expect(copies, hasLength(2));
      _expectReadOnly(server);
    });

    qaTest('khoảng trắng, dòng trống, dấu lạ của máy chủ được giữ nguyên', (
      tester,
    ) async {
      final copies = _recordCopies(tester);
      final server = _server();
      const text = '  Hai  cách\t\n\n"Dấu" & <b> \\n cuối dòng \r\n';
      final app = await _openResults(tester, server);
      server.replyInstead[_quotePath] = {
        'price': 1,
        'deposit': 0,
        'text': text,
        'currentShift': 'NIGHT',
        'warnings': <String>[],
      };
      await app.tap(_quoteButton('302'));
      await app.tap(_copy);
      expect(copies, [text]);
    });

    qaTest('số khách và phòng của căn gợi ý đi đúng vào báo giá', (
      tester,
    ) async {
      final server = _server();
      final app = await _openResults(tester, server, extraGuests: 1);
      await app.tap(_suggest);
      expect(server.suggests.single.query, server.searches.single.query);
      await app.tap(_quoteButton('501'));
      expect(server.quotes.single.query['roomId'], '21');
      expect(server.quotes.single.query['guestCount'], '3');
      // 953.000 cộng một khách thêm; trong tin và ở dòng Giá
      expect(find.textContaining('1.064.000 đ'), findsWidgets);
      expect(app.allText, contains('Phòng 501 (Loại mẫu), Cơ sở Mẫu Hai'));
    });
  });

  group('R2: đổi "Thu cả tiền phòng",', () {
    qaTest('trong lúc chờ không chép được, xong thì chép số mới', (
      tester,
    ) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      final gate = _holdNext(server, _quotePath);
      await tester.tap(_payFull);
      await tester.pump(const Duration(milliseconds: 100));
      expect(_updating, findsOneWidget);
      await _tryCopy(app);
      expect(copies, isEmpty);
      gate.complete();
      await app.settle();
      expect(
        find.textContaining('Số tiền trong QR: 842.000 đ'),
        findsOneWidget,
      );
      await app.tap(_copy);
      await app.tap(_copyQr);
      expect(copies.first, _text302(amount: '842.000 đ'));
      expect(copies.last, contains('5406842000'));

      await app.tap(_payFull);
      copies.clear();
      expect(_copied, findsNothing);
      await app.tap(_copy);
      expect(copies, [_text302(amount: '421.000 đ')]);
      expect(server.quotes.map((c) => c.query['payFull']), [
        'false',
        'true',
        'false',
      ]);
    });

    qaTest('mất mạng thì tin cũ mất hẳn; thử lại vẫn là cả tiền phòng', (
      tester,
    ) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      server.dropRequestOnce.add(_quotePath);
      await app.tap(_payFull);
      expect(find.text(networkText), findsOneWidget);
      expect(app.allText, isNot(contains(_dayAccount)));
      expect(app.allText, isNot(contains('421.000')));
      expect(_copy, findsNothing);
      expect(_copyQr, findsNothing);
      await app.tap(find.text('Thử lại'));
      await app.tap(_copy);
      expect(copies, [_text302(amount: '842.000 đ')]);
    });

    qaTest('máy chủ treo quá 20 giây: khoá suốt, báo lỗi, câu muộn bị bỏ', (
      tester,
    ) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      final gate = _holdNext(server, _quotePath);
      await tester.tap(_payFull);
      await tester.pump(const Duration(seconds: 18));
      await _tryCopy(app);
      expect(copies, isEmpty);
      await tester.pump(const Duration(seconds: 3));
      await app.settle();
      expect(find.text(networkText), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(find.text(networkText), findsOneWidget);
      expect(app.allText, isNot(contains(_dayAccount)));
    });

    qaTest('máy chép xong muộn thì không báo "Đã sao chép" cho tin mới', (
      tester,
    ) async {
      Completer<void>? gate = Completer<void>();
      final copies = _recordCopies(tester, gate: () => gate);
      final server = _server();
      final app = await _openQuote(tester, server);
      await tester.tap(_copy);
      await tester.pump();
      await tester.tap(_payFull);
      await tester.pump(const Duration(milliseconds: 10));
      gate.complete();
      gate = null;
      await app.settle();
      expect(copies, [_text302(amount: '421.000 đ')]);
      expect(find.textContaining('Số tiền: 842.000 đ'), findsOneWidget);
      expect(_copied, findsNothing);
    });
  });

  group('R3: đổi ca khi app bị che,', () {
    qaTest('trở lại thì khoá tới khi có tài khoản ca mới', (tester) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      await app.tap(_copy);
      copies.clear();
      app.background();
      server.wallClock = () => _day('17:00');
      await tester.pump(const Duration(minutes: 10));
      expect(server.quotes, hasLength(1));
      final gate = _holdNext(server, _quotePath);
      app.foreground();
      await tester.pump(const Duration(milliseconds: 100));
      expect(_copied, findsNothing);
      await _tryCopy(app);
      expect(copies, isEmpty);
      gate.complete();
      await app.settle();
      expect(app.allText, isNot(contains(_dayAccount)));
      expect(find.textContaining('đang là ca tối'), findsOneWidget);
      await app.tap(_copy);
      expect(copies, [
        _text302(
          amount: '421.000 đ',
          bank: 'Ngân hàng 000002 $_eveningAccount (TAI KHOAN GIA CA TOI)',
        ),
      ]);
    });

    qaTest('trở lại mà mất mạng thì tài khoản ca cũ mất hẳn', (tester) async {
      final server = _server();
      final app = await _openQuote(tester, server);
      server.offline = true;
      _reopen(app);
      await app.settle();
      expect(app.allText, isNot(contains(_dayAccount)));
      expect(_copy, findsNothing);
    });

    for (final lateFirst in [true, false]) {
      qaTest('hai câu trả lời, câu ca cũ về '
          '${lateFirst ? 'sau' : 'trước'}: chỉ chép được ca mới', (
        tester,
      ) async {
        final copies = _recordCopies(tester);
        final server = _server();
        final app = await _openQuote(tester, server);
        final old = _holdNext(server, _quotePath);
        await tester.tap(_payFull);
        await tester.pump(const Duration(milliseconds: 100));
        expect(server.quotes.last.status, 200);
        app.background();
        server.wallClock = () => _day('17:00');
        final fresh = _holdNext(server, _quotePath);
        app.foreground();
        await tester.pump(const Duration(milliseconds: 100));
        expect(server.quotes, hasLength(3));
        final [first, second] = lateFirst ? [fresh, old] : [old, fresh];
        first.complete();
        await app.settle();
        if (!lateFirst) {
          expect(_updating, findsOneWidget);
          await _tryCopy(app);
          expect(copies, isEmpty);
        }
        second.complete();
        await app.settle();
        await app.tap(_copy);
        expect(copies, [
          _text302(
            amount: '842.000 đ',
            bank: 'Ngân hàng 000002 $_eveningAccount (TAI KHOAN GIA CA TOI)',
          ),
        ]);
        expect(app.allText, isNot(contains(_dayAccount)));
      });
    }

    qaTest('tin không bôi đen được, nên menu của máy không chép được tin cũ', (
      tester,
    ) async {
      final server = _server();
      final app = await _openQuote(tester, server);
      await tester.longPress(find.textContaining('Số tiền: 421.000 đ'));
      await app.settle();
      expect(find.text('Chọn tất cả'), findsNothing);
      expect(find.text('Sao chép'), findsNothing);
    });

    qaTest('bảng để mở qua giờ đổi ca: bấm chép thì ra tin mới, không chép '
        'tài khoản cũ', (tester) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      server.wallClock = () => _day('17:30');
      await tester.pump(const Duration(minutes: 40));
      await app.tap(_copy);
      expect(copies, isEmpty);
      expect(find.textContaining('Báo giá vừa đổi'), findsOneWidget);
      expect(app.allText, isNot(contains(_dayAccount)));
      await app.tap(_copy);
      expect(copies.single, contains(_eveningAccount));
    });

    qaTest('ca mới chưa có QR: còn cảnh báo, không còn QR và số tiền cũ', (
      tester,
    ) async {
      final server = _server();
      final app = await _openQuote(tester, server);
      await app.tap(_payFull);
      server
        ..banks = [QaBank(3, 'CK giả thiếu số', accountName: 'KHONG SO')]
        ..priceWarnings = ['Đơn rơi vào ngày lễ.'];
      _reopen(app);
      await app.settle();
      expect(find.text('Đơn rơi vào ngày lễ.'), findsOneWidget);
      expect(find.textContaining('chưa tạo được QR'), findsOneWidget);
      expect(_copyQr, findsNothing);
      expect(_payFull, findsNothing);
      expect(app.allText, isNot(contains(_dayAccount)));
      expect(app.allText, isNot(contains('Số tiền')));
    });
  });

  group('R4: thiếu money.view,', () {
    qaTest('máy chủ lỡ trả giá: không tiền, không tài khoản, không gọi API '
        'báo giá', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney)..leakPrice = true;
      final app = await _openResults(tester, server);
      final gate = _holdNext(server, _suggestPath);
      await tester.tap(_suggest);
      await tester.pump(const Duration(milliseconds: 100));
      _expectNoQuote(app);
      gate.complete();
      await app.settle();
      expect(find.text('Gợi ý 2 căn'), findsOneWidget);
      expect(find.text('Phòng 302'), findsNWidgets(2));
      expect(find.byType(Image), findsNWidgets(5));
      _expectNoQuote(app);
      _reopen(app);
      await app.settle();
      expect(server.suggests, hasLength(2));
      _expectNoQuote(app);
      server.offline = true;
      _reopen(app);
      await app.settle();
      _expectNoQuote(app);
      expect(server.quotes, isEmpty);
      _expectReadOnly(server);
      handle.dispose();
    });

    qaTest('mất quyền ở máy chủ khi bảng đang mở: tin cũ mất, không chép được '
        'gì', (tester) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      server.users.first.permissions.remove(permMoney);
      await app.tap(_payFull);
      expect(find.text(_forbidden), findsOneWidget);
      expect(app.allText, isNot(contains(_dayAccount)));
      expect(app.allText, isNot(contains('421.000')));
      await app.tap(find.text('Thử lại'));
      expect(find.text(_forbidden), findsOneWidget);
      expect(copies, isEmpty);

      // Vào lại thì không còn đường nào tới báo giá
      final handle = tester.ensureSemantics();
      server
        ..leakPrice = true
        ..revokeAllSessions();
      _reopen(app);
      await app.settle();
      await app.logIn(server.users.first);
      await _goSearch(app);
      final quotes = server.quotes.length;
      await app.tap(_suggest);
      expect(find.text('Phòng 302'), findsNWidgets(2));
      _expectNoQuote(app);
      expect(server.quotes, hasLength(quotes));
      handle.dispose();
    });
  });

  group('R5: phiên', () {
    qaTest('token hết hạn lúc tải ảnh và báo giá: làm mới một lần, đủ ảnh, '
        'đúng tin', (tester) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openResults(tester, server);
      final gate = _holdNext(server, _suggestPath);
      await tester.tap(_suggest);
      await tester.pump(const Duration(milliseconds: 100));
      server.expireAccessTokens();
      final refreshes = server.refreshes.length;
      gate.complete();
      // Ảnh vừa gửi đi thì mở luôn báo giá
      await tester.pump(const Duration(milliseconds: 21));
      await tester.pump();
      expect(server.photoCalls, hasLength(5));
      await tester.tap(_quoteButton('302'));
      await app.settle();
      expect(server.photoCalls.map((c) => c.status), [
        ...List.filled(5, 401),
        ...List.filled(5, 200),
      ]);
      expect(server.quotes.last.status, 200);
      expect(server.refreshes.length, refreshes + 1);
      app.expectNoReuse();
      final images = tester
          .widgetList<Image>(find.byType(Image, skipOffstage: false))
          .map((i) => (i.image as ResizeImage).imageProvider as MemoryImage)
          .map((i) => i.bytes.last);
      expect(images, [1, 2, 3, 4, 5]);
      await app.tap(_copy);
      expect(copies, [_text302(amount: '421.000 đ')]);
    });

    qaTest('token hết hạn lúc đổi số tiền: gửi lại y nguyên, vẫn khoá', (
      tester,
    ) async {
      final copies = _recordCopies(tester);
      final server = _server();
      final app = await _openQuote(tester, server);
      server.expireAccessTokens();
      final gate = _holdNext(server, '/api/auth/app/refresh');
      await tester.tap(_payFull);
      await tester.pump(const Duration(milliseconds: 100));
      await _tryCopy(app);
      expect(copies, isEmpty);
      gate.complete();
      await app.settle();
      final [_, rejected, again] = server.quotes.toList();
      expect((rejected.status, again.status), (401, 200));
      expect(again.query, rejected.query);
      expect(again.query['payFull'], 'true');
      await app.tap(_copy);
      expect(copies, [_text302(amount: '842.000 đ')]);
      app.expectNoReuse();
    });

    qaTest('hết phiên khi bảng mở: bảng mất ngay; người sau không thấy gì, '
        'câu muộn không kéo lại', (tester) async {
      final handle = tester.ensureSemantics();
      final copies = _recordCopies(tester);
      final second = _user(2, _noMoney);
      final server = _server(others: [second])..leakPrice = true;
      final app = await _openResults(tester, server);
      await app.tap(_suggest);
      await app.tap(_quoteButton('302'));
      final gate = _holdNext(server, _quotePath);
      await tester.tap(_payFull);
      await tester.pump(const Duration(milliseconds: 100));
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expect(_sheet, findsNothing);
      _expectNoQuote(app);

      await app.logIn(second);
      gate.complete();
      await _goSearch(app);
      expect(_emptyFields, findsNWidgets(2));
      _expectNoQuote(app);
      final quotes = server.quotes.length;
      await _search(app);
      await app.tap(_suggest);
      _expectNoQuote(app);
      expect(server.quotes, hasLength(quotes));
      expect(copies, isEmpty);
      app.expectNoReuse();
      handle.dispose();
    });

    qaTest('đăng xuất chậm mà vừa mở báo giá: bảng mất cùng phiên', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openResults(tester, server);
      await app.tap(_suggest);
      final logout = _holdNext(server, '/api/auth/app/logout');
      await app.tap(find.byTooltip('Tài khoản'));
      final quote = _holdNext(server, _quotePath);
      await app.tap(find.text('Đăng xuất'));
      await tester.tap(_quoteButton('302'), warnIfMissed: false);
      await app.settle();
      logout.complete();
      quote.complete();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(_sheet, findsNothing);
      _expectNoQuote(app);
      handle.dispose();
    });

    qaTest('máy chủ đòi đổi mật khẩu khi bảng mở: bảng mất', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _openQuote(tester, server);
      server.users.first.mustChangePassword = true;
      await app.tap(_payFull);
      expect(changeButton, findsOneWidget);
      expect(_sheet, findsNothing);
      _expectNoQuote(app);
      handle.dispose();
    });
  });

  group('R6: gợi ý', () {
    /// 302 có người đặt.
    void sell302(QaServer server) => server.bookings = [
      QaBooking(1, 12, checkIn: _at('14:00'), checkOut: _at('12:00', 1)),
    ];

    qaTest('tìm lại khi đang mở: theo kết quả mới, câu cũ không kéo phòng đã '
        'bán về', (tester) async {
      final server = _server();
      final app = await _openResults(tester, server);
      final gate = _holdNext(server, _suggestPath);
      await tester.tap(_suggest);
      await tester.pump(const Duration(milliseconds: 100));
      sell302(server);
      _reopen(app);
      await app.settle();
      expect(server.suggests, hasLength(2));
      gate.complete();
      await app.settle();
      expect(find.text('Phòng 302'), findsNothing);
      expect(find.text('Phòng 501'), findsNWidgets(2));
      expect(_quoteButton('501'), findsOneWidget);
    });

    qaTest('đổi số khách rồi tìm lại: gợi ý và báo giá đều theo số khách mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _openResults(tester, server);
      final gate = _holdNext(server, _suggestPath);
      await tester.tap(_suggest);
      await tester.pump(const Duration(milliseconds: 100));
      await app.tap(find.text('Đổi điều kiện'));
      await app.tap(find.byTooltip('Thêm khách'));
      await app.tap(_searchButton);
      gate.complete();
      await app.settle();
      expect(find.text('Phòng 302'), findsOneWidget);
      await app.tap(_suggest);
      expect(server.suggests.last.query['guestCount'], '3');
      expect(find.text('953.000 đ'), findsNWidgets(2));
      await app.tap(_quoteButton('302'));
      expect(server.quotes.last.query['guestCount'], '3');
    });

    qaTest('phòng bị bán khi bảng mở: bảng vẫn dùng được, dưới đã hết căn đó', (
      tester,
    ) async {
      final server = _server();
      final app = await _openResults(tester, server);
      await app.tap(_suggest);
      await app.tap(_quoteButton('302'));
      sell302(server);
      _reopen(app);
      await app.settle();
      expect(_copy, findsOneWidget);
      await tester.binding.handlePopRoute();
      await app.settle();
      expect(find.text('Phòng 302'), findsNothing);
      expect(server.quotes, hasLength(2));
    });

    qaTest('403 khi tải lại: mất cả gợi ý lẫn ảnh', (tester) async {
      final server = _server();
      final app = await _openResults(tester, server);
      await app.tap(_suggest);
      expect(find.byType(Image), findsNWidgets(5));
      server.users.first.permissions.remove(permBooking);
      _reopen(app);
      await app.settle();
      expect(find.text(_forbidden), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(app.allText, isNot(contains('Phòng 302')));
      expect(app.allText, isNot(contains('842')));
    });

    qaTest('chỉ gợi ý lỗi 400: báo ở phần gợi ý, danh sách phòng còn nguyên', (
      tester,
    ) async {
      final server = _server();
      final app = await _openResults(tester, server);
      server.failWith[_suggestPath] = (
        400,
        'VALIDATION_FAILED',
        'Số người từ 1 đến 50.',
      );
      await app.tap(_suggest);
      expect(find.text('Số người từ 1 đến 50.'), findsOneWidget);
      expect(find.text('Phòng 302'), findsOneWidget);
      server.failWith.clear();
      await app.tap(find.text('Tải lại gợi ý'));
      expect(find.text('Phòng 302'), findsNWidgets(2));
    });

    qaTest('ảnh bị xoá, bị cấm, mất mạng: chỉ ô đó báo lỗi, gửi kèm token', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      String path(int n) => '/api/room-photos/${_photoId(n)}';
      server
        ..photos.remove(_photoId(1))
        ..failWith[path(2)] = (403, 'FORBIDDEN', _forbidden)
        ..dropRequestOnce.add(path(4));
      final app = await _openResults(tester, server);
      await app.tap(_suggest);
      Matcher tellsBroken(String label) =>
          contains('$label: không tải được ảnh');
      expect(app.allSemantics, tellsBroken('Ảnh 1 phòng 302'));
      expect(app.allSemantics, tellsBroken('Ảnh 2 phòng 302'));
      expect(app.allSemantics, tellsBroken('Ảnh 1 phòng 501'));
      expect(find.byType(Image), findsNWidgets(2));
      expect(server.photoCalls.map((c) => c.bearer), everyElement(isNotNull));
      expect(_quoteButton('302'), findsOneWidget);
      _reopen(app);
      await app.settle();
      expect(app.allSemantics, isNot(tellsBroken('Ảnh 1 phòng 501')));
      expect(app.allSemantics, tellsBroken('Ảnh 1 phòng 302'));
      _expectReadOnly(server);
      handle.dispose();
    });
  });

  group('R7: máy chủ từ chối báo giá,', () {
    qaTest('phòng đã xoá (404), chưa có bảng giá (422), dữ liệu sai (400): '
        'hiện câu của máy chủ, không có gì để chép', (tester) async {
      final server = _server();
      final app = await _openResults(tester, server);
      Future<void> expectRefused(String code, String message) async {
        await app.tap(_quoteButton(code));
        expect(find.text(message), findsOneWidget);
        expect(_copy, findsNothing);
        expect(_copyQr, findsNothing);
        expect(find.textContaining('Chuyển khoản'), findsNothing);
        await tester.binding.handlePopRoute();
        await app.settle();
      }

      await expectRefused('502', 'Loại phòng chưa có bảng giá; cần chốt tay.');
      server.rooms.removeWhere((r) => r.code == '302');
      await expectRefused('302', 'Không tìm thấy phòng.');
      server.failWith[_quotePath] = (
        400,
        'VALIDATION_FAILED',
        'Giờ trả phải sau giờ nhận.',
      );
      await expectRefused('301', 'Giờ trả phải sau giờ nhận.');
      expect(server.quotes.map((c) => c.status), [422, 404, 400]);
    });

    qaTest('chạm đúp nút báo giá không mở hai bảng', (tester) async {
      final server = _server();
      final app = await _openResults(tester, server);
      final at = tester.getCenter(_quoteButton('302'));
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(at);
      await app.settle();
      expect(_sheet.evaluate().length, lessThan(2));
      expect(server.quotes, hasLength(1));
    });
  });
}
