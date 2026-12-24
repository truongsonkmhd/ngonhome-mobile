// QA F005: Tổng quan, Cảnh báo, Thêm. Chạy cả app thật với máy chủ giả đúng
// luật đếm và luật cảnh báo. Mã đơn, tên khách, số tiền đều là giả.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/auth/ui/ui_test_support.dart'
    show expectNoClippedText, loadRealFonts;
import 'qa_app.dart';
import 'qa_server.dart';

const _dashboard = '/api/dashboard';
const _alerts = '/api/alerts';
const _forbidden = 'Bạn không có quyền thực hiện thao tác này.';
const _create = 'booking.create';

/// Các vai trò có sẵn của máy chủ, chỉ ghi quyền mà app có xét.
const _cashier = {
  ...{permShort, permFull, permBooking, _create, permMoney},
  ...{permClean, permDirty, permGuestName, permAllTasks},
};
const _sale = {
  ...{permShort, permFull, permBooking, _create, permMoney},
  ...{permGuestName, permAllTasks},
};
const _housekeeper = {permShort, permClean, permDirty, permGuestName};
const _cleaningLead = {..._housekeeper, permBooking, permAllTasks};
const _noMoney = {permShort, permBooking, _create, permClean, permDirty};

final _overviewBar = find.widgetWithText(AppBar, 'Tổng quan');
final _alertsBar = find.widgetWithText(AppBar, 'Cảnh báo');
final _moreBar = find.widgetWithText(AppBar, 'Thêm');
final _searchBar = find.widgetWithText(AppBar, 'Tìm phòng');
final _stale = find.textContaining('Chưa cập nhật được');
final _alertTile = find.text('Cảnh báo đang mở');

const _labels = [
  ...['Phòng đang có khách', 'Đơn sắp nhận hôm nay', 'Đơn sắp trả hôm nay'],
  ...['Phòng bẩn', 'Tổng còn phải thu', 'Cảnh báo đang mở'],
];

/// Số ở từng ô theo [_labels], đếm tay từ dữ liệu của [_server].
const _all = ['4', '2', '3', '5', '5.000.000 đ', '6'];
const _second = ['2', '1', '1', '1', '3.765.433 đ', '2'];

DateTime _at(String stamp) => DateTime.parse('2026-12-$stamp:00+07:00');

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// Máy chủ đang ở 10:00 ngày 23/12/2026.
QaServer _server({
  Set<String> permissions = _cashier,
  List<QaUser> others = const [],
}) {
  QaBooking order(
    int code,
    int roomId,
    String from,
    String to, [
    String status = 'NEW',
    int balance = 0,
  ]) => QaBooking(
    code,
    roomId,
    checkIn: _at(from),
    checkOut: _at(to),
    status: status,
    balance: balance,
  );
  return QaServer(users: [_user(1, permissions), ...others])
    ..wallClock = (() => _at('23T10:00'))
    ..facilities = [
      QaServer.facility(1, 'Cơ sở Mẫu Một'),
      QaServer.facility(2, 'Cơ sở Mẫu Hai'),
      QaServer.facility(3, 'Cơ sở Mẫu Ba', active: false),
    ]
    ..rooms = [
      for (final (i, code) in ['301', '306', '307', '308'].indexed)
        QaRoom(11 + i, code, 'DIRTY'),
      QaRoom(15, '302', 'CLEAN'),
      QaRoom(16, '303', 'DIRTY', salesSuspended: true),
      QaRoom(17, '304', 'DIRTY'),
      QaRoom(18, '909', 'CLEAN', salesSuspended: true),
      QaRoom(21, '501', 'CLEAN', facilityId: 2),
      QaRoom(22, '502', 'CLEAN', facilityId: 2),
      QaRoom(23, '505', 'CLEAN', facilityId: 2),
      QaRoom(24, '506', 'DIRTY', facilityId: 2),
      QaRoom(31, '701', 'DIRTY', facilityId: 3),
    ]
    // 304 đang có người dọn nên không còn là phòng bẩn
    ..tasks = [
      QaTask(
        1,
        'OTHER',
        roomId: 17,
        scheduledAt: _at('23T11:00'),
        status: 'IN_PROGRESS',
      ),
    ]
    ..bookings = [
      order(101, 15, '22T14:00', '23T09:15', 'IN_STAY', 1234567),
      order(102, 22, '22T14:00', '23T12:00', 'IN_STAY', 765432),
      order(103, 21, '23T14:00', '24T12:00', 'NEW', 3000001),
      order(104, 18, '23T12:00', '23T23:00', 'NEW', -500)..unassigned = true,
      order(105, 15, '20T14:00', '21T12:00', 'NO_SHOW', 4000000),
      order(107, 17, '22T14:00', '23T22:00', 'IN_STAY'),
      order(108, 23, '21T14:00', '22T23:30', 'IN_STAY'),
      order(110, 16, '30T14:00', '31T12:00'),
      // Cách đơn 103 có 15 phút, chưa đủ đệm dọn
      order(111, 21, '24T12:15', '25T12:00', 'NEW', 999),
    ]
    ..alerts.add(
      QaAlert(
        1,
        'NO_SHOW',
        'order:105',
        orderCode: 105,
        roomId: 15,
        openedAt: _at('20T15:05'),
      ),
    );
}

