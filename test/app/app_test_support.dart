import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/app/app.dart';
import 'package:ngonhome_mobile/app/dependencies.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';

import '../core/support/fake_server.dart';
import '../features/reports/report_test_support.dart' as reports;

const schedulePath = '/api/checkout-schedule';
const facilitiesPath = '/api/facilities';
const roomsPath = '/api/housekeeping/rooms';
const cleaningTasksPath = '/api/cleaning-tasks';
const availabilityPath = '/api/availability';
const suggestionsPath = '/api/room-suggestions';
const quotePath = '/api/quote-message';
const dashboardPath = '/api/dashboard';
const alertsPath = '/api/alerts';
const ordersPath = '/api/orders';
const customersPath = '/api/customers';
String historyPath(int id) => '/api/customers/$id/stays';
const roomCalendarPath = '/api/room-calendar';
const overduePath = '/api/orders/overdue';
const noticesPath = '/api/notifications';
String noticeReadPath(int id) => '$noticesPath/$id/read';
String reportPath(String name) => '/api/reports/$name';

/// Chi tiết đơn mẫu trong danh sách của người [id].
String orderPath(int id) => '/api/orders/90000$id';

/// Báo sạch, báo bẩn phòng 301. Máy chủ giả nhận lệnh nhưng không đổi phòng.
const statusPath = '/api/rooms/301/housekeeping-status';

