// QA F003: màn Tìm phòng, chạy cả app thật với máy chủ giả đúng luật tìm phòng.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'qa_app.dart';
import 'qa_server.dart';

const _path = '/api/availability';
const _forbidden = 'Bạn không có quyền thực hiện thao tác này.';
const _receptionist = {permShort, permBooking, 'booking.create', permMoney};
const _noMoney = {permShort, permBooking, 'booking.create'};

final _searchBar = find.widgetWithText(AppBar, 'Tìm phòng');
final _searchButton = find.widgetWithText(FilledButton, 'Tìm phòng trống');
final _editButton = find.text('Đổi điều kiện');
final _emptyFields = find.text('Chọn ngày và giờ');
final _loading = find.bySemanticsLabel('Đang tìm phòng trống');
final _stale = find.textContaining('Chưa cập nhật được');

QaUser _user(int id, Set<String> permissions) => QaUser(
  id: id,
  username: 'letan.$id',
  password: 'mat-khau-mau-$id',
  displayName: 'Lễ Tân $id',
  permissions: {...permissions},
);

/// 301 bẩn, 302 sạch ở cơ sở 1; 501 sạch, chưa có bảng giá ở cơ sở 2. Giá đủ lạ
/// để dò rò rỉ.
QaServer _server({
  Set<String> permissions = _receptionist,
  List<QaUser> others = const [],
}) => QaServer(users: [_user(1, permissions), ...others])
  ..rooms = [
    QaRoom(11, '301', 'DIRTY', price: 731000),
    QaRoom(12, '302', 'CLEAN', price: 842000),
    QaRoom(21, '501', 'CLEAN', facilityId: 2),
  ];

/// Giờ Việt Nam [time] (`HH:mm`) của hôm nay cộng [addDays].
DateTime _at(String time, [int addDays = 0]) =>
    DateTime.parse('${todayInVietnam(addDays)}T$time:00+07:00');

/// `dd/MM/yyyy` của hôm nay cộng [addDays].
String _shownDay([int addDays = 0]) =>
    todayInVietnam(addDays).split('-').reversed.join('/');

