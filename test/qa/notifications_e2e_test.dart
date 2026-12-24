// QA F010: màn Thông báo. Chạy cả app thật với máy chủ giả viết theo
// NotificationService, NotificationType, NotificationText, IdempotencyService;
// chỗ bấm mở theo notificationTarget của web. Tên, số, mã đơn đều là giả.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/ui/state_widgets.dart' show TapCard;

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _list = '/api/notifications';
const _summary = '/api/notifications/summary';
const _readAll = '/api/notifications/read-all';
String _read(int id) => '/api/notifications/$id/read';

const _uncertain =
    'Chưa rõ máy chủ đã ghi hay chưa. '
    'Bấm Gửi lại, lệnh không bị ghi hai lần.';
const _markAllText = 'Đánh dấu tất cả đã đọc';

const _cleaner = {permShort, permClean, permDirty, permGuestName};
const _reception = {
  ...{permShort, permFull, permBooking, permCreate, permClean, permDirty},
  ...{permAllTasks, permGuestName},
};
const _cashier = {..._reception, permMoney, permContact};
const _owner = {..._cashier, permPrice, permReport};
const _lead = {..._cleaner, permBooking, permAllTasks};

/// Chỉ máy chủ và Lịch out, không có quyền buồng phòng.
const _sale = {permShort, permBooking, permCreate, permMoney, permContact};

const _guest = 'Khách Kín Một';
const _phone = '0000000001';

/// Loại đứng theo mã giảm dần, tiêu đề theo NotificationText.
const _titles = {
  11: 'Phòng bẩn – chờ dọn',
  10: 'Phòng sắp bẩn',
  9: 'Chồng giờ',
  8: 'Đơn quá giờ',
  7: 'Phòng bẩn sắp có khách',
  6: 'Khách trả phòng',
  5: 'Sắp tới giờ out',
  4: 'Cập nhật trạng thái phòng',
  3: 'Thêm thanh toán',
  2: 'Đặt phòng mới',
  1: 'Thay đổi giá',
};

DateTime _ago({int minutes = 0, int seconds = 0}) => DateTime.now()
    .toUtc()
    .subtract(Duration(minutes: minutes, seconds: seconds));

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'nguoi.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Người Mẫu $id',
  permissions: {...permissions},
);

QaNotification _status(int id, {int minutes = 5, int facilityId = 1}) =>
    QaNotification(
      id,
      'ROOM_STATUS_CHANGED',
      occurredAt: _ago(minutes: minutes),
      facilityId: facilityId,
      roomCode: 'P$id',
      actor: 'user:nguoi.9',
      detail: const {'oldStatus': 'DIRTY', 'newStatus': 'CLEAN'},
    );

QaServer _server({
  Set<String> permissions = _owner,
  List<QaUser> others = const [],
}) {
  final inAt = DateTime.now().toUtc().add(const Duration(minutes: 20));
  return QaServer(users: [_user(1, permissions), ...others])
    ..rooms = [
      QaRoom(11, '301', 'DIRTY'),
      QaRoom(12, '302', 'DIRTY'),
      QaRoom(13, '303', 'DIRTY'),
      QaRoom(21, '501', 'DIRTY', facilityId: 2),
    ]
    ..bookings = [
      QaBooking(
        900101,
        11,
        checkIn: _ago(minutes: 1500),
        checkOut: _ago(minutes: 20),
        status: 'IN_STAY',
        guestName: _guest,
        phone: _phone,
        roomCharge: 2000000,
        balance: 765432,
      ),
      QaBooking(
        900102,
        12,
        checkIn: _ago(minutes: 1500),
        checkOut: _ago(minutes: 30),
        status: 'COMPLETED',
      ),
      QaBooking(
        900103,
        13,
        checkIn: inAt,
        checkOut: inAt.add(const Duration(days: 1)),
      ),
    ]
    ..notifications = [
      QaNotification(
        1,
        'PRICE_CHANGED',
        occurredAt: _ago(minutes: 110),
        facilityId: null,
        actor: 'user:nguoi.9',
        detail: const {'roomTypeName': 'Loại Mẫu'},
      ),
      QaNotification(
        2,
        'BOOKING_CREATED',
        occurredAt: _ago(minutes: 100),
        orderCode: 900101,
        roomCode: '301',
        guestName: _guest,
        guestPhone: _phone,
        amount: 2000000,
      ),
      QaNotification(
        3,
        'PAYMENT_RECEIVED',
        occurredAt: _ago(minutes: 90),
        orderCode: 900101,
        roomCode: '301',
        guestName: _guest,
        guestPhone: _phone,
        amount: 1234568,
        detail: const {'paymentMethodName': 'Chuyển khoản'},
      ),
      QaNotification(
        4,
        'ROOM_STATUS_CHANGED',
        occurredAt: _ago(minutes: 80),
        roomCode: '302',
        actor: 'user:nguoi.1',
        detail: const {'oldStatus': 'DIRTY', 'newStatus': 'CLEAN'},
      ),
      QaNotification(
        5,
        'CHECKOUT_SOON',
        occurredAt: _ago(minutes: 70),
        orderCode: 900101,
        roomCode: '301',
      ),
      QaNotification(
        6,
        'GUEST_CHECKED_OUT',
        occurredAt: _ago(minutes: 60),
        orderCode: 900102,
        roomCode: '302',
        guestName: _guest,
        guestPhone: _phone,
      ),
      QaNotification(
        7,
        'ROOM_DIRTY_GUEST_SOON',
        occurredAt: _ago(minutes: 50),
        orderCode: 900103,
        roomCode: '303',
        guestName: _guest,
      ),
      QaNotification(
        8,
        'ORDER_OVERDUE',
        occurredAt: _ago(minutes: 40),
        orderCode: 900101,
        roomCode: '301',
        guestName: _guest,
        amount: 765432,
        detail: const {'alertKind': 'OVERDUE_WITH_BALANCE'},
      ),
      QaNotification(
        9,
        'ORDER_OVERLAP',
        occurredAt: _ago(minutes: 30),
        orderCode: 900103,
        roomCode: '303',
        detail: const {'otherOrderCode': '900104'},
      ),
      QaNotification(
        10,
        'ROOM_SOON_DIRTY',
        occurredAt: _ago(minutes: 20),
        orderCode: 900101,
        roomCode: '301',
      ),
      QaNotification(
        11,
        'ROOM_DIRTY_WAITING',
        occurredAt: _ago(minutes: 10),
        orderCode: 900102,
        roomCode: '302',
      ),
    ];
}

/// [count] thông báo cùng một loại, mã 1 tới [count].
QaServer _many(int count) =>
    _server()..notifications = [for (var i = 1; i <= count; i++) _status(i)];

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

final _bar = find.widgetWithText(AppBar, 'Thông báo');
final _detailBar = find.widgetWithText(AppBar, 'Chi tiết');
final _dialog = find.byType(AlertDialog);

