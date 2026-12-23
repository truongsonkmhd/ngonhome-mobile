import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/core/api/api_client.dart';
import 'package:ngonhome_mobile/core/session/session_controller.dart';
import 'package:ngonhome_mobile/features/auth/data/auth_repository.dart';

import 'in_memory_token_store.dart';

http.Response jsonResponse(
  Object? body, {
  int status = 200,
  Map<String, String> headers = const {},
}) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json', ...headers},
);

http.Response errorResponse(int status, String code, [String? message]) =>
    jsonResponse({'code': code, 'message': ?message}, status: status);

Map<String, Object?> tokensJson(int n, {bool mustChange = false}) => {
  'accessToken': 'access-$n',
  'tokenType': 'Bearer',
  'expiresIn': 900,
  'mustChangePassword': mustChange,
  'refreshToken': 'refresh-$n',
  'refreshExpiresIn': 43200,
};

Map<String, Object?> meJson({
  int id = 1,
  String username = 'nhanvien.mau',
  bool mustChange = false,
}) => {
  'id': id,
  'username': username,
  'displayName': 'Nhân Viên Mẫu $id',
  'role': {'id': 1, 'name': 'Mẫu'},
  'permissions': ['checkout_schedule.view_short'],
  'facilityScope': {'all': true},
  'mustChangePassword': mustChange,
  'tenant': {'id': 1, 'name': 'Doanh nghiệp mẫu'},
};

typedef Handler = FutureOr<http.Response> Function(http.Request request);

String? bearerOf(http.Request request) =>
    request.headers['Authorization']?.replaceFirst('Bearer ', '');

Map<String, Object?> bodyOf(http.Request request) =>
    jsonDecode(request.body) as Map<String, Object?>;

/// Client, repo và phiên thật nối vào máy chủ giả. Đường nào chưa đặt trong
/// [routes] thì trả 404.
class FakeServer {
  FakeServer({String? storedToken}) : store = InMemoryTokenStore(storedToken) {
    api = ApiClient(
      baseUrl: Uri.parse('https://api.example.test'),
      httpClient: MockClient((request) async {
        requests.add(request);
        final handler = routes[request.url.path];
        return handler == null
            ? errorResponse(404, 'NOT_FOUND')
            : await handler(request);
      }),
    );
    session = SessionController(
      auth: HttpAuthRepository(api),
      tokenStore: store,
    );
    api.attachSession(session);
    session.addListener(() => statuses.add(session.status));
  }

  static const login = '/api/auth/app/login';
  static const refresh = '/api/auth/app/refresh';
  static const logout = '/api/auth/app/logout';
  static const changePassword = '/api/auth/app/change-password';
  static const me = '/api/auth/me';

  final InMemoryTokenStore store;
  final List<http.Request> requests = [];
  final List<SessionStatus> statuses = [];
  late final ApiClient api;
  late final SessionController session;

  late final Map<String, Handler> routes = {
    login: (_) => jsonResponse(tokensJson(1)),
    refresh: (_) => jsonResponse(tokensJson(2)),
    logout: (_) => http.Response('', 204),
    changePassword: (_) => jsonResponse(tokensJson(3)),
    me: (_) => jsonResponse(meJson()),
  };

  List<http.Request> to(String path) => [
    for (final r in requests)
      if (r.url.path == path) r,
  ];

  Future<void> signIn({String username = 'nhanvien.mau'}) => session.login(
    username: username,
    password: 'mat-khau-mau',
    rememberMe: true,
  );
}

/// Chờ mọi việc đang xếp hàng chạy xong.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 5));
