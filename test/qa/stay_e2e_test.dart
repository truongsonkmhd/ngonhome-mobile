// QA F012: nhận phòng, trả phòng, hoàn tác trả phòng. Chạy cả app thật với máy
// chủ giả chép StayService, trên bản cũ và bản mới. Mã đơn, tên khách, số điện
// thoại, số tiền đều là giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _stayPerms = {permCheckIn, permCheckOut, permUndo};
const _base = {
  ...{permShort, permFull, permBooking, permCreate, permClean, permDirty},
  ..._stayPerms,
};
const _full = {..._base, permMoney, permContact, permPay};
const _noMoney = {..._base, permContact, permPay};

const _in = 'Nhận phòng';
const _out = 'Trả phòng';
const _undo = 'Hoàn tác trả phòng';
const _doUndo = 'Hoàn tác';
const _resend = 'Gửi lại';
const _close = 'Đóng';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _lateDone = 'Lệnh vừa gửi có thể đã được ghi';
const _reason = 'Bấm nhầm đơn mẫu';

/// Số Còn lại đặt riêng để dò rò rỉ.
const _debt = 654321;

DateTime _ago(num hours) =>
    DateTime.now().subtract(Duration(minutes: (hours * 60).round()));

/// Như [_ago] nhưng không lùi sang hôm qua, để chạy sau nửa đêm vẫn đúng.
DateTime _agoToday(num hours) {
  final (at, start) = (_ago(hours), qaDayStart(todayInVietnam()));
  return at.isBefore(start) ? start : at;
}

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// 401 mới, phòng sạch; 402 đang ở, quá giờ, đủ tiền; 403 đang ở, còn thiếu;
/// 404 đã trả, phòng bẩn; 405 mới, chưa xếp phòng; 406 mới, phòng bẩn; 407 đang
/// ở, thu thừa; 408 huỷ; 409 không đến.
QaServer _server(QaBackend backend, {Set<String> permissions = _full}) =>
    QaServer(users: [_user(1, permissions), _user(2, _full)])
      ..backend = backend
      ..rooms = [
        QaRoom(1, '301', 'CLEAN', changedAt: _ago(3)),
        QaRoom(2, '302', 'CLEAN', changedAt: _ago(30)),
        QaRoom(3, '303', 'DIRTY', changedAt: _ago(3)),
        QaRoom(4, '304', 'DIRTY', changedAt: _ago(1)),
        QaRoom(5, '501', 'CLEAN', facilityId: 2, changedAt: _ago(30)),
        QaRoom(6, '502', 'CLEAN', facilityId: 2, changedAt: _ago(30)),
        QaRoom(7, '503', 'CLEAN', facilityId: 2, changedAt: _ago(30)),
      ]
      ..customers = [QaCustomer(61, 'Trần Mẫu Hai', phone: '0900 000 402')]
      ..bookings = [
        QaBooking(
          401,
          1,
          checkIn: _ago(0.1),
          // Luôn là ngày mai, kể cả khi chạy test lúc nửa đêm
          checkOut: _ago(-24),
          guestName: 'Nguyễn Mẫu Một',
          balance: _debt,
          phone: '0900 000 401',
        ),
        QaBooking(
          402,
          2,
          checkIn: _ago(20),
          checkOut: _agoToday(0.5),
          status: 'IN_STAY',
          guestName: 'Trần Mẫu Hai',
          actualIn: _ago(19.9),
          customerId: 61,
          roomCharge: 1234000,
          phone: '0900 000 402',
        ),
        QaBooking(
          403,
          5,
          checkIn: _ago(20),
          checkOut: _ago(0.6),
          status: 'IN_STAY',
          guestName: 'Lê Mẫu Ba',
          actualIn: _ago(20),
          balance: _debt,
        ),
        QaBooking(
          404,
          4,
          checkIn: _ago(30),
          checkOut: _agoToday(1.5),
          status: 'COMPLETED',
          guestName: 'Phạm Mẫu Bốn',
          actualIn: _ago(30),
          actualOut: _ago(1),
          roomCharge: 1234000,
        ),
        QaBooking(
          405,
          6,
          checkIn: _ago(0.2),
          checkOut: _ago(-20),
          guestName: 'Đỗ Mẫu Năm',
          unassigned: true,
        ),
        QaBooking(
          406,
          3,
          checkIn: _ago(0.2),
          checkOut: _ago(-20),
          guestName: 'Võ Mẫu Sáu',
        ),
        QaBooking(
          407,
          6,
          checkIn: _ago(20),
          checkOut: _ago(0.7),
          status: 'IN_STAY',
          guestName: 'Hồ Mẫu Bảy',
          actualIn: _ago(20),
          balance: -_debt,
        ),
        QaBooking(
          408,
          7,
          checkIn: _ago(-1),
          checkOut: _ago(-20),
          status: 'CANCELLED',
          guestName: 'Bùi Mẫu Tám',
        ),
        QaBooking(
          409,
          7,
          checkIn: _ago(5),
          checkOut: _ago(-3),
          status: 'NO_SHOW',
          guestName: 'Cao Mẫu Chín',
        ),
      ];

/// Khách sau đang ở phòng 304.
QaBooking _nextGuest({double out = -20}) => QaBooking(
  420,
  4,
  checkIn: _ago(0.8),
  checkOut: _ago(out),
  status: 'IN_STAY',
  guestName: 'Đinh Mẫu Sau',
  actualIn: _ago(0.7),
);

typedef _Case = ({
  int code,
  String label,
  String submit,
  String command,
  String from,
  String to,
  String done,
  String permission,
});

const _Case _checkIn = (
  code: 401,
  label: _in,
  submit: _in,
  command: 'check-in',
  from: 'NEW',
  to: 'IN_STAY',
  done: 'Đã nhận phòng 301',
  permission: permCheckIn,
);
const _Case _checkOut = (
  code: 402,
  label: _out,
  submit: _out,
  command: 'check-out',
  from: 'IN_STAY',
  to: 'COMPLETED',
  done: 'Đã trả phòng 302',
  permission: permCheckOut,
);
const _Case _undoOut = (
  code: 404,
  label: _undo,
  submit: _doUndo,
  command: 'undo-check-out',
  from: 'COMPLETED',
  to: 'IN_STAY',
  done: 'Đã hoàn tác trả phòng 304',
  permission: permUndo,
);
const _cases = [_checkIn, _checkOut, _undoOut];

const _badge = {
  'NEW': 'Mới',
  'IN_STAY': 'Đang lưu trú',
  'COMPLETED': 'Hoàn thành',
};

final _dialog = find.byType(AlertDialog);
Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);
Finder _inDialog(Finder f) => find.descendant(of: _dialog, matching: f);
Finder _bar(String title) => find.widgetWithText(AppBar, title);
Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(_button(label)).enabled;

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _go(QaApp app, String label) async {
  if (_tab(label).evaluate().isNotEmpty) {
    await app.tap(_tab(label));
  } else {
    await app.tap(_tab('Thêm'));
    final row = find.widgetWithText(ListTile, label);
    await app.tester.ensureVisible(row);
    await app.tap(row);
  }
  expect(_bar(label), findsOneWidget);
}

/// Mở app rồi vào màn [label].
Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, {
  String label = 'Đặt phòng',
}) async {
  _screen(tester, const Size(800, 4000));
  final app = await QaApp.signedIn(tester, server);
  await _go(app, label);
  return app;
}

Future<void> _openDetail(QaApp app, int code) async {
  await app.tap(
    find
        .ancestor(
          of: find.textContaining(RegExp('(Đơn|đơn) $code(?!\\d)')),
          matching: find.byType(InkWell),
        )
        .first,
  );
  expect(_bar('Đơn $code'), findsOneWidget);
}

Future<QaApp> _openOrder(WidgetTester tester, QaServer server, int code) async {
  final app = await _open(tester, server);
  await _openDetail(app, code);
  return app;
}

/// Bấm nút ở đáy chi tiết đơn, chờ hộp.
Future<void> _ask(QaApp app, _Case c) async {
  await app.tap(_button(c.label));
  expect(_dialog, findsOneWidget);
  if (c.command == 'undo-check-out') {
    await app.tester.enterText(_inDialog(find.byType(TextField)), _reason);
    await app.tester.pump();
  }
}

