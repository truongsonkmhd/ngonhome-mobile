import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../features/auth/data/auth_repository.dart';
import '../api/api_client.dart';
import '../api/api_error.dart';
import 'token_store.dart';

enum SessionStatus {
  starting,
  startFailed,
  signedOut,
  mustChangePassword,
  signedIn,
}

enum SessionEndReason { loggedOut, expired }

const sessionExpiredNotice = 'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.';
const sessionNotSavedNotice =
    'Không lưu được phiên đăng nhập trên máy. Hãy đăng nhập lại.';

/// Giữ phiên đăng nhập. Access token chỉ ở bộ nhớ; refresh token chỉ ở
/// [TokenStore] và dùng một lần: gửi lại token cũ thì máy chủ huỷ cả phiên.
class SessionController extends ChangeNotifier implements SessionTokens {
  SessionController({required this._auth, required TokenStore tokenStore})
    : _store = tokenStore;

  static const _logoutTimeout = Duration(seconds: 5);

  final AuthRepository _auth;
  final TokenStore _store;

  SessionStatus _status = SessionStatus.starting;
  CurrentUser? _user;
  String? _startError;
  String? _notice;
  SessionEndReason? _endReason;
  String? _accessToken;
  int _epoch = 0;

  /// Tăng mỗi lần nhận cặp token mới, để lần làm mới cũ không ghi đè.
  int _tokenVersion = 0;

  /// Số thứ tự lần hỏi người dùng, và số của câu trả lời mới nhất đã nhận: câu
  /// cũ về muộn không ghi đè.
  int _userRequest = 0;
  int _userApplied = 0;

  Future<void>? _starting;
  Future<void>? _loggingIn;
  Future<void>? _loggingOut;
  Future<String?>? _refreshing;
  Future<void> _storeQueue = Future.value();
  bool _disposed = false;

  SessionStatus get status => _status;
  CurrentUser? get user => _user;

  /// Câu lỗi khi [SessionStatus.startFailed].
  String? get startError => _startError;

  /// Câu hiện ở màn đăng nhập.
  String? get notice => _notice;
  SessionEndReason? get endReason => _endReason;

  @override
  String? get accessToken => _accessToken;

  @override
  int get epoch => _epoch;

  bool can(String permission) =>
      _user?.permissions.contains(permission) ?? false;

  /// Mở app, và "Thử lại" khi [SessionStatus.startFailed].
  Future<void> start() {
    final running = _starting;
    if (running != null) return running;
    if (_status != SessionStatus.starting &&
        _status != SessionStatus.startFailed) {
      return Future.value();
    }
    return _starting = _start().whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    final epoch = _epoch;
    if (_status != SessionStatus.starting) {
      _status = SessionStatus.starting;
      _startError = null;
      _notify();
    }
    try {
      // Thử lại sau khi me() lỗi mạng thì token vừa nhận vẫn dùng được
      _accessToken ?? await refreshAccessToken(rejected: null);
    } catch (e) {
      if (epoch == _epoch) _failStart(e);
      return;
    }
    if (epoch == _epoch) await _loadUser();
  }

  /// Gọi hai lần liền thì lần sau dùng chung kết quả lần đầu.
  Future<void> login({
    required String username,
    required String password,
    required bool rememberMe,
  }) => _loggingIn ??= _login(
    username,
    password,
    rememberMe,
  ).whenComplete(() => _loggingIn = null);