/// Cả app thật nối vào máy chủ giả có hai nhân viên, id 1 và 2. Token cấp ra
/// gắn với từng người: `access-<id><lần cấp>`, token lạ thì 401.
///
/// Mượn [FakeServer] phần đường dẫn, nhật ký yêu cầu và kho token; phiên và
/// client là của [AppDependencies]. Phải tạo trong thân testWidgets.
class TestApp {
  TestApp({
    String? storedToken,
    this.mustChange = false,
    this.permissions = const {
      'checkout_schedule.view_short',
      'checkout_schedule.view_full',
    },
  }) : server = FakeServer(storedToken: storedToken) {
    server.routes.addAll({
      FakeServer.login: (r) =>
          _issue(bodyOf(r)['username'] == userName(2) ? 2 : 1),
      FakeServer.refresh: (r) {
        final token = bodyOf(r)['refreshToken']! as String;
        // Token dùng một lần
        return sessionsAlive && token == _refreshToken
            ? _issue(int.parse(token.split('-')[1][0]))
            : errorResponse(401, 'UNAUTHENTICATED', 'Phiên đã hết hạn');
      },
      FakeServer.changePassword: _authed((id, _) {
        mustChange = false;
        return _issue(id);
      }),
      FakeServer.logout: _authed((_, _) => http.Response('', 204)),
      FakeServer.me: _authed(
        (id, _) => jsonResponse({
          ...meJson(id: id, username: userName(id), mustChange: mustChange),
          'permissions': [...permissions],
        }),
      ),
      roomsPath: _authed(
        (id, _) => jsonResponse({
          'items': [
            for (final (code, status) in [
              ('30$id', 'DIRTY'),
              ('40$id', 'CLEAN'),
            ])
              {
                'roomId': int.parse(code),
                'roomCode': code,
                'facilityId': 1,
                'housekeepingStatus': status,
                'salesSuspended': false,
                'occupied': false,
              },
          ],
        }),
      ),
      cleaningTasksPath: _authed((_, _) => jsonResponse({'items': <Object>[]})),
      statusPath: _authed(
        (_, r) => jsonResponse({
          'roomId': 301,
          'status': bodyOf(r)['status'],
          'changed': true,
        }),
      ),
      availabilityPath: _authed(
        (id, r) => jsonResponse({
          'checkInAt': r.url.queryParameters['checkInAt'],
          'checkOutAt': r.url.queryParameters['checkOutAt'],
          'rooms': [
            {
              'roomId': 500 + id,
              'roomCode': '50$id',
              'facilityId': 1,
              'facilityName': 'Cơ sở Mẫu 1',
              'roomTypeName': 'Loại Mẫu',
              'standardCapacity': 2,
              'housekeepingStatus': 'CLEAN',
              if (permissions.contains('money.view')) 'quotedPrice': 550000,
            },
          ],
        }),
      ),
      suggestionsPath: _authed(
        (id, _) => jsonResponse({
          'items': [
            {
              'roomId': 600 + id,
              'roomCode': '60$id',
              'facilityId': 1,
              'facilityName': 'Cơ sở Mẫu 1',
              'roomTypeName': 'Loại Mẫu',
              'standardCapacity': 2,
              'housekeepingStatus': 'CLEAN',
              'reason': 'Lý do mẫu',
              'photoIds': <String>[],
            },
          ],
        }),
      ),
      quotePath: _authed(
        (id, _) => jsonResponse({
          'roomId': 500 + id,
          'roomCode': '50$id',
          'price': 550000,
          'deposit': 200000,
          'qrAmount': 200000,
          'text': 'Tin báo giá mẫu của $id',
          'currentShift': 'NIGHT',
          'warnings': <String>[],
        }),
      ),
      dashboardPath: _authed(
        (id, _) => jsonResponse({
          'occupiedRooms': 10 + id,
          'arrivalsToday': 3,
          'departuresToday': 4,
          'dirtyRooms': 2,
          'openAlerts': 1,
          if (permissions.contains('money.view')) 'outstandingTotal': 1500000,
        }),
      ),
      alertsPath: _authed(
        (id, _) => jsonResponse({
          'items': [
            {
              'id': id,
              'kind': 'NO_SHOW',
              'subjectKey': 'mau',
              'message': 'Cảnh báo mẫu của $id',
              'openedAt': '2026-12-23T02:15:00Z',
            },
          ],
          'count': 1,
        }),
      ),
      ordersPath: _authed(
        (id, _) => jsonResponse({
          'items': [orderJson(id)],
          'page': 0,
          'size': 20,
          'total': 1,
        }),
      ),
      customersPath: _authed(
        (id, _) => jsonResponse({
          'items': [
            {'id': id, 'name': guestOf(id), 'phone': '0900000000'},
          ],
          'total': 1,
        }),
      ),
      for (final id in [1, 2])
        historyPath(id): _authed(
          (_, _) => jsonResponse({
            'customerId': id,
            'customerName': guestOf(id),
            'summary': {
              'orderCount': 1,
              'completedCount': 1,
              'cancelledCount': 0,
            },
            'items': [
              {
                'code': 900000 + id,
                'facilityName': 'Cơ sở Mẫu 1',
                'roomCode': '70$id',
                'checkInAt': '2026-12-22T07:00:00Z',
                'checkOutAt': '2026-12-23T05:00:00Z',
                'status': 'COMPLETED',
              },
            ],
          }),
        ),
      roomCalendarPath: _authed(
        (id, r) => jsonResponse({
          // Ngày nào cũng có một đơn cả ngày ở phòng 70x
          'from': '${r.url.queryParameters['from']}T00:00:00+07:00',
          'to': '${r.url.queryParameters['from']}T23:59:59+07:00',
          'rooms': [
            {
              'roomId': 700 + id,
              'roomCode': '70$id',
              'facilityId': 1,
              'housekeepingStatus': 'CLEAN',
              'salesSuspended': false,
            },
          ],
          'orders': [
            {
              ...orderJson(id),
              'roomId': 700 + id,
              'checkInAt': '2020-01-01T00:00:00Z',
              'checkOutAt': '2100-01-01T00:00:00Z',
            },
          ],
          'locks': <Object>[],
        }),
      ),
      overduePath: _authed(
        (id, _) => jsonResponse({
          'paidAwaitingCheckout': <Object>[],
          'withBalance': [orderJson(id)],
          'notCheckedIn': <Object>[],
        }),
      ),
      for (final (name, json) in [
        ('overview', reports.overviewJson()),
        ('collections', reports.collectionsJson()),
        ('occupancy', reports.occupancyJson()),
        (
          'debts',
          {
            ...reports.debtsJson(),
            'rows': [reports.debtRowJson(900001)],
          },
        ),
      ])
        reportPath(name): _authed((_, _) => jsonResponse(json)),
      for (final id in [1, 2])
        orderPath(id): _authed(
          (_, _) => jsonResponse({
            ...orderJson(id),
            'customerId': 1,
            'bookingSourceId': 1,
            'guestCount': 2,
            if (permissions.contains('guest.contact_view'))
              'customerPhone': '0900000000',
            'payments': <Object>[],
            'serviceLines': <Object>[],
          }),
        ),
      noticesPath: _authed(
        (id, _) => jsonResponse({
          'items': [
            for (final (type, title) in [
              ('BOOKING_CREATED', 'Đơn mẫu của $id'),
              ('ROOM_DIRTY_GUEST_SOON', 'Phòng mẫu của $id'),
            ])
              {
                'id': type == 'BOOKING_CREATED' ? id : 10 + id,
                'type': type,
                'title': title,
                'facilityId': 1,
                'orderCode': 900000 + id,
                'occurredAt': '2026-12-23T02:15:00Z',
                'read': false,
                'message': 'Câu mẫu',
                'detail': <String, Object?>{},
                'sections': <Object>[],
              },
          ],
          'nextBeforeId': null,
        }),
      ),
      '$noticesPath/summary': _authed(
        (_, _) => jsonResponse({
          'total': 2,
          'unread': {'count': 2, 'capped': false},
          'action': {'count': 1, 'capped': false},
        }),
      ),
      for (final id in [1, 2, 11, 12])
        noticeReadPath(id): _authed(
          (_, _) => jsonResponse({'id': id, 'read': true, 'changed': true}),
        ),
      facilitiesPath: _authed(
        (_, _) => jsonResponse({
          'items': [
            for (final id in [1, 2])
              {
                'id': id,
                'name': 'Cơ sở Mẫu $id',
                'shortName': 'M$id',
                'active': true,
              },
          ],
        }),
      ),
      schedulePath: _authed(
        (id, r) => jsonResponse({
          'view': r.url.queryParameters['view'],
          'rows': [
            {
              'checkOutAt': '2026-12-23T07:00:00Z',
              'roomCode': '30$id',
              'facilityId': 1,
              'urgent': false,
              'guestName': guestOf(id),
            },
          ],
          'roomCount': 1,
          'text': 'văn bản mẫu',
        }),
      ),
    });
    _refreshToken = storedToken;
    dependencies = AppDependencies(
      apiBaseUrl: Uri.parse('https://api.example.test'),
      tokenStore: server.store,
      httpClient: MockClient((request) async {
        if (offline) throw http.ClientException('mất mạng');
        server.requests.add(request);
        final handler = server.routes[request.url.path];
        return handler == null
            ? errorResponse(404, 'NOT_FOUND')
            : await handler(request);
      }),
    );
    session.addListener(() => statuses.add(session.status));
    addTearDown(dependencies.dispose);
    addTearDown(server.session.dispose);
  }