Future<void> _press(QaApp app, String label) =>
    app.tap(_inDialog(_button(label)));

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

void _reopen(QaApp app) => app
  ..background()
  ..foreground();

/// Giữ câu trả lời của lệnh nhận, trả, hoàn tác kế tiếp.
Completer<void> _holdStay(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || c.method != 'POST' || !c.path.startsWith('/api/orders/')) {
      return null;
    }
    held = true;
    return gate;
  };
  return gate;
}

void _expectBadge(String status) => expect(
  find.descendant(of: find.byType(ListView), matching: find.text(status)),
  findsOneWidget,
);

/// Câu trong hộp và dưới nút.
void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget);

/// Mọi lần gửi trong một hộp giống hệt nhau, và đúng một lần được ghi.
void _expectSentOnce(QaServer server, _Case c, {required int sends}) {
  final sent = server.stayCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((s) => s.path).toSet(), {
    '/api/orders/${c.code}/${c.command}',
  });
  expect(sent.map((s) => s.key).toSet(), hasLength(1));
  expect(sent.map((s) => s.raw).toSet(), hasLength(1));
  expect(server.stayWrites.where((w) => w.code == c.code), [
    (code: c.code, command: c.command, by: 'letan.1'),
  ]);
  expect(
    server.notifications,
    hasLength(c.command == 'undo-check-out' ? 0 : 1),
  );
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}'),
  RegExp(r'654321|1234000'),
  RegExp(r'\d\s*(₫|đ|đồng)(?!\p{L})', unicode: true),
  RegExp('Còn thiếu|còn thiếu|thu thừa|Còn lại|Còn phải hoàn|Tổng đơn|Đã thu'),
];

/// Không số tiền nào trên màn lẫn với trình đọc màn hình.
void _expectNoMoney(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final sign in _moneySigns) {
      expect(text, isNot(contains(sign)));
    }
  }
}

