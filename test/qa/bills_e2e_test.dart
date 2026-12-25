// QA F015c: ảnh bill của khoản thu. Chạy cả app thật với máy chủ giả chép
// PaymentController, BillFileService, UploadRateLimiter, BillOrphanMarker,
// PaymentLedger. Mã đơn, tên khách, số tiền, ảnh đều là giả.
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/payments/data/bill_picker.dart';

import '../features/payments/bill_test_support.dart'
    show FakeBillPicker, heic, jpeg, png, webp;
import 'qa_app.dart';
import 'qa_server.dart';

const _full = {
  ...{permShort, permFull, permBooking, permCreate, permUpdate},
  ...{permMoney, permContact, permCheckIn, permCheckOut, permReport},
  ...{permService, permPay},
};

const _upload = '/api/bill-files';
const _take = 'Thu tiền';
const _review = 'Xem lại';
const _write = 'Ghi đã thu';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _addAnyway = 'Vẫn thu thêm';
const _writeAnyway = 'Vẫn ghi thu';
const _camera = 'Chụp ảnh';
const _gallery = 'Chọn ảnh';
const _remove = 'Bỏ';
const _locked = 'Không thu tiền cho đơn này được nữa';
const _waiting = 'Đang chờ rõ kết quả';

const _guest = 'Khách Mẫu Kín';

/// Đang ở, còn thiếu 300.000.
const _code = 601;

/// Mới, còn thiếu 800.000.
const _other = 602;
const _cashId = 21;
const _bankId = 22;
const _cash = 'Tiền mặt';
const _bank = 'CK Mẫu (TK Mẫu)';

QaUser _user(int id) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {..._full},
);

DateTime _at(String time, [int addDays = 0]) =>
    DateTime.parse('${todayInVietnam(addDays)}T$time:00+07:00');

QaServer _server() => QaServer(users: [_user(1), _user(2)])
  ..backend = QaBackend.current
  ..rooms = [
    QaRoom(11, '301', 'CLEAN', price: 700000),
    QaRoom(12, '302', 'CLEAN', price: 800000),
  ]
  ..payMethods = [
    QaMethod(_cashId, _cash, 'CASH'),
    QaMethod(_bankId, 'CK Mẫu', 'BANK_TRANSFER', account: 'TK Mẫu'),
  ]
  ..bookings = [
    QaBooking(
      _code,
      11,
      status: 'IN_STAY',
      checkIn: _at('14:00', -1),
      actualIn: _at('14:05', -1),
      checkOut: _at('12:00', 1),
      guestName: _guest,
      roomCharge: 700000,
      balance: 300000,
    ),
    QaBooking(
      _other,
      12,
      checkIn: _at('14:00', 1),
      checkOut: _at('12:00', 2),
      guestName: 'Khách Mẫu Mới',
      roomCharge: 800000,
      balance: 800000,
    ),
  ];

String _pay([int code = _code]) => '/api/orders/$code/payments';

(int, Map<String, Object?>) _send(
  QaServer server,
  QaUser user,
  String path, {
  Map<String, Object?> body = const {},
  Uint8List? file,
  String? key,
}) {
  final (status, json) = server.act(
    user,
    'POST',
    path,
    body: body,
    file: file,
    key: key,
  );
  return (status, (json! as Map).cast());
}

/// Lễ tân thứ hai tải [image] rồi ghi một khoản kèm ảnh đó từ máy của họ.
void _payByOther(
  QaServer server,
  Uint8List image, {
  int amount = 100000,
  int code = _code,
}) {
  final user = server.users.last;
  final (_, file) = _send(server, user, _upload, file: image);
  final (status, json) = _send(
    server,
    user,
    _pay(code),
    body: {
      'amount': amount,
      'paymentMethodId': _cashId,
      'billFileIds': [file['id']],
    },
  );
  expect(status, 201, reason: '$json');
}

