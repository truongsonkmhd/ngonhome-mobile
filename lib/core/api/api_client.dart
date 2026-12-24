import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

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

/// Gọi API JSON, và tải ảnh. Không ghi log thân yêu cầu, phản hồi hay token.
class ApiClient {
  ApiClient({
    required this._baseUrl,
    required http.Client httpClient,
    this._timeout = const Duration(seconds: 20),
  }) : _http = httpClient;

  static const _imageTimeout = Duration(seconds: 60);

  final Uri _baseUrl;
  final http.Client _http;
  final Duration _timeout;
  SessionTokens? _session;

  void attachSession(SessionTokens session) => _session = session;

  /// Giá trị trong [query] là chữ, hoặc nhiều chữ khi tham số được lặp lại.
  Future<Object?> get(String path, {Map<String, Object>? query}) =>
      _call('GET', path, query: query, session: _session);

  /// Tải ảnh, trả nguyên byte. Nơi hiện ảnh tự xử lý khi byte không giải mã
  /// được. Ảnh có thể tới 10 MB nên hạn chờ dài hơn.
  Future<Uint8List> getImage(String path) async => (await _request(
    'GET',
    path,
    accept: 'image/*',
    timeout: _imageTimeout,
    session: _session,
  )).bodyBytes;

  Future<Object?> post(
    String path, {
    Object? body,
    String? idempotencyKey,
    bool authenticated = true,
  }) => _call(
    'POST',
    path,
    body: body,
    idempotencyKey: idempotencyKey,
    session: authenticated ? _session : null,
  );

  /// Lệnh ghi. Chỉ tự gửi lại một lần sau 401, giữ nguyên thân và khoá; lỗi
  /// khác thì người gọi quyết định gửi lại bằng đúng [idempotencyKey] này.
  Future<Object?> put(
    String path, {
    Map<String, String>? query,
    required Object body,
    required String idempotencyKey,
  }) => _call(
    'PUT',
    path,
    query: query,
    body: body,
    idempotencyKey: idempotencyKey,
    session: _session,
  );

  /// Lệnh sửa một phần. Luật gửi lại như [put].
  Future<Object?> patch(
    String path, {
    required Object body,
    required String idempotencyKey,
  }) => _call(
    'PATCH',
    path,
    body: body,
    idempotencyKey: idempotencyKey,
    session: _session,
  );

  /// Lệnh xoá, không thân. Luật gửi lại như [put].
  Future<Object?> delete(
    String path, {
    Map<String, String>? query,
    required String idempotencyKey,
  }) => _call(
    'DELETE',
    path,
    query: query,
    idempotencyKey: idempotencyKey,
    session: _session,
  );

  Future<Object?> _call(
    String method,
    String path, {
    Map<String, Object>? query,
    Object? body,
    String? idempotencyKey,
    required SessionTokens? session,
  }) async {
    final response = await _request(
      method,
      path,
      query: query,
      body: body,
      idempotencyKey: idempotencyKey,
      session: session,
    );
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw ApiException.badResponse(response.statusCode);
    }
  }

  /// Phản hồi 2xx; còn lại đều ném [ApiException].
  Future<http.Response> _request(
    String method,
    String path, {
    Map<String, Object>? query,
    Object? body,
    String? idempotencyKey,
    String accept = 'application/json',
    Duration? timeout,
    required SessionTokens? session,
  }) async {
    final uri = _uri(path, query);
    // Mã hoá một lần để lần gửi lại giống hệt lần đầu
    final bytes = body == null ? null : utf8.encode(jsonEncode(body));
    Future<http.Response> send(String? token) => _send(
      method,
      uri,
      bytes,
      token,
      idempotencyKey,
      accept,
      timeout ?? _timeout,
    );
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
    var response = await guarded(send(token));

    if (response.statusCode == 401 && session != null) {
      final next = await guarded(session.refreshAccessToken(rejected: token));
      if (next != null) {
        token = next;
        response = await guarded(send(token));
      }
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response;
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
    List<int>? body,
    String? token,
    String? idempotencyKey,
    String accept,
    Duration timeout,
  ) async {
    final abort = Completer<void>();
    final request =
        http.AbortableRequest(method, uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers['Accept'] = accept;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (idempotencyKey != null) {
      request.headers['Idempotency-Key'] = idempotencyKey;
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = body;
    }
    try {
      return await _http
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      abort.complete();
      throw const ApiException.network();
    } on Exception {
      throw const ApiException.network();
    }
  }

  Uri _uri(String path, Map<String, Object>? query) {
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