/// Chạy trên máy chủ đang dùng và máy chủ mới. [skip] là lỗi của app đã báo,
/// chưa sửa; chạy thử bằng --dart-define=QA_KNOWN_BUGS=true.
void _both(
  String name,
  Future<void> Function(WidgetTester tester, QaBackend backend) body, {
  List<QaBackend> on = const [QaBackend.old, QaBackend.current],
  String? skip,
}) {
  for (final backend in on) {
    if (skip == null || const bool.fromEnvironment('QA_KNOWN_BUGS')) {
      qaTest('$name [${backend.name}]', (tester) => body(tester, backend));
    } else {
      testWidgets(
        '$name [${backend.name}] (lỗi đã báo: $skip)',
        (_) async {},
        skip: true,
      );
    }
  }
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;

    (int, Map<String, Object?>) send(
      String path, {
      Map<String, Object?> body = const {},
      String? key,
      QaUser? by,
    }) {
      final (status, json) = server.act(
        by ?? user,
        'POST',
        path,
        body: body,
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Map<String, Object?>) read(
      String path, [
      Map<String, String> query = const {},
    ]) {
      final (status, json) = server.act(user, 'GET', path, query: query);
      return (status, (json! as Map).cast());
    }

    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    for (final backend in QaBackend.values) {
      group('${backend.name}:', () {
        setUp(() {
          server = _server(backend);
          user = server.users.first;
        });

        test('khoá: gửi lại trả kết quả cũ, khác thân 422, bị từ chối thì '
            'không lưu khoá, mỗi người một khoá', () {
          const path = '/api/orders/404/undo-check-out';
          const key = 'khoa-mau-1';
          Map<String, Object?> body(String reason) => {
            'version': 1,
            'reason': reason,
          };
          final first = send(path, body: body('A'), key: key);
          expect((first.$1, first.$2['status']), (200, 'IN_STAY'));
          server.checkOut(404);
          final again = send(path, body: body('A'), key: key);
          expect(jsonEncode(again.$2), jsonEncode(first.$2));
          expect(server.booking(404).status, 'COMPLETED');
          expect(codeOf(send(path, body: body('B'), key: key)), (
            422,
            'IDEMPOTENCY_KEY_REUSED',
          ));
          expect(
            send(path, body: body('B'), key: key, by: server.users.last).$1,
            409,
          );

          const dirty = '/api/orders/406/check-in';
          expect(codeOf(send(dirty, key: key)), (409, 'ROOM_NOT_CLEAN'));
          server.markByOther(3, 'CLEAN');
          expect(send(dirty, key: key).$1, 200);
          expect(codeOf(send(dirty, key: 'ngan')), (
            400,
            'IDEMPOTENCY_KEY_INVALID',
          ));
        });

        test('quyền xét trước thân; thân sai thì 400', () {
          const path = '/api/orders/404/undo-check-out';
          user.permissions = {..._full}..remove(permUndo);
          expect(codeOf(send(path)), (403, 'FORBIDDEN'));
          user.permissions = {..._full};
          for (final body in [
            <String, Object?>{},
            {'reason': 'A'},
            {'version': 1},
            {'version': 1, 'reason': '  '},
            {'version': 1, 'reason': 'x' * 501},
          ]) {
            expect(codeOf(send(path, body: body)), (400, 'VALIDATION_FAILED'));
          }
          expect(send(path, body: {'version': 1, 'reason': 'x' * 500}).$1, 200);
          for (final (path, permission) in [
            ('401/check-in', permCheckIn),
            ('402/check-out', permCheckOut),
          ]) {
            user.permissions = {..._full}..remove(permission);
            expect(send('/api/orders/$path').$1, 403);
          }
          expect(server.stayWrites, hasLength(1));
        });

        test(
          'chuyển trạng thái: đích rồi thì trả đơn, không ghi; sai thì 409',
          () {
            const undoBody = {'version': 1, 'reason': 'A'};
            (int, Object?) ask(int code, String command) => codeOf(
              send(
                '/api/orders/$code/$command',
                body: command == 'undo-check-out' ? undoBody : const {},
              ),
            );
            const wrong = (409, 'INVALID_STATUS_TRANSITION');
            expect(ask(402, 'check-in'), (200, 402));
            expect(ask(404, 'check-out'), (200, 404));
            expect(ask(402, 'undo-check-out'), (200, 402));
            for (final code in [404, 408, 409]) {
              expect(ask(code, 'check-in'), wrong);
            }
            for (final code in [401, 408, 409]) {
              expect(ask(code, 'check-out'), wrong);
              expect(ask(code, 'undo-check-out'), wrong);
            }
            expect(ask(405, 'check-in'), (409, 'ORDER_UNASSIGNED'));
            expect(ask(999, 'check-in'), (404, 'NOT_FOUND'));
            expect(server.stayWrites, isEmpty);
            expect(server.writes, isEmpty);
            expect(server.notifications, isEmpty);
          },
        );

        test(
          'chưa cân tiền: câu và details có số, cả khi thiếu money.view',
          () {
            user.permissions = {..._noMoney};
            final short = send('/api/orders/403/check-out').$2;
            expect(short['code'], 'BALANCE_NOT_ZERO');
            expect(
              short['message'],
              'Đơn 403 còn thiếu 654.321 đồng, chưa trả phòng được.',
            );
            expect(short['details'], {'balance': _debt});
            final extra = send('/api/orders/407/check-out').$2;
            expect(extra['message'], contains('thu thừa 654.321 đồng'));
            expect(extra['details'], {'balance': -_debt});
          },
        );

        test('câu trả lời lọc theo quyền lúc trả, kể cả lần gửi lại', () {
          const key = 'khoa-mau-2';
          final full = send('/api/orders/401/check-in', key: key).$2;
          expect(full['money'], isNotNull);
          expect(full['customerPhone'], '0900 000 401');
          user.permissions = {..._base};
          final less = send('/api/orders/401/check-in', key: key).$2;
          expect(less['money'], isNull);
          expect(less['customerPhone'], isNull);
          expect(less['payments'], isEmpty);
          expect(server.stayWrites, hasLength(1));
        });

        test('phiên bản cũ thì 409; đã về đích thì không xét phiên bản', () {
          const path = '/api/orders/404/undo-check-out';
          server.booking(404).version = 5;
          expect(codeOf(send(path, body: {'version': 4, 'reason': 'A'})), (
            409,
            'VERSION_CONFLICT',
          ));
          expect(send(path, body: {'version': 5, 'reason': 'A'}).$1, 200);
          expect(server.booking(404).version, 6);
          expect(send(path, body: {'version': 5, 'reason': 'A'}).$1, 200);
          expect(server.booking(404).version, 6);
        });

        test('phòng đã có khách sau', () {
          const path = '/api/orders/404/undo-check-out';
          server.bookings.add(_nextGuest());
          server.room(4).status = 'CLEAN';
          final reply = send(path, body: {'version': 1, 'reason': 'A'});
          if (backend == QaBackend.old) {
            expect(reply.$1, 200);
          } else {
            expect(codeOf(reply), (409, 'CONFIRMATION_REQUIRED'));
            expect(reply.$2['message'], contains('khách của đơn 420'));
            expect(reply.$2['details'], {'orderCode': 420, 'roomId': 4});
            expect(server.stayWrites, isEmpty);
            expect(
              send(
                path,
                body: {'version': 1, 'reason': 'A', 'confirm': true},
              ).$1,
              200,
            );
          }
          expect(send('/api/orders/404/check-out').$1, 200);
          expect(
            server.room(4).status,
            backend == QaBackend.old ? 'DIRTY' : 'CLEAN',
          );
        });

        test('khách sau quá giờ trả hơn 12 giờ là đơn kẹt', () {
          server.bookings.add(_nextGuest(out: 12.5));
          expect(
            send(
              '/api/orders/404/undo-check-out',
              body: {'version': 1, 'reason': 'A'},
            ).$1,
            200,
          );
        });

        test('khách khác đã ở rồi trả giữa hai lần: trả lại không làm bẩn', () {
          server.room(4).status = 'CLEAN';
          server.undoCheckOut(404);
          server.bookings.add(
            QaBooking(
              421,
              4,
              checkIn: _ago(0.9),
              checkOut: _ago(0.1),
              status: 'COMPLETED',
              actualIn: _ago(0.8),
            ),
          );
          server.checkOut(404);
          expect(
            server.room(4).status,
            backend == QaBackend.old ? 'DIRTY' : 'CLEAN',
          );
        });

        test('V15: việc Dọn trả đã xong: bản mới mở lại khi trả lại', () {
          server.tasks = [QaTask(1, 'CHECKOUT', orderCode: 404)];
          server.markByOther(4, 'CLEAN');
          expect(server.taskOf(404, 'CHECKOUT')!.status, 'DONE');
          server
            ..undoCheckOut(404)
            ..checkOut(404);
          expect(server.room(4).status, 'DIRTY');
          expect(
            server.taskOf(404, 'CHECKOUT')!.status,
            backend == QaBackend.old ? 'DONE' : 'PENDING',
          );
        });

        test('đơn quá giờ: bản mới để đơn vừa quá giờ đứng đầu', () {
          server.booking(402).balance = 1;
          final codes = [
            for (final o
                in read('/api/orders/overdue').$2['withBalance']! as List)
              (o as Map)['code'],
          ];
          expect(
            codes,
            backend == QaBackend.old ? [407, 403, 402] : [402, 403, 407],
          );
        });

        test('PR 13: danh bạ, báo cáo nợ, tìm phòng', () {
          final isNext = backend == QaBackend.next;
          user.permissions = {..._full}..remove(permContact);
          for (final path in ['/api/customers', '/api/customers/61/stays']) {
            expect(read(path).$1, isNext ? 403 : 200);
          }

          user.permissions = {permReport, permMoney};
          final range = {'from': todayInVietnam(-1), 'to': todayInVietnam()};
          final debts = read('/api/reports/debts', range).$2;
          expect(debts['rows'], hasLength(isNext ? 0 : 1));
          expect(debts['totals'], containsPair('count', 1));
          expect(debts['truncated'], isFalse);
          expect(
            read('/api/reports/debts', {...range, 'q': 'Lê'}).$1,
            isNext ? 403 : 200,
          );
          user.permissions.add(permBooking);
          for (final (q, count) in [('Lê', 1), ('40', 1), ('99', 0)]) {
            final found = read('/api/reports/debts', {...range, 'q': q}).$2;
            expect(found['rows'], hasLength(count), reason: q);
          }

          user.permissions = {..._full};
          List<Object?> free(num from) => [
            for (final r
                in read('/api/availability', {
                      'checkInAt': qaInstant(_ago(from)),
                      'checkOutAt': qaInstant(_ago(from - 3)),
                    }).$2['rooms']!
                    as List)
              (r as Map)['roomCode'],
          ];
          // 302 quá giờ trả 30 phút, đã hết giờ dọn trên giấy
          expect(free(-0.2).contains('302'), !isNext);
          expect(free(-0.6), contains('302'));
          server.booking(402).checkOut = _ago(12.5);
          expect(free(-0.2), contains('302'));
        });
      });
    }
  });

  group('V1, V3, V5: nút:', () {
    for (final (backend, missing) in [
      (QaBackend.old, <String>{}),
      (QaBackend.current, <String>{}),
      for (final p in _stayPerms) (QaBackend.current, {p}),
      (QaBackend.current, _stayPerms),
    ]) {
      qaTest('V1: mỗi trạng thái đúng một nút, thiếu $missing '
          '[${backend.name}]', (tester) async {
        final server = _server(backend, permissions: _full.difference(missing));
        final app = await _open(tester, server);
        for (final (code, label, permission) in [
          (401, _in, permCheckIn),
          (402, _out, permCheckOut),
          (404, _undo, permUndo),
          (408, '', ''),
          (409, '', ''),
        ]) {
          await _openDetail(app, code);
          for (final other in [_in, _out, _undo]) {
            final shown = other == label && !missing.contains(permission);
            expect(
              _button(other),
              shown ? findsOneWidget : findsNothing,
              reason: '$code $other',
            );
            if (shown) expect(_enabled(tester, other), isTrue);
          }
          await _back(app);
        }
        expect(server.stayCalls, isEmpty);
      });
    }

    _both(
      'V3, V5: chưa xếp phòng, còn thiếu, thu thừa: nút khoá kèm đúng câu',
      (tester, backend) async {
        final server = _server(backend);
        final app = await _open(tester, server);
        for (final (code, label, text) in [
          (
            405,
            _in,
            'Đơn chưa xếp phòng. Xếp phòng trên web rồi mới nhận phòng.',
          ),
          (403, _out, 'Còn thiếu 654.321 đ, thu đủ rồi mới trả phòng được.'),
          (
            407,
            _out,
            'Còn phải hoàn 654.321 đ cho khách rồi mới trả phòng được.',
          ),
        ]) {
          await _openDetail(app, code);
          expect(find.text(text), findsOneWidget);
          expect(_enabled(tester, label), isFalse);
          await tester.tap(_button(label), warnIfMissed: false);
          await app.settle();
          expect(_dialog, findsNothing);
          await _back(app);
        }
        expect(server.stayCalls, isEmpty);
      },
    );

    _both('V1: đơn còn nợ vẫn nhận phòng được', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 401);
      expect(app.allText, contains('654.321'));
      await _ask(app, _checkIn);
      await _press(app, _in);
      expect(find.text(_checkIn.done), findsOneWidget);
    });
  });

  group('V2: đúng lệnh, trạng thái chỉ đổi khi máy chủ nhận:', () {
    for (final c in _cases) {
      _both(c.label, (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        final before = server.calls.length;
        await _ask(app, c);
        // Hỏi lại quyền rồi đơn ngay trước khi mở hộp
        expect(server.calls.skip(before).map((s) => s.path), [
          '/api/auth/me',
          '/api/orders/${c.code}',
        ]);
        expect(server.stayCalls, isEmpty);

        final gate = _holdStay(server);
        await _press(app, c.submit);
        final sent = server.stayCalls.single;
        expect(
          (sent.method, sent.path),
          ('POST', '/api/orders/${c.code}/${c.command}'),
        );
        expect(sent.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
        expect(
          sent.raw,
          c.command == 'undo-check-out'
              ? '{"version":1,"reason":"$_reason"}'
              : isEmpty,
        );
        expect(sent.query, isEmpty);
        // Máy chủ đã ghi nhưng app chưa biết: chưa được đổi gì
        expect(server.booking(c.code).status, c.to);
        _expectBadge(_badge[c.from]!);
        expect(app.allText, isNot(contains(c.done)));
        expect(find.text('Đang gửi…'), findsOneWidget);

        final reads = server.orderDetails.length;
        gate.complete();
        await app.settle();
        expect(_dialog, findsNothing);
        expect(server.orderDetails.length, reads + 1);
        _expectBadge(_badge[c.to]!);
        expect(find.text(c.done), findsOneWidget);
        _expectSentOnce(server, c, sends: 1);
        expect(server.commands, isEmpty);
      });
    }

    _both('hộp nêu phòng, cơ sở, khách, giờ; hộp trả có tiền', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _open(tester, server);
      for (final (c, texts) in [
        (_checkIn, ['Nhận phòng đơn 401', 'Phòng 301', 'Khách Nguyễn Mẫu Một']),
        (
          _checkOut,
          [
            'Trả phòng đơn 402',
            'Phòng 302',
            'Khách Trần Mẫu Hai',
            'Tổng đơn: 1.234.000 đ',
            'Đã thu: 1.234.000 đ',
            'Còn lại: 0 đ',
          ],
        ),
        (
          _undoOut,
          ['Hoàn tác trả phòng đơn 404', 'Phòng 304', 'Khách Phạm Mẫu Bốn'],
        ),
      ]) {
        await _openDetail(app, c.code);
        await _ask(app, c);
        for (final text in [...texts, 'Cơ sở Mẫu Một']) {
          expect(_inDialog(find.text(text)), findsOneWidget, reason: text);
        }
        await _press(app, 'Huỷ');
        expect(_dialog, findsNothing);
        expect(_enabled(tester, c.label), isTrue);
        await _back(app);
      }
      expect(server.stayCalls, isEmpty);
    });
  });

  group('V4: phòng chưa dọn:', () {
    for (final origin in ['Đặt phòng', 'Đơn quá giờ', 'Khách lưu trú']) {
      _both('từ $origin: câu máy chủ, Mở Dọn phòng, Back về lại $origin', (
        tester,
        backend,
      ) async {
        final server = _server(backend);
        final app = await _open(tester, server, label: origin);
        await _openDetail(app, 406);
        await _ask(app, _checkIn);
        await _press(app, _in);
        _expectText('Phòng 303 chưa dọn, chưa nhận phòng được.');
        expect(_inDialog(_button(_resend)), findsNothing);
        expect(_inDialog(_button(_in)), findsNothing);
        expect(server.booking(406).status, 'NEW');
        // Chạm đúp vẫn chỉ mở một lần
        final go = _inDialog(_button('Mở Dọn phòng'));
        await tester.tap(go);
        await tester.tap(go, warnIfMissed: false);
        await app.settle();
        expect(roomsBar, findsOneWidget);
        expect(find.text('Phòng 303'), findsOneWidget);
        expect(find.text('Phòng 501'), findsNothing);
        await _back(app);
        expect(_bar(origin), findsOneWidget);
        expect(_dialog, findsNothing);
        expect(server.stayWrites, isEmpty);
      });
    }

    _both('không vào được Dọn phòng thì không có nút; Đóng rồi nhận lại được', (
      tester,
      backend,
    ) async {
      final server = _server(
        backend,
        permissions: {..._full}
          ..remove(permClean)
          ..remove(permDirty),
      );
      final app = await _openOrder(tester, server, 406);
      await _ask(app, _checkIn);
      await _press(app, _in);
      _expectText('chưa dọn');
      expect(find.text('Mở Dọn phòng'), findsNothing);
      await _press(app, _close);
      _expectBadge('Mới');
      server.markByOther(3, 'CLEAN');
      await _ask(app, _checkIn);
      await _press(app, _in);
      expect(find.text('Đã nhận phòng 303'), findsOneWidget);
      expect(server.stayCalls.map((c) => c.key).toSet(), hasLength(2));
    });
  });

  group('V6: thiếu money.view không thấy số tiền:', () {
    for (final code in [403, 407]) {
      _both('đơn $code: nút mở, máy chủ từ chối, câu không có số', (
        tester,
        backend,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server(backend, permissions: _noMoney);
        final app = await _openOrder(tester, server, code);
        _expectNoMoney(app);
        expect(_enabled(tester, _out), isTrue);
        await app.tap(_button(_out));
        _expectNoMoney(app);
        await _press(app, _out);
        expect(server.stayCalls.single.status, 409);
        _expectText('Nhờ người thu tiền kiểm tra.');
        _expectNoMoney(app);
        expect(_inDialog(_button(_resend)), findsNothing);
        await _press(app, _close);
        _expectNoMoney(app);
        _expectBadge('Đang lưu trú');
        handle.dispose();
      });
    }

    _both('cả ba lệnh, máy chủ lỡ trả thừa tiền: vẫn không hiện', (
      tester,
      backend,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server(backend, permissions: _noMoney)..leakMoney = true;
      final app = await _open(tester, server);
      for (final c in _cases) {
        await _openDetail(app, c.code);
        _expectNoMoney(app);
        await _ask(app, c);
        _expectNoMoney(app);
        await _press(app, c.submit);
        expect(find.text(c.done), findsOneWidget);
        _expectNoMoney(app);
        await _back(app);
        _expectNoMoney(app);
      }
      handle.dispose();
    });

    _both('vừa bị rút money.view khi hộp trả đang mở: câu từ chối không có số '
        'máy chủ vừa trả', (tester, backend) async {
      final handle = tester.ensureSemantics();
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.booking(402).balance = 98765;
      server.users.first.permissions.remove(permMoney);
      await _press(app, _out);
      for (final text in [app.allText, app.allSemantics]) {
        expect(text, isNot(contains('98.765')));
        expect(text, isNot(contains('98765')));
      }
      await _press(app, _close);
      _expectNoMoney(app);
      handle.dispose();
    });

    _both('được xem tiền: đơn vừa phát sinh nợ thì đóng hộp thấy số mới', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.booking(402).balance = 98000;
      await _press(app, _out);
      _expectText('Đóng để xem số còn lại.');
      await _press(app, _close);
      _expectText('Còn thiếu 98.000 đ');
      expect(_enabled(tester, _out), isFalse);
      expect(server.stayWrites, isEmpty);
    });
  });

  group('V7: bấm nhiều lần:', () {
    for (final c in _cases) {
      _both('${c.label}: chạm đúp nút, chạm đúp trong hộp, Back và chạm ngoài '
          'khi đang gửi: một lệnh', (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await tester.tap(_button(c.label));
        await tester.tap(_button(c.label), warnIfMissed: false);
        await tester.pump();
        await tester.tap(_button('Đang tải lại đơn…'), warnIfMissed: false);
        await app.settle();
        expect(_dialog, findsOneWidget);
        if (c == _undoOut) {
          await tester.enterText(_inDialog(find.byType(TextField)), _reason);
          await tester.pump();
        }
        final gate = _holdStay(server);
        final go = _inDialog(_button(c.submit));
        await tester.tap(go);
        await tester.tap(go, warnIfMissed: false);
        await tester.pump();
        await tester.tap(_inDialog(_button('Đang gửi…')), warnIfMissed: false);
        await tester.tap(_inDialog(_button('Huỷ')), warnIfMissed: false);
        await tester.tapAt(const Offset(5, 5));
        await _back(app);
        expect(_dialog, findsOneWidget);
        gate.complete();
        await app.settle();
        expect(_dialog, findsNothing);
        expect(_bar('Đơn ${c.code}'), findsOneWidget);
        _expectSentOnce(server, c, sends: 1);
      });
    }

    _both('chạm đúp Huỷ, Đóng: chỉ đóng hộp, vẫn ở chi tiết đơn', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 406);
      for (final label in ['Huỷ', _close]) {
        await _ask(app, _checkIn);
        if (label == _close) await _press(app, _in);
        final f = _inDialog(_button(label));
        await tester.tap(f);
        await tester.tap(f, warnIfMissed: false);
        await app.settle();
        expect(_dialog, findsNothing);
        expect(_bar('Đơn 406'), findsOneWidget);
      }
    });

    _both('chạm ngoài hộp không đóng; Back khi chưa gửi thì đóng, không gửi', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 401);
      await _ask(app, _checkIn);
      await tester.tapAt(const Offset(5, 5));
      await app.settle();
      expect(_dialog, findsOneWidget);
      await _back(app);
      expect(_dialog, findsNothing);
      expect(_bar('Đơn 401'), findsOneWidget);
      expect(server.stayCalls, isEmpty);
    });

    _both('bấm rồi Back ngay khi đang tải lại đơn: không mở hộp ở màn khác', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 401);
      await tester.tap(_button(_in));
      await tester.pump();
      await _back(app);
      expect(_bar('Đặt phòng'), findsOneWidget);
      expect(_dialog, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('V8: mất mạng:', () {
    for (final c in _cases) {
      _both('${c.label}: rơi trước khi tới máy chủ, gửi lại cùng khoá', (
        tester,
        backend,
      ) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await _ask(app, c);
        server.dropRequestOnce.add('/api/orders/${c.code}/${c.command}');
        await _press(app, c.submit);
        _expectText(_uncertain);
        expect(server.stayWrites, isEmpty);
        await _press(app, _resend);
        expect(find.text(c.done), findsOneWidget);
        _expectSentOnce(server, c, sends: 2);
      });

      _both('${c.label}: mất câu trả lời hai lần, gửi lại chỉ ghi một lần', (
        tester,
        backend,
      ) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await _ask(app, c);
        for (final label in [c.submit, _resend]) {
          server.loseReplyOnce.add('/api/orders/${c.code}/${c.command}');
          await _press(app, label);
          _expectText(_uncertain);
        }
        // Đã gửi thì khoá ô lý do, vì cùng khoá phải cùng thân
        if (c == _undoOut) {
          expect(
            tester.widget<TextField>(find.byType(TextField)).enabled,
            false,
          );
        }
        await _press(app, _resend);
        expect(find.text(c.done), findsOneWidget);
        _expectSentOnce(server, c, sends: 3);
      });

      _both('${c.label}: mất câu trả lời rồi Đóng: tải lại, thấy trạng thái '
          'mới, không mời bấm lại lệnh cũ', (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await _ask(app, c);
        server.loseReplyOnce.add('/api/orders/${c.code}/${c.command}');
        await _press(app, c.submit);
        await _press(app, _close);
        _expectBadge(_badge[c.to]!);
        expect(_button(c.label), findsNothing);
        _expectSentOnce(server, c, sends: 1);
      });
    }

    for (final (refusal, text) in [
      (QaRefusal.busy, 'Hệ thống đang bận, bấm thử lại.'),
      (QaRefusal.inProgress, 'đang được xử lý'),
      (QaRefusal.internal, _uncertain),
    ]) {
      _both('${refusal.name}: gửi lại cùng khoá', (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, 402);
        await _ask(app, _checkOut);
        server.refuseWriteOnce = refusal;
        await _press(app, _out);
        _expectText(text);
        await _press(app, _resend);
        _expectSentOnce(server, _checkOut, sends: 2);
      });
    }

    _both('chưa ghi được mà Đóng: không nói là máy chủ đã nhận', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.dropRequestOnce.add('/api/orders/402/check-out');
      await _press(app, _out);
      _expectText(_uncertain);
      await _press(app, _close);
      _expectBadge('Đang lưu trú');
      expect(app.allText, isNot(contains('Máy chủ đã nhận')));
      expect(find.text(_checkOut.done), findsNothing);
      expect(_enabled(tester, _out), isTrue);
    });

    _both('trả lời của đơn khác, hay không phải đơn: coi là chưa rõ', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      const path = '/api/orders/402/check-out';
      await _ask(app, _checkOut);
      server.replyInstead[path] = {'code': 403};
      await _press(app, _out);
      _expectText(_uncertain);
      server.replyInstead[path] = <String, Object?>{};
      await _press(app, _resend);
      _expectText(_uncertain);
      server.replyInstead.clear();
      await _press(app, _resend);
      expect(find.text(_checkOut.done), findsOneWidget);
      _expectSentOnce(server, _checkOut, sends: 3);
    });

    _both('hạn chờ 20 giây: báo chưa rõ, gửi lại cùng khoá', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      final gate = _holdStay(server);
      await _press(app, _out);
      await tester.pump(const Duration(seconds: 21));
      _expectText(_uncertain);
      await _press(app, _resend);
      gate.complete();
      await app.settle();
      _expectSentOnce(server, _checkOut, sends: 2);
      _expectBadge('Hoàn thành');
    });

    _both('ghi xong mà không tải lại được đơn: nói rõ, không ghi là đã đổi', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.down.add('/api/orders/402');
      await _press(app, _out);
      _expectText('Máy chủ đã nhận lệnh Trả phòng. Chưa tải lại được đơn');
      _expectBadge('Đang lưu trú');
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      server.down.clear();
      await tester.drag(find.byType(ListView), const Offset(0, 2000));
      await app.settle();
      _expectBadge('Hoàn thành');
      _expectSentOnce(server, _checkOut, sends: 1);
    });

    _both('không tải lại được đơn hay quyền thì không mở hộp', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 401);
      for (final path in ['/api/orders/401', '/api/auth/me']) {
        server.down
          ..clear()
          ..add(path);
        await app.tap(_button(_in));
        expect(_dialog, findsNothing);
        _expectText('Chưa tải lại được đơn');
      }
      server.down.clear();
      await _ask(app, _checkIn);
      expect(server.stayCalls, isEmpty);
    });
  });

  group('V9: phiên:', () {
    for (final c in _cases) {
      _both('${c.label}: token hết hạn giữa lệnh: làm mới, gửi lại cùng khoá', (
        tester,
        backend,
      ) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await _ask(app, c);
        final refreshes = server.refreshes.length;
        server.expireAccessTokens();
        await _press(app, c.submit);
        expect(find.text(c.done), findsOneWidget);
        expect(server.stayCalls.map((s) => s.status), [401, 200]);
        expect(server.refreshes.length, refreshes + 1);
        _expectSentOnce(server, c, sends: 2);
        app.expectNoReuse();
      });
    }

    _both(
      'mất câu trả lời, token hết hạn, gửi lại: vẫn cùng khoá, ghi một lần',
      (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, 402);
        await _ask(app, _checkOut);
        server.loseReplyOnce.add('/api/orders/402/check-out');
        await _press(app, _out);
        server.expireAccessTokens();
        await _press(app, _resend);
        expect(server.stayCalls.map((s) => s.status), [200, 401, 200]);
        _expectSentOnce(server, _checkOut, sends: 3);
        app.expectNoReuse();
      },
    );
  });

  group('V10: hai người cùng làm:', () {
    _both('người khác làm xong trước khi bấm: không mở hộp, thấy đơn mới', (
      tester,
      backend,
    ) async {
      for (final (c, other) in <(_Case, void Function(QaServer))>[
        (_checkIn, (s) => s.checkIn(401)),
        (_checkOut, (s) => s.checkOut(402)),
        (_undoOut, (s) => s.undoCheckOut(404)),
      ]) {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        other(server);
        await app.tap(_button(c.label));
        expect(_dialog, findsNothing);
        _expectText('Đơn vừa thay đổi');
        _expectBadge(_badge[c.to]!);
        expect(_button(c.label), findsNothing);
        expect(server.stayCalls, isEmpty);
      }
    });

    _both('đơn đổi khách, thêm nợ trước khi bấm: không dùng số cũ', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      server.booking(402).balance = 98000;
      await app.tap(_button(_out));
      expect(_dialog, findsNothing);
      _expectText('Còn thiếu 98.000 đ');
      expect(_enabled(tester, _out), isFalse);
    });

    _both('người khác làm xong khi hộp đang mở: coi là xong, không ghi lần '
        'hai', (tester, backend) async {
      for (final (c, other) in <(_Case, void Function(QaServer))>[
        (_checkIn, (s) => s.checkIn(401)),
        (_checkOut, (s) => s.checkOut(402)),
        (_undoOut, (s) => s.undoCheckOut(404)),
      ]) {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await _ask(app, c);
        other(server);
        await _press(app, c.submit);
        expect(find.text(c.done), findsOneWidget);
        _expectBadge(_badge[c.to]!);
        expect(server.stayWrites.map((w) => w.by), ['le.tan']);
      }
    });

    _both('mất câu trả lời khi trả, người khác hoàn tác, Gửi lại: theo đơn tải '
        'lại, không trả thêm lần nữa', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.loseReplyOnce.add('/api/orders/402/check-out');
      await _press(app, _out);
      server.undoCheckOut(402);
      await _press(app, _resend);
      expect(server.stayCalls.last.status, 200);
      _expectBadge('Đang lưu trú');
      _expectText('nhưng đơn vừa đổi tiếp');
      expect(find.text(_checkOut.done), findsNothing);
      expect(server.booking(402).status, 'IN_STAY');
      expect(server.stayWrites, hasLength(2));
    });

    _both('như trên nhưng Đóng: tải lại đơn trước khi cho bấm tiếp, hộp mới '
        'khoá mới', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.loseReplyOnce.add('/api/orders/402/check-out');
      await _press(app, _out);
      server.undoCheckOut(402);
      final reads = server.orderDetails.length;
      await _press(app, _close);
      expect(server.orderDetails.length, greaterThan(reads));
      _expectBadge('Đang lưu trú');
      await _ask(app, _checkOut);
      await _press(app, _out);
      expect(server.stayCalls.map((c) => c.key).toSet(), hasLength(2));
      _expectBadge('Hoàn thành');
    });

    _both(
      'đơn bị huỷ khi hộp nhận đang mở: câu máy chủ, đóng thì thấy Đã huỷ',
      (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, 401);
        await _ask(app, _checkIn);
        server.booking(401).status = 'CANCELLED';
        await _press(app, _in);
        _expectText('Đơn 401 đã huỷ, không nhận phòng được.');
        expect(_inDialog(_button(_resend)), findsNothing);
        await _press(app, _close);
        _expectBadge('Đã huỷ');
        expect(_button(_in), findsNothing);
      },
    );
  });

  group('V11: hoàn tác:', () {
    _both('thiếu lý do, chỉ dấu cách, quá 500 ký tự thì không gửi; đúng 500 '
        'thì gửi, bỏ dấu cách hai đầu', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 404);
      await app.tap(_button(_undo));
      final box = _inDialog(find.byType(TextField));
      await _press(app, _doUndo);
      _expectText('Hãy ghi lý do hoàn tác');
      await tester.enterText(box, '   ');
      await _press(app, _doUndo);
      _expectText('Hãy ghi lý do hoàn tác');
      await tester.enterText(box, 'x' * 501);
      await _press(app, _doUndo);
      _expectText('Lý do dài 501 ký tự');
      expect(server.stayCalls, isEmpty);
      await tester.enterText(box, '  ${'x' * 500} ');
      await tester.pump();
      await _press(app, _doUndo);
      expect(server.stayCalls.single.body, {'version': 1, 'reason': 'x' * 500});
      expect(server.stayCalls.single.status, 200);
    });

    _both('đơn vừa bị sửa khi hộp đang mở: 409, không gửi lại; hộp mới dùng '
        'phiên bản mới', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 404);
      await _ask(app, _undoOut);
      server.booking(404).version = 8;
      await _press(app, _doUndo);
      _expectText('vừa được người khác sửa');
      expect(_inDialog(_button(_resend)), findsNothing);
      expect(server.stayWrites, isEmpty);
      await _press(app, _close);
      await _ask(app, _undoOut);
      await _press(app, _doUndo);
      expect(server.stayCalls.last.body['version'], 8);
      expect(find.text(_undoOut.done), findsOneWidget);
    });

    _both('trả từ hôm khác thì nhắc báo cáo có thể đổi', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 404);
      server.booking(404).actualOut = _ago(26);
      await app.tap(_button(_undo));
      _expectText('Báo cáo đã xem trước đó có thể đổi');
    });

    _both('máy chủ cũ: phòng có khách sau vẫn hoàn tác, không gửi confirm', (
      tester,
      backend,
    ) async {
      final server = _server(backend)..bookings.add(_nextGuest());
      final app = await _openOrder(tester, server, 404);
      await _ask(app, _undoOut);
      await _press(app, _doUndo);
      expect(_dialog, findsNothing);
      expect(server.stayCalls.single.raw, isNot(contains('confirm')));
      expect(find.text(_undoOut.done), findsOneWidget);
    }, on: [QaBackend.old]);

    _both('phòng có khách sau: hỏi lần nữa; Huỷ thì không ghi', (
      tester,
      backend,
    ) async {
      final server = _server(backend)..bookings.add(_nextGuest());
      final app = await _openOrder(tester, server, 404);
      await _ask(app, _undoOut);
      await _press(app, _doUndo);
      _expectText('Phòng 304 đang có khách của đơn 420.');
      expect(_inDialog(find.textContaining(_reason)), findsOneWidget);
      await _press(app, 'Huỷ');
      _expectBadge('Hoàn thành');
      expect(server.stayWrites, isEmpty);
      expect(server.stayCalls, hasLength(1));
      expect(app.allText, isNot(contains('Đã hoàn tác')));
    }, on: [QaBackend.current, QaBackend.next]);

    _both('phòng có khách sau: Vẫn hoàn tác, mất câu trả lời, gửi lại; trả lại '
        'thì phòng của khách sau giữ nguyên', (tester, backend) async {
      final server = _server(backend)
        ..bookings.add(_nextGuest())
        ..room(4).status = 'CLEAN';
      final app = await _openOrder(tester, server, 404);
      await _ask(app, _undoOut);
      await _press(app, _doUndo);
      server.loseReplyOnce.add('/api/orders/404/undo-check-out');
      await _press(app, 'Vẫn hoàn tác');
      _expectText(_uncertain);
      await _press(app, _resend);
      expect(find.text(_undoOut.done), findsOneWidget);
      final sent = server.stayCalls.toList();
      expect(sent.map((c) => c.status), [409, 200, 200]);
      expect(sent[0].raw, isNot(contains('confirm')));
      expect(sent[1].body, {'version': 1, 'reason': _reason, 'confirm': true});
      expect(sent[2].raw, sent[1].raw);
      expect(sent[2].key, sent[1].key);
      expect(sent[0].key, isNot(sent[1].key));
      expect(server.stayWrites, hasLength(1));

      await app.tap(_button(_out));
      _expectText('phòng thường chuyển sang Bẩn');
      await _press(app, _out);
      expect(find.text('Đã trả phòng 304'), findsOneWidget);
      expect(server.room(4).status, 'CLEAN');
    }, on: [QaBackend.current, QaBackend.next]);

    _both('đơn bị sửa giữa hai hộp: hộp sau báo 409, không ghi đè', (
      tester,
      backend,
    ) async {
      final server = _server(backend)..bookings.add(_nextGuest());
      final app = await _openOrder(tester, server, 404);
      await _ask(app, _undoOut);
      await _press(app, _doUndo);
      server.booking(404).version = 9;
      await _press(app, 'Vẫn hoàn tác');
      _expectText('vừa được người khác sửa');
      expect(server.stayWrites, isEmpty);
    }, on: [QaBackend.current]);
  });

  group('V12: màn bên dưới có số liệu mới:', () {
    /// Chữ trong thẻ của đơn [code].
    String card(WidgetTester tester, int code) {
      final f = find
          .ancestor(
            of: find.textContaining(RegExp('(Đơn|đơn) $code(?!\\d)')),
            matching: find.byType(InkWell),
          )
          .first;
      return tester
          .widgetList<RichText>(
            find.descendant(of: f, matching: find.byType(RichText)),
          )
          .map((w) => w.text.toPlainText())
          .join('|');
    }

    for (final origin in ['Đặt phòng', 'Lịch phòng', 'Khách lưu trú']) {
      for (final c in _cases) {
        _both('$origin sau khi ${c.label}, không cần kéo xuống', (
          tester,
          backend,
        ) async {
          final server = _server(backend);
          final app = await _open(tester, server, label: origin);
          expect(card(tester, c.code), contains(_badge[c.from]));
          await _openDetail(app, c.code);
          await _ask(app, c);
          await _press(app, c.submit);
          await _back(app);
          expect(_bar(origin), findsOneWidget);
          expect(card(tester, c.code), contains(_badge[c.to]));
          expect(card(tester, c.code), isNot(contains(_badge[c.from])));
        });
      }
    }

    _both('Đơn quá giờ: nhận và trả xong thì biến khỏi danh sách', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _open(tester, server, label: 'Đơn quá giờ');
      for (final c in [_checkIn, _checkOut]) {
        await _openDetail(app, c.code);
        await _ask(app, c);
        await _press(app, c.submit);
        await _back(app);
        expect(find.text('Đơn ${c.code}'), findsNothing);
      }
      expect(find.text('Đơn 403'), findsOneWidget);
    });

    _both('Lịch sử đặt của khách và danh bạ', (tester, backend) async {
      final server = _server(backend);
      final app = await _open(tester, server, label: 'Khách hàng');
      await app.tap(find.text('Trần Mẫu Hai'));
      await _openDetail(app, 402);
      await _ask(app, _checkOut);
      await _press(app, _out);
      await _back(app);
      expect(app.allText, contains('Hoàn thành'));
      expect(app.allText, isNot(contains('Đang lưu trú')));
    });

    _both('mất câu trả lời rồi Đóng: danh sách vẫn được tải lại', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.loseReplyOnce.add('/api/orders/402/check-out');
      await _press(app, _out);
      await _press(app, _close);
      await _back(app);
      expect(card(tester, 402), contains('Hoàn thành'));
    });

    _both('Dọn phòng, Lịch out mở sau đó: phòng vừa trả là Bẩn, Đã trả', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      await _press(app, _out);
      await _back(app);
      await _go(app, 'Dọn phòng');
      final room = find.ancestor(
        of: find.text('Phòng 302'),
        matching: find.byType(Card),
      );
      expect(
        find.descendant(of: room, matching: find.textContaining('Bẩn')),
        findsWidgets,
      );
      final reads = server.schedules.length;
      await _go(app, 'Lịch out');
      expect(server.schedules.length, greaterThan(reads));
    });
  });

  group('V13: quyền, phiên, người dùng:', () {
    for (final c in _cases) {
      _both('${c.label}: bị rút quyền trước khi bấm: không mở hộp, mất nút', (
        tester,
        backend,
      ) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        server.users.first.permissions.remove(c.permission);
        await app.tap(_button(c.label));
        expect(_dialog, findsNothing);
        _expectText('Quyền của bạn vừa thay đổi');
        expect(_button(c.label), findsNothing);
        expect(server.stayCalls, isEmpty);
      });

      _both('${c.label}: bị rút khi hộp mở, app chưa biết: 403, đóng thì mất '
          'nút', (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        await _ask(app, c);
        server.users.first.permissions.remove(c.permission);
        await _press(app, c.submit);
        expect(server.stayCalls.single.status, 403);
        _expectText('Bạn không có quyền');
        expect(_inDialog(_button(_resend)), findsNothing);
        await _press(app, _close);
        expect(_button(c.label), findsNothing);
        expect(server.stayWrites, isEmpty);
      });
    }

    for (final permission in [
      permCheckOut,
      permMoney,
      permContact,
      permBooking,
    ]) {
      _both('rút $permission rồi trở lại app khi hộp trả đang mở: hộp đóng', (
        tester,
        backend,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server(backend);
        final app = await _openOrder(tester, server, 402);
        await _ask(app, _checkOut);
        server.users.first.permissions.remove(permission);
        _reopen(app);
        await app.settle();
        expect(_dialog, findsNothing);
        expect(server.stayCalls, isEmpty);
        if (permission == permMoney) _expectNoMoney(app);
        if (permission == permContact) {
          expect(app.allSemantics, isNot(contains('0900')));
        }
        if (permission == permBooking) {
          expect(_bar('Đơn 402'), findsNothing);
          expect(app.allText, isNot(contains('Trần Mẫu')));
        } else {
          expect(_bar('Đơn 402'), findsOneWidget);
          expect(
            _button(_out),
            permission == permCheckOut ? findsNothing : findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
        handle.dispose();
      });

      _both('rút $permission rồi trở lại app khi lệnh đang gửi: nói có thể đã '
          'ghi, có kết quả thì tải lại', (tester, backend) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, 402);
        await _ask(app, _checkOut);
        final gate = _holdStay(server);
        await _press(app, _out);
        server.users.first.permissions.remove(permission);
        _reopen(app);
        await app.settle();
        expect(_dialog, findsNothing);
        if (permission == permBooking) {
          expect(_bar('Đơn 402'), findsNothing);
        } else {
          _expectText(_lateDone);
        }
        final reads = server.orderDetails.length;
        gate.complete();
        await app.settle();
        if (permission != permBooking) {
          expect(server.orderDetails.length, greaterThan(reads));
          _expectBadge('Hoàn thành');
        }
        expect(server.stayWrites, hasLength(1));
        expect(tester.takeException(), isNull);
      });
    }

    _both('rút quyền giữa hai hộp hoàn tác: không mở hộp hai', (
      tester,
      backend,
    ) async {
      final server = _server(backend)..bookings.add(_nextGuest());
      final app = await _openOrder(tester, server, 404);
      await _ask(app, _undoOut);
      final gate = _holdStay(server);
      await _press(app, _doUndo);
      server.users.first.permissions.remove(permUndo);
      _reopen(app);
      await app.settle();
      gate.complete();
      await app.settle();
      expect(_dialog, findsNothing);
      expect(server.stayWrites, isEmpty);
      _expectBadge('Hoàn thành');
    }, on: [QaBackend.current]);

    for (final sending in [false, true]) {
      _both('hết phiên khi hộp ${sending ? 'đang gửi' : 'đang mở'}: về đăng '
          'nhập, không sót chữ nào; người khác vào không thấy gì cũ', (
        tester,
        backend,
      ) async {
        final server = _server(backend);
        final app = await _openOrder(tester, server, 402);
        await _ask(app, _checkOut);
        Completer<void>? gate;
        if (sending) {
          gate = _holdStay(server);
          await _press(app, _out);
        }
        server.revokeAllSessions();
        _reopen(app);
        await app.settle();
        expect(loginButton, findsOneWidget);
        expect(find.text(expiredText), findsOneWidget);
        expect(_dialog, findsNothing);
        expect(app.allText, isNot(contains('Trần Mẫu')));
        final calls = server.stayCalls.length;
        await app.logIn(server.users.last);
        gate?.complete();
        await app.settle();
        expect(_dialog, findsNothing);
        expect(app.allText, isNot(contains(_checkOut.done)));
        expect(server.stayCalls, hasLength(calls));
        expect(tester.takeException(), isNull);
      });
    }

    _both('bấm gửi khi phiên đã chết: về đăng nhập, không ghi', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.revokeAllSessions();
      await _press(app, _out);
      expect(loginButton, findsOneWidget);
      expect(_dialog, findsNothing);
      expect(server.stayWrites, isEmpty);
      expect(tester.takeException(), isNull);
    });

    _both('phải đổi mật khẩu giữa chừng: hộp mất, sang màn đổi mật khẩu', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      server.users.first.mustChangePassword = true;
      await _press(app, _out);
      expect(changeButton, findsOneWidget);
      expect(_dialog, findsNothing);
      expect(server.stayWrites, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });

  group('V14: 360 dp, chữ 200%, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    for (final c in _cases) {
      _both('${c.label}: đủ chữ ở mọi bước, bấm được mọi nút', (
        tester,
        backend,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server(backend);
        final app = await _openOrder(tester, server, c.code);
        _screen(tester, const Size(360, 640));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await app.settle();
        expectNoClippedText(tester);
        await app.tap(_button(c.label));
        expect(_dialog, findsOneWidget);
        expectNoClippedText(tester);
        if (c == _undoOut) {
          final box = _inDialog(find.byType(TextField));
          await tester.ensureVisible(box);
          await tester.enterText(box, _reason);
          tester.view.viewInsets = const FakeViewPadding(bottom: 280);
          await app.settle();
          expectNoClippedText(tester);
          tester.view.resetViewInsets();
          await app.settle();
        }
        server.loseReplyOnce.add('/api/orders/${c.code}/${c.command}');
        await tester.ensureVisible(_inDialog(_button(c.submit)));
        await _press(app, c.submit);
        expectNoClippedText(tester);
        // Câu lỗi phải nằm trong màn sau khi hộp tự cuộn
        final error = tester.getRect(find.textContaining(_uncertain));
        expect(error.top, greaterThanOrEqualTo(0));
        expect(error.bottom, lessThanOrEqualTo(640));
        expect(app.allSemantics, contains(_uncertain));
        await tester.ensureVisible(_inDialog(_button(_resend)));
        await _press(app, _resend);
        expect(find.text(c.done), findsOneWidget);
        expect(app.allSemantics, contains(c.done));
        expectNoClippedText(tester);
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        handle.dispose();
      });
    }

    _both('nút khoá: đọc được là nút, đang tắt, kèm lý do', (
      tester,
      backend,
    ) async {
      final handle = tester.ensureSemantics();
      final app = await _openOrder(tester, _server(backend), 403);
      expect(
        tester.getSemantics(_button(_out)),
        isSemantics(
          label: _out,
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );
      expect(app.allSemantics, contains('Còn thiếu 654.321 đ'));
      handle.dispose();
    });
  });

  group('V15: trả, dọn xong, hoàn tác, trả lại:', () {
    _both('phòng về Bẩn; bản mới mời Bắt đầu dọn lại', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      Future<void> run(_Case c, String done) async {
        await _ask(app, c);
        await _press(app, c.submit);
        expect(find.text(done), findsOneWidget);
      }

      await run(_checkOut, 'Đã trả phòng 302');
      server.markByOther(2, 'CLEAN');
      expect(server.taskOf(402, 'CHECKOUT')!.status, 'DONE');
      await run(_undoOut, 'Đã hoàn tác trả phòng 302');
      expect(server.room(2).status, 'CLEAN');
      await run(_checkOut, 'Đã trả phòng 302');
      expect(server.stayCalls.map((c) => c.key).toSet(), hasLength(3));
      expect(server.stayWrites, hasLength(3));

      await _back(app);
      await _go(app, 'Dọn phòng');
      final room = find.ancestor(
        of: find.text('Phòng 302'),
        matching: find.byType(Card),
      );
      Finder on(String text) =>
          find.descendant(of: room, matching: find.text(text));
      expect(on('Bẩn'), findsOneWidget);
      expect(
        on('Bắt đầu dọn'),
        backend == QaBackend.old ? findsNothing : findsOneWidget,
      );
    });
  });

  group('PR 13:', () {
    _both('mất guest.contact_view: danh bạ khoá, đơn vẫn nhận phòng được', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _open(tester, server, label: 'Khách hàng');
      server.users.first.permissions.remove(permContact);
      await app.tap(find.text('Trần Mẫu Hai'));
      expect(app.allText, isNot(contains('0900')));
      expect(_bar('Khách hàng'), findsNothing);
      await _go(app, 'Đặt phòng');
      await _openDetail(app, 401);
      await _ask(app, _checkIn);
      await _press(app, _in);
      expect(find.text(_checkIn.done), findsOneWidget);
    }, on: [QaBackend.next]);

    _both('báo cáo nợ không có từng đơn: có tổng, nói rõ lý do', (
      tester,
      backend,
    ) async {
      final server = _server(
        backend,
        permissions: {permShort, permReport, permMoney},
      );
      final app = await _open(tester, server, label: 'Báo cáo');
      await app.tap(find.text('Công nợ'));
      expect(app.allText, contains('654.321'));
      _expectText('chưa được xem từng đơn');
      expect(app.allText, isNot(contains('Lê Mẫu Ba')));
      expect(app.allText, isNot(contains('Đơn còn nợ\n')));
    }, on: [QaBackend.next]);
  });

  group('Lỗi đã báo và ca hiếm:', () {
    const one = [QaBackend.current];

    _both('phòng đang có người dọn: Mở Dọn phòng thấy phòng đó', (
      tester,
      backend,
    ) async {
      final server = _server(backend)
        ..tasks = [QaTask(1, 'CHECKOUT', orderCode: 430, status: 'IN_PROGRESS')]
        ..bookings.add(
          QaBooking(
            430,
            3,
            checkIn: _ago(26),
            checkOut: _ago(3),
            status: 'COMPLETED',
            guestName: 'Mai Mẫu Trước',
            actualIn: _ago(26),
            actualOut: _ago(3),
          ),
        );
      final app = await _openOrder(tester, server, 406);
      await _ask(app, _checkIn);
      await _press(app, _in);
      await _press(app, 'Mở Dọn phòng');
      expect(roomsBar, findsOneWidget);
      expect(find.text('Phòng 303'), findsOneWidget);
    }, on: one);

    _both('người khác hoàn tác sau khi mình trả: câu Đã trả phòng phải mất', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      await _press(app, _out);
      server.undoCheckOut(402);
      _reopen(app);
      await app.settle();
      _expectBadge('Đang lưu trú');
      expect(find.text(_checkOut.done), findsNothing);
    }, on: one);

    _both('quyền đổi đúng lúc ghi xong: không bảo là chưa tải lại được đơn', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      final gate = _holdStay(server);
      await _press(app, _out);
      server.users.first.permissions.remove(permContact);
      gate.complete();
      await app.settle();
      _expectBadge('Hoàn thành');
      expect(find.textContaining('Chưa tải lại được đơn'), findsNothing);
    }, on: one);

    _both('mất quyền dọn khi đang xem đơn: không còn nút Mở Dọn phòng', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 406);
      server.users.first.permissions
        ..remove(permClean)
        ..remove(permDirty);
      _reopen(app);
      await app.settle();
      await _ask(app, _checkIn);
      await _press(app, _in);
      _expectText('chưa dọn');
      expect(find.text('Mở Dọn phòng'), findsNothing);
    }, on: one);

    _both('không tìm thấy đơn khi bấm: không đổ cho mạng', (
      tester,
      backend,
    ) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 401);
      server.bookings.removeWhere((b) => b.code == 401);
      await app.tap(_button(_in));
      expect(_dialog, findsNothing);
      expect(find.textContaining('Kiểm tra mạng'), findsNothing);
    }, on: one);

    _both('câu trả lời về đúng khung hình hộp bị gỡ: chỉ đóng hộp, không đóng '
        'luôn chi tiết đơn', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 402);
      await _ask(app, _checkOut);
      final gate = _holdStay(server);
      await _press(app, _out);
      server
        ..downlink = Duration.zero
        ..users.first.permissions.remove(permContact);
      _reopen(app);
      // Tới đúng khung hình hộp đã bị đóng nhưng còn trong cây
      for (var i = 0; i < 400; i++) {
        await tester.pump(const Duration(milliseconds: 1));
        if (ModalRoute.of(tester.element(_dialog))?.isActive != true) break;
      }
      gate.complete();
      await app.settle();
      expect(_bar('Đơn 402'), findsOneWidget);
    }, on: one);

    _both('màn ngang 640x360, chữ 200%, bàn phím mở: gõ được lý do, bấm được '
        'Hoàn tác', (tester, backend) async {
      final server = _server(backend);
      final app = await _openOrder(tester, server, 404);
      _screen(tester, const Size(640, 360));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await app.settle();
      await app.tap(_button(_undo));
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      await app.settle();
      expect(tester.takeException(), isNull);
      final box = _inDialog(find.byType(TextField));
      await tester.ensureVisible(box);
      await tester.enterText(box, _reason);
      await app.settle();
      tester.view.resetViewInsets();
      await app.settle();
      await tester.ensureVisible(_inDialog(_button(_doUndo)));
      await _press(app, _doUndo);
      expect(server.stayWrites, hasLength(1));
      expect(tester.takeException(), isNull);
    }, on: one);
  });
}