/// Nút trên màn, không phải tiêu đề hộp.
final _markAll = find.ancestor(
  of: find.text(_markAllText),
  matching: find.bySubtype<OutlinedButton>(),
);
final _more = find.text('Xem thêm thông báo');

Finder _inDialog(String text) =>
    find.descendant(of: _dialog, matching: find.text(text));

Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

Future<void> _go(QaApp app, String label) async {
  if (_tab(label).evaluate().isNotEmpty) {
    await app.tap(_tab(label));
  } else if (_tab('Thêm').evaluate().isNotEmpty) {
    await app.tap(_tab('Thêm'));
    final tile = find.widgetWithText(ListTile, label);
    await app.tester.scrollUntilVisible(tile, 200);
    await app.settle();
    await app.tap(tile);
  }
  expect(find.widgetWithText(AppBar, label), findsOneWidget);
}

/// Mở app của người đầu tiên rồi vào màn Thông báo.
Future<QaApp> _open(WidgetTester tester, QaServer server) async {
  // Đủ cao để mọi thẻ đều được dựng
  _screen(tester, const Size(800, 24000));
  final app = QaApp(
    tester,
    server,
    QaTokenStore(server.issueRefreshFor(server.users.first)),
  );
  await app.open();
  await _go(app, 'Thông báo');
  return app;
}

/// Tiêu đề và còn chưa đọc hay không của từng thẻ, theo thứ tự trên màn.
List<(String, bool)> _cards(WidgetTester tester) => [
  for (final card in find.byType(TapCard).evaluate())
    (
      tester
          .widgetList<Text>(
            find.descendant(
              of: find.byWidget(card.widget),
              matching: find.byType(Text),
            ),
          )
          .first
          .data!,
      find
          .descendant(
            of: find.byWidget(card.widget),
            matching: find.byWidgetPredicate(
              (w) => w is Icon && w.semanticLabel == 'Chưa đọc',
            ),
          )
          .evaluate()
          .isNotEmpty,
    ),
];

List<String> _shown(WidgetTester tester) => [
  for (final (title, _) in _cards(tester)) title,
];

/// Tiêu đề các thẻ còn chưa đọc.
List<String> _unread(WidgetTester tester) => [
  for (final (title, unread) in _cards(tester))
    if (unread) title,
];

/// Mã phòng của các thẻ đổi trạng thái, trong máy chủ của [_many].
List<int> _codes(WidgetTester tester) => [
  for (final t in tester.widgetList<Text>(
    find.descendant(of: find.byType(TapCard), matching: find.byType(Text)),
  ))
    if (RegExp(r'^Phòng P(\d+) ').firstMatch(t.data ?? '') case final m?)
      int.parse(m[1]!),
];

List<int> _down(int from, int to) => [for (var i = from; i >= to; i--) i];

List<String> _chips(WidgetTester tester) => [
  for (final chip in tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)))
    (chip.label as Text).data!,
];

Future<void> _pick(QaApp app, String chip) => app.tap(
  find.descendant(
    of: find.byType(ChoiceChip),
    matching: find.textContaining(chip),
  ),
);

Future<void> _openCard(QaApp app, int id) async {
  await app.tap(
    find.descendant(
      of: find.byType(TapCard),
      matching: find.text(_titles[id]!),
    ),
  );
  expect(_detailBar, findsOneWidget);
}

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

void _reopen(QaApp app) => app
  ..background()
  ..foreground();

Future<void> _tick(QaApp app) async {
  await app.tester.pump(const Duration(seconds: 31));
  await app.settle();
}

/// Giữ câu trả lời kế tiếp của [path], các lần sau vẫn về ngay.
Completer<void> _holdNext(QaServer server, String path) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || c.path != path) return null;
    held = true;
    return gate;
  };
  return gate;
}

