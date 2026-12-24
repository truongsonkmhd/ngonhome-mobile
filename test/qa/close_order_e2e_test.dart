// QA F014a: huỷ đơn, khách không đến. Chạy cả app thật với máy chủ giả chép
// OrderWriter.cancel, noShow. Mã đơn, tên khách, số điện thoại, số tiền đều là
// giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _full = {
  ...{permShort, permFull, permBooking, permCreate, permClean, permDirty},
  ...{permCheckIn, permCheckOut, permUndo, permCancel},
  ...{permMoney, permContact, permPay},
};
final _noMoney = _full.difference({permMoney});

const _resend = 'Gửi lại';
const _close = 'Đóng';
const _uncertain = 'Chưa rõ máy chủ đã ghi hay chưa';
const _changed = 'Đơn vừa thay đổi';
const _conflict = 'Đơn vừa được người khác sửa';
const _reason = 'Khách báo bận mẫu';

/// Tiền phòng và số đang giữ, đặt riêng để dò rò rỉ.
const _charge = 1234000;
const _held = 654321;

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

/// Đơn Mới: 401 chưa thu; 402 đang giữ tiền; 403 thu rồi hoàn hết; 404 năm giờ
/// nữa mới nhận. 405 đang ở; 406 đã trả; 407 đã huỷ; 408 không đến.
QaServer _server({Set<String> permissions = _full}) {
  QaBooking order(
    int code,
    int room,
    String status, {
    num ago = 0.5,
    int balance = _charge,
    List<QaPayment> payments = const [],
  }) => QaBooking(
    code,
    room,
    status: status,
    checkIn: ago == 0.5 ? _agoToday(ago) : _ago(ago),
    checkOut: status == 'COMPLETED' ? _ago(1) : _ago(ago < 0 ? -50 : -20),
    guestName: 'Khách Mẫu $code',
    phone: '0900 000 $code',
    roomCharge: _charge,
    balance: balance,
    payments: payments,
    actualIn: status == 'IN_STAY' || status == 'COMPLETED' ? _ago(ago) : null,
  );
  return QaServer(users: [_user(1, permissions), _user(2, _full)])
    ..backend = QaBackend.current
    ..rooms = [
      for (var i = 1; i <= 8; i++) QaRoom(i, '30$i', 'CLEAN', price: 300000),
    ]
    ..bookings = [
      order(401, 1, 'NEW'),
      order(402, 2, 'NEW', balance: _charge - _held),
      order(
        403,
        3,
        'NEW',
        payments: const [
          QaPayment(1, 500000),
          QaPayment(2, -500000, kind: 'REFUND'),
        ],
      ),
      order(404, 4, 'NEW', ago: -30),
      order(405, 5, 'IN_STAY', ago: 3),
      order(406, 6, 'COMPLETED', ago: 30, balance: 0),
      order(407, 7, 'CANCELLED'),
      order(408, 8, 'NO_SHOW'),
    ];
}

typedef _Case = ({String label, String command, String to, String done});

const _Case _cancel = (
  label: 'Huỷ đơn',
  command: 'cancel',
  to: 'CANCELLED',
  done: 'Đã huỷ đơn',
);
const _Case _noShow = (
  label: 'Khách không đến',
  command: 'no-show',
  to: 'NO_SHOW',
  done: 'Đã ghi Khách không đến cho đơn',
);
const _cases = [_cancel, _noShow];
_Case _other(_Case c) => c == _cancel ? _noShow : _cancel;

const _badge = {
  'NEW': 'Mới',
  'IN_STAY': 'Đang lưu trú',
  'CANCELLED': 'Đã huỷ',
  'NO_SHOW': 'Khách không đến',
};

String _path(_Case c, int code) => '/api/orders/$code/${c.command}';

Map<String, Object?> _body(_Case c, {int version = 1}) => {
  'version': version,
  if (c == _cancel) ...{
    'reason': _reason,
    'refundAmount': 0,
    'retainedAmount': 0,
  },
};

/// Người thứ hai làm [c] từ máy của họ.
void _byOther(QaServer server, _Case c, int code) {
  final (status, _) = server.act(
    server.users.last,
    'POST',
    _path(c, code),
    body: {
      ..._body(c, version: server.booking(code).version),
      if (c == _cancel) 'reason': 'Máy khác huỷ',
    },
  );
  expect(status, 200);
}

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

Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, [
  String label = 'Đặt phòng',
]) async {
  _screen(tester, const Size(800, 4000));
  final app = await QaApp.signedIn(tester, server);
  await _go(app, label);
  return app;
}

Finder _card(int code) => find
    .ancestor(
      of: find.textContaining(RegExp('(Đơn|đơn) $code(?!\\d)')),
      matching: find.byType(InkWell),
    )
    .first;