  static Map<String, Object?> orderJson(int id) => {
    'code': 900000 + id,
    'status': 'IN_STAY',
    'facilityId': 1,
    'roomCode': '70$id',
    'guestName': guestOf(id),
    'bookingSourceName': 'Nguồn Mẫu',
    'checkInAt': '2026-12-22T07:00:00Z',
    'checkOutAt': '2026-12-23T05:00:00Z',
  };

  static String userName(int id) => 'nhanvien.$id';
  static String guestOf(int id) => 'Khách Mẫu của $id';

  /// Refresh token hợp lệ của người 1 để dựng ca "đã đăng nhập từ trước".
  static const stored = 'refresh-10';

  final FakeServer server;
  late final AppDependencies dependencies;
  final List<SessionStatus> statuses = [];

  bool offline = false;
  bool mustChange;

  /// Quyền của người đăng nhập kế tiếp.
  Set<String> permissions;

  /// False: máy chủ đã huỷ mọi phiên, cả access lẫn refresh token.
  bool sessionsAlive = true;

  int _issued = 0;
  String? _accessToken;
  String? _refreshToken;

  SessionController get session => dependencies.session;

  http.Response _issue(int id) {
    final n = id * 10 + ++_issued;
    sessionsAlive = true;
    _accessToken = 'access-$n';
    _refreshToken = 'refresh-$n';
    return jsonResponse(tokensJson(n, mustChange: mustChange));
  }

  Handler _authed(
    FutureOr<http.Response> Function(int userId, http.Request request) handler,
  ) => (request) {
    final token = bearerOf(request);
    return sessionsAlive && token != null && token == _accessToken
        ? handler(int.parse(token.split('-')[1][0]), request)
        : errorResponse(401, 'UNAUTHENTICATED', 'Chưa đăng nhập');
  };

  /// Tham số của lần gọi lịch out gần nhất.
  Map<String, String> get lastQuery =>
      server.to(schedulePath).last.url.queryParameters;

  Future<void> open(WidgetTester tester) =>
      tester.pumpWidget(NgonHomeApp(dependencies: dependencies));

  Future<void> logIn(WidgetTester tester, {int id = 1}) async {
    await tester.enterText(find.byType(TextField).first, userName(id));
    await tester.enterText(find.byType(TextField).last, 'mat-khau-mau');
    await tester.tap(loginButton);
    await tester.pumpAndSettle();
  }
}

final loginButton = find.widgetWithText(FilledButton, 'Đăng nhập');
final scheduleTitle = find.widgetWithText(AppBar, 'Lịch out');
final roomsTitle = find.widgetWithText(AppBar, 'Dọn phòng');
final searchTitle = find.widgetWithText(AppBar, 'Tìm phòng');
final overviewTitle = find.widgetWithText(AppBar, 'Tổng quan');
final alertsTitle = find.widgetWithText(AppBar, 'Cảnh báo');
final ordersTitle = find.widgetWithText(AppBar, 'Đặt phòng');
final overdueTitle = find.widgetWithText(AppBar, 'Đơn quá giờ');
final guestsTitle = find.widgetWithText(AppBar, 'Khách lưu trú');
final customersTitle = find.widgetWithText(AppBar, 'Khách hàng');
final historyTitle = find.widgetWithText(AppBar, 'Lịch sử đặt');
final calendarTitle = find.widgetWithText(AppBar, 'Lịch phòng');
final noticesTitle = find.widgetWithText(AppBar, 'Thông báo');
final moreTitle = find.widgetWithText(AppBar, 'Thêm');
final tabBar = find.byType(NavigationBar);

/// Nhãn thẻ trên thanh dưới.
Finder tabLabel(String label) =>
    find.descendant(of: tabBar, matching: find.text(label));
final spinner = find.byType(CircularProgressIndicator);
