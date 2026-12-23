import '../../../core/api/api_client.dart';
import '../../../core/api/api_error.dart';
import '../../../core/api/json_read.dart';

/// Cặp token máy chủ cấp. Không ghi ra log.
class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.mustChangePassword,
  });

  factory AuthTokens.fromJson(Object? json) {
    final o = JsonObject.of(json);
    final access = o.required<String>('accessToken');
    final refresh = o.required<String>('refreshToken');
    if (access.isEmpty || refresh.isEmpty) {
      throw const ApiException.badResponse();
    }
    return AuthTokens(
      accessToken: access,
      refreshToken: refresh,
      mustChangePassword: o.required<bool>('mustChangePassword'),
    );
  }

  final String accessToken;
  final String refreshToken;
  final bool mustChangePassword;

  @override
  String toString() => 'AuthTokens(***)';
}

/// Người đang đăng nhập và quyền hiệu lực.
class CurrentUser {
  const CurrentUser({
    required this.id,
    required this.username,
    required this.displayName,
    required this.permissions,
    required this.mustChangePassword,
  });

  factory CurrentUser.fromJson(Object? json) {
    final o = JsonObject.of(json);
    final permissions = o.required<List<Object?>>('permissions');
    if (permissions.any((p) => p is! String)) {
      throw const ApiException.badResponse();
    }
    return CurrentUser(
      id: o.required<int>('id'),
      username: o.required<String>('username'),
      displayName: o.required<String>('displayName'),
      permissions: Set.unmodifiable(permissions.cast<String>()),
      mustChangePassword: o.required<bool>('mustChangePassword'),
    );
  }

  final int id;
  final String username;
  final String displayName;
  final Set<String> permissions;
  final bool mustChangePassword;
}

abstract interface class AuthRepository {
  Future<AuthTokens> login({
    required String username,
    required String password,
    required bool rememberMe,
  });
  Future<AuthTokens> refresh(String refreshToken);
  Future<AuthTokens> changePassword({
    required String currentPassword,
    required String newPassword,
  });
  Future<void> logout(String? refreshToken);
  Future<CurrentUser> me();
}

class HttpAuthRepository implements AuthRepository {
  const HttpAuthRepository(this._api);

  final ApiClient _api;

  @override
  Future<AuthTokens> login({
    required String username,
    required String password,
    required bool rememberMe,
  }) async => AuthTokens.fromJson(
    await _api.post(
      '/api/auth/app/login',
      body: {
        'username': username,
        'password': password,
        'rememberMe': rememberMe,
      },
      authenticated: false,
    ),
  );

  @override
  Future<AuthTokens> refresh(String refreshToken) async => AuthTokens.fromJson(
    await _api.post(
      '/api/auth/app/refresh',
      body: {'refreshToken': refreshToken},
      authenticated: false,
    ),
  );

  @override
  Future<AuthTokens> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async => AuthTokens.fromJson(
    await _api.post(
      '/api/auth/app/change-password',
      body: {'currentPassword': currentPassword, 'newPassword': newPassword},
    ),
  );

  @override
  Future<void> logout(String? refreshToken) async {
    await _api.post(
      '/api/auth/app/logout',
      body: refreshToken == null ? null : {'refreshToken': refreshToken},
    );
  }

  @override
  Future<CurrentUser> me() async =>
      CurrentUser.fromJson(await _api.get('/api/auth/me'));
}