/// Loại, câu theo đúng thứ tự phải hiện, chép tay theo AlertService.message.
List<(String, String)> _expectedAlerts({bool money = true}) => [
  ('Chồng giờ', 'Chồng giờ trên phòng 501: đơn 103 và đơn 111.'),
  (
    'Quá giờ còn tiền',
    'Đơn 101 phòng 302 (Khách Mẫu B) quá giờ trả 09:15 23/12/2026, '
        '${money ? 'còn thiếu 1.234.567 đồng.' : 'chưa thu đủ tiền.'}',
  ),
  (
    'Quá giờ chưa trả phòng',
    'Đơn 108 phòng 505 (Khách Mẫu B) quá giờ trả 23:30 22/12/2026, đã đủ '
        'tiền, chưa bấm trả phòng.',
  ),
  (
    'Đơn chưa xếp phòng sắp tới giờ nhận',
    'Đơn 104 (Khách Mẫu B) chưa xếp phòng, nhận lúc 12:00 23/12/2026: đổi '
        'sang phòng trống.',
  ),
  (
    'Đơn vào phòng ngừng bán',
    'Đơn 110 phòng 303 (Khách Mẫu B) (nhận 14:00 30/12/2026) nằm trên phòng '
        'đang ngừng bán, cần chuyển phòng.',
  ),
  (
    'Quá giờ nhận, khách chưa đến',
    'Đơn 105 phòng 302 (Khách Mẫu B) quá giờ nhận phòng.',
  ),
];

Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

List<String> _tabs(WidgetTester tester) => [
  for (final d in tester.widgetList<NavigationDestination>(
    find.byType(NavigationDestination),
  ))
    d.label,
];

Future<void> _go(QaApp app, String label) async {
  if (_tab(label).evaluate().isNotEmpty) {
    await app.tap(_tab(label));
  } else {
    await app.tap(_tab('Thêm'));
    final tile = find.widgetWithText(ListTile, label);
    await app.tester.ensureVisible(tile);
    await app.settle();
    await app.tap(tile);
  }
  expect(find.widgetWithText(AppBar, label), findsOneWidget);
}

/// Mở app rồi vào màn [label]. Màn đủ cao để mọi thẻ đều được dựng.
Future<QaApp> _open(
  WidgetTester tester,
  QaServer server, [
  String label = 'Tổng quan',
]) async {
  _tallScreen(tester);
  final app = await QaApp.signedIn(tester, server);
  await _go(app, label);
  return app;
}

void _tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Số ở từng ô; null là không có ô.
List<String?> _values(WidgetTester tester) => [
  for (final label in _labels)
    if (find.text(label).evaluate().isEmpty)
      null
    else
      tester
          .widgetList<Text>(
            find.descendant(
              of: find.ancestor(
                of: find.text(label),
                matching: find.byType(Card),
              ),
              matching: find.byType(Text),
            ),
          )
          .map((t) => t.data!)
          .singleWhere((t) => t != label),
];

const _nothing = [null, null, null, null, null, null];
List<String?> _withoutMoney(List<String> values) => [...values]..[4] = null;

Future<void> _pickFacility(QaApp app, String from, String to) async {
  await app.tap(find.text(from));
  await app.tap(find.widgetWithText(ListTile, to));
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

Future<void> _pull(QaApp app) async {
  await app.tester.fling(find.byType(ListView), const Offset(0, 500), 1500);
  await app.settle();
  await app.settle();
}

/// Không còn số, câu cảnh báo, tên cơ sở nào của người trước.
void _expectNoData(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final secret in [
      ...['5.000.000', '3.765.433', '1.234.567', 'Đơn 1', 'Khách Mẫu'],
      ...['Cơ sở Mẫu Hai', 'phải thu', 'Đang mở'],
    ]) {
      expect(text, isNot(contains(secret)));
    }
  }
}

/// Không có tiền ở chữ trên màn lẫn chữ cho trình đọc màn hình.
void _expectNoMoney(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    expect(text, isNot(contains('phải thu')));
    expect(text, isNot(contains(RegExp(r'\d{3}\.\d{3}'))));
    expect(
      text,
      isNot(contains(RegExp(r'\d\s*(đ|đồng)(?!\p{L})', unicode: true))),
    );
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

Future<void> _sendLink(WidgetTester tester, String location) =>
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      SystemChannels.navigation.name,
      SystemChannels.navigation.codec.encodeMethodCall(
        MethodCall('pushRouteInformation', {'location': location}),
      ),
      (_) {},
    );

/// Số lần Back làm app thoát.
List<String> _recordExits(WidgetTester tester) {
  final exits = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemNavigator.pop') exits.add(call.method);
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return exits;
}

Future<void> _back(QaApp app) async {
  await app.tester.binding.handlePopRoute();
  await app.settle();
}

