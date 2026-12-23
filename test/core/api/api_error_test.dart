import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';

void main() {
  test('A3: Retry-After ở tiêu đề thắng details', () {
    final e = ApiException.fromResponse(429, {
      'code': 'TOO_MANY_ATTEMPTS',
      'message': 'Thử lại sau.',
      'details': {'retryAfterSeconds': 30},
    }, retryAfterHeader: '60');
    expect(e.retryAfterSeconds, 60);
    expect(e.code, 'TOO_MANY_ATTEMPTS');
  });

  test('A3: không đọc được tiêu đề thì lấy details, không có thì null', () {
    const body = {
      'details': {'retryAfterSeconds': 30},
    };
    for (final header in [null, '', 'Wed, 21 Oct 2026 07:28:00 GMT', '-1']) {
      expect(
        ApiException.fromResponse(
          429,
          body,
          retryAfterHeader: header,
        ).retryAfterSeconds,
        30,
      );
    }
    expect(ApiException.fromResponse(429, null).retryAfterSeconds, isNull);
  });

  test('Thân lỗi lạ thì dùng câu mặc định', () {
    for (final body in [
      null,
      'x',
      [1],
      {'code': 1, 'message': ''},
    ]) {
      final e = ApiException.fromResponse(500, body);
      expect(e.code, 'UNKNOWN');
      expect(e.message, 'Có lỗi xảy ra, vui lòng thử lại');
      expect(e.fieldIssues, isEmpty);
    }
  });

  test('Lỗi từng ô bỏ qua phần tử hỏng', () {
    final e = ApiException.fromResponse(400, {
      'details': [
        {'field': 'newPassword', 'message': 'Quá ngắn'},
        {'field': 1, 'message': 'x'},
        'hỏng',
      ],
    });
    expect(e.fieldIssues.single.field, 'newPassword');
    expect(e.fieldIssues.single.message, 'Quá ngắn');
  });

  test('errorMessage kèm mã tra cứu; lỗi lạ dùng câu mặc định', () {
    final e = ApiException.fromResponse(500, {
      'message': 'Máy chủ lỗi.',
      'traceId': 'abc',
    });
    expect(errorMessage(e), 'Máy chủ lỗi. (Mã tra cứu: abc)');
    expect(
      errorMessage(const ApiException.network()),
      'Không kết nối được máy chủ. Hãy kiểm tra mạng rồi thử lại.',
    );
    expect(errorMessage(StateError('x')), 'Có lỗi xảy ra, vui lòng thử lại');
  });
}