/// Mọi lần gửi là cùng một lệnh: cùng đường dẫn, khoá, thân.
void _expectSameCommand(QaServer server, List<int?> statuses) {
  final sent = server.notificationWrites.toList();
  expect(sent.map((c) => c.status), statuses);
  expect(sent.first.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
  expect({for (final c in sent) (c.path, c.key, c.raw)}, hasLength(1));
}

/// Không có gì được ghi ở máy chủ.
void _expectNothingWritten(QaServer server) {
  expect(server.readRows, isEmpty);
  expect(server.readMarks, isEmpty);
}

/// Ngoài đăng nhập và lệnh đã đọc, app chỉ được đọc.
void _expectOnlyReads(QaServer server) => expect(
  server.calls.where(
    (c) =>
        c.method != 'GET' &&
        !c.path.startsWith('/api/auth/app/') &&
        !c.path.startsWith('/api/notifications/'),
  ),
  isEmpty,
);

List<String> _texts(QaApp app) => [app.allText, app.allSemantics];

void _expectNoMoney(QaApp app) {
  for (final text in _texts(app)) {
    expect(text, isNot(contains(RegExp(r'\d{3}\.\d{3}'))));
    expect(text, isNot(contains('còn nợ')));
    expect(text, isNot(contains('Còn lại')));
    expect(text, isNot(contains(RegExp('1234568|765432|2000000'))));
  }
}

void _expectNoGuest(QaApp app) {
  for (final text in _texts(app)) {
    expect(text, isNot(contains('Khách Kín')));
    expect(text, isNot(contains(_phone)));
  }
}

Future<void> _sendLink(WidgetTester tester, String location) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': location}),
      ),
      (_) {},
    );

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    late QaUser user;
    setUp(() {
      server = _server();
      user = server.users.first;
    });

    (int, Map<String, Object?>) get(String path, [Map<String, String>? query]) {
      final (status, json) = server.act(
        user,
        'GET',
        path,
        query: query ?? const {},
      );
      return (status, json! as Map<String, Object?>);
    }

    List<Map<String, Object?>> items([Map<String, String>? query]) =>
        (get(_list, query).$2['items']! as List).cast();
    List<Object?> ids([Map<String, String>? query]) => [
      for (final n in items(query)) n['id'],
    ];
    Object? count(String key) => (get(_summary).$2[key]! as Map)['count'];
    (int, Map<String, Object?>) post(String path, {Object? upToId}) {
      final (status, json) = server.act(
        user,
        'POST',
        path,
        body: path == _readAll ? {'upToId': upToId} : const {},
      );
      return (status, json! as Map<String, Object?>);
    }

    test('loại theo quyền', () {
      final expected = <Set<String>, List<int>>{
        _owner: [9, 8, 7, 6, 5, 4, 3, 2, 1],
        _cashier: [9, 8, 7, 6, 5, 4, 3, 2],
        _reception: [9, 8, 7, 6, 5, 4, 2],
        _lead: [11, 10, 9, 8, 7, 6, 5, 4, 2],
        _cleaner: [11, 10, 7, 6, 5],
        {permPrice}: [1],
        {permMoney, permContact, permDirty, permCreate, permReport}: [],
      };
      expected.forEach((permissions, wanted) {
        user.permissions = permissions;
        expect(ids(), wanted, reason: '$permissions');
        expect(get(_summary).$2['total'], wanted.length);
        expect(count('unread'), wanted.length);
        expect(count('action'), wanted.where({7, 8, 9}.contains).length);
      });
    });

    test('tên và tiền trong câu, trong bảng theo quyền', () {
      Map<String, Object?> one(int id) =>
          items().singleWhere((n) => n['id'] == id);
      expect(one(2)['message'], contains('từ $_guest'));
      expect(one(2)['message'], endsWith('2.000.000 đ'));
      expect(
        one(3)['message'],
        'Đơn 900101 thêm thanh toán 1.234.568 đ (Chuyển khoản) bởi Hệ thống, '
        'còn lại 765.432 đ',
      );
      expect('${one(8)['sections']}', contains('Còn lại'));
      expect('${one(8)['sections']}', contains('danger: true'));

      user.permissions = {..._reception};
      final text = jsonEncode(items());
      expect(text, isNot(contains('Khách Kín')));
      expect(text, isNot(contains(_phone)));
      expect(text, isNot(contains(RegExp(r'\d{3}\.\d{3}|Còn lại'))));
      expect(one(2)['amount'], isNull);
      // Câu này máy chủ thật vẫn nói với người thiếu money.view
      expect(one(8)['message'], endsWith(', khách còn nợ'));
    });

    test('con trỏ, số dòng, chưa đọc, loại lặp, tham số sai', () {
      expect(ids({'limit': '4'}), [9, 8, 7, 6]);
      expect(get(_list, {'limit': '4'}).$2['nextBeforeId'], 6);
      expect(ids({'limit': '4', 'beforeId': '6'}), [5, 4, 3, 2]);
      final last = get(_list, {'limit': '4', 'beforeId': '2'}).$2;
      expect(last['nextBeforeId'], isNull);
      expect(ids({'type': 'ORDER_OVERDUE,ORDER_OVERLAP'}), [9, 8]);
      // Hỏi loại không được thấy thì rỗng, không lộ là có
      expect(ids({'type': 'ROOM_SOON_DIRTY'}), isEmpty);
      post(_read(9));
      expect(ids({'unreadOnly': 'true', 'limit': '2'}), [8, 7]);
      expect(ids({'unreadOnly': 'false', 'limit': '2'}), [9, 8]);
      for (final wrong in [
        {'limit': '0'},
        {'limit': '101'},
        {'beforeId': '0'},
        {'type': 'LA'},
        {'unreadOnly': 'x'},
      ]) {
        expect(get(_list, wrong).$1, 400, reason: '$wrong');
      }
    });

    test('đếm chưa đọc dừng ở 100', () {
      server = _many(130);
      user = server.users.first;
      expect(get(_summary).$2, {
        'total': 130,
        'unread': {'count': 100, 'capped': true},
        'action': {'count': 0, 'capped': false},
      });
      server.notifications.removeRange(0, 31);
      expect(get(_summary).$2['unread'], {'count': 99, 'capped': false});
    });

    test('đọc một: gửi lại vô hại, không thấy thì 404', () {
      expect(post(_read(8)).$2, {'id': 8, 'read': true, 'changed': true});
      expect(post(_read(8)).$2, {'id': 8, 'read': true, 'changed': false});
      expect(server.readRows, {(1, 8)});
      expect(post(_read(99)).$1, 404);
      expect(post(_read(10)).$1, 404);
      user.permissions = {permMoney};
      expect(post(_read(8)).$1, 404);
    });

    test('đọc tất cả: tới mốc, mốc không lùi, luật 60 giây', () {
      server.notifications = [
        for (var i = 1; i <= 4; i++) _status(i),
        QaNotification(6, 'BOOKING_CREATED', occurredAt: _ago(seconds: 10)),
      ];
      expect(post(_readAll, upToId: 3).$2, {
        'upToId': 3,
        'unread': {'count': 2, 'capped': false},
      });
      expect(server.readMarks, {1: 3});
      expect(post(_readAll, upToId: 999).$2['upToId'], 6);
      expect(server.readMarks, {1: 4});
      expect(server.readRows, {(1, 6)});
      // Mã 5 lấy trước nhưng ghi xong sau: vẫn là chưa đọc
      server.notifications.add(_status(5, minutes: 0));
      expect(ids({'unreadOnly': 'true'}), [5]);
      post(_readAll, upToId: 1);
      expect(server.readMarks, {1: 4});
      expect(post(_readAll).$2['upToId'], 6);
      expect(count('unread'), 0);
      expect(post(_readAll, upToId: -1).$1, 400);
      expect(post(_readAll, upToId: 'x').$1, 400);
    });
  });

  group('Xem danh sách:', () {
    final roles = <(String, Set<String>, List<int>, List<String>)>[
      (
        'chủ',
        _owner,
        [9, 8, 7, 6, 5, 4, 3, 2, 1],
        ['Tất cả (9)', 'Cần xử lý (3)', 'Chưa đọc (9)'],
      ),
      (
        'thu ngân',
        _cashier,
        [9, 8, 7, 6, 5, 4, 3, 2],
        ['Tất cả (8)', 'Cần xử lý (3)', 'Chưa đọc (8)'],
      ),
      (
        'lễ tân thiếu tên, tiền',
        _reception,
        [9, 8, 7, 6, 5, 4, 2],
        ['Tất cả (7)', 'Cần xử lý (3)', 'Chưa đọc (7)'],
      ),
      (
        'người dọn',
        _cleaner,
        [11, 10, 7, 6, 5],
        ['Tất cả (5)', 'Chưa đọc (5)'],
      ),
      (
        'quản lý nhóm dọn',
        _lead,
        [11, 10, 9, 8, 7, 6, 5, 4, 2],
        ['Tất cả (9)', 'Cần xử lý (3)', 'Chưa đọc (9)'],
      ),
      ('chỉ price.manage', {permPrice}, [1], ['Tất cả (1)', 'Chưa đọc (1)']),
    ];
    for (final (name, permissions, ids, chips) in roles) {
      qaTest('$name: đúng loại, đúng thứ tự, đúng số, chưa ghi gì; mọi chi '
          'tiết không lộ gì ngoài quyền', (tester) async {
        final handle = tester.ensureSemantics();
        final server = _server(permissions: permissions)
          ..leakContact = true
          ..leakMoney = true;
        final app = await _open(tester, server);
        expect(_shown(tester), [for (final id in ids) _titles[id]]);
        expect(_unread(tester), hasLength(ids.length));
        expect(_chips(tester), chips);
        expect(server.notificationWrites, isEmpty);
        // Dấu đỏ của đơn quá giờ cũng nói là khách còn nợ
        expect(
          find.byIcon(Icons.error_outline),
          findsNWidgets(
            [
              if (ids.contains(9)) 9,
              if (ids.contains(8) && permissions.contains(permMoney)) 8,
            ].length,
          ),
        );
        void check() {
          if (!permissions.contains(permMoney)) _expectNoMoney(app);
          if (!permissions.contains(permContact)) _expectNoGuest(app);
          for (final text in _texts(app)) {
            expect(text, isNot(contains('OVERDUE_WITH_BALANCE')));
            // Số điện thoại không nằm trong câu của máy chủ
            expect(text, isNot(contains(_phone)));
          }
        }

        check();
        for (final id in ids) {
          await _openCard(app, id);
          check();
          await _back(app);
        }
        expect(_unread(tester), isEmpty);
        expect(server.readRows, {for (final id in ids) (1, id)});
        expect(server.notificationWrites, hasLength(ids.length));
        _expectOnlyReads(server);
        app.expectNoReuse();
        handle.dispose();
      });
    }

    for (final permissions in [
      {permShort, permMoney, permContact, permReport},
      <String>{},
    ]) {
      qaTest('không quyền loại nào ($permissions): không có lối vào, liên kết '
          'thẳng cũng không gọi máy chủ', (tester) async {
        _screen(tester, const Size(800, 3000));
        final server = _server(permissions: permissions);
        final app = QaApp(
          tester,
          server,
          QaTokenStore(server.issueRefreshFor(server.users.first)),
        );
        await app.open();
        expect(find.text('Thông báo'), findsNothing);
        await _sendLink(tester, '/thong-bao');
        await app.settle();
        expect(_bar, findsNothing);
        expect(server.calls.where((c) => c.path.startsWith(_list)), isEmpty);
      });
    }

    qaTest('người được xem: câu và bảng chi tiết đủ như máy chủ soạn', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      const sentence =
          'Đơn 900101 thêm thanh toán 1.234.568 đ (Chuyển khoản) bởi Hệ thống, '
          'còn lại 765.432 đ';
      expect(find.text(sentence), findsOneWidget);
      expect(find.textContaining(', khách còn nợ'), findsOneWidget);
      await _openCard(app, 3);
      for (final text in [
        ...[sentence, 'Hình thức', 'Đã thu / tổng', 'Còn lại', '765.432 đ'],
        '1.234.568 đ / 2.000.000 đ',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });

    qaTest('ba bộ lọc gửi đúng tham số, hiện đúng dòng; cơ sở nào cũng có', (
      tester,
    ) async {
      final server = _server();
      server.notifications.add(_status(12, facilityId: 2));
      final app = await _open(tester, server);
      expect(server.notificationLists.single.queryAll, {
        'limit': ['20'],
      });
      expect(_shown(tester), hasLength(10));
      expect(find.textContaining('Cơ sở Mẫu Hai'), findsOneWidget);
      server.act(server.users.first, 'POST', _read(9));
      await _pick(app, 'Cần xử lý');
      final action = server.notificationLists.last;
      expect(action.queryAll['type'], [
        'ORDER_OVERDUE',
        'ORDER_OVERLAP',
        'ROOM_DIRTY_GUEST_SOON',
      ]);
      expect(action.query['unreadOnly'], 'true');
      expect(_shown(tester), [_titles[8], _titles[7]]);
      expect(_chips(tester)[1], 'Cần xử lý (2)');
      expect(_markAll, findsNothing);
      await _pick(app, 'Chưa đọc');
      expect(server.notificationLists.last.query, {
        'limit': '20',
        'unreadOnly': 'true',
      });
      expect(_shown(tester), hasLength(9));
    });

    qaTest('quá 99 chưa đọc thì ghi 99+; tổng ghi đủ', (tester) async {
      await _open(tester, _many(130));
      expect(_chips(tester), [
        'Tất cả (130)',
        'Cần xử lý (0)',
        'Chưa đọc (99+)',
      ]);
    });

    qaTest('lỗi lần đầu thử lại được; lỗi về sau giữ danh sách và báo; đếm lỗi '
        'không làm mất danh sách', (tester) async {
      final server = _server()..down.addAll([_list, _summary]);
      final app = await _open(tester, server);
      expect(_shown(tester), isEmpty);
      expect(find.textContaining('Máy chủ đang bận.'), findsOneWidget);
      server.down.clear();
      await app.tap(find.text('Thử lại'));
      expect(_shown(tester), hasLength(9));
      server.down.add(_summary);
      await _tick(app);
      expect(_shown(tester), hasLength(9));
      expect(_chips(tester), ['Tất cả', 'Cần xử lý', 'Chưa đọc']);
      server.offline = true;
      await _tick(app);
      expect(_shown(tester), hasLength(9));
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
    });
  });

  group('Đánh dấu một:', () {
    qaTest('mở thì gửi đúng một lệnh: khoá đúng mẫu, không thân; mở lại không '
        'gửi nữa; mỗi thông báo một khoá', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _read(8));
      await _openCard(app, 8);
      // Máy chủ chưa trả lời thì danh sách chưa đổi
      await _back(app);
      expect(_unread(tester), contains(_titles[8]));
      gate.complete();
      await app.settle();
      expect(_unread(tester), isNot(contains(_titles[8])));
      expect(_chips(tester), ['Tất cả (9)', 'Cần xử lý (2)', 'Chưa đọc (8)']);
      await _openCard(app, 8);
      await _back(app);
      final sent = server.notificationWrites.single;
      expect(sent.path, _read(8));
      expect(sent.raw, isEmpty);
      expect(sent.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
      await _openCard(app, 7);
      expect(server.notificationWrites.map((c) => c.key).toSet(), hasLength(2));
      expect(server.readRows, {(1, 8), (1, 7)});
    });

    qaTest(
      'bấm đúp thẻ: một chi tiết, một lệnh; mở lại khi lệnh đang chờ không '
      'gửi lệnh thứ hai',
      (tester) async {
        final server = _server();
        final app = await _open(tester, server);
        final gate = _holdNext(server, _read(9));
        final card = find.text(_titles[9]!);
        final at = tester.getCenter(card);
        await tester.tapAt(at);
        await tester.tapAt(at);
        await app.settle();
        expect(find.byType(BackButton), findsOneWidget);
        await _back(app);
        expect(_bar, findsOneWidget);
        await _openCard(app, 9);
        expect(server.notificationWrites, hasLength(1));
        gate.complete();
        await app.settle();
        expect(server.notificationWrites, hasLength(1));
        expect(find.textContaining('Chưa đánh dấu'), findsNothing);
      },
    );

    qaTest('mất mạng trước khi tới máy chủ: còn chưa đọc, gửi lại cùng khoá', (
      tester,
    ) async {
      final server = _server()..dropRequestOnce.add(_read(8));
      final app = await _open(tester, server);
      await _openCard(app, 8);
      expect(
        find.text('Chưa đánh dấu đã đọc được. $networkText'),
        findsOneWidget,
      );
      _expectNothingWritten(server);
      await _back(app);
      expect(_unread(tester), hasLength(9));
      // Rời chi tiết rồi mở lại vẫn là lệnh cũ
      await _openCard(app, 8);
      expect(find.textContaining('Chưa đánh dấu'), findsNothing);
      _expectSameCommand(server, [null, 200]);
      await _back(app);
      expect(_unread(tester), hasLength(8));
    });

    qaTest('máy chủ đã ghi mà mất câu trả lời: còn như cũ, bấm lại cùng khoá, '
        'ghi một lần', (tester) async {
      final server = _server()..loseReplyOnce.add(_read(8));
      final app = await _open(tester, server);
      await _openCard(app, 8);
      expect(server.readRows, {(1, 8)});
      expect(find.textContaining('Chưa đánh dấu đã đọc được.'), findsOneWidget);
      final again = find.text('Đánh dấu lại');
      final at = tester.getCenter(again);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      _expectSameCommand(server, [200, 200]);
      expect(again, findsNothing);
      expect(server.readRows, {(1, 8)});
      await _back(app);
      expect(_unread(tester), hasLength(8));
    });

    for (final refusal in QaRefusal.values) {
      qaTest(
        'máy chủ từ chối (${refusal.name}): không đổi, gửi lại cùng khoá',
        (tester) async {
          final server = _server();
          final app = await _open(tester, server);
          server.refuseWriteOnce = refusal;
          await _openCard(app, 8);
          _expectNothingWritten(server);
          await app.tap(find.text('Đánh dấu lại'));
          _expectSameCommand(server, [
            switch (refusal) {
              QaRefusal.busy => 503,
              QaRefusal.inProgress => 409,
              QaRefusal.internal => 500,
            },
            200,
          ]);
          expect(server.readRows, {(1, 8)});
        },
      );
    }

    qaTest('token hết hạn giữa lệnh: làm mới một lần rồi gửi lại y nguyên', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      server.expireAccessTokens();
      await _openCard(app, 8);
      _expectSameCommand(server, [401, 200]);
      expect(server.readRows, {(1, 8)});
      expect(find.textContaining('Chưa đánh dấu'), findsNothing);
      app.expectNoReuse();
    });

    qaTest('máy chủ đã nhận mà tải lại danh sách lỗi: vẫn là đã đọc', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      server.down.add(_list);
      await _openCard(app, 8);
      await _back(app);
      expect(find.textContaining('Chưa cập nhật được'), findsOneWidget);
      expect(_unread(tester), hasLength(8));
      expect(_unread(tester), isNot(contains(_titles[8])));
    });

    qaTest('không còn được xem (404): bỏ nội dung, bỏ khỏi danh sách', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      server.users.first.permissions = {..._cashier}..remove(permMoney);
      await _openCard(app, 3);
      // Lệnh 404 kéo theo tải lại, app thấy luôn quyền đã đổi
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
      expect(app.allText, isNot(contains('1.234.568')));
      await _back(app);
      expect(_shown(tester), isNot(contains(_titles[3])));
      expect(app.allText, isNot(contains('1.234.568')));
    });
  });

  group('Đánh dấu tất cả:', () {
    qaTest('gửi mã lớn nhất đang hiện; thông báo đến lúc hộp đang mở vẫn chưa '
        'đọc', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      server.notifications.add(_status(12));
      // Danh sách dưới hộp tự tải, đã có cả thông báo mới
      await _tick(app);
      expect(server.notificationWrites, isEmpty);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      final sent = server.notificationWrites.single;
      expect(sent.path, _readAll);
      expect(jsonDecode(sent.raw), {'upToId': 9});
      expect(sent.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
      expect(_dialog, findsNothing);
      expect(_unread(tester), [_titles[4]]);
      expect(_codes(tester), [12]);
      expect(_chips(tester).last, 'Chưa đọc (1)');
      expect(
        find.text('Đã đánh dấu. Còn 1 thông báo mới hơn chưa đọc'),
        findsOneWidget,
      );
    });

    qaTest('mã lấy trước mà ghi xong sau thì vẫn hiện là chưa đọc', (
      tester,
    ) async {
      final server = _server()
        ..notifications = [_status(1), _status(3, minutes: 0)];
      final app = await _open(tester, server);
      await app.tap(_markAll);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      expect(_unread(tester), isEmpty);
      expect(find.text('Đã đánh dấu tất cả đã đọc'), findsOneWidget);
      server.notifications.add(_status(2, minutes: 0));
      await _tick(app);
      expect(_codes(tester), [3, 2, 1]);
      expect(_cards(tester).map((c) => c.$2), [false, true, false]);
    });

    qaTest('chưa đọc cũ nằm ngoài danh sách: vẫn có nút, đánh dấu được hết', (
      tester,
    ) async {
      final server = _many(30);
      for (var i = 11; i <= 30; i++) {
        server.readRows.add((1, i));
      }
      final app = await _open(tester, server);
      expect(_unread(tester), isEmpty);
      await app.tap(_markAll);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      expect(_chips(tester).last, 'Chưa đọc (0)');
      expect(_markAll, findsNothing);
    });

    qaTest('Huỷ thì không gửi, không đổi', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      await app.tap(_inDialog('Huỷ'));
      expect(server.notificationWrites, isEmpty);
      expect(_unread(tester), hasLength(9));
    });

    qaTest('bấm đúp nút mở một hộp; bấm đúp nút gửi một lệnh; đang gửi thì '
        'Back không đóng', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final open = tester.getCenter(_markAll);
      await tester.tapAt(open);
      await tester.tapAt(open);
      await app.settle();
      expect(_dialog, findsOneWidget);
      final gate = _holdNext(server, _readAll);
      final send = tester.getCenter(_inDialog('Đánh dấu đã đọc'));
      await tester.tapAt(send);
      await tester.tapAt(send);
      await app.settle();
      await _back(app);
      expect(_inDialog('Đang gửi…'), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(_dialog, findsNothing);
      expect(server.notificationWrites, hasLength(1));
      expect(_unread(tester), isEmpty);
    });

    for (final (name, lose) in [
      ('trước khi tới máy chủ', false),
      ('sau khi máy chủ ghi', true),
    ]) {
      qaTest('mất mạng $name: không báo xong, gửi lại cùng khoá cùng mốc dù đã '
          'có thông báo mới', (tester) async {
        final server = _server();
        (lose ? server.loseReplyOnce : server.dropRequestOnce).add(_readAll);
        final app = await _open(tester, server);
        await app.tap(_markAll);
        await app.tap(_inDialog('Đánh dấu đã đọc'));
        expect(_inDialog(_uncertain), findsOneWidget);
        expect(find.textContaining('Đã đánh dấu'), findsNothing);
        expect(server.readMarks, lose ? {1: 9} : isEmpty);
        server.notifications.add(_status(12));
        await _tick(app);
        await app.tap(_inDialog('Gửi lại'));
        _expectSameCommand(server, [if (lose) 200 else null, 200]);
        expect(_dialog, findsNothing);
        expect(_codes(tester), [12]);
        expect(_unread(tester), [_titles[4]]);
      });
    }

    qaTest('đóng hộp khi chưa rõ kết quả: tải lại, hiện đúng như máy chủ', (
      tester,
    ) async {
      final server = _server()..loseReplyOnce.add(_readAll);
      final app = await _open(tester, server);
      await app.tap(_markAll);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      expect(_unread(tester), hasLength(9));
      await app.tap(_inDialog('Đóng'));
      expect(_unread(tester), isEmpty);
      expect(find.textContaining('Đã đánh dấu'), findsNothing);
    });

    qaTest('token hết hạn giữa lệnh: gửi lại y nguyên, ghi một lần', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      server.expireAccessTokens();
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      _expectSameCommand(server, [401, 200]);
      expect(_unread(tester), isEmpty);
      app.expectNoReuse();
    });

    qaTest('máy chủ đã nhận mà tải lại danh sách lỗi: các dòng tới mốc là đã '
        'đọc, dòng mới hơn thì chưa', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      server.notifications.add(_status(12));
      await _tick(app);
      server.down.add(_list);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      expect(_dialog, findsNothing);
      expect(_unread(tester), [_titles[4]]);
    });

    qaTest('chỉ người đó đã đọc, người khác vẫn chưa', (tester) async {
      final second = _user(2, _owner);
      final server = _server(others: [second]);
      final app = await _open(tester, server);
      await app.tap(_markAll);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      final json = server.act(second, 'GET', _summary).$2! as Map;
      expect((json['unread'] as Map)['count'], 9);
    });
  });

  group('Phân trang và tải muộn:', () {
    qaTest('thông báo mới chen vào giữa hai trang: không trùng, không sót', (
      tester,
    ) async {
      final server = _many(45);
      final app = await _open(tester, server);
      expect(_codes(tester), _down(45, 26));
      server.notifications.addAll([_status(46), _status(47)]);
      await app.tap(_more);
      expect(_codes(tester), _down(45, 6));
      expect(server.notificationLists.last.query['beforeId'], '26');
      // Tự tải: giữ đủ 40 dòng đang xem, thêm hai dòng mới ở đầu
      await _tick(app);
      expect(_codes(tester), _down(47, 8));
      await app.tap(_more);
      expect(_codes(tester), _down(47, 1));
      expect(_more, findsNothing);
    });

    qaTest('đọc bớt ở Chưa đọc rồi xem thêm: không sót dòng nào', (
      tester,
    ) async {
      final server = _many(45);
      final app = await _open(tester, server);
      await _pick(app, 'Chưa đọc');
      await app.tap(find.textContaining('Phòng P40 '));
      await _back(app);
      expect(_codes(tester), [..._down(45, 41), ..._down(39, 25)]);
      await app.tap(_more);
      expect(_codes(tester), [..._down(45, 41), ..._down(39, 5)]);
    });

    qaTest('quá 100 dòng: tự tải chia trang không quá 100, đủ, không trùng', (
      tester,
    ) async {
      final server = _many(130);
      final app = await _open(tester, server);
      for (var i = 0; i < 6; i++) {
        await tester.ensureVisible(_more);
        await app.settle();
        await app.tap(_more);
      }
      final before = server.notificationLists.length;
      await _tick(app);
      final reload = server.notificationLists.skip(before).toList();
      expect(reload.map((c) => c.status), everyElement(200));
      expect(reload.map((c) => c.query['limit']), ['100', '30']);
      expect(server.notificationLists.map((c) => c.status).toSet(), {200});
    });

    qaTest('bấm đúp Xem thêm gọi một lần; đứt mạng giữ dòng cũ, bấm lại được', (
      tester,
    ) async {
      final server = _many(45);
      final app = await _open(tester, server);
      final at = tester.getCenter(_more);
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(server.notificationLists, hasLength(2));
      server.dropRequestOnce.add(_list);
      await app.tap(_more);
      expect(_codes(tester), _down(45, 6));
      expect(find.text(networkText), findsOneWidget);
      await app.tap(_more);
      expect(_codes(tester), _down(45, 1));
      expect(find.text(networkText), findsNothing);
    });

    qaTest('danh sách của bộ lọc cũ về muộn thì bỏ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _list);
      await _pick(app, 'Cần xử lý');
      expect(_shown(tester), isEmpty);
      await _pick(app, 'Tất cả');
      expect(_shown(tester), hasLength(9));
      gate.complete();
      await app.settle();
      expect(_shown(tester), hasLength(9));
    });

    qaTest('Xem thêm về sau khi đã đổi bộ lọc thì bỏ', (tester) async {
      final server = _many(45);
      for (var i = 1; i <= 43; i++) {
        server.readRows.add((1, i));
      }
      final app = await _open(tester, server);
      final gate = _holdNext(server, _list);
      await app.tap(_more);
      await _pick(app, 'Chưa đọc');
      gate.complete();
      await app.settle();
      expect(_codes(tester), [45, 44]);
    });

    qaTest('danh sách đọc trước lệnh ghi về sau lệnh ghi: không thành chưa đọc '
        'lại', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _list);
      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(milliseconds: 100));
      await _openCard(app, 8);
      gate.complete();
      await app.settle();
      await _back(app);
      expect(_unread(tester), isNot(contains(_titles[8])));
    });

    qaTest('tự tải đang chờ khi đánh dấu tất cả: về muộn không làm chấm hiện '
        'lại', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      final gate = _holdNext(server, _list);
      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(milliseconds: 100));
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      gate.complete();
      await app.settle();
      expect(_unread(tester), isEmpty);
      expect(_chips(tester).last, 'Chưa đọc (0)');
    });
  });

  group('Quyền đổi khi phiên còn sống:', () {
    qaTest('rút tên và tiền: lần tải kế tiếp là mất ở danh sách và chi tiết', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await _openCard(app, 2);
      expect(app.allText, contains(_guest));
      server.users.first.permissions = {..._reception};
      _reopen(app);
      await app.settle();
      expect(_detailBar, findsOneWidget);
      for (final text in _texts(app)) {
        expect(text, isNot(contains('Khách Kín')));
        expect(text, isNot(contains(RegExp(r'\d{3}\.\d{3}'))));
      }
      handle.dispose();
    });

    qaTest('rút money.view: câu "khách còn nợ" cũng mất', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.users.first.permissions = {..._cashier}..remove(permMoney);
      _reopen(app);
      await app.settle();
      await _tick(app);
      expect(app.allText, isNot(contains('còn nợ')));
    });

    qaTest('rút money.view khi đang mở chi tiết thu tiền: nội dung mất', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openCard(app, 3);
      server.users.first.permissions = {..._cashier}..remove(permMoney);
      _reopen(app);
      await app.settle();
      await _tick(app);
      expect(app.allText, isNot(contains('1.234.568')));
    });

    qaTest('quyền đổi rồi trả lại khi đang mở chi tiết: không lỗi', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openCard(app, 8);
      for (final permissions in [_reception, _owner]) {
        server.users.first.permissions = {...permissions};
        unawaited(app.dependencies.session.reloadPermissions());
        await app.settle();
      }
      expect(tester.takeException(), isNull);
    });

    qaTest('rút hết quyền: rời màn, không còn dữ liệu cũ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.users.first.permissions = {permShort};
      await _tick(app);
      await app.settle();
      expect(_bar, findsNothing);
      expect(app.allText, isNot(contains('Khách Kín')));
      expect(_markAll, findsNothing);
    });

    qaTest('app biết quyền đổi khi chi tiết đang mở: bỏ nội dung cũ, Back về '
        'danh sách mới', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openCard(app, 3);
      server.users.first.permissions = {..._cashier}..remove(permMoney);
      // Chờ thẳng thì kẹt: đồng hồ giả chỉ chạy theo pump
      unawaited(app.dependencies.session.reloadPermissions());
      await app.settle();
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
      expect(app.allText, isNot(contains('1.234.568')));
      expect(app.allText, isNot(contains('còn nợ')));
      await _back(app);
      expect(_shown(tester), isNot(contains(_titles[3])));
      expect(app.allText, isNot(contains('còn nợ')));
    });

    qaTest('app biết mất hẳn quyền: gỡ cả chi tiết lẫn màn', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openCard(app, 2);
      server.users.first.permissions = {permShort};
      // Chờ thẳng thì kẹt: đồng hồ giả chỉ chạy theo pump
      unawaited(app.dependencies.session.reloadPermissions());
      await app.settle();
      expect(_bar, findsNothing);
      expect(app.allText, isNot(contains('Khách Kín')));
      final calls = server.calls.where((c) => c.path.startsWith(_list)).length;
      await _tick(app);
      expect(
        server.calls.where((c) => c.path.startsWith(_list)),
        hasLength(calls),
      );
    });
  });

  group('Hết phiên, đổi người:', () {
    /// Không gì của người trước: câu, tên, tiền.
    void expectGone(QaApp app) {
      for (final text in _texts(app)) {
        expect(text, isNot(contains('Đơn 900')));
        expect(text, isNot(contains('Khách Kín')));
        expect(text, isNot(contains(RegExp(r'\d{3}\.\d{3}'))));
      }
      expect(_detailBar, findsNothing);
      expect(_dialog, findsNothing);
    }

    qaTest('hết phiên khi đang mở chi tiết và lệnh đang chờ; người sau vào '
        'không thấy gì, không bị đánh dấu hộ', (tester) async {
      final handle = tester.ensureSemantics();
      final second = _user(2, _cleaner);
      final server = _server(others: [second]);
      final app = await _open(tester, server);
      final gate = _holdNext(server, _read(3));
      await _openCard(app, 3);
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expectGone(app);
      await app.logIn(second);
      gate.complete();
      await app.settle();
      expectGone(app);
      await _go(app, 'Thông báo');
      expect(_shown(tester), [
        for (final id in [11, 10, 7, 6, 5]) _titles[id],
      ]);
      expect(_unread(tester), hasLength(5));
      _expectNoGuest(app);
      _expectNoMoney(app);
      expect(server.readRows, {(1, 3)});
      app.expectNoReuse();
      handle.dispose();
    });

    qaTest('hết phiên khi hộp Đánh dấu tất cả đang mở: hộp mất', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      server.revokeAllSessions();
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      expect(find.text(expiredText), findsOneWidget);
      expectGone(app);
      _expectNothingWritten(server);
      handle.dispose();
    });

    qaTest('hộp đang mở, chưa bấm gửi, phiên hết do tự tải: hộp mất', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(_markAll);
      server.revokeAllSessions();
      await _tick(app);
      expect(find.text(expiredText), findsOneWidget);
      expectGone(app);
      expect(server.notificationWrites, isEmpty);
      handle.dispose();
    });

    qaTest('đăng xuất từ chi tiết rồi người khác đăng nhập: bộ lọc, đã đọc của '
        'người trước không theo sang', (tester) async {
      final handle = tester.ensureSemantics();
      final second = _user(2, _owner);
      final server = _server(others: [second]);
      final app = await _open(tester, server);
      await _pick(app, 'Cần xử lý');
      await _openCard(app, 8);
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);
      expectGone(app);
      await app.logIn(second);
      await _go(app, 'Thông báo');
      expect(_shown(tester), hasLength(9));
      expect(_unread(tester), hasLength(9));
      handle.dispose();
    });
  });

  group('Đường đi:', () {
    /// Nút theo notificationTarget của web, chỉ tính màn app đã có. Khác web:
    /// quản lý nhóm dọn không có màn đơn (F003), nên không có nút Mở đơn; Phòng
    /// bẩn sắp có khách mà không có Dọn phòng thì app cho mở đơn, web không.
    const order = 'Mở đơn';
    const rooms = 'Mở Dọn phòng';
    final targets = <(String, Set<String>, Map<int, String?>)>[
      (
        'chủ',
        _owner,
        {
          ...{9: order, 8: order, 7: rooms, 6: order, 5: order, 4: rooms},
          ...{3: order, 2: order, 1: null},
        },
      ),
      (
        'người bán không có Dọn phòng',
        _sale,
        {9: order, 8: order, 7: order, 6: order, 5: order, 4: null, 2: order},
      ),
      (
        'người dọn',
        _cleaner,
        {11: rooms, 10: rooms, 7: rooms, 6: rooms, 5: rooms},
      ),
      (
        'quản lý nhóm dọn',
        _lead,
        {
          ...{11: rooms, 10: rooms, 9: null, 8: null, 7: rooms, 6: rooms},
          ...{5: rooms, 4: rooms, 2: null},
        },
      ),
      ('chỉ price.manage', {permPrice}, {1: null}),
    ];
    for (final (name, permissions, buttons) in targets) {
      qaTest('$name: đúng nút, bấm được tới đúng màn', (tester) async {
        final server = _server(permissions: permissions);
        final app = await _open(tester, server);
        for (final MapEntry(key: id, value: label) in buttons.entries) {
          await _openCard(app, id);
          for (final button in [order, rooms]) {
            expect(
              find.text(button),
              button == label ? findsOneWidget : findsNothing,
              reason: '$id $button',
            );
          }
          if (label != null) {
            await app.tap(find.text(label));
            final code = server.notifications
                .singleWhere((n) => n.id == id)
                .orderCode;
            expect(
              label == order
                  ? find.widgetWithText(AppBar, 'Đơn $code')
                  : roomsBar,
              findsOneWidget,
            );
            expect(
              server.calls
                  .where((c) => !c.path.startsWith('/api/auth/'))
                  .where((c) => c.status != 200),
              isEmpty,
            );
          }
          for (var i = 0; i < 3 && _bar.evaluate().isEmpty; i++) {
            await _back(app);
          }
          expect(_bar, findsOneWidget);
        }
        _expectOnlyReads(server);
      });
    }

    qaTest('Back từng bước: đơn về chi tiết, chi tiết về danh sách, danh sách '
        'về Thêm; bấm đúp Mở đơn chỉ mở một', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _openCard(app, 8);
      final at = tester.getCenter(find.text('Mở đơn'));
      await tester.tapAt(at);
      await tester.tapAt(at);
      await app.settle();
      expect(find.widgetWithText(AppBar, 'Đơn 900101'), findsOneWidget);
      await _back(app);
      expect(_detailBar, findsOneWidget);
      await _back(app);
      expect(_bar, findsOneWidget);
      await _back(app);
      expect(find.widgetWithText(AppBar, 'Thêm'), findsOneWidget);
    });

    for (final (id, chip) in [
      (11, 'Bẩn'),
      (10, 'Sắp bẩn'),
      (7, 'Bẩn'),
      (6, 'Tất cả'),
    ]) {
      qaTest('${_titles[id]}: Dọn phòng mở sẵn "$chip", đúng cơ sở, Back về '
          'Thông báo', (tester) async {
        final server = _server(permissions: _cleaner);
        final app = await _open(tester, server);
        await _openCard(app, id);
        final at = tester.getCenter(find.text('Mở Dọn phòng'));
        await tester.tapAt(at);
        await tester.tapAt(at);
        await app.settle();
        expect(roomsBar, findsOneWidget);
        expect(server.roomLists.last.query['facilityId'], '1');
        final selected = tester
            .widgetList<ChoiceChip>(find.byType(ChoiceChip))
            .singleWhere((c) => c.selected);
        expect((selected.label as Text).data, startsWith(chip));
        await _back(app);
        expect(_bar, findsOneWidget);
        expect(_detailBar, findsNothing);
      });
    }
  });

  group('Chuyển nền:', () {
    qaTest('dưới nền không gọi; trở lại tải ngay; trước mặt 30 giây một lần', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(server.notificationLists, hasLength(1));
      await _tick(app);
      expect(server.notificationLists, hasLength(2));
      app.background();
      server.notifications.add(_status(12));
      await tester.pump(const Duration(minutes: 5));
      expect(server.notificationLists, hasLength(2));
      app.foreground();
      await app.settle();
      expect(server.notificationLists, hasLength(3));
      expect(_codes(tester), [12]);
    });

    qaTest('đang gửi thì ra nền rồi trở lại: một lệnh, chi tiết còn nguyên', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _read(8));
      await _openCard(app, 8);
      app.background();
      await tester.pump(const Duration(seconds: 5));
      app.foreground();
      gate.complete();
      await app.settle();
      expect(_detailBar, findsOneWidget);
      expect(server.notificationWrites, hasLength(1));
      await _back(app);
      expect(_unread(tester), hasLength(8));
    });

    qaTest('rời màn Thông báo thì thôi tự tải', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _back(app);
      final calls = server.notificationLists.length;
      await tester.pump(const Duration(minutes: 2));
      expect(server.notificationLists, hasLength(calls));
    });
  });

  group('Trình đọc màn hình:', () {
    qaTest('thẻ đọc liền một lượt gồm chưa đọc, tiêu đề, câu; là nút; đọc rồi '
        'thì thôi nói chưa đọc', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _reception);
      final app = await _open(tester, server);
      final card = find.bySemanticsLabel(RegExp('Đơn quá giờ'));
      final data = tester.getSemantics(card).getSemanticsData();
      expect(data.label, startsWith('Chưa đọc'));
      expect(data.label, contains('Đơn 900101 - phòng 301 đã quá giờ trả'));
      expect(data.label, isNot(contains('còn nợ')));
      expect(data.flagsCollection.isButton, isTrue);
      expect(data.hasAction(SemanticsAction.tap), isTrue);
      expect(find.bySemanticsLabel('Lọc thông báo'), findsOneWidget);
      await _openCard(app, 8);
      await _back(app);
      expect(
        tester.getSemantics(card).getSemanticsData().label,
        startsWith('Đơn quá giờ'),
      );
      handle.dispose();
    });

    qaTest('đổi cũ sang mới đọc bằng chữ', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server()
        ..notifications = [
          QaNotification(
            1,
            'ORDER_PRICE_CHANGED',
            occurredAt: _ago(minutes: 9),
            orderCode: 900101,
            roomCode: '301',
            detail: const {
              'oldRoomCharge': '1500000',
              'newRoomCharge': '2000000',
            },
          ),
        ];
      final app = await _open(tester, server);
      await _openCard(app, 1);
      expect(
        find.bySemanticsLabel(
          RegExp(r'Giá phòng\n1\.500\.000 đ đổi thành 2\.000\.000 đ'),
        ),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  group('360 dp, chữ 200%:', () {
    setUpAll(loadRealFonts);

    qaTest('danh sách, chi tiết, hộp, hộp lỗi không cắt chữ, tới được hết', (
      tester,
    ) async {
      final server = _server(permissions: _cashier);
      final app = await _open(tester, server);
      _screen(tester, const Size(360, 720));
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await app.settle();
      expectNoClippedText(tester);
      await tester.ensureVisible(_markAll);
      await app.settle();
      server.loseReplyOnce.add(_readAll);
      await app.tap(_markAll);
      expectNoClippedText(tester);
      await app.tap(_inDialog('Đánh dấu đã đọc'));
      expectNoClippedText(tester);
      expect(_inDialog(_uncertain).hitTestable(), findsOneWidget);
      await app.tap(_inDialog('Đóng'));

      final last = find.text(_titles[2]!);
      for (var i = 0; i < 25; i++) {
        expectNoClippedText(tester);
        await tester.dragFrom(const Offset(180, 450), const Offset(0, -250));
        await app.settle();
      }
      await tester.ensureVisible(last);
      await app.settle();
      await app.tap(last);
      expect(_detailBar, findsOneWidget);
      expectNoClippedText(tester);
      await tester.scrollUntilVisible(
        find.text('Mở đơn'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await app.settle();
      expectNoClippedText(tester);
      await app.tap(find.text('Mở đơn'));
      expect(find.widgetWithText(AppBar, 'Đơn 900101'), findsOneWidget);
    });
  });
}