Future<void> _openDetail(QaApp app, int code) async {
  await app.tap(_card(code));
  expect(_bar('Đơn $code'), findsOneWidget);
}

Future<QaApp> _openOrder(WidgetTester tester, QaServer server, int code) async {
  final app = await _open(tester, server);
  await _openDetail(app, code);
  return app;
}

/// Bấm nút ở đáy chi tiết đơn, chờ hộp, ghi lý do nếu có ô.
Future<void> _ask(QaApp app, _Case c, [String reason = _reason]) async {
  await app.tap(_button(c.label));
  expect(_dialog, findsOneWidget);
  if (c == _cancel) {
    await app.tester.enterText(_inDialog(find.byType(TextField)), reason);
    await app.tester.pump();
  }
}

Future<void> _press(QaApp app, String label) =>
    app.tap(_inDialog(_button(label)));

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

Future<void> _reopen(QaApp app) async {
  app
    ..background()
    ..foreground();
  await app.settle();
}

/// Giữ câu trả lời của lệnh huỷ, không đến kế tiếp.
Completer<void> _holdClose(QaServer server) {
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
  find.descendant(
    of: find.byType(ListView),
    matching: find.text(_badge[status]!),
  ),
  findsWidgets,
);

void _expectText(String part) =>
    expect(find.textContaining(part), findsOneWidget);