  Future<void> _login(String username, String password, bool rememberMe) async {
    final epoch = _epoch;
    if (_notice != null) {
      _notice = null;
      _notify();
    }
    final tokens = await _auth.login(
      username: username,
      password: password,
      rememberMe: rememberMe,
    );
    if (epoch != _epoch) throw const ApiException.sessionChanged();
    _newEpoch();
    if (await _install(tokens)) await _loadUser();
  }

  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final epoch = _epoch;
    final tokens = await _auth.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
    if (epoch != _epoch) throw const ApiException.sessionChanged();
    if (await _install(tokens)) await _loadUser();
  }

  /// Luôn kết thúc phiên trên máy, kể cả khi API lỗi hay treo. Không ném.
  Future<void> logout() =>
      _loggingOut ??= _logout().whenComplete(() => _loggingOut = null);

  Future<void> _logout() async {
    final epoch = _epoch;
    try {
      await _callLogout(epoch).timeout(_logoutTimeout);
    } catch (_) {
      // Máy chủ không trả lời vẫn đăng xuất trên máy
    }
    if (epoch == _epoch) {
      await _end(SessionEndReason.loggedOut, null);
    } else if (_status == SessionStatus.signedOut && _loggingIn == null) {
      // Phiên chết ngay trong lúc đăng xuất: người dùng vẫn là tự đăng xuất
      _endReason = SessionEndReason.loggedOut;
      _notice = null;
      _notify();
    }
  }

  Future<void> _callLogout(int epoch) async {
    String? token;
    try {
      token = await _locked(_store.readRefreshToken);
    } catch (_) {
      // Đọc kho lỗi: máy chủ vẫn huỷ phiên theo access token
    }
    if (epoch == _epoch) await _auth.logout(token);
  }

  @override
  Future<String?> refreshAccessToken({required String? rejected}) {
    final current = _accessToken;
    if (current != null && current != rejected) return Future.value(current);
    // Đã đăng xuất và không ai đang đăng nhập: không có gì để làm mới
    if (_status == SessionStatus.signedOut && _loggingIn == null) {
      return Future.value();
    }
    final running = _refreshing;
    if (running != null) return running;
    late final Future<String?> started;
    started = _refresh().whenComplete(() {
      if (identical(_refreshing, started)) _refreshing = null;
    });
    return _refreshing = started;
  }

  Future<String?> _refresh() async {
    final epoch = _epoch;
    final version = _tokenVersion;
    // Phiên đã đổi thì null; đã có token mới hơn thì dùng token đó
    bool stale() => epoch != _epoch || version != _tokenVersion;
    String? currentToken() => epoch == _epoch ? _accessToken : null;

    final String? refreshToken;
    try {
      refreshToken = await _locked(_store.readRefreshToken);
    } catch (_) {
      if (stale()) return currentToken();
      await _end(SessionEndReason.expired, sessionExpiredNotice);
      return null;
    }
    if (stale()) return currentToken();
    if (refreshToken == null || refreshToken.isEmpty) {
      // Mở app mà chưa từng đăng nhập thì không phải là hết phiên
      final firstOpen = _status == SessionStatus.starting;
      await _end(
        firstOpen ? null : SessionEndReason.expired,
        firstOpen ? null : sessionExpiredNotice,
      );
      return null;
    }

    final AuthTokens tokens;
    try {
      tokens = await _auth.refresh(refreshToken);
    } on ApiException catch (e) {
      if (stale()) return currentToken();
      if (e.status == 400 || e.status == 401 || e.status == 403) {
        await _end(SessionEndReason.expired, sessionExpiredNotice);
        return null;
      }
      rethrow;
    }
    if (stale()) return currentToken();
    await _install(tokens);
    return currentToken();
  }

  @override
  void onPasswordChangeRequired() {
    final user = _user;
    if (_status != SessionStatus.signedIn || user == null) return;
    _user = CurrentUser(
      id: user.id,
      username: user.username,
      displayName: user.displayName,
      permissions: user.permissions,
      mustChangePassword: true,
    );
    _status = SessionStatus.mustChangePassword;
    _notify();
  }

  /// Ghi refresh token vào kho rồi mới dùng access token. Trả false khi phiên
  /// không còn là phiên lúc gọi, hoặc ghi kho lỗi (đã tự về đăng nhập).
  Future<bool> _install(AuthTokens tokens) async {
    final epoch = _epoch;
    final version = ++_tokenVersion;
    bool stale() => epoch != _epoch || version != _tokenVersion;
    try {
      return await _locked(() async {
        if (stale()) return false;
        await _store.writeRefreshToken(tokens.refreshToken);
        // Phiên kết thúc trong lúc ghi: lệnh xoá đã xếp hàng ngay sau lệnh này
        if (stale()) return false;
        _accessToken = tokens.accessToken;
        return true;
      });
    } catch (_) {
      if (!stale()) await _end(SessionEndReason.expired, sessionNotSavedNotice);
      return false;
    }
  }

  Future<void> _loadUser() async {
    final epoch = _epoch;
    // Mọi lần hỏi trước đó đều đã cũ
    _userApplied = ++_userRequest;
    final CurrentUser me;
    try {
      me = await _auth.me();
    } catch (e) {
      if (epoch != _epoch) return;
      if (e is ApiException && e.status == 401) {
        // Token vừa làm mới vẫn bị từ chối: thử lại cũng vô ích
        await _end(SessionEndReason.expired, sessionExpiredNotice);
      } else {
        _failStart(e);
      }
      return;
    }
    if (epoch != _epoch) return;
    _user = me;
    _startError = null;
    _endReason = null;
    _status = me.mustChangePassword
        ? SessionStatus.mustChangePassword
        : SessionStatus.signedIn;
    _notify();
  }

  /// Đọc lại quyền từ máy chủ, dùng trước khi gọi API mà máy chủ không tự chặn
  /// đủ theo quyền. Sửa quyền của một vai trò thì phiên vẫn sống nên app không
  /// tự biết. Ném khi không đọc được.
  Future<Set<String>> reloadPermissions() async {
    final epoch = _epoch;
    final request = ++_userRequest;
    final me = await _auth.me();
    if (epoch != _epoch) throw const ApiException.sessionChanged();
    if (request < _userApplied) {
      // Đã nhận câu mới hơn: không ghi, và chỉ nhận quyền cả hai cùng có
      return me.permissions.intersection(_user?.permissions ?? const {});
    }
    _userApplied = request;
    if (me.mustChangePassword) {
      onPasswordChangeRequired();
      throw const ApiException.sessionChanged();
    }
    final old = _user;
    if (_status == SessionStatus.signedIn &&
        (old == null || !setEquals(old.permissions, me.permissions))) {
      _user = me;
      _notify();
    }
    return me.permissions;
  }

  void _failStart(Object error) {
    _user = null;
    _startError = errorMessage(error);
    _status = SessionStatus.startFailed;
    _notify();
  }

  void _newEpoch() {
    _epoch++;
    _refreshing = null;
    _accessToken = null;
    _user = null;
    _startError = null;
  }

  Future<void> _end(SessionEndReason? reason, String? notice) {
    _newEpoch();
    _status = SessionStatus.signedOut;
    _endReason = reason;
    _notice = notice;
    // Xếp lệnh xoá trước khi báo, để lần đăng nhập kế tiếp luôn ghi sau nó
    final cleared = _locked(_store.clear).catchError((Object _) {});
    _notify();
    return cleared;
  }

  /// Mọi thao tác kho chạy lần lượt: lệnh ghi muộn của phiên cũ không thể nằm
  /// sau lệnh xoá, và lệnh xoá của phiên cũ không thể nằm sau lệnh ghi mới.
  Future<T> _locked<T>(Future<T> Function() operation) {
    final run = _storeQueue.then((_) => operation());
    _storeQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
