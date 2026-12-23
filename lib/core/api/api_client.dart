import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'api_error.dart';

/// Phần của phiên đăng nhập mà [ApiClient] cần.
abstract interface class SessionTokens {
  String? get accessToken;

  /// Tăng mỗi khi phiên kết thúc hoặc đổi người.
  int get epoch;

  /// Trả null khi phiên đã chết. Lỗi mạng, 5xx thì ném [ApiException].
  Future<String?> refreshAccessToken({required String? rejected});

  void onPasswordChangeRequired();
}

/// Gọi API JSON. Không ghi log thân yêu cầu, phản hồi hay token.
class ApiClient {
  ApiClient({
    required this._baseUrl,
    required http.Client httpClient,
    this._timeout = const Duration(seconds: 20),
  }) : _http = httpClient;

  final Uri _baseUrl;
  final http.Client _http;
  final Duration _timeout;
  SessionTokens? _session;

  void attachSession(SessionTokens session) => _session = session;

  Future<Object?> get(String path, {Map<String, String>? query}) =>
      _call('GET', path, query: query, session: _session);

  Future<Object?> post(
    String path, {
    Object? body,
    bool authenticated = true,
  }) =>
      _call('POST', path, body: body, session: authenticated ? _session : null);

  Future<Object?> _call(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    required SessionTokens? session,
  }) async {
    final uri = _uri(path, query);
    final epoch = session?.epoch;

    // Phiên đã đổi trong lúc chờ thì bỏ cả kết quả lẫn lỗi của lần gọi cũ
    Future<T> guarded<T>(Future<T> future) async {
      final T result;
      try {
        result = await future;
      } catch (_) {
        if (session?.epoch != epoch) throw const ApiException.sessionChanged();
        rethrow;
      }
      if (session?.epoch != epoch) throw const ApiException.sessionChanged();
      return result;
    }

    var token = session?.accessToken;
    var response = await guarded(_send(method, uri, body, token));

    if (response.statusCode == 401 && session != null) {
      final next = await guarded(session.refreshAccessToken(rejected: token));
      if (next != null) {
        token = next;
        response = await guarded(_send(method, uri, body, token));
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.bodyBytes.isEmpty) return null;
      try {
        return jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        throw ApiException.badResponse(response.statusCode);
      }
    }

    final error = _errorOf(response);
    // Token đã thay trong lúc chờ (vừa đổi mật khẩu xong) thì câu trả lời này đã cũ
    if (session != null &&
        error.status == 403 &&
        error.code == 'PASSWORD_CHANGE_REQUIRED' &&
        session.accessToken == token) {
      session.onPasswordChangeRequired();
    }
    throw error;
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    Object? body,
    String? token,
  ) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(body));
    }
    try {
      return await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(_timeout);
    } on TimeoutException {
      abort.complete();
      throw const ApiException.network();
    } on Exception {
      throw const ApiException.network();
    }
  }

  Uri _uri(String path, Map<String, String>? query) {
    final base = _baseUrl.path.endsWith('/')
        ? _baseUrl.path.substring(0, _baseUrl.path.length - 1)
        : _baseUrl.path;
    return _baseUrl.replace(path: '$base$path', queryParameters: query);
  }

  static ApiException _errorOf(http.Response response) {
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    return ApiException.fromResponse(
      response.statusCode,
      body,
      retryAfterHeader: response.headers['retry-after'],
    );
  }
}
