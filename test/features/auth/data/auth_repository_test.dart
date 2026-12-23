import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/core/api/api_client.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/auth/data/auth_repository.dart';

import '../../../core/support/fake_server.dart';

final throwsBadResponse = throwsA(
  isA<ApiException>()
      .having((e) => e.code, 'code', 'BAD_RESPONSE')
      .having(
        (e) => e.message,
        'message',
        'Máy chủ trả dữ liệu không đọc được. Vui lòng thử lại.',
      ),
);

void main() {
  late List<http.Request> requests;

  HttpAuthRepository repo(Handler handler) {
    requests = [];
    return HttpAuthRepository(
      ApiClient(
        baseUrl: Uri.parse('https://api.example.test'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return handler(request);
        }),
      ),
    );
  }

  test('login gửi đúng thân và đọc cặp token', () async {
    final auth = repo((_) => jsonResponse(tokensJson(1, mustChange: true)));
    final tokens = await auth.login(
      username: 'nhanvien.mau',
      password: 'mat-khau-mau',
      rememberMe: true,
    );
    expect(requests.single.url.path, '/api/auth/app/login');
    expect(bodyOf(requests.single), {
      'username': 'nhanvien.mau',
      'password': 'mat-khau-mau',
      'rememberMe': true,
    });
    expect(tokens.accessToken, 'access-1');
    expect(tokens.refreshToken, 'refresh-1');
    expect(tokens.mustChangePassword, isTrue);
  });

  test('A1: toString của AuthTokens không lộ token', () async {
    final text = AuthTokens.fromJson(tokensJson(1)).toString();
    expect(text, isNot(contains('access-1')));
    expect(text, isNot(contains('refresh-1')));
  });

  test('refresh, changePassword, logout gửi đúng thân', () async {
    final auth = repo(
      (r) => r.url.path.endsWith('logout')
          ? http.Response('', 204)
          : jsonResponse(tokensJson(1)),
    );
    await auth.refresh('test-token-1');
    await auth.changePassword(currentPassword: 'cu', newPassword: 'moi');
    await auth.logout('test-token-1');
    await auth.logout(null);
    expect(requests.map((r) => '${r.method} ${r.url.path}'), [
      'POST /api/auth/app/refresh',
      'POST /api/auth/app/change-password',
      'POST /api/auth/app/logout',
      'POST /api/auth/app/logout',
    ]);
    expect(bodyOf(requests[0]), {'refreshToken': 'test-token-1'});
    expect(bodyOf(requests[1]), {
      'currentPassword': 'cu',
      'newPassword': 'moi',
    });
    expect(bodyOf(requests[2]), {'refreshToken': 'test-token-1'});
    expect(requests[3].body, isEmpty);
  });

  test('me đọc quyền', () async {
    final user = await repo((_) => jsonResponse(meJson())).me();
    expect(requests.single.method, 'GET');
    expect(user.id, 1);
    expect(user.displayName, 'Nhân Viên Mẫu 1');
    expect(user.permissions, {'checkout_schedule.view_short'});
    expect(user.mustChangePassword, isFalse);
  });

  test('Thân thiếu hoặc sai kiểu là BAD_RESPONSE', () async {
    for (final body in [
      null,
      <Object>[],
      {...tokensJson(1), 'refreshToken': null},
      {...tokensJson(1), 'accessToken': ''},
      {...tokensJson(1)}..remove('mustChangePassword'),
    ]) {
      await expectLater(
        repo((_) => jsonResponse(body)).refresh('test-token-1'),
        throwsBadResponse,
      );
    }
    for (final body in [
      {...meJson(), 'id': '1'},
      {...meJson(), 'permissions': null},
      {
        ...meJson(),
        'permissions': [1],
      },
    ]) {
      await expectLater(
        repo((_) => jsonResponse(body)).me(),
        throwsBadResponse,
      );
    }
    await expectLater(
      repo((_) => http.Response('', 200)).me(),
      throwsBadResponse,
    );
  });
}