void main() {
  group('Máy chủ giả đúng luật của máy chủ thật:', () {
    late QaServer server;
    setUp(() => server = _server());

    Map<String, Object?> ask(String path, [String? facilityId]) {
      final (status, json) = server.act(
        server.users.first,
        'GET',
        path,
        query: {'facilityId': ?facilityId},
      );
      return {'status': status, ...json! as Map<String, Object?>};
    }

    List<String> kinds([String? facilityId]) => [
      for (final a in ask(_alerts, facilityId)['items']! as List)
        (a as Map)['kind'] as String,
    ];

    test('đếm đúng từng ô, theo cơ sở, theo giờ', () {
      expect(ask(_dashboard), {
        'status': 200,
        'occupiedRooms': 4,
        'arrivalsToday': 2,
        'departuresToday': 3,
        'dirtyRooms': 5,
        'openAlerts': 6,
        'outstandingTotal': 5000000,
      });
      expect(ask(_dashboard, '2')['outstandingTotal'], 3765433);
      expect(ask(_dashboard, '')['dirtyRooms'], 5);
      // Cơ sở ngừng dùng: phòng không được đếm
      expect(ask(_dashboard, '3')['dirtyRooms'], 0);
      // Đơn kẹt quá 12 giờ không còn là có khách
      server.wallClock = () => _at('23T11:29');
      expect(ask(_dashboard)['occupiedRooms'], 4);
      server.wallClock = () => _at('23T11:30');
      expect(ask(_dashboard)['occupiedRooms'], 3);
    });

    test('quyền kiểm trước tham số; thiếu money.view thì không có tiền', () {
      final user = server.users.first;
      for (final path in [_dashboard, _alerts]) {
        for (final id in ['x', '0', '-1']) {
          expect(ask(path, id)['status'], 400);
        }
        user.permissions = {permShort, permMoney};
        expect(ask(path, 'x')['status'], 403);
        user.permissions = {..._cashier};
      }
      user.permissions = {permBooking};
      expect(ask(_dashboard).keys, isNot(contains('outstandingTotal')));
      expect('${ask(_alerts)}', contains('chưa thu đủ tiền.'));
      expect('${ask(_alerts)}', isNot(contains('1.234.567')));
      server.leakMoney = true;
      expect(ask(_dashboard)['outstandingTotal'], 5000000);
      expect('${ask(_alerts)}', contains('1.234.567'));
    });

    test('cảnh báo tự mở, tự đóng, mở trước đứng trước, tối đa 100', () {
      final first = ask(_alerts);
      expect(first['count'], 6);
      expect(kinds().first, 'NO_SHOW');
      expect(kinds('2').toSet(), {'OVERLAP', 'OVERDUE_NOT_CHECKED_OUT'});
      expect(
        {for (final a in first['items']! as List) (a as Map)['message']},
        {for (final (_, message) in _expectedAlerts()) message},
      );
      ask(_alerts);
      expect(server.alerts, hasLength(6));
      // Thu đủ tiền thì cảnh báo đổi loại; thu thừa thì đổi câu
      server.booking(101).balance = 0;
      expect(kinds(), isNot(contains('OVERDUE_WITH_BALANCE')));
      server.booking(101).balance = -2000;
      expect('${ask(_alerts)}', contains('đang thu thừa 2.000 đồng, cần'));
      for (final b in server.bookings) {
        b.status = 'CANCELLED';
      }
      expect(kinds(), ['NO_SHOW']);
      for (var i = 0; i < 119; i++) {
        server.alerts.add(
          QaAlert(
            100 + i,
            'NO_SHOW',
            'x$i',
            message: 'x',
            openedAt: _at('23T09:00'),
          ),
        );
      }
      final many = ask(_alerts);
      expect((many['items']! as List).length, 100);
      expect(many['count'], 120);
      expect(ask(_dashboard)['openAlerts'], 120);
    });
  });

  group('T1, T2: Tổng quan', () {
    qaTest('đúng số vào đúng ô, đúng tham số cơ sở, chỉ GET', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(_values(tester), _all);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      expect(_values(tester), _second);
      await _pickFacility(app, 'Cơ sở Mẫu Hai', 'Tất cả cơ sở');
      expect(_values(tester), _all);
      expect(server.dashboards.map((c) => c.query), [
        <String, String>{},
        {'facilityId': '2'},
        <String, String>{},
      ]);
      // Cơ sở ngừng dùng không có trong bảng chọn
      await app.tap(find.text('Tất cả cơ sở'));
      expect(find.text('Cơ sở Mẫu Ba'), findsNothing);
      _expectReadOnly(server);
    });

    qaTest('trả lời thiếu hoặc sai kiểu: báo lỗi, không hiện số nào', (
      tester,
    ) async {
      final server = _server();
      const good = {
        'occupiedRooms': 1,
        'arrivalsToday': 1,
        'departuresToday': 1,
        'dirtyRooms': 1,
        'openAlerts': 1,
      };
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      for (final bad in <Object?>[
        {...good}..remove('dirtyRooms'),
        {...good, 'arrivalsToday': null},
        {...good, 'occupiedRooms': '1'},
        {...good, 'openAlerts': 1.5},
        {...good, 'outstandingTotal': '9'},
        [good],
        null,
      ]) {
        server.replyInstead[_dashboard] = bad;
        await _go(app, 'Tổng quan');
        expect(_values(tester), _nothing, reason: '$bad');
        expect(find.text('Thử lại'), findsOneWidget, reason: '$bad');
        await app.tap(_tab('Lịch out'));
      }
      server.replyInstead.clear();
      await _go(app, 'Tổng quan');
      expect(_values(tester), _all);
    });

    qaTest('số 0 và 0 đồng vẫn hiện', (tester) async {
      final server = _server()
        ..bookings = []
        ..rooms = []
        ..tasks = [];
      server.alerts.clear();
      await _open(tester, server);
      expect(_values(tester), ['0', '0', '0', '0', '0 đ', '0']);
    });
  });

  group('T3: Cảnh báo', () {
    qaTest('đúng thứ tự, nhãn, câu nguyên văn, giờ mở; không nút ghi', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, 'Cảnh báo');
      expect(find.text('Đang mở: 6 cảnh báo'), findsOneWidget);
      var y = 0.0;
      for (final (label, message) in _expectedAlerts()) {
        final card = find.ancestor(
          of: find.text(message),
          matching: find.byType(Card),
        );
        expect(
          find.descendant(of: card, matching: find.text(label)),
          findsOneWidget,
        );
        final top = tester.getTopLeft(card).dy;
        expect(top, greaterThan(y), reason: label);
        y = top;
      }
      expect(find.text('Từ 10:00 23/12/2026'), findsNWidgets(5));
      expect(find.text('Từ 15:05 20/12/2026'), findsOneWidget);
      // Trong thân chỉ có nút chọn cơ sở
      expect(
        find.descendant(
          of: find.byType(ListView),
          matching: find.bySubtype<ButtonStyleButton>(),
        ),
        findsOneWidget,
      );
      await tester.tap(find.textContaining('Đơn 101'));
      await app.settle();
      expect(_alertsBar, findsOneWidget);
      _expectReadOnly(server);
    });

    qaTest('loại lạ hiện mã và đứng đầu; hơn 100 thì ghi tổng thật', (
      tester,
    ) async {
      final server = _server();
      for (var i = 0; i < 119; i++) {
        server.alerts.add(
          QaAlert(
            100 + i,
            i == 90 ? 'LOAI_MOI' : 'NO_SHOW',
            'x$i',
            message: 'Câu mẫu $i.',
            openedAt: _at('21T09:00'),
          ),
        );
      }
      await _open(tester, server, 'Cảnh báo');
      expect(find.text('Đang mở: 125 cảnh báo'), findsOneWidget);
      expect(find.textContaining('Đang hiện 100 cảnh báo'), findsOneWidget);
      expect(find.text('LOAI_MOI'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Câu mẫu 90.')).dy,
        lessThan(tester.getTopLeft(find.text('Câu mẫu 0.')).dy),
      );
    });

    qaTest('nguyên nhân hết thì cảnh báo tự mất ở lần tự tải kế tiếp', (
      tester,
    ) async {
      final server = _server();
      await _open(tester, server, 'Cảnh báo');
      server.booking(101).status = 'COMPLETED';
      await tester.pump(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('Đơn 101'), findsNothing);
      expect(find.text('Đang mở: 5 cảnh báo'), findsOneWidget);
    });
  });

  group('T4: tiền', () {
    qaTest('thiếu money.view mà máy chủ trả thừa: không có ô tiền, cả lúc tải '
        'lại và mất mạng', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney)..leakMoney = true;
      final app = await _open(tester, server);
      expect(_values(tester), _withoutMoney(_all));
      _expectNoMoney(app);
      _reopen(app);
      await app.settle();
      _expectNoMoney(app);
      server.offline = true;
      _reopen(app);
      await app.settle();
      expect(_stale, findsOneWidget);
      _expectNoMoney(app);
      handle.dispose();
    });

    qaTest('thiếu money.view, máy chủ đúng luật: cảnh báo không có số tiền', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney);
      final app = await _open(tester, server, 'Cảnh báo');
      for (final (_, message) in _expectedAlerts(money: false)) {
        expect(find.text(message), findsOneWidget);
      }
      _expectNoMoney(app);
      handle.dispose();
    });

    qaTest('mất money.view khi đang xem: tải lại là hết tiền', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(app.allText, contains('5.000.000 đ'));
      server.users.first.permissions.remove(permMoney);
      _reopen(app);
      await app.settle();
      expect(_values(tester), _withoutMoney(_all));
    });

    qaTest('cùng người vào lại sau khi mất money.view, máy chủ trả thừa', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      server
        ..revokeAllSessions()
        ..leakMoney = true
        ..users.first.permissions.remove(permMoney);
      _reopen(app);
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      await app.logIn(server.users.first);
      await _go(app, 'Tổng quan');
      expect(_values(tester), _withoutMoney(_all));
      _expectNoMoney(app);
      handle.dispose();
    });
  });

  group('T5: đổi cơ sở', () {
    qaTest('bỏ số cũ ngay; câu của mọi cơ sở về muộn không đè', (tester) async {
      final server = _server();
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      final old = _holdNext(server, _dashboard);
      await _go(app, 'Tổng quan');
      expect(_values(tester), _nothing);
      final fresh = _holdNext(server, _dashboard);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      old.complete();
      await app.settle();
      expect(_values(tester), _nothing);
      fresh.complete();
      await app.settle();
      expect(_values(tester), _second);
    });

    qaTest('câu mới về trước, câu cũ về sau: vẫn là cơ sở đang chọn', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server, 'Cảnh báo');
      final old = _holdNext(server, _alerts);
      _reopen(app);
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.alertLists.last.status, 200);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      expect(find.text('Đang mở: 2 cảnh báo'), findsOneWidget);
      old.complete();
      await app.settle();
      expect(find.text('Đang mở: 2 cảnh báo'), findsOneWidget);
      expect(find.textContaining('Đơn 101'), findsNothing);
    });

    qaTest('mất mạng lúc đổi: không giữ số của cơ sở cũ', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      server.offline = true;
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      expect(_values(tester), _nothing);
      expect(find.text(networkText), findsOneWidget);
      server.offline = false;
      await app.tap(find.text('Thử lại'));
      expect(_values(tester), _second);
    });
  });

  group('T6: lỗi và phiên', () {
    qaTest('mất mạng lần đầu thì Thử lại; mất câu trả lời thì giữ số cũ', (
      tester,
    ) async {
      final server = _server();
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      server.offline = true;
      await _go(app, 'Tổng quan');
      expect(find.text(networkText), findsOneWidget);
      expect(_values(tester), _nothing);
      server.offline = false;
      await app.tap(find.text('Thử lại'));
      expect(_values(tester), _all);

      server.loseReplyOnce.add(_dashboard);
      await _pull(app);
      expect(_stale, findsOneWidget);
      expect(_values(tester), _all);
      await _pull(app);
      expect(_stale, findsNothing);
    });

    qaTest('máy chủ treo quá 20 giây: báo cũ, câu về muộn bị bỏ', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _dashboard);
      _reopen(app);
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.dashboards.last.status, 200);
      server.rooms.first.status = 'CLEAN';
      await tester.pump(const Duration(seconds: 21));
      expect(_stale, findsOneWidget);
      gate.complete();
      await app.settle();
      expect(_stale, findsOneWidget);
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(_stale, findsNothing);
      expect(_values(tester)[3], '4');
    });

    for (final (label, path) in [
      ('Tổng quan', _dashboard),
      ('Cảnh báo', _alerts),
    ]) {
      qaTest('$label: mất booking.view thì xoá hết, có lại thì Thử lại được', (
        tester,
      ) async {
        final handle = tester.ensureSemantics();
        final server = _server();
        final app = await _open(tester, server, label);
        await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
        await _pickFacility(app, 'Cơ sở Mẫu Hai', 'Tất cả cơ sở');
        server.users.first.permissions.remove(permBooking);
        await tester.pump(const Duration(seconds: 30));
        await app.settle();
        expect(find.text(_forbidden), findsOneWidget);
        expect(_stale, findsNothing);
        _expectNoData(app);
        // Mất mạng sau đó cũng không kéo số cũ về
        server.dropRequestOnce.add(path);
        await _pull(app);
        _expectNoData(app);
        server.users.first.permissions.add(permBooking);
        await app.tap(find.text('Thử lại'));
        expect(find.text(_forbidden), findsNothing);
        expect(
          app.allText,
          contains(label == 'Cảnh báo' ? 'Đơn 101' : '5.000'),
        );
        handle.dispose();
      });
    }

    qaTest('401 giữa chừng: làm mới một lần, gửi lại đúng cơ sở', (
      tester,
    ) async {
      final server = _server()..down.add('/api/facilities');
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      server
        ..down.clear()
        ..expireAccessTokens();
      final refreshes = server.refreshes.length;
      final from = server.calls.length;
      await _go(app, 'Tổng quan');
      expect(_values(tester), _all);
      for (final path in [_dashboard, '/api/facilities']) {
        expect(
          server.calls
              .skip(from)
              .where((c) => c.path == path)
              .map((c) => c.status),
          [401, 200],
        );
      }
      expect(server.refreshes.length, refreshes + 1);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      server.expireAccessTokens();
      await _pull(app);
      expect(_values(tester), _second);
      expect(server.dashboards.last.query, {'facilityId': '2'});
      expect(_stale, findsNothing);
      app.expectNoReuse();
      _expectReadOnly(server);
    });

    qaTest('máy chủ đòi đổi mật khẩu: số liệu mất ngay', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      server.users.first.mustChangePassword = true;
      _reopen(app);
      await app.settle();
      expect(changeButton, findsOneWidget);
      _expectNoData(app);
      handle.dispose();
    });
  });

  group('T7: tự tải', () {
    qaTest('30 giây một lần, dưới nền thì ngừng, trở lại tải ngay; rời màn thì '
        'thôi', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      expect(server.dashboards, hasLength(1));
      await tester.pump(const Duration(seconds: 28));
      expect(server.dashboards, hasLength(1));
      await tester.pump(const Duration(seconds: 2));
      expect(server.dashboards, hasLength(2));
      await app.settle();
      app.background();
      await tester.pump(const Duration(minutes: 10));
      expect(server.dashboards, hasLength(2));
      server.rooms.first.status = 'CLEAN';
      app.foreground();
      await app.settle();
      expect(server.dashboards, hasLength(3));
      expect(_values(tester)[3], '4');
      await app.tap(_tab('Thêm'));
      await tester.pump(const Duration(minutes: 2));
      expect(server.dashboards, hasLength(3));
    });

    qaTest('câu trả lời đang treo: tới kỳ, kéo xuống đều không gọi chồng', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      final gate = _holdNext(server, _dashboard);
      await tester.pump(const Duration(seconds: 29));
      await tester.pump(const Duration(seconds: 1));
      expect(server.dashboards, hasLength(2));
      await _pull(app);
      await _pull(app);
      expect(server.dashboards, hasLength(2));
      gate.complete();
      await app.settle();
      expect(_values(tester), _all);
      expect(find.byType(RefreshProgressIndicator), findsNothing);
    });

    qaTest('app bị che lúc đang tải: tải lại, câu cũ không đè', (tester) async {
      final server = _server();
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      final gate = _holdNext(server, _dashboard);
      await _go(app, 'Tổng quan');
      app.background();
      server.rooms.first.status = 'CLEAN';
      await tester.pump(const Duration(seconds: 5));
      app.foreground();
      await app.settle();
      expect(_values(tester)[3], '4');
      gate.complete();
      await app.settle();
      expect(_values(tester)[3], '4');
      expect(server.dashboards, hasLength(2));
    });
  });

  group('T8: nhớ cơ sở', () {
    qaTest('hai màn dùng chung; hết phiên, cùng người vào lại thì còn; cơ sở '
        'vừa ngừng thì về tất cả', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      await _go(app, 'Cảnh báo');
      expect(server.alertLists.single.query, {'facilityId': '2'});
      server.revokeAllSessions();
      _reopen(app);
      await app.settle();
      await app.logIn(server.users.first);
      await _go(app, 'Tổng quan');
      expect(_values(tester), _second);

      server.facilities.add(QaServer.facility(4, 'Cơ sở Mẫu Bốn'));
      server.facilities[1] = QaServer.facility(
        2,
        'Cơ sở Mẫu Hai',
        active: false,
      );
      await _go(app, 'Cảnh báo');
      expect(find.text('Tất cả cơ sở'), findsOneWidget);
      expect(server.alertLists.last.query, isEmpty);
      expect(find.text('Đang mở: 6 cảnh báo'), findsOneWidget);
    });

    qaTest('chỉ còn một cơ sở đang dùng: không có nút chọn', (tester) async {
      final server = _server();
      server.facilities.removeAt(1);
      await _open(tester, server);
      expect(find.text('Tất cả cơ sở'), findsNothing);
      expect(find.text('Phòng bẩn'), findsOneWidget);
    });
  });

  group('T9: bấm ô', () {
    qaTest('Phòng bẩn mở Dọn phòng lọc Bẩn cùng cơ sở, cùng số', (
      tester,
    ) async {
      // Màn Dọn phòng dùng đồng hồ máy nên cả hai bên phải cùng ngày
      final server = _server()
        ..wallClock = DateTime.now
        ..bookings = [];
      server.tasks = [
        QaTask(
          1,
          'OTHER',
          roomId: 17,
          scheduledAt: DateTime.now(),
          status: 'IN_PROGRESS',
        ),
      ];
      server.rooms.removeWhere((r) => r.facilityId == 3);
      final app = await _open(tester, server);
      expect(_values(tester)[3], '5');
      await app.tap(find.text('Phòng bẩn'));
      expect(roomsBar, findsOneWidget);
      expect(find.text('Bẩn (5)'), findsOneWidget);
      expect(find.text('Phòng 304'), findsNothing);
      expect(server.roomLists.last.query['facilityId'], isNull);

      await _go(app, 'Tổng quan');
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      await app.tap(find.text('Phòng bẩn'));
      expect(server.roomLists.last.query['facilityId'], '2');
      expect(find.text('Bẩn (1)'), findsOneWidget);
      expect(find.text('Phòng 506'), findsOneWidget);
      expect(find.text('Phòng 301'), findsNothing);
      _expectReadOnly(server);
    });

    qaTest('ô khác, và ô Phòng bẩn của người không có Dọn phòng, không bấm '
        'được', (tester) async {
      final server = _server(permissions: _sale);
      final app = await _open(tester, server);
      for (final label in _labels.take(5)) {
        await app.tap(find.text(label));
        expect(_overviewBar, findsOneWidget, reason: label);
      }
      await app.tap(_alertTile);
      expect(_alertsBar, findsOneWidget);
      await _back(app);
      expect(_overviewBar, findsOneWidget);
      expect(server.roomLists, isEmpty);
    });
  });

  group('T10: vai trò', () {
    for (final (role, permissions, landing, tabs, sees) in [
      (
        'Chủ, Thu ngân',
        _cashier,
        scheduleBar,
        ['Dọn phòng', 'Lịch out', 'Tìm phòng', 'Thêm'],
        true,
      ),
      (
        'Sale',
        _sale,
        scheduleBar,
        ['Lịch out', 'Tìm phòng', 'Đặt phòng', 'Thêm'],
        true,
      ),
      (
        'Chỉ booking.view',
        {permBooking},
        _searchBar,
        ['Tìm phòng', 'Đặt phòng', 'Tổng quan', 'Thêm'],
        true,
      ),
      (
        'Dọn phòng',
        _housekeeper,
        roomsBar,
        ['Dọn phòng', 'Lịch out', 'Thông báo'],
        false,
      ),
      (
        'Quản lý nhóm dọn',
        _cleaningLead,
        roomsBar,
        ['Dọn phòng', 'Lịch out', 'Lịch phòng', 'Thông báo'],
        false,
      ),
      (
        'Có tiền, không có đơn',
        {permShort, permMoney},
        scheduleBar,
        <String>[],
        false,
      ),
      ('Không quyền nào', <String>{}, scheduleBar, <String>[], false),
    ]) {
      qaTest('$role: đúng thẻ, liên kết ${sees ? 'mở được' : 'bị đưa về'}', (
        tester,
      ) async {
        _tallScreen(tester);
        final server = _server(permissions: permissions);
        final app = await QaApp.signedIn(tester, server, landing: landing);
        expect(_tabs(tester), tabs);
        for (final (link, bar) in [
          ('/tong-quan', _overviewBar),
          ('/canh-bao', _alertsBar),
          ('/canh-bao?tu=tong-quan', _alertsBar),
        ]) {
          await _sendLink(tester, link);
          await app.settle();
          expect(sees ? bar : landing, findsOneWidget, reason: link);
        }
        await _sendLink(tester, '/them');
        await app.settle();
        expect(_moreBar, tabs.contains('Thêm') ? findsOneWidget : findsNothing);
        await tester.pump(const Duration(seconds: 31));
        for (final calls in [server.dashboards, server.alertLists]) {
          expect(calls, sees ? isNotEmpty : isEmpty);
        }
        expect(tester.takeException(), isNull);
      });
    }

    qaTest('chưa đăng nhập: liên kết ở lại màn đăng nhập, không gọi gì', (
      tester,
    ) async {
      final server = _server();
      final app = QaApp(tester, server);
      await app.open();
      for (final link in ['/tong-quan', '/canh-bao', '/them']) {
        await _sendLink(tester, link);
        await app.settle();
        expect(loginButton, findsOneWidget);
      }
      expect(server.calls, isEmpty);
    });
  });

  group('T11: Thêm và Back', () {
    qaTest('mọi màn đều tới được; Back về đúng chỗ; thoát chỉ từ Thêm', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      final exits = _recordExits(tester);
      await app.tap(_alertTile);
      expect(_alertsBar, findsOneWidget);
      await _back(app);
      expect(_overviewBar, findsOneWidget);
      await _back(app);
      expect(_moreBar, findsOneWidget);
      await app.tap(find.widgetWithText(ListTile, 'Cảnh báo'));
      await app.tap(find.byType(BackButton));
      expect(_moreBar, findsOneWidget);
      await app.tap(find.widgetWithText(ListTile, 'Cảnh báo'));
      await app.tap(_tab('Thêm'));
      expect(_moreBar, findsOneWidget);
      expect(exits, isEmpty);
      await _back(app);
      expect(exits, hasLength(1));
    });

    qaTest('Back khi bảng chọn cơ sở đang mở chỉ đóng bảng', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await app.tap(find.text('Tất cả cơ sở'));
      expect(find.byType(BottomSheet), findsOneWidget);
      await _back(app);
      expect(find.byType(BottomSheet), findsNothing);
      expect(_overviewBar, findsOneWidget);
      expect(server.dashboards, hasLength(1));
    });

    qaTest('bấm nhanh: chạm đúp ô, dòng Thêm, đổi qua lại, không lỗi', (
      tester,
    ) async {
      final server = _server();
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      await app.tap(_tab('Thêm'));
      final row = tester.getCenter(find.widgetWithText(ListTile, 'Tổng quan'));
      await tester.tapAt(row);
      await tester.tapAt(row);
      await app.settle();
      expect(_overviewBar, findsOneWidget);
      expect(server.dashboards, hasLength(1));
      final tile = tester.getCenter(_alertTile);
      await tester.tapAt(tile);
      await tester.tapAt(tile);
      await app.settle();
      expect(_alertsBar, findsOneWidget);
      expect(server.alertLists, hasLength(1));
      for (var i = 0; i < 5; i++) {
        await tester.binding.handlePopRoute();
        await tester.pump();
        await tester.tap(_tab(i.isEven ? 'Thêm' : 'Lịch out'));
        await tester.pump();
      }
      await app.settle();
      expect(tester.takeException(), isNull);
      expect(_moreBar, findsOneWidget);
      app.expectNoReuse();
    });
  });

  group('T12: đăng xuất, đổi người', () {
    qaTest('đăng xuất từ Thêm khi còn câu đang treo: người sau không thấy gì '
        'của người trước', (tester) async {
      final handle = tester.ensureSemantics();
      final second = _user(2, _noMoney);
      final server = _server(others: [second]);
      final app = await _open(tester, server);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      final gate = _holdNext(server, _dashboard);
      _reopen(app);
      await tester.pump(const Duration(milliseconds: 100));
      expect(server.dashboards.last.status, 200);
      await app.tap(_tab('Thêm'));
      final logout = find.widgetWithText(ListTile, 'Đăng xuất');
      await tester.tap(logout);
      await tester.tap(logout, warnIfMissed: false);
      await app.settle();
      expect(server.to('/api/auth/app/logout'), hasLength(1));
      expect(loginButton, findsOneWidget);
      expect(app.store.token, isNull);
      _expectNoData(app);
      expect(app.allText, isNot(contains('Lễ Tân 1')));

      server.leakMoney = true;
      await app.logIn(second);
      gate.complete();
      await _go(app, 'Tổng quan');
      expect(find.text('Tất cả cơ sở'), findsOneWidget);
      expect(server.dashboards.last.query, isEmpty);
      expect(_values(tester), _withoutMoney(_all));
      _expectNoMoney(app);
      await app.tap(_tab('Thêm'));
      expect(find.text('Lễ Tân 2'), findsOneWidget);
      app.expectNoReuse();
      handle.dispose();
    });

    qaTest('hết phiên khi bảng chọn đang mở: mất cả bảng; người khác vào '
        'không theo cơ sở cũ', (tester) async {
      final handle = tester.ensureSemantics();
      final second = _user(2, _cashier);
      final server = _server(others: [second]);
      final app = await _open(tester, server, 'Cảnh báo');
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      await app.tap(find.text('Cơ sở Mẫu Hai'));
      server.revokeAllSessions();
      await tester.pump(const Duration(seconds: 30));
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      _expectNoData(app);
      final calls = server.alertLists.length;
      await tester.pump(const Duration(minutes: 2));
      expect(server.alertLists, hasLength(calls));
      await app.logIn(second);
      await _go(app, 'Cảnh báo');
      expect(server.alertLists.last.query, isEmpty);
      expect(find.text('Đang mở: 6 cảnh báo'), findsOneWidget);
      handle.dispose();
    });

    qaTest('mở từ Phòng bẩn rồi đăng xuất: người sau không bị lọc sẵn', (
      tester,
    ) async {
      final second = _user(2, _housekeeper);
      final server = _server(others: [second]);
      final app = await _open(tester, server);
      await _pickFacility(app, 'Tất cả cơ sở', 'Cơ sở Mẫu Hai');
      await app.tap(find.text('Phòng bẩn'));
      await app.tapLogout();
      await app.settle();
      await app.logIn(second);
      expect(roomsBar, findsOneWidget);
      expect(server.roomLists.last.query['facilityId'], isNull);
      final chip = find.ancestor(
        of: find.textContaining('Tất cả ('),
        matching: find.byType(ChoiceChip),
      );
      expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
      expect(find.text('Phòng 301'), findsOneWidget);
    });
  });

  group('T13: 360 dp, chữ 200%:', () {
    setUpAll(loadRealFonts);

    qaTest('Thêm, Tổng quan, bảng cơ sở, Cảnh báo không cắt chữ', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final server = _server();
      server.booking(102).balance = 1234567890;
      server.alerts.add(
        QaAlert(
          2,
          'LOAI_CANH_BAO_MOI_CO_TEN_RAT_DAI',
          'x',
          message: 'Câu mẫu.',
          openedAt: _at('23T09:00'),
        ),
      );
      final app = await QaApp.signedIn(tester, server);
      Future<void> readToEnd(Finder last) async {
        for (var i = 0; i < 20; i++) {
          expectNoClippedText(tester);
          await tester.drag(find.byType(ListView).last, const Offset(0, -250));
          await app.settle();
        }
        expect(last.hitTestable(), findsOneWidget);
      }

      await app.tap(_tab('Thêm'));
      await readToEnd(find.text('Đăng xuất'));
      await _go(app, 'Tổng quan');
      await readToEnd(_alertTile);
      await app.tap(_alertTile);
      await readToEnd(find.textContaining('Đơn 105'));
      await _back(app);
      await app.tap(find.text('Tất cả cơ sở'));
      expectNoClippedText(tester);
      await app.tap(find.widgetWithText(ListTile, 'Cơ sở Mẫu Hai'));
      expect(server.dashboards.last.query, {'facilityId': '2'});
      expectNoClippedText(tester);
    });

    qaTest('trình đọc màn hình: nhãn đi cùng số, đúng ô là nút', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      await _open(tester, server);
      for (final (i, label) in _labels.indexed) {
        final node = tester
            .getSemantics(
              find.ancestor(of: find.text(label), matching: find.byType(Card)),
            )
            .getSemanticsData();
        expect(node.label, contains(label));
        expect(node.label, contains(_all[i]));
        expect(
          node.flagsCollection.isButton,
          const ['Phòng bẩn', 'Cảnh báo đang mở'].contains(label),
          reason: label,
        );
      }
      handle.dispose();
    });
  });
}
