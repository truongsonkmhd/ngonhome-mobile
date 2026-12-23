const networkErrorMessage =
    'Không kết nối được máy chủ. Hãy kiểm tra mạng rồi thử lại.';
const defaultErrorMessage = 'Có lỗi xảy ra, vui lòng thử lại';
const badResponseMessage =
    'Máy chủ trả dữ liệu không đọc được. Vui lòng thử lại.';

/// Lỗi của một ô nhập.
class FieldIssue {
  const FieldIssue({required this.field, required this.message});

  final String field;
  final String message;
}

/// Lỗi gọi API đã chuẩn hoá. [message] là câu tiếng Việt, hiện thẳng.
class ApiException implements Exception {
  const ApiException({
    required this.status,
    required this.code,
    required this.message,
    this.details,
    this.traceId,
    this.retryAfterSeconds,
  });

  const ApiException.network()
    : this(status: 0, code: 'NETWORK_ERROR', message: networkErrorMessage);

  const ApiException.badResponse([int status = 200])
    : this(status: status, code: 'BAD_RESPONSE', message: badResponseMessage);

  /// Phiên đã kết thúc hoặc đổi người trong lúc chờ: kết quả cũ bị bỏ.
  const ApiException.sessionChanged()
    : this(
        status: 0,
        code: 'SESSION_CHANGED',
        message: 'Phiên đăng nhập đã thay đổi. Vui lòng thử lại.',
      );

  /// [body] là thân lỗi đã giải mã; không đúng khuôn thì dùng câu mặc định.
  factory ApiException.fromResponse(
    int status,
    Object? body, {
    String? retryAfterHeader,
  }) {
    final map = body is Map ? body : const <String, Object?>{};
    final details = map['details'];
    final header = int.tryParse(retryAfterHeader?.trim() ?? '');
    final inDetails = details is Map ? details['retryAfterSeconds'] : null;
    return ApiException(
      status: status,
      code: _text(map['code']) ?? 'UNKNOWN',
      message: _text(map['message']) ?? defaultErrorMessage,
      details: details,
      traceId: _text(map['traceId']),
      retryAfterSeconds: header != null && header >= 0
          ? header
          : (inDetails is num && inDetails >= 0 ? inDetails.ceil() : null),
    );
  }

  /// 0 = không có phản hồi.
  final int status;

  /// Mã máy chủ, hoặc NETWORK_ERROR, BAD_RESPONSE, SESSION_CHANGED, UNKNOWN.
  final String code;
  final String message;
  final Object? details;
  final String? traceId;
  final int? retryAfterSeconds;

  /// Lỗi từng ô khi máy chủ trả danh sách `{field, message}`.
  List<FieldIssue> get fieldIssues {
    final list = details;
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (item is Map && item['field'] is String && item['message'] is String)
          FieldIssue(
            field: item['field'] as String,
            message: item['message'] as String,
          ),
    ];
  }

  String get displayMessage =>
      traceId == null ? message : '$message (Mã tra cứu: $traceId)';

  @override
  String toString() => 'ApiException($status, $code)';

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value : null;
}

/// Câu tiếng Việt cho mọi kiểu lỗi.
String errorMessage(Object error) =>
    error is ApiException ? error.displayMessage : defaultErrorMessage;