/// Mọi khoản của đơn [code]: số tiền, ảnh đang gắn theo byte.
List<Object> _ledger(QaServer server, [int code = _code]) => [
  for (final p in server.booking(code).payments)
    [p.amount, for (final id in p.billIds) server.bills[id]!.bytes],
];

// ------------------------------------------------------------ Thao tác

final _dialog = find.byType(AlertDialog);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);
Finder _inDialog(String part) =>
    find.descendant(of: _dialog, matching: find.textContaining(part));
Finder _bar(String title) => find.widgetWithText(AppBar, title);
Finder _photo(int i) => find.textContaining('Ảnh $i: ');

String _stateOf(WidgetTester tester, int i) =>
    tester.widget<Text>(_photo(i)).data!.split(': ').last;

bool _canPress(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(_button(label).last).onPressed != null;

Future<void> _press(QaApp app, String label, {bool first = false}) async {
  final target = first ? _button(label).first : _button(label).last;
  await app.tester.ensureVisible(target);
  await app.settle();
  await app.tap(target);
}

Future<void> _type(QaApp app, String label, String text) async {
  await app.tester.enterText(find.widgetWithText(TextField, label).last, text);
  await app.settle();
}

/// Từ màn chính tới màn Thu tiền của đơn [code].
Future<void> _toForm(QaApp app, [int code = _code]) async {
  await app.tap(
    find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('Đặt phòng'),
    ),
  );
  await app.tap(
    find
        .ancestor(
          of: find.textContaining(RegExp('(Đơn|đơn) $code(?!\\d)')),
          matching: find.byType(InkWell),
        )
        .first,
  );
  expect(_bar('Đơn $code'), findsOneWidget);
  await _press(app, _take);
  expect(_bar('Thu tiền đơn $code'), findsOneWidget);
}

Future<QaApp> _openForm(
  WidgetTester tester,
  QaServer server, {
  QaPendingPayments? pending,
}) async {
  tester.view.physicalSize = const Size(800, 4000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final app = await QaApp.signedIn(
    tester,
    server,
    takePayment: true,
    pending: pending ?? QaPendingPayments(),
  );
  await _toForm(app);
  return app;
}

Future<void> _fill(
  QaApp app, {
  String amount = '100000',
  String by = _cash,
}) async {
  await _type(app, 'Số tiền khách trả', amount);
  await app.tap(find.byType(DropdownButton<int>));
  await app.tap(find.text(by).last);
}

Future<void> _choose(
  QaApp app,
  List<Uint8List> images, [
  String from = _gallery,
]) async {
  app.picker.next = [images];
  await _press(app, from);
}

/// Giữ câu trả lời của lần tải ảnh kế tiếp, máy chủ đã xử lý.
Completer<void> _holdUpload(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || c.path != _upload) return null;
    held = true;
    return gate;
  };
  return gate;
}

Future<void> _reopen(QaApp app) async {
  app
    ..background()
    ..foreground();
  await app.settle();
}

Future<void> _setPermission(QaApp app, String permission, bool on) async {
  final permissions = app.server.users.first.permissions;
  on ? permissions.add(permission) : permissions.remove(permission);
  unawaited(app.dependencies.session.reloadPermissions());
  await app.settle();
}

Future<void> _logOut(QaApp app) async {
  await app.tap(find.byTooltip('Tài khoản').last);
  await app.tap(find.text('Đăng xuất'));
  expect(loginButton, findsOneWidget);
}

void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget, reason: part);

/// Không còn ảnh nào trên màn lẫn trong bộ nhớ đệm ảnh của Flutter.
void _expectNoPhoto() {
  expect(find.textContaining(RegExp(r'^Ảnh \d+: ')), findsNothing);
  expect(find.byType(Image), findsNothing);
  final cache = PaintingBinding.instance.imageCache;
  expect((cache.currentSize, cache.pendingImageCount), (0, 0));
}