/// Mọi lần gửi giống hệt nhau, đúng một lần được ghi.
void _expectSentOnce(QaServer server, _Case c, int code, {required int sends}) {
  final sent = server.closeCalls.toList();
  expect(sent, hasLength(sends));
  expect(sent.map((s) => s.path).toSet(), {_path(c, code)});
  expect(sent.map((s) => s.key).toSet(), hasLength(1));
  expect(sent.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect(sent.map((s) => s.raw).toSet(), {jsonEncode(_body(c))});
  expect(server.stayWrites, [(code: code, command: c.command, by: 'letan.1')]);
}

final List<Pattern> _moneySigns = [
  RegExp(r'\d{3}\.\d{3}'),
  RegExp('$_held|$_charge|500000'),
  RegExp(r'\d\s*(₫|đ|đồng)(?!\p{L})', unicode: true),
  RegExp('Còn thiếu|Còn lại|Tổng đơn|Đã thu|Đã hoàn'),
];

/// Không số tiền nào trên màn lẫn với trình đọc màn hình.
void _expectNoMoney(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final sign in _moneySigns) {
      expect(text, isNot(contains(sign)));
    }
  }
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    (int, Map<String, Object?>) send(
      _Case c,
      int code, {
      Map<String, Object?> more = const {},
      String? key,
    }) {
      final (status, json) = server.act(
        user,
        'POST',
        _path(c, code),
        body: {..._body(c), ...more},
        key: key,
      );
      return (status, (json! as Map).cast());
    }

    (int, Object?) codeOf((int, Map<String, Object?>) r) =>
        (r.$1, r.$2['code']);

    test('quyền, khoá, thân', () {
      for (final c in _cases) {
        expect(codeOf(send(c, 401, key: 'ngan')), (
          400,
          'IDEMPOTENCY_KEY_INVALID',
        ));
        expect(send(c, 401, more: {'version': null}).$1, 400);
        expect(send(c, 999).$1, 404);
        user.permissions.remove(permCancel);
        expect(codeOf(send(c, 401)), (403, 'FORBIDDEN'));
        user.permissions.add(permCancel);
      }
      for (final bad in [
        {'reason': '  '},
        {'reason': 'x' * 501},
        {'refundAmount': null},
        {'retainedAmount': -1},
      ]) {
        expect(send(_cancel, 401, more: bad).$1, 400);
      }
      expect(server.stayWrites, isEmpty);
    });

    test('đã ở đích thì trả đơn, không xét phiên bản, tiền; rồi mới tới phiên '
        'bản, trạng thái, tiền hay giờ', () {
      const stale = {'version': 9};
      expect(codeOf(send(_cancel, 407, more: stale)), (200, 407));
      expect(codeOf(send(_noShow, 408, more: stale)), (200, 408));
      for (final c in _cases) {
        for (final code in [401, 402, 404, 405]) {
          expect(codeOf(send(c, code, more: stale)), (409, 'VERSION_CONFLICT'));
        }
        for (final code in [405, 406, c == _cancel ? 408 : 407]) {
          expect(codeOf(send(c, code)), (409, 'INVALID_STATUS_TRANSITION'));
        }
      }
      final (status, body) = send(_cancel, 402);
      expect((status, body['code']), (422, 'REFUND_MISMATCH'));
      expect(body['message'], contains('đã thu 654321 đồng.'));
      expect(body['details'], {'collected': _held});
      expect(codeOf(send(_noShow, 404)), (409, 'NO_SHOW_TOO_EARLY'));
      expect(
        codeOf(
          send(
            _cancel,
            402,
            more: {'refundAmount': _held, 'refundPaymentMethodId': 1},
          ),
        ),
        (403, 'FORBIDDEN'),
      );
      expect(server.stayWrites, isEmpty);
      expect(server.notifications, isEmpty);
    });

    test('ghi: tăng phiên bản, giữ lại đúng số, nhả phòng, cùng khoá trả kết '
        'quả cũ; thu tiền không đổi phiên bản', () {
      List<Object?> free() {
        final (_, json) = server.act(
          user,
          'GET',
          '/api/availability',
          query: {
            'checkInAt': _ago(-1).toUtc().toIso8601String(),
            'checkOutAt': _ago(-10).toUtc().toIso8601String(),
          },
        );
        return [
          for (final r in (json! as Map)['rooms'] as List)
            (r as Map)['roomCode'],
        ];
      }

      expect(free(), isNot(contains('302')));
      server.collect(402, 1000);
      expect(server.booking(402).version, 1);
      const key = 'khoa-mau-1';
      final first = send(_noShow, 402, key: key);
      expect(first.$2['cancelReason'], 'Khách không đến');
      expect(jsonEncode(send(_noShow, 402, key: key).$2), jsonEncode(first.$2));
      expect(codeOf(send(_noShow, 402, key: key, more: {'version': 2})), (
        422,
        'IDEMPOTENCY_KEY_REUSED',
      ));
      expect(server.booking(402).version, 2);
      expect(server.booking(402).retained, _held + 1000);
      expect(server.notifications, isEmpty);
      expect(send(_cancel, 403).$1, 200);
      expect(server.booking(403).retained, 0);
      expect(server.notifications.single.type, 'BOOKING_CANCELLED');
      expect(free(), containsAll(['302', '303']));
    });
  });

  group('Nút:', () {
    for (final allowed in [true, false]) {
      qaTest('theo trạng thái, ${allowed ? 'có' : 'thiếu'} booking.cancel', (
        tester,
      ) async {
        final server = _server(
          permissions: allowed ? _full : _full.difference({permCancel}),
        );
        final app = await _open(tester, server);
        for (final (code, labels) in [
          (401, ['Huỷ đơn', 'Khách không đến']),
          (403, ['Huỷ đơn', 'Khách không đến']),
          (404, ['Huỷ đơn']),
          (405, <String>[]),
          (406, <String>[]),
          (407, <String>[]),
          (408, <String>[]),
        ]) {
          await _openDetail(app, code);
          for (final c in _cases) {
            final shown = allowed && labels.contains(c.label);
            expect(
              _button(c.label),
              shown ? findsOneWidget : findsNothing,
              reason: '$code ${c.label}',
            );
            if (shown) expect(_enabled(tester, c.label), isTrue);
          }
          await _back(app);
        }
        expect(server.closeCalls, isEmpty);
      });
    }
  });

  group('Gửi:', () {
    for (final c in _cases) {
      qaTest('${c.label}: tải lại quyền và đơn trước hộp; bấm đúp nút, đúp '
          'trong hộp, Back khi đang gửi: một lệnh, trạng thái theo máy chủ', (
        tester,
      ) async {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        final before = server.calls.length;
        await tester.tap(_button(c.label));
        await tester.tap(_button(c.label), warnIfMissed: false);
        // Nút kia cũng không được mở thêm hộp
        await tester.tap(_button(_other(c).label), warnIfMissed: false);
        await app.settle();
        expect(_dialog, findsOneWidget);
        expect(server.calls.skip(before).map((s) => s.path), [
          '/api/auth/me',
          '/api/orders/401',
        ]);
        for (final text in ['Phòng 301', 'Khách Khách Mẫu 401']) {
          expect(_inDialog(find.textContaining(text)), findsOneWidget);
        }
        expect(_inDialog(find.textContaining('lùi lại')), findsOneWidget);
        if (c == _cancel) {
          await tester.enterText(find.byType(TextField), '  $_reason ');
          await tester.pump();
        }

        final gate = _holdClose(server);
        final go = _inDialog(_button(c.label));
        await tester.tap(go);
        await tester.tap(go, warnIfMissed: false);
        await tester.pump();
        await tester.tap(_inDialog(_button('Đang gửi…')), warnIfMissed: false);
        await _back(app);
        expect(_dialog, findsOneWidget);
        // Máy chủ đã ghi nhưng app chưa biết
        expect(server.booking(401).status, c.to);
        _expectBadge('NEW');
        gate.complete();
        await app.settle();
        expect(_dialog, findsNothing);
        _expectBadge(c.to);
        expect(find.text('${c.done} 401'), findsOneWidget);
        for (final x in _cases) {
          expect(_button(x.label), findsNothing);
        }
        _expectSentOnce(server, c, 401, sends: 1);
      });

      qaTest('${c.label}: rơi trước khi tới, mất câu trả lời, máy chủ bận: '
          'gửi lại cùng khoá, ghi một lần', (tester) async {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        await _ask(app, c);
        server.dropRequestOnce.add(_path(c, 401));
        await _press(app, c.label);
        _expectText(_uncertain);
        expect(server.stayWrites, isEmpty);
        server.refuseWriteOnce = QaRefusal.internal;
        await _press(app, _resend);
        _expectText(_uncertain);
        server.refuseWriteOnce = QaRefusal.inProgress;
        await _press(app, _resend);
        _expectText('đang được xử lý');
        server.loseReplyOnce.add(_path(c, 401));
        await _press(app, _resend);
        _expectText(_uncertain);
        // Token hết hạn đúng lúc gửi lại
        server.expireAccessTokens();
        await _press(app, _resend);
        expect(find.text('${c.done} 401'), findsOneWidget);
        expect(server.closeCalls.map((s) => s.status), [
          ...[null, 500, 409, 200, 401, 200],
        ]);
        _expectSentOnce(server, c, 401, sends: 6);
        app.expectNoReuse();
      });

      qaTest('${c.label}: mất câu trả lời rồi Đóng: đơn và danh sách bên dưới '
          'có trạng thái mới', (tester) async {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        await _ask(app, c);
        server.loseReplyOnce.add(_path(c, 401));
        await _press(app, c.label);
        await _press(app, _close);
        _expectBadge(c.to);
        expect(_button(c.label), findsNothing);
        final lists = server.orderLists.length;
        await _back(app);
        expect(server.orderLists.length, greaterThanOrEqualTo(lists));
        expect(
          find.descendant(of: _card(401), matching: find.text(_badge[c.to]!)),
          findsOneWidget,
        );
        _expectSentOnce(server, c, 401, sends: 1);
      });

      qaTest('${c.label}: chưa tới máy chủ mà Đóng: đơn còn Mới, hộp sau dùng '
          'khoá mới', (tester) async {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        await _ask(app, c);
        server.dropRequestOnce.add(_path(c, 401));
        await _press(app, c.label);
        await _press(app, _close);
        _expectBadge('NEW');
        await _ask(app, c);
        await _press(app, c.label);
        _expectBadge(c.to);
        expect(server.closeCalls.map((s) => s.key).toSet(), hasLength(2));
        expect(server.stayWrites, hasLength(1));
      });

      qaTest('${c.label}: ghi xong mà không tải lại được đơn: nói rõ', (
        tester,
      ) async {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        await _ask(app, c);
        server.beforeClose = () => server.down.add('/api/orders/401');
        await _press(app, c.label);
        _expectText('Máy chủ đã nhận lệnh ${c.label}. Chưa tải lại được đơn');
        expect(find.text('${c.done} 401'), findsNothing);
      });
    }

    qaTest('lý do: bắt buộc, tối đa 500 ký tự, đã gửi thì khoá ô', (
      tester,
    ) async {
      final server = _server();
      final app = await _openOrder(tester, server, 401);
      for (final (text, error) in [
        ('   ', 'Hãy ghi lý do huỷ'),
        ('x' * 501, 'Lý do dài 501 ký tự, tối đa 500.'),
      ]) {
        await _ask(app, _cancel, text);
        await _press(app, _cancel.label);
        expect(find.text(error), findsOneWidget);
        await _press(app, 'Không huỷ');
        expect(_dialog, findsNothing);
      }
      expect(server.closeCalls, isEmpty);
      await _ask(app, _cancel, 'x' * 500);
      server.loseReplyOnce.add(_path(_cancel, 401));
      await _press(app, _cancel.label);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, false);
      await _press(app, _resend);
      expect(server.booking(401).cancelReason, 'x' * 500);
    });
  });

  group('Hai máy cùng làm:', () {
    for (final c in _cases) {
      qaTest('${c.label}: máy khác đã làm cùng việc: trước khi bấm thì không '
          'mở hộp; lúc hộp mở thì không báo sai, không ghi lần hai', (
        tester,
      ) async {
        for (final open in [false, true]) {
          final server = _server();
          final app = await _openOrder(tester, server, 401);
          if (open) await _ask(app, c);
          if (open) {
            server.beforeClose = () => _byOther(server, c, 401);
            await _press(app, c.label);
            expect(server.closeCalls.single.status, 200);
            _expectText(
              c == _cancel ? 'Đơn đã được huỷ trước đó' : '${c.done} 401',
            );
          } else {
            _byOther(server, c, 401);
            await app.tap(_button(c.label));
            _expectText(_changed);
            expect(server.closeCalls, isEmpty);
          }
          expect(_dialog, findsNothing);
          _expectBadge(c.to);
          expect(server.stayWrites.map((w) => w.by), ['letan.2']);
          expect(server.booking(401).version, 2);
        }
      });

      qaTest('${c.label}: máy khác vừa ${_other(c).label}, nhận phòng, sửa '
          'đơn: sai phiên bản, không ghi đè, đóng thì thấy đơn mới', (
        tester,
      ) async {
        for (final (change, status) in <(void Function(QaServer), String)>[
          ((s) => _byOther(s, _other(c), 401), _other(c).to),
          ((s) => s.checkIn(401), 'IN_STAY'),
          ((s) => s.booking(401).version = 5, 'NEW'),
        ]) {
          final server = _server();
          final app = await _openOrder(tester, server, 401);
          await _ask(app, c);
          server.beforeClose = () => change(server);
          await _press(app, c.label);
          expect(server.closeCalls.single.status, 409);
          _expectText(_conflict);
          expect(_inDialog(_button(_resend)), findsNothing);
          expect(
            server.stayWrites.where((w) => w.command == c.command),
            isEmpty,
          );
          await _press(app, _close);
          _expectBadge(status);
          expect(server.booking(401).status, status);
          if (status != 'NEW') {
            expect(_button(c.label), findsNothing);
            continue;
          }
          await _ask(app, c);
          await _press(app, c.label);
          final [old, sent] = server.closeCalls.toList();
          expect(sent.key, isNot(old.key));
          expect(sent.body['version'], 5);
          _expectBadge(c.to);
        }
      });
    }
  });

  group('Khách không đến theo giờ máy chủ:', () {
    /// Đồng hồ máy chủ lệch [server] giờ so với máy này; đơn 401 đã qua giờ
    /// nhận [late] giờ theo máy chủ.
    QaServer skewed({required num server, required num late}) {
      final qa = _server()
        ..wallClock = () =>
            DateTime.now().add(Duration(minutes: (server * 60).round()));
      qa.booking(401).checkIn = _ago(late - server);
      return qa;
    }

    qaTest('máy chạy nhanh hai giờ: máy chủ chưa cho, nói đúng giờ; tới giờ '
        'thì làm được bằng khoá mới', (tester) async {
      final server = skewed(server: -2, late: -1);
      final app = await _openOrder(tester, server, 401);
      await _ask(app, _noShow);
      await _press(app, _noShow.label);
      _expectText('Đơn 401 chưa tới giờ nhận phòng');
      expect(_inDialog(_button(_resend)), findsNothing);
      expect(server.stayWrites, isEmpty);
      await _press(app, _close);
      _expectBadge('NEW');
      server.wallClock = DateTime.now;
      await _ask(app, _noShow);
      await _press(app, _noShow.label);
      _expectBadge('NO_SHOW');
      expect(server.closeCalls.map((s) => s.key).toSet(), hasLength(2));
    });

    qaTest('máy chạy chậm 50 phút: vẫn có nút, làm được', (tester) async {
      final server = skewed(server: 50 / 60, late: 0.1);
      final app = await _openOrder(tester, server, 401);
      await _ask(app, _noShow);
      await _press(app, _noShow.label);
      _expectBadge('NO_SHOW');
    });

    qaTest('máy chạy chậm hai giờ: vẫn có nút', (tester) async {
      final server = skewed(server: 2, late: 0.5);
      await _openOrder(tester, server, 401);
      expect(_button(_noShow.label), findsOneWidget);
    });
  });

  group('Tiền:', () {
    qaTest('đang giữ tiền: nút Huỷ khoá, nêu số, chỉ sang web; Khách không '
        'đến nêu số giữ lại và không lùi được', (tester) async {
      final server = _server();
      final app = await _openOrder(tester, server, 402);
      expect(_enabled(tester, _cancel.label), isFalse);
      _expectText('Đơn đang giữ 654.321 đ của khách. Huỷ trên web');
      await tester.tap(_button(_cancel.label), warnIfMissed: false);
      await app.settle();
      expect(_dialog, findsNothing);
      await _ask(app, _noShow);
      expect(
        _inDialog(find.text('Giữ lại hết 654.321 đ khách đã trả, không hoàn.')),
        findsOneWidget,
      );
      expect(_inDialog(find.textContaining('Không lùi lại')), findsOneWidget);
      await _press(app, _noShow.label);
      _expectSentOnce(server, _noShow, 402, sends: 1);
      expect(server.booking(402).retained, _held);
    });

    qaTest('thu rồi hoàn hết: huỷ được, giữ lại 0', (tester) async {
      final server = _server();
      final app = await _openOrder(tester, server, 403);
      await _ask(app, _cancel);
      await _press(app, _cancel.label);
      _expectSentOnce(server, _cancel, 403, sends: 1);
      expect(server.booking(403).retained, 0);
    });

    qaTest('khách trả tiền trước khi bấm Huỷ: không mở hộp; khi hộp đang mở: '
        'máy chủ chặn, không giữ tiền, đóng thì nút khoá', (tester) async {
      for (final open in [false, true]) {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        if (open) await _ask(app, _cancel);
        server.collect(401, _held);
        if (open) {
          await _press(app, _cancel.label);
          expect(server.closeCalls.single.status, 422);
          _expectText('Đơn đang giữ tiền của khách nên chưa huỷ được');
          expect(_inDialog(find.textContaining('654')), findsNothing);
          expect(_inDialog(_button(_resend)), findsNothing);
          await _press(app, _close);
        } else {
          await app.tap(_button(_cancel.label));
          expect(_dialog, findsNothing);
          expect(server.closeCalls, isEmpty);
        }
        _expectBadge('NEW');
        expect(_enabled(tester, _cancel.label), isFalse);
        _expectText('Đơn đang giữ 654.321 đ');
        expect(server.stayWrites, isEmpty);
      }
    });

    qaTest('khách trả tiền khi hộp Khách không đến đang mở: không gửi, nói '
        'lý do, mở lại thì nêu đúng số', (tester) async {
      final server = _server();
      final app = await _openOrder(tester, server, 401);
      await _ask(app, _noShow);
      _expectText('Đơn không giữ tiền của khách.');
      server.collect(401, _held);
      await _press(app, _noShow.label);
      expect(_dialog, findsNothing);
      expect(server.closeCalls, isEmpty);
      _expectText(_changed);
      await _ask(app, _noShow);
      _expectText('Giữ lại hết 654.321');
      await _press(app, _noShow.label);
      expect(server.booking(401).retained, _held);
      expect(find.text('Đã ghi Khách không đến cho đơn 401'), findsOneWidget);
    });

    qaTest('khách trả tiền đúng lúc lệnh Khách không đến tới máy chủ: báo tiền '
        'vừa thay đổi', (tester) async {
      final server = _server();
      final app = await _openOrder(tester, server, 401);
      await _ask(app, _noShow);
      server.beforeClose = () => server.collect(401, _held);
      await _press(app, _noShow.label);
      expect(server.booking(401).retained, _held);
      _expectText('Vừa có thay đổi tiền ngay lúc bấm');
    });

    qaTest('không đọc lại được đơn ngay trước khi gửi Khách không đến: chưa '
        'gửi, không nói là chưa rõ', (tester) async {
      final server = _server();
      final app = await _openOrder(tester, server, 401);
      await _ask(app, _noShow);
      server.down.add('/api/orders/401');
      await _press(app, _noShow.label);
      expect(server.closeCalls, isEmpty);
      _expectText('nên chưa gửi lệnh');
      expect(find.textContaining(_uncertain), findsNothing);
      expect(_inDialog(_button(_resend)), findsNothing);
    });

    qaTest('thiếu money.view: không thấy số tiền ở mọi bước; đơn đang giữ '
        'tiền không huỷ được, app chỉ gửi hoàn 0 giữ 0', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney);
      final app = await _openOrder(tester, server, 402);
      _expectNoMoney(app);
      expect(_enabled(tester, _cancel.label), isTrue);
      await _ask(app, _cancel);
      _expectNoMoney(app);
      await _press(app, _cancel.label);
      final sent = server.closeCalls.single;
      expect(sent.status, 422);
      expect(sent.body, _body(_cancel));
      _expectText('Đơn đang giữ tiền của khách nên chưa huỷ được');
      _expectNoMoney(app);
      await _press(app, _close);
      expect(server.stayWrites, isEmpty);
      await _ask(app, _noShow);
      _expectText('Tiền khách đã trả (nếu có) được giữ lại hết');
      _expectNoMoney(app);
      await _press(app, _noShow.label);
      _expectBadge('NO_SHOW');
      _expectNoMoney(app);
      await _back(app);
      await _openDetail(app, 401);
      await _ask(app, _cancel);
      await _press(app, _cancel.label);
      _expectBadge('CANCELLED');
      _expectNoMoney(app);
      expect(server.booking(401).retained, 0);
      handle.dispose();
    });
  });

  group('Xong thì các màn có số liệu mới:', () {
    for (final c in _cases) {
      for (final origin in ['Lịch phòng', 'Đặt phòng', 'Khách lưu trú']) {
        qaTest('$origin sau ${c.label}', (tester) async {
          final server = _server();
          final app = await _open(tester, server, origin);
          await _openDetail(app, 401);
          await _ask(app, c);
          await _press(app, c.label);
          await _back(app);
          expect(_bar(origin), findsOneWidget);
          final card = find.textContaining(RegExp(r'(Đơn|đơn) 401(?!\d)'));
          if (card.evaluate().isEmpty) {
            // Khách lưu trú chỉ có đơn còn mở, Lịch phòng bỏ đơn huỷ
            expect(
              origin == 'Khách lưu trú' ||
                  origin == 'Lịch phòng' && c == _cancel,
              isTrue,
            );
          } else {
            expect(
              find.descendant(
                of: _card(401),
                matching: find.textContaining(_badge[c.to]!),
              ),
              findsWidgets,
            );
          }
        });
      }

      qaTest('Đơn quá giờ, Tổng quan, Tìm phòng sau ${c.label}', (
        tester,
      ) async {
        final server = _server();
        final app = await _open(tester, server, 'Tổng quan');
        String arrivals() => tester
            .widgetList<Text>(
              find.descendant(
                of: find
                    .ancestor(
                      of: find.text('Đơn sắp nhận hôm nay'),
                      matching: find.byType(Card),
                    )
                    .first,
                matching: find.byType(Text),
              ),
            )
            .map((t) => t.data)
            .join('|');
        final before = arrivals();
        await _go(app, 'Tìm phòng');
        for (var i = 0; i < 2; i++) {
          await app.tap(find.text('Chọn ngày và giờ').first);
          await app.tap(find.text('OK'));
          await app.tap(find.text('OK'));
        }
        await app.tap(find.widgetWithText(FilledButton, 'Tìm phòng trống'));
        expect(find.textContaining('Phòng 307'), findsOneWidget);
        expect(find.textContaining('Phòng 301'), findsNothing);
        await _go(app, 'Đơn quá giờ');
        await _openDetail(app, 401);
        await _ask(app, c);
        await _press(app, c.label);
        await _back(app);
        expect(_bar('Đơn quá giờ'), findsOneWidget);
        expect(find.text('Đơn 401'), findsNothing);
        expect(find.text('Đơn 402'), findsOneWidget);
        await _go(app, 'Tìm phòng');
        expect(find.textContaining('Phòng 301'), findsOneWidget);
        await _go(app, 'Tổng quan');
        expect(arrivals(), isNot(before));
      });
    }
  });

  group('Quyền, phiên, người dùng:', () {
    for (final c in _cases) {
      qaTest('${c.label}: rút booking.cancel trước khi bấm, khi hộp mở mà app '
          'chưa biết', (tester) async {
        for (final open in [false, true]) {
          final server = _server();
          final app = await _openOrder(tester, server, 401);
          if (open) await _ask(app, c);
          void revoke() => server.users.first.permissions.remove(permCancel);
          if (open) {
            server.beforeClose = revoke;
            await _press(app, c.label);
            expect(server.closeCalls.single.status, 403);
            _expectText('Bạn không có quyền');
            expect(_inDialog(_button(_resend)), findsNothing);
            await _press(app, _close);
          } else {
            revoke();
            await app.tap(_button(c.label));
            expect(server.closeCalls, isEmpty);
            _expectText('Quyền của bạn vừa thay đổi');
          }
          expect(_dialog, findsNothing);
          expect(_button(c.label), findsNothing);
          expect(server.stayWrites, isEmpty);
        }
      });

      for (final sending in [false, true]) {
        final when = sending ? 'đang gửi' : 'đang mở';
        for (final permission in [permCancel, permMoney]) {
          qaTest('${c.label}: rút $permission rồi trở lại app khi hộp $when', (
            tester,
          ) async {
            final handle = tester.ensureSemantics();
            final server = _server();
            final code = c == _noShow ? 402 : 401;
            final app = await _openOrder(tester, server, code);
            await _ask(app, c);
            final gate = _holdClose(server);
            if (sending) await _press(app, c.label);
            server.users.first.permissions.remove(permission);
            await _reopen(app);
            expect(_dialog, findsNothing);
            if (permission == permMoney) _expectNoMoney(app);
            if (sending) _expectText('Lệnh vừa gửi có thể đã được ghi');
            final reads = server.orderDetails.length;
            gate.complete();
            await app.settle();
            // Có kết quả muộn thì đọc lại đơn
            if (sending) {
              expect(server.orderDetails.length, greaterThan(reads));
            }
            _expectBadge(sending ? c.to : 'NEW');
            expect(server.stayWrites, hasLength(sending ? 1 : 0));
            if (permission == permMoney) _expectNoMoney(app);
            expect(tester.takeException(), isNull);
            handle.dispose();
          });
        }

        qaTest('${c.label}: hết phiên khi hộp $when, người khác vào: không sót '
            'gì, không gửi thêm', (tester) async {
          final server = _server();
          final app = await _openOrder(tester, server, 401);
          await _ask(app, c);
          final gate = _holdClose(server);
          if (sending) await _press(app, c.label);
          server.revokeAllSessions();
          await _reopen(app);
          expect(loginButton, findsOneWidget);
          expect(find.text(expiredText), findsOneWidget);
          expect(_dialog, findsNothing);
          for (final text in ['Khách Mẫu', _reason]) {
            expect(app.allText, isNot(contains(text)));
          }
          await app.logIn(server.users.last);
          gate.complete();
          await app.settle();
          expect(_dialog, findsNothing);
          expect(app.allText, isNot(contains(c.done)));
          expect(server.closeCalls, hasLength(sending ? 1 : 0));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('360 dp và màn ngang, chữ 200%, trình đọc màn hình:', () {
    setUpAll(loadRealFonts);

    for (final size in const [Size(360, 640), Size(640, 360)]) {
      for (final c in _cases) {
        qaTest('${c.label} ở ${size.width.round()}x${size.height.round()}: đủ '
            'chữ, bấm được, câu lỗi nằm trong màn', (tester) async {
          final handle = tester.ensureSemantics();
          final server = _server();
          final code = c == _noShow ? 402 : 401;
          final app = await _openOrder(tester, server, code);
          _screen(tester, size);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await app.settle();
          expectNoClippedText(tester);
          await tester.ensureVisible(_button(c.label));
          await app.tap(_button(c.label));
          expect(_dialog, findsOneWidget);
          expectNoClippedText(tester);
          if (c == _cancel && size.width < 500) {
            final box = _inDialog(find.byType(TextField));
            await tester.ensureVisible(box);
            await tester.showKeyboard(box);
            tester.view.viewInsets = const FakeViewPadding(bottom: 280);
            await app.settle();
            await tester.enterText(box, _reason);
            await app.settle();
            expect(tester.takeException(), isNull);
            expectNoClippedText(tester);
            // Có bàn phím vẫn cuộn tới nút gửi được
            final submit = _inDialog(_button(c.label));
            await tester.ensureVisible(submit);
            await app.settle();
            expect(submit.hitTestable(), findsOneWidget);
            tester.view.resetViewInsets();
            await app.settle();
          }
          if (c == _cancel && size.width > 500) {
            await tester.enterText(find.byType(TextField), _reason);
            await app.settle();
          }
          expect(app.allSemantics, contains('lùi lại'));
          expect(app.allSemantics, contains(c.label));
          server.loseReplyOnce.add(_path(c, code));
          await tester.ensureVisible(_inDialog(_button(c.label)));
          await _press(app, c.label);
          final error = tester.getRect(find.textContaining(_uncertain));
          expect(error.top, greaterThanOrEqualTo(0));
          expect(error.bottom, lessThanOrEqualTo(size.height));
          expect(app.allSemantics, contains(_uncertain));
          expectNoClippedText(tester);
          await tester.ensureVisible(_inDialog(_button(_resend)));
          await _press(app, _resend);
          expect(app.allSemantics, contains('${c.done} $code'));
          expectNoClippedText(tester);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          _expectSentOnce(server, c, code, sends: 2);
          handle.dispose();
        });
      }
    }

    qaTest(
      'màn ngang 640x360, chữ 200%, bàn phím mở: gõ lý do, huỷ được, không '
      'tràn khung',
      (tester) async {
        final server = _server();
        final app = await _openOrder(tester, server, 401);
        _screen(tester, const Size(640, 360));
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await app.settle();
        await app.tap(_button(_cancel.label));
        tester.view.viewInsets = const FakeViewPadding(bottom: 180);
        await app.settle();
        final overflow = tester.takeException();
        final box = _inDialog(find.byType(TextField));
        await tester.ensureVisible(box);
        await tester.enterText(box, _reason);
        await app.settle();
        final submit = _inDialog(_button(_cancel.label));
        await tester.ensureVisible(submit);
        await app.settle();
        await app.tap(submit);
        _expectSentOnce(server, _cancel, 401, sends: 1);
        expect(overflow, isNull);
      },
    );

    qaTest('nút Huỷ khoá: đọc được là nút đang tắt, kèm lý do', (tester) async {
      final handle = tester.ensureSemantics();
      final app = await _openOrder(tester, _server(), 402);
      expect(
        tester.getSemantics(_button(_cancel.label)),
        isSemantics(
          label: _cancel.label,
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
        ),
      );
      expect(app.allSemantics, contains('Đơn đang giữ 654.321 đ'));
      handle.dispose();
    });
  });
}