Finder _tab(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

/// Mở app rồi sang thẻ Tìm phòng.
Future<QaApp> _open(WidgetTester tester, QaServer server) async {
  _tallScreen(tester);
  final app = await QaApp.signedIn(tester, server);
  await _goSearch(app);
  return app;
}

/// Đủ cao để mọi thẻ đều được dựng.
void _tallScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _goSearch(QaApp app) async {
  await app.tap(_tab('Tìm phòng'));
  expect(_searchBar, findsOneWidget);
}

/// Nhận giờ gợi ý: 14:00 hôm nay tới 12:00 hôm sau.
Future<void> _acceptTimes(QaApp app) async {
  for (var i = 0; i < 2; i++) {
    await app.tap(_emptyFields.first);
    await app.tap(find.text('OK'));
    await app.tap(find.text('OK'));
  }
  expect(_emptyFields, findsNothing);
}

/// Gõ ngày giờ vào ô đang trống đầu tiên.
Future<void> _typeStamp(QaApp app, String day, String time) async {
  final tester = app.tester;
  await app.tap(_emptyFields.first);
  await app.tap(find.byIcon(Icons.edit_outlined));
  await tester.enterText(find.byType(TextField), day);
  await app.tap(find.text('OK'));
  await app.tap(find.byIcon(Icons.keyboard_outlined));
  final [hour, minute] = time.split(':');
  await tester.enterText(find.byType(TextField).first, hour);
  await tester.enterText(find.byType(TextField).last, minute);
  await app.tap(find.text('OK'));
  expect(find.text('$day $time'), findsOneWidget);
}

Future<void> _searchDefault(QaApp app) async {
  await _acceptTimes(app);
  await app.tap(_searchButton);
}

/// Bấm mà không chờ câu trả lời.
Future<void> _tapOnly(QaApp app, Finder finder) async {
  await app.tester.tap(finder);
  await app.tester.pump(const Duration(milliseconds: 100));
}

/// Giữ câu trả lời của lần tìm kế tiếp, các lần sau vẫn về ngay.
Completer<void> _holdNextSearch(QaServer server) {
  final gate = Completer<void>();
  var held = false;
  server.holdReply = (c) {
    if (held || c.path != _path) return null;
    held = true;
    return gate;
  };
  return gate;
}

/// Không có tiền ở chữ trên màn lẫn chữ cho trình đọc màn hình.
void _expectNoMoney(QaApp app) {
  for (final text in [app.allText, app.allSemantics]) {
    for (final price in ['731', '842', 'giá', RegExp(r'\d\s*đ')]) {
      expect(text, isNot(contains(price)));
    }
  }
}

void _expectNoRooms(QaApp app) {
  for (final code in const ['301', '302', '501']) {
    expect(app.allText, isNot(contains('Phòng $code')));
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

void main() {
  qaTest('Máy chủ giả tìm phòng đúng luật của máy chủ thật', (tester) async {
    final server = _server();
    final user = server.users.first;
    const from = '2026-12-23T07:00:00.000Z', to = '2026-12-24T05:00:00.000Z';
    (int, Object?) ask(Map<String, String> query) {
      final (status, json) = server.act(user, 'GET', _path, query: query);
      final body = json! as Map;
      return (
        status,
        body['code'] ??
            [for (final r in body['rooms'] as List) (r as Map)['roomCode']],
      );
    }

    Object? rooms([Map<String, String> more = const {}]) =>
        ask({'checkInAt': from, 'checkOutAt': to, ...more}).$2;

    const invalid = (400, 'VALIDATION_FAILED');
    expect(ask({}), invalid);
    expect(ask({'checkInAt': from}), invalid);
    expect(ask({'checkInAt': '23/12/2026', 'checkOutAt': to}), invalid);
    expect(ask({'checkInAt': to, 'checkOutAt': from}), invalid);
    expect(ask({'checkInAt': from, 'checkOutAt': from}), invalid);
    // 31 ngày 23 giờ được, đủ 32 ngày thì không
    expect(rooms({'checkOutAt': '2027-01-24T06:00:00Z'}), isList);
    expect(rooms({'checkOutAt': '2027-01-24T07:00:00Z'}), invalid.$2);
    for (final n in ['0', '51']) {
      expect(rooms({'guestCount': n}), invalid.$2);
    }
    expect(rooms({'facilityId': 'x'}), 'BAD_REQUEST');
    expect(rooms({'facilityId': '99'}), isEmpty);
    expect(rooms({'facilityId': '2'}), ['501']);

    // Đệm 30 phút ở cả hai đầu, chạm mép thì vẫn trống
    DateTime utc(String s) => DateTime.parse(s);
    final checkIn = utc(from), checkOut = utc(to);
    void book(Duration end, Duration start) => server.bookings = [
      QaBooking(
        1,
        11,
        checkIn: checkIn.subtract(const Duration(days: 1)),
        checkOut: checkIn.add(end),
      ),
      QaBooking(
        2,
        12,
        checkIn: checkOut.add(start),
        checkOut: checkOut.add(const Duration(days: 1)),
      ),
    ];
    book(const Duration(minutes: -30), const Duration(minutes: 30));
    expect(rooms(), ['301', '302', '501']);
    book(const Duration(minutes: -29), const Duration(minutes: 29));
    expect(rooms(), ['501']);
    for (final b in server.bookings) {
      b.status = 'CANCELLED';
    }
    expect(rooms(), ['301', '302', '501']);
    server.bookings.last.status = 'NO_SHOW';
    expect(rooms(), ['301', '302', '501']);

    final lock = QaLock(21, checkIn, checkOut);
    server.locks = [lock];
    expect(rooms(), ['301', '302']);
    lock.deleted = true;
    server.rooms.addAll([
      QaRoom(31, '901', 'CLEAN', salesSuspended: true),
      QaRoom(32, '902', 'CLEAN', typeActive: false),
      QaRoom(33, '903', 'CLEAN'),
      QaRoom(34, '903A', 'CLEAN', parentId: 33),
    ]);
    expect(rooms(), ['301', '302', '903A', '501']);
    server.facilities = [
      QaServer.facility(1, 'Cơ sở Mẫu Một', active: false),
      QaServer.facility(2, 'Cơ sở Mẫu Hai'),
    ];
    expect(rooms(), ['501']);

    // Quyền kiểm trước tham số; giá chỉ có khi được xem tiền
    server.facilities = [QaServer.facility(1, 'Cơ sở Mẫu Một')];
    List<Object?> prices(String guests) {
      final (_, json) = server.act(
        user,
        'GET',
        _path,
        query: {'checkInAt': from, 'checkOutAt': to, 'guestCount': guests},
      );
      return [
        for (final r in (json! as Map)['rooms'] as List)
          (r as Map)['quotedPrice'],
      ];
    }

    expect(prices('2'), [731000, 842000, null]);
    expect(prices('3'), [842000, 953000, null]);
    user.permissions = {..._noMoney};
    expect(prices('2'), [null, null, null]);
    user.permissions = {permShort, permMoney};
    expect(ask({}), (403, 'FORBIDDEN'));

    // Chưa đăng nhập thì 401
    final reply = server
        .send(http.Request('GET', Uri.parse('https://qa.example.test$_path')))
        .then(http.Response.fromStream);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    final raw = await reply;
    expect(raw.statusCode, 401);
    expect((jsonDecode(raw.body) as Map)['code'], 'UNAUTHENTICATED');
  });

  group('Q1: thiếu money.view mà máy chủ trả thừa giá,', () {
    qaTest('không rò lúc tìm, tải lại, báo dữ liệu cũ', (tester) async {
      final handle = tester.ensureSemantics();
      final server = _server(permissions: _noMoney)..leakPrice = true;
      final app = await _open(tester, server);
      await _acceptTimes(app);
      final gate = _holdNextSearch(server);
      await _tapOnly(app, _searchButton);
      _expectNoMoney(app);
      gate.complete();
      await app.settle();
      expect(find.text('Phòng 302'), findsOneWidget);
      expect(app.allSemantics, contains('Phòng 302'));
      _expectNoMoney(app);

      app
        ..background()
        ..foreground();
      await app.settle();
      _expectNoMoney(app);
      server.offline = true;
      app
        ..background()
        ..foreground();
      await app.settle();
      expect(_stale, findsOneWidget);
      _expectNoMoney(app);
      _expectReadOnly(server);
      handle.dispose();
    });

    qaTest('cùng người vào lại sau khi mất quyền xem tiền thì giá cũ mất', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await _searchDefault(app);
      // Phép dò phải thấy được giá khi có quyền
      expect(app.allText, contains('842.000 đ'));
      expect(app.allSemantics, contains('842.000 đ'));

      server
        ..revokeAllSessions()
        ..leakPrice = true
        ..users.first.permissions = {..._noMoney};
      app
        ..background()
        ..foreground();
      await app.settle();
      expect(find.text(expiredText), findsOneWidget);
      _expectNoMoney(app);
      await app.logIn(server.users.first);
      await _goSearch(app);
      expect(find.text('Phòng 302'), findsOneWidget);
      _expectNoMoney(app);
      handle.dispose();
    });
  });

  group('Q2: câu trả lời về muộn', () {
    qaTest('sau khi đổi số khách thì không đè giá mới', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _acceptTimes(app);
      final gate = _holdNextSearch(server);
      await _tapOnly(app, _searchButton);
      await app.tap(_editButton);
      expect(_searchButton, findsOneWidget);
      await app.tap(find.byTooltip('Thêm khách'));
      await app.tap(_searchButton);
      expect(find.text('953.000 đ'), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(find.text('953.000 đ'), findsOneWidget);
      // 731.000 đ là giá 301 của lần tìm cho 2 khách
      expect(find.text('731.000 đ'), findsNothing);
      expect(server.searches.map((c) => c.query['guestCount']), ['2', '3']);
    });

    qaTest('khi đã về phần nhập thì không kéo sang kết quả', (tester) async {
      final server = _server();
      final app = await _open(tester, server);
      await _acceptTimes(app);
      final gate = _holdNextSearch(server);
      await _tapOnly(app, _searchButton);
      await app.tap(_editButton);
      gate.complete();
      await app.settle();
      expect(_searchButton, findsOneWidget);
      _expectNoRooms(app);
    });

    qaTest('sau khi đổi thẻ thì không hiện, về lại thì tìm mới', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _acceptTimes(app);
      final gate = _holdNextSearch(server);
      await _tapOnly(app, _searchButton);
      await app.tap(_tab('Lịch out'));
      expect(scheduleBar, findsOneWidget);
      // Có người đặt 302 trong lúc đang ở thẻ khác
      server.bookings = [
        QaBooking(1, 12, checkIn: _at('14:00'), checkOut: _at('12:00', 1)),
      ];
      await _goSearch(app);
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 302'), findsNothing);
      gate.complete();
      await app.settle();
      expect(find.text('Phòng 302'), findsNothing);
      expect(server.searches, hasLength(2));
    });

    qaTest('của người trước không lọt sang người sau', (tester) async {
      final handle = tester.ensureSemantics();
      final second = _user(2, _noMoney);
      final server = _server(others: [second]);
      final app = await _open(tester, server);
      await _acceptTimes(app);
      final gate = _holdNextSearch(server);
      await _tapOnly(app, _searchButton);
      expect(server.searches.single.status, 200);
      await app.tapLogout();
      await app.settle();
      expect(loginButton, findsOneWidget);

      await app.logIn(second);
      await _goSearch(app);
      expect(_emptyFields, findsNWidgets(2));
      server.rooms.removeWhere((r) => r.code == '302');
      await _searchDefault(app);
      gate.complete();
      await app.settle();
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 302'), findsNothing);
      _expectNoMoney(app);
      app.expectNoReuse();
      handle.dispose();
    });
  });

  group('Q3: phiên', () {
    qaTest('access hết hạn lúc tìm: làm mới một lần, gửi lại y nguyên', (
      tester,
    ) async {
      final server = _server()..down.add('/api/facilities');
      final app = await _open(tester, server);
      await _acceptTimes(app);
      server
        ..down.clear()
        ..expireAccessTokens();
      final refreshes = server.refreshes.length;
      final from = server.calls.length;
      await app.tap(_searchButton);
      expect(find.text('Phòng 302'), findsOneWidget);
      expect(server.searches.map((c) => c.status), [401, 200]);
      expect(server.searches.last.query, server.searches.first.query);
      // Lấy cơ sở cùng lúc cũng 401 mà vẫn chung một lần làm mới
      final facilities = server.calls
          .skip(from)
          .where((c) => c.path == '/api/facilities');
      expect(facilities.map((c) => c.status), [401, 200]);
      expect(server.refreshes.length, refreshes + 1);
      app.expectNoReuse();
      _expectReadOnly(server);
    });

    qaTest('hết phiên lúc tìm: về đăng nhập, vào lại thì tìm tiếp', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _acceptTimes(app);
      await app.tap(find.byTooltip('Thêm khách'));
      server.revokeAllSessions();
      await app.tap(_searchButton);
      expect(find.text(expiredText), findsOneWidget);
      _expectNoRooms(app);
      final lost = server.searches.last.query;
      await app.logIn(server.users.first);
      await _goSearch(app);
      expect(server.searches.last.query, lost);
      expect(find.text('953.000 đ'), findsOneWidget);
    });

    qaTest('máy chủ đòi đổi mật khẩu lúc tải lại: kết quả mất ngay', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _searchDefault(app);
      server.users.first.mustChangePassword = true;
      app
        ..background()
        ..foreground();
      await app.settle();
      expect(changeButton, findsOneWidget);
      _expectNoRooms(app);
      expect(app.allText, isNot(contains('842')));
    });
  });

  group('Q4: quyền đổi ở máy chủ khi đang xem,', () {
    qaTest('mất booking.view: xoá phòng và giá, có lại thì Thử lại được', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _searchDefault(app);
      server.users.first.permissions.remove(permBooking);
      app
        ..background()
        ..foreground();
      await app.settle();
      expect(find.text(_forbidden), findsOneWidget);
      _expectNoRooms(app);
      expect(app.allText, isNot(contains('842')));
      expect(_stale, findsNothing);

      server.users.first.permissions.add(permBooking);
      await app.tap(find.text('Thử lại'));
      expect(find.text(_forbidden), findsNothing);
      expect(find.text('842.000 đ'), findsOneWidget);
    });

    qaTest('mất money.view: tải lại xong không còn số tiền nào', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _searchDefault(app);
      server.users.first.permissions.remove(permMoney);
      app
        ..background()
        ..foreground();
      await app.settle();
      expect(find.text('Phòng 302'), findsOneWidget);
      expect(app.allText, isNot(contains('842')));
      expect(app.allText, isNot(contains('731')));
    });
  });

  group('Q5: mạng', () {
    qaTest('mất mạng lúc tìm, thử lại được; mất lần nữa thì giữ kết quả', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _acceptTimes(app);
      server.offline = true;
      await app.tap(_searchButton);
      expect(find.text(networkText), findsOneWidget);
      await app.tap(find.text('Thử lại'));
      expect(find.text(networkText), findsOneWidget);
      server.offline = false;
      await app.tap(find.text('Thử lại'));
      expect(find.text(networkText), findsNothing);
      expect(find.text('Phòng 302'), findsOneWidget);

      server.loseReplyOnce.add(_path);
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 500),
        1500,
      );
      await app.settle();
      await app.settle();
      expect(_stale, findsOneWidget);
      expect(find.text('Phòng 302'), findsOneWidget);
      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, 500),
        1500,
      );
      await app.settle();
      await app.settle();
      expect(_stale, findsNothing);
      _expectReadOnly(server);
    });

    qaTest('máy chủ treo quá 20 giây thì báo lỗi, câu về muộn bị bỏ', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final server = _server();
      final app = await _open(tester, server);
      await _acceptTimes(app);
      final gate = _holdNextSearch(server);
      await _tapOnly(app, _searchButton);
      await tester.pump(const Duration(seconds: 18));
      expect(_loading, findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await app.settle();
      expect(find.text(networkText), findsOneWidget);
      gate.complete();
      await app.settle();
      expect(find.text(networkText), findsOneWidget);
      _expectNoRooms(app);
      await app.tap(find.text('Thử lại'));
      expect(find.text('Phòng 302'), findsOneWidget);
      handle.dispose();
    });
  });

  qaTest('Q6: app bị che lúc đang tìm: tìm lại, câu cũ không đưa phòng đã có '
      'người đặt trở lại', (tester) async {
    final server = _server();
    final app = await _open(tester, server);
    await _acceptTimes(app);
    final gate = _holdNextSearch(server);
    await _tapOnly(app, _searchButton);
    app.background();
    server.bookings = [
      QaBooking(1, 12, checkIn: _at('14:00'), checkOut: _at('12:00', 1)),
    ];
    await tester.pump(const Duration(seconds: 5));
    expect(server.searches, hasLength(1));
    app.foreground();
    await app.settle();
    expect(server.searches, hasLength(2));
    gate.complete();
    await app.settle();
    expect(find.text('Phòng 301'), findsOneWidget);
    expect(find.text('Phòng 302'), findsNothing);
  });

  group('Q7: giờ qua nửa đêm', () {
    qaTest('nhận 22:30, trả 01:00 hôm sau: đúng thời điểm, đúng đệm', (
      tester,
    ) async {
      final server = _server();
      // 301 khách trước trả đúng 30 phút trước, 302 thì thiếu một phút
      server.bookings = [
        QaBooking(1, 11, checkIn: _at('10:00', 1), checkOut: _at('22:00', 1)),
        QaBooking(2, 12, checkIn: _at('10:00', 1), checkOut: _at('22:01', 1)),
      ];
      final app = await _open(tester, server);
      await _typeStamp(app, _shownDay(1), '22:30');
      await _typeStamp(app, _shownDay(2), '01:00');
      expect(find.text('Thời lượng: 2 giờ 30 phút'), findsOneWidget);
      await app.tap(_searchButton);
      final query = server.searches.single.query;
      expect(DateTime.parse(query['checkInAt']!), _at('22:30', 1).toUtc());
      expect(DateTime.parse(query['checkOutAt']!), _at('01:00', 2).toUtc());
      expect(find.text('Nhận ${_shownDay(1)} 22:30'), findsOneWidget);
      expect(find.text('Trả ${_shownDay(2)} 01:00'), findsOneWidget);
      expect(find.text('Phòng 301'), findsOneWidget);
      expect(find.text('Phòng 302'), findsNothing);
      expect(find.text('Phòng 501'), findsOneWidget);
    });

    qaTest('nhận 00:00, trả 23:59 cùng ngày: không lệch sang ngày khác', (
      tester,
    ) async {
      final server = _server();
      final app = await _open(tester, server);
      await _typeStamp(app, _shownDay(1), '00:00');
      await _typeStamp(app, _shownDay(1), '23:59');
      expect(find.text('Thời lượng: 23 giờ 59 phút'), findsOneWidget);
      await app.tap(_searchButton);
      final query = server.searches.single.query;
      expect(DateTime.parse(query['checkInAt']!), _at('00:00', 1).toUtc());
      expect(DateTime.parse(query['checkOutAt']!), _at('23:59', 1).toUtc());
      expect(server.searches.single.status, 200);
      // Mở lại ô giờ nhận thì vẫn đúng ngày
      await app.tap(_editButton);
      await app.tap(find.text('${_shownDay(1)} 00:00'));
      await app.tap(find.text('OK'));
      await app.tap(find.text('OK'));
      expect(find.text('${_shownDay(1)} 00:00'), findsOneWidget);
    });
  });

  group('Q8: liên kết /tim-phong', () {
    qaTest('có quyền: mở màn, chưa tìm gì', (tester) async {
      final server = _server();
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server);
      await _sendLink(tester, '/tim-phong');
      await app.settle();
      expect(_searchBar, findsOneWidget);
      expect(_emptyFields, findsNWidgets(2));
      expect(server.searches, isEmpty);
    });

    qaTest('thiếu booking.view: ở lại màn cũ, không thẻ, không gọi', (
      tester,
    ) async {
      final server = _server(permissions: {permShort, permMoney});
      final app = await QaApp.signedIn(tester, server);
      await _sendLink(tester, '/tim-phong');
      await app.settle();
      expect(scheduleBar, findsOneWidget);
      expect(find.text('Tìm phòng'), findsNothing);
      expect(server.searches, isEmpty);
    });

    qaTest('chưa đăng nhập: vẫn ở màn đăng nhập, không gọi', (tester) async {
      final server = _server();
      final app = QaApp(tester, server);
      await app.open();
      await _sendLink(tester, '/tim-phong');
      await app.settle();
      expect(loginButton, findsOneWidget);
      expect(server.calls, isEmpty);
    });

    qaTest('chỉ có booking.view: vào thẳng Tìm phòng, không thanh dưới', (
      tester,
    ) async {
      final server = _server(permissions: {permBooking});
      _tallScreen(tester);
      final app = await QaApp.signedIn(tester, server, landing: _searchBar);
      expect(find.byType(NavigationBar), findsNothing);
      await _searchDefault(app);
      expect(find.text('Phòng 302'), findsOneWidget);
      expect(server.schedules, isEmpty);
    });
  });

  qaTest('Q9: chạm đúp nút Tìm chỉ tìm một lần; cơ sở hết phòng được kể', (
    tester,
  ) async {
    final server = _server();
    server.locks = [QaLock(21, _at('00:00'), _at('00:00', 2))];
    final app = await _open(tester, server);
    await _acceptTimes(app);
    final at = tester.getCenter(_searchButton);
    await tester.tapAt(at);
    await tester.tapAt(at);
    await app.settle();
    expect(server.searches, hasLength(1));
    expect(find.text('Cơ sở Mẫu Một · 2 phòng trống'), findsOneWidget);
    expect(find.text('Cơ sở đã hết phòng: Cơ sở Mẫu Hai'), findsOneWidget);
    // Phòng sạch đứng trước phòng chưa dọn dù máy chủ trả ngược lại
    expect(
      tester.getTopLeft(find.text('Phòng 302')).dy,
      lessThan(tester.getTopLeft(find.text('Phòng 301')).dy),
    );
    _expectReadOnly(server);
  });
}