void _expectPaid([int code = _code]) {
  expect(_dialog, findsNothing);
  expect(_bar('Đơn $code'), findsOneWidget);
  _expectText('Đã ghi khoản thu vào đơn $code');
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    late DateTime clock;
    setUp(() {
      clock = DateTime.utc(2026, 12, 25);
      server = _server()..uploadClock = () => clock;
      user = server.users.first;
    });

    (int, Map<String, Object?>) upload(Uint8List file, {QaUser? by}) =>
        _send(server, by ?? user, _upload, file: file);
    String idOf(Uint8List file) => upload(file).$2['id']! as String;
    (int, Map<String, Object?>) pay(
      List<Object?>? bills, {
      Map<String, Object?> more = const {},
      int code = _code,
      String? key,
    }) => _send(
      server,
      user,
      _pay(code),
      key: key,
      body: {
        'amount': 100000,
        'paymentMethodId': _cashId,
        'billFileIds': ?bills,
        ...more,
      },
    );
    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    test('tải: cỡ, quyền, rỗng, kiểu theo nội dung, trùng nội dung', () {
      Uint8List sized(int n) => Uint8List(n)..setAll(0, jpeg(0));
      const max = 10 * 1024 * 1024;
      expect(upload(sized(max)).$1, 201);
      expect(codeOf(upload(sized(max + 1))), (413, 'BILL_TOO_LARGE'));
      expect(codeOf(upload(Uint8List(0))), (400, 'VALIDATION_FAILED'));
      expect(codeOf(_send(server, user, _upload)), (400, 'VALIDATION_FAILED'));
      expect(codeOf(upload(heic)), (415, 'BILL_TYPE_NOT_ALLOWED'));
      final (status, first) = upload(png(1));
      expect((status, first['contentType']), (201, 'image/png'));
      expect(first['attachedTo'], isNull);
      expect(upload(webp(1)).$2['contentType'], 'image/webp');
      final (again, same) = upload(png(1), by: server.users.last);
      expect((again, same['id']), (200, first['id']));
      expect(same['uploadedBy'], 'user:letan.1');
      final (_, paid) = pay([first['id']]);
      final id = ((paid['payments']! as List).single as Map)['id'];
      expect(
        upload(png(1)).$2['attachedTo'],
        allOf(
          containsPair('orderCode', _code),
          containsPair('paymentId', id),
          containsPair('recordedBy', 'user:letan.1'),
        ),
      );
      user.permissions.remove(permPay);
      expect(codeOf(upload(png(2))), (403, 'FORBIDDEN'));
      expect(codeOf(upload(sized(max + 1))), (413, 'BILL_TOO_LARGE'));
    });

    test('30 ảnh trong 60 giây mỗi người, tính cả lần sai kiểu', () {
      expect(upload(heic).$1, 415);
      clock = clock.add(const Duration(milliseconds: 500));
      for (var i = 1; i < 30; i++) {
        expect(upload(jpeg(1)).$1, lessThan(300));
      }
      clock = clock.add(const Duration(seconds: 20));
      final (status, json) = upload(jpeg(2));
      expect((status, json['code']), (429, 'TOO_MANY_REQUESTS'));
      expect(json['details'], {'retryAfterSeconds': 40});
      expect(upload(jpeg(2), by: server.users.last).$1, 201);
      clock = clock.add(const Duration(milliseconds: 39500));
      expect(upload(jpeg(3)).$1, 201);
      expect(upload(jpeg(4)).$1, 429);
    });

    test('thu: thân, thứ tự xét, một ảnh một khoản, đảo thì gỡ ảnh', () {
      final id = idOf(jpeg(1));
      const missing = '0b111000-0000-4000-8000-999999999999';
      expect(codeOf(pay(['sai'])), (400, 'BAD_REQUEST'));
      expect(codeOf(pay([null])), (400, 'VALIDATION_FAILED'));
      expect(codeOf(pay(List.filled(11, id))), (400, 'VALIDATION_FAILED'));
      expect(codeOf(pay([id, missing])), (404, 'NOT_FOUND'));
      expect(server.payWrites, isEmpty);
      expect(pay([id, id.toUpperCase()]).$1, 201);
      expect(_ledger(server), [
        [100000, jpeg(1)],
      ]);
      // Nghi trùng xét trước ảnh
      expect(codeOf(pay([id])), (409, 'SUSPECTED_DUPLICATE_PAYMENT'));
      final (status, json) = pay([id], more: {'duplicateConfirmedReason': 'a'});
      final paymentId = server.payWrites.single.paymentId;
      expect((status, json['code']), (409, 'BILL_ALREADY_ATTACHED'));
      expect(json['details'], {
        'orderCode': _code,
        'paymentId': paymentId,
        'billFileId': id,
      });
      expect(server.payWrites, hasLength(1));
      server.reversePayment(_code, paymentId);
      expect(upload(jpeg(1)).$2['attachedTo'], isNull);
      expect(pay([id], code: _other).$1, 201);
    });

    test('quá 24 giờ: chỉ ảnh chưa từng gắn; tải lại thì mã cũ, gắn được', () {
      final [used, orphan] = [idOf(jpeg(1)), idOf(jpeg(2))];
      pay([used]);
      server.reversePayment(_code, server.payWrites.single.paymentId);
      final now = DateTime.now();
      expect(server.markOrphanBills(now.add(const Duration(hours: 23))), 0);
      expect(server.markOrphanBills(now.add(const Duration(hours: 25))), 1);
      expect(codeOf(pay([orphan])), (422, 'INVALID'));
      expect(idOf(jpeg(2)), orphan);
      expect(pay([orphan, used]).$1, 201);
    });

    test('khoá tính cả ảnh và thứ tự ảnh', () {
      final [a, b] = [idOf(jpeg(1)), idOf(jpeg(2))];
      const key = 'khoa-mau-01';
      expect(pay([a, b], key: key).$1, 201);
      expect(pay([a, b], key: key).$1, 201);
      for (final bills in [
        null,
        [a],
        [b, a],
      ]) {
        expect(codeOf(pay(bills, key: key)), (422, 'IDEMPOTENCY_KEY_REUSED'));
      }
      expect(server.payWrites, hasLength(1));
    });
  });

  group('Tiền:', () {
    for (final wrote in [true, false]) {
      qaTest('B3. thu có ảnh, ${wrote ? 'đã ghi, mất câu trả lời' : 'lệnh '
                    'không tới máy chủ'}, gửi lại: một khoản, đủ ảnh, xem được '
          'ở chi tiết đơn', (tester) async {
        final server = _server();
        final app = await _openForm(tester, server);
        await _fill(app, by: _bank);
        final images = [png(1), jpeg(2)];
        await _choose(app, images);
        await _press(app, _review);
        expect(_inDialog('Kèm 2 ảnh bill'), findsOneWidget);
        expect(_inDialog('Chưa có ảnh bill'), findsNothing);
        (wrote ? server.loseReplyOnce : server.dropRequestOnce).add(_pay());
        await _press(app, _write);
        await _press(app, _close);
        _expectText(_waiting);
        for (final label in [_camera, _gallery, _remove]) {
          expect(_button(label), findsNothing);
        }
        await _press(app, _resend);
        await _press(app, _resend);
        _expectPaid();
        final [first, second] = server.payCalls.toList();
        expect((first.key, first.raw), (second.key, second.raw));
        expect(_ledger(server), [
          [100000, ...images],
        ]);
        expect(server.booking(_code).balance, 200000);
        expect(server.uploadCalls.map((c) => [c.file!.type, c.file!.bytes]), [
          ['image/png', images[0]],
          ['image/jpeg', images[1]],
        ]);
        _expectNoPhoto();
        expect(find.text('Xem ảnh bill 2'), findsOneWidget);
        await app.tap(find.text('Xem ảnh bill 1'));
        final id = server.booking(_code).payments.single.billIds.first;
        final shown = server.billCalls.single;
        expect((shown.path, shown.status), ('/api/bill-files/$id', 200));
      });
    }

    qaTest('đã ghi, mất câu trả lời, rời màn, chọn lại đúng ảnh đó, số tiền '
        'khác: chặn, nói có thể là lần vừa gửi', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await _choose(app, [jpeg(1)]);
      await _press(app, _review);
      server.loseReplyOnce.add(_pay());
      await _press(app, _write);
      await _press(app, _close);
      await tester.binding.handlePopRoute();
      await app.settle();
      await app.tap(find.descendant(of: _dialog, matching: _button(_remove)));
      await _press(app, _take);
      await _fill(app, amount: '50000');
      await _choose(app, [jpeg(1)]);
      expect(_stateOf(tester, 1), 'đã dùng');
      _expectText('có thể chính là lần bạn vừa gửi');
      expect(_canPress(tester, _review), isFalse);
      expect(_ledger(server), [
        [100000, jpeg(1)],
      ]);
      expect(server.payCalls, hasLength(1));
    });

    qaTest('lệnh đầu còn trên đường, Vẫn thu thêm cùng ảnh đã ghi, lệnh đầu '
        'tới muộn: vẫn một khoản', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await _choose(app, [jpeg(1)]);
      await _press(app, _review);
      server.delayRequestOnce.add(_pay());
      await _press(app, _write);
      await _press(app, _close);
      _payByOther(server, jpeg(9));
      await _press(app, _resend);
      await _press(app, _resend);
      await _press(app, _addAnyway);
      await _type(app, 'Lý do', 'Khách trả hai lần');
      await _press(app, _writeAnyway);
      _expectPaid();
      expect(server.deliverLate(), [409]);
      expect(_ledger(server), [
        [100000, jpeg(9)],
        [100000, jpeg(1)],
      ]);
    });

    qaTest('B2. ảnh đã dùng ở đơn khác: nói đơn nào, không thu được tới khi '
        'bỏ', (tester) async {
      final server = _server();
      _payByOther(server, jpeg(1), code: _other);
      final app = await _openForm(tester, server);
      await _fill(app);
      await _choose(app, [jpeg(1), jpeg(2)]);
      expect(_stateOf(tester, 1), 'đã dùng');
      _expectText('đã dùng cho đơn $_other');
      expect(find.textContaining('bạn vừa gửi'), findsNothing);
      expect(_canPress(tester, _review), isFalse);
      await _press(app, _remove, first: true);
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid();
      expect(_ledger(server), [
        [100000, jpeg(2)],
      ]);
    });

    qaTest('B2. hai người cùng gắn một ảnh, người kia ghi trước ở đơn khác: '
        'không ghi, đánh dấu đúng ảnh, không để dấu nhắc', (tester) async {
      final server = _server();
      final pending = QaPendingPayments();
      final app = await _openForm(tester, server, pending: pending);
      await _fill(app);
      await _choose(app, [jpeg(1), jpeg(2)]);
      await _press(app, _review);
      server.beforePay = () => _payByOther(server, jpeg(2), code: _other);
      await _press(app, _write);
      expect(_inDialog('đơn $_other'), findsWidgets);
      expect(_inDialog('Chưa ghi khoản nào'), findsOneWidget);
      await _press(app, _close);
      expect(_stateOf(tester, 1), 'đã tải xong');
      expect(_stateOf(tester, 2), 'đã dùng');
      expect(_canPress(tester, _review), isFalse);
      expect(find.textContaining(_waiting), findsNothing);
      expect(pending.text, isNull);
      expect(_ledger(server), isEmpty);
      expect(server.booking(_code).balance, 300000);
    });

    qaTest('B9. người kia vừa ghi cùng số tiền, cùng ảnh; Vẫn thu thêm: không '
        'ghi, không xui bỏ ảnh', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      await _choose(app, [jpeg(1)]);
      await _press(app, _review);
      server.beforePay = () => _payByOther(server, jpeg(1));
      await _press(app, _write);
      await _press(app, _addAnyway);
      await _type(app, 'Lý do', 'Khách trả hai lần');
      await _press(app, _writeAnyway);
      expect(_inDialog('cùng một lần chuyển tiền'), findsOneWidget);
      expect(
        _inDialog(RegExp('bỏ ảnh', caseSensitive: false).pattern),
        findsNothing,
      );
      await _press(app, _close);
      expect(_stateOf(tester, 1), 'đã dùng');
      expect(_canPress(tester, _review), isFalse);
      expect(_ledger(server), hasLength(1));
      expect(server.booking(_code).balance, 200000);
    });

    for (final unclear in [false, true]) {
      qaTest('T11. ảnh quá 24 giờ${unclear ? ', lần đầu còn lửng' : ''}: tự '
          'tải lại, cùng mã ảnh, ghi một khoản', (tester) async {
        final server = _server();
        final app = await _openForm(tester, server);
        await _fill(app);
        await _choose(app, [jpeg(1)]);
        await _press(app, _review);
        if (unclear) {
          server.dropRequestOnce.add(_pay());
          await _press(app, _write);
          await _press(app, _close);
          await _press(app, _resend);
        }
        final later = DateTime.now().add(const Duration(hours: 25));
        expect(server.markOrphanBills(later), 1);
        await _press(app, unclear ? _resend : _write);
        expect(_ledger(server), isEmpty);
        await _press(app, _close);
        expect(server.uploadCalls, hasLength(2));
        expect(server.bills, hasLength(1));
        await _press(app, unclear ? _resend : _review);
        await _press(app, unclear ? _resend : _write);
        _expectPaid();
        expect(_ledger(server), [
          [100000, jpeg(1)],
        ]);
        expect(
          server.payCalls.map((c) => c.raw).toSet(),
          hasLength(1),
          reason: 'mã ảnh không đổi',
        );
        if (unclear) {
          expect(server.payCalls.map((c) => c.key).toSet(), hasLength(1));
        }
      });
    }
  });

  group('Tải:', () {
    qaTest('B5. 429 thật giữa dãy: dừng, đợi đúng giờ, tự đi tiếp, đủ ảnh', (
      tester,
    ) async {
      final server = _server();
      for (var i = 0; i < 28; i++) {
        _send(server, server.users.first, _upload, file: jpeg(100));
      }
      final app = await _openForm(tester, server);
      await _fill(app);
      final images = [jpeg(1), jpeg(2), jpeg(3), jpeg(4)];
      await _choose(app, images);
      expect(server.uploadCalls.map((c) => c.status), [201, 201, 429]);
      final said = RegExp(r'Đợi tối đa (\d+) giây').firstMatch(app.allText)!;
      final wait = int.parse(said[1]!);
      expect(wait, inInclusiveRange(1, 60));
      expect(_canPress(tester, _review), isFalse);
      // Từ lúc bị chặn tới giờ chưa quá 1 giây
      await tester.pump(Duration(seconds: wait - 2));
      await tester.pump();
      expect(server.uploadCalls, hasLength(3));
      await tester.pump(const Duration(seconds: 2));
      await app.settle();
      expect(server.uploadCalls.map((c) => c.status).skip(3), [201, 201]);
      await _press(app, _review);
      await _press(app, _write);
      _expectPaid();
      expect(_ledger(server), [
        [100000, ...images],
      ]);
    });

    qaTest('token hết hạn giữa lúc tải: làm mới, gửi lại cùng byte, một ảnh', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      server.expireAccessTokens();
      app.picker.next = [
        [jpeg(1), jpeg(2)],
      ];
      // Chặn việc đọc lại quyền làm mới token trước lần tải
      server.holdReply = (c) {
        if (c.path.startsWith('/api/orders/') && c.method == 'GET') {
          server.expireAccessTokens();
        }
        return null;
      };
      await _press(app, _gallery);
      server.holdReply = null;
      final [first, retry, second] = server.uploadCalls.toList();
      expect([first.status, retry.status, second.status], [401, 201, 201]);
      expect(retry.raw, first.raw);
      expect(retry.bearer, isNot(first.bearer));
      expect(server.bills, hasLength(2));
      expect(_stateOf(tester, 2), 'đã tải xong');
      app.expectNoReuse();
    });

    qaTest('trả phòng trong lúc đang chọn ảnh: không tải, khoá màn', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      final gate = app.picker.gate = Completer<void>();
      await _choose(app, [jpeg(1)]);
      server.collect(_code, 300000);
      server.checkOut(_code);
      gate.complete();
      await app.settle();
      _expectText(_locked);
      _expectNoPhoto();
      expect(server.uploadCalls, isEmpty);
    });

    qaTest('B7. từ chối máy ảnh, thôi chọn: vẫn thu được, thân không có ảnh', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app, by: _bank);
      app.picker.error = const BillPickException('Chưa được dùng máy ảnh');
      await _press(app, _camera);
      _expectText('Chưa được dùng máy ảnh');
      app.picker.error = null;
      await _choose(app, []);
      expect(app.picker.limits, [null, 10]);
      await _press(app, _review);
      expect(_inDialog('Chưa có ảnh bill'), findsOneWidget);
      await _press(app, _write);
      _expectPaid();
      expect(server.uploadCalls, isEmpty);
      expect(server.payCalls.single.body, isNot(contains('billFileIds')));
    });
  });

  group('T13. Quyền, phiên, đổi người:', () {
    for (final permission in [permPay, permMoney]) {
      qaTest('mất $permission khi đang tải: ảnh mất ngay, không tải tiếp; có '
          'lại quyền cũng không còn', (tester) async {
        final server = _server();
        final app = await _openForm(tester, server);
        final gate = _holdUpload(server);
        await _choose(app, [jpeg(1), jpeg(2)]);
        expect(_stateOf(tester, 1), 'đang tải…');
        await _setPermission(app, permission, false);
        _expectText(_locked);
        _expectNoPhoto();
        gate.complete();
        await app.settle();
        await _setPermission(app, permission, true);
        expect(_button(_gallery), findsOneWidget);
        _expectNoPhoto();
        expect(server.uploadCalls, hasLength(1));
        expect(tester.takeException(), isNull);
      });

      qaTest('mất $permission khi đang chụp: không nhận, không tải', (
        tester,
      ) async {
        final server = _server();
        final app = await _openForm(tester, server);
        final gate = app.picker.gate = Completer<void>();
        await _choose(app, [jpeg(1)], _camera);
        app.background();
        server.users.first.permissions.remove(permission);
        gate.complete();
        app.foreground();
        await app.settle();
        _expectText(_locked);
        _expectNoPhoto();
        expect(server.uploadCalls, isEmpty);
      });
    }

    qaTest('máy chủ rút quyền giữa dãy, app chưa biết: không ảnh nào lọt, '
        'không mở được hộp thu', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _fill(app);
      final gate = _holdUpload(server);
      await _choose(app, [jpeg(1), jpeg(2)]);
      server.users.first.permissions.remove(permPay);
      gate.complete();
      await app.settle();
      expect(server.bills, hasLength(1));
      expect(_canPress(tester, _review), isFalse);
      await _reopen(app);
      _expectText(_locked);
      _expectNoPhoto();
    });

    for (final (name, end) in <(String, Future<void> Function(QaApp app))>[
      (
        'hết phiên',
        (app) async {
          app.server.revokeAllSessions();
          await _reopen(app);
        },
      ),
      ('đăng xuất', _logOut),
    ]) {
      qaTest('$name khi đang tải, người khác vào đúng đơn đó: không còn ảnh, '
          'không tải tiếp', (tester) async {
        final server = _server();
        final app = await _openForm(tester, server);
        await _fill(app);
        final gate = _holdUpload(server);
        await _choose(app, [jpeg(1), jpeg(2)]);
        final clears = app.picker.clears;
        await end(app);
        expect(loginButton, findsOneWidget);
        expect(app.picker.clears, clears + 1);
        _expectNoPhoto();
        await app.logIn(server.users.last);
        await _toForm(app);
        gate.complete();
        await app.settle();
        _expectNoPhoto();
        expect(app.allText, isNot(contains('100.000')));
        expect(server.uploadCalls, hasLength(1));
        expect(tester.takeException(), isNull);
      });

      qaTest('$name khi đang chụp, người khác vào rồi ảnh mới về: ảnh không '
          'sang người sau', (tester) async {
        final server = _server();
        final app = await _openForm(tester, server);
        final gate = app.picker.gate = Completer<void>();
        await _choose(app, [jpeg(1)], _camera);
        await end(app);
        await app.logIn(server.users.last);
        await _toForm(app);
        gate.complete();
        await app.settle();
        _expectNoPhoto();
        expect(server.uploadCalls, isEmpty);
        // Người sau vẫn chọn ảnh của mình được
        app.picker.gate = null;
        await _choose(app, [jpeg(2)]);
        expect(_stateOf(tester, 1), 'đã tải xong');
        expect(server.bills.values.single.uploadedBy, 2);
      });
    }

    qaTest('phiên bị khoá, chính lần tải nhận 401: về đăng nhập, không gửi '
        'ảnh kế tiếp khi không còn token', (tester) async {
      final server = _server();
      final app = await _openForm(tester, server);
      final gate = _holdUpload(server);
      await _choose(app, [jpeg(1), jpeg(2), jpeg(3)]);
      server.revokeAllSessions();
      gate.complete();
      await app.settle();
      expect(loginButton, findsOneWidget);
      _expectNoPhoto();
      expect(server.bills, hasLength(1));
      expect(
        server.uploadCalls.where((c) => c.bearer == null),
        isEmpty,
        reason: 'gửi ảnh bill khi đã hết phiên',
      );
    });

    qaTest('chính người đó đăng xuất rồi vào lại: không còn ảnh cũ', (
      tester,
    ) async {
      final server = _server();
      final app = await _openForm(tester, server);
      await _choose(app, [jpeg(1)]);
      expect(_stateOf(tester, 1), 'đã tải xong');
      await _logOut(app);
      await app.logIn(server.users.first);
      await _toForm(app);
      _expectNoPhoto();
      expect(server.uploadCalls, hasLength(1));
    });
  });

  qaTest('công tắc tắt: mở đơn, ẩn hiện, đăng xuất đều không đụng bộ chọn ảnh, '
      'không gọi $_upload', (tester) async {
    tester.view.physicalSize = const Size(800, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = _server();
    final app = await QaApp.signedIn(
      tester,
      server,
      takePayment: false,
      picker: FakeBillPicker(),
    );
    await app.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Đặt phòng'),
      ),
    );
    await app.tap(find.textContaining(_guest).first);
    expect(_bar('Đơn $_code'), findsOneWidget);
    for (final label in [_take, _camera, _gallery]) {
      expect(_button(label), findsNothing);
    }
    await _reopen(app);
    await _logOut(app);
    expect(app.picker.limits, isEmpty);
    expect(app.picker.clears, 0);
    expect(server.calls.where((c) => c.path.startsWith(_upload)), isEmpty);
  });
}
