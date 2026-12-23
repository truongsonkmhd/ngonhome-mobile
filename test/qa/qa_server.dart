// Máy chủ giả của QA, viết theo docs/api/openapi.yaml, AppAuthController,
// AuthService, RefreshTokenService, PasswordChangeRequiredFilter,
// CheckoutScheduleService, HousekeepingService và IdempotencyService. Không
// dùng lại đồ giả của các test khác.
import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const permShort = 'checkout_schedule.view_short';
const permFull = 'checkout_schedule.view_full';
const permMoney = 'money.view';
const permBooking = 'booking.view';
const permClean = 'housekeeping.mark_clean';
const permDirty = 'housekeeping.mark_dirty';

class QaUser {
  QaUser({
    required this.id,
    required this.username,
    required this.password,
    required this.displayName,
    required this.permissions,
    this.mustChangePassword = false,
  });

  final int id;
  final String username;
  final String displayName;
  String password;
  Set<String> permissions;
  bool mustChangePassword;
}

/// Một đơn trong cơ sở dữ liệu giả, còn đủ dữ liệu khách.
class QaOrder {
  const QaOrder({
    required this.checkOutAt,
    required this.roomCode,
    this.facilityId = 1,
    this.orderCode = 900001,
    this.guestName = 'Khách Mẫu A',
    this.balance = 0,
    this.note,
    this.status = 'PENDING',
    this.urgent = false,
    this.nextCheckInAt,
  });

  final String checkOutAt;
  final String roomCode;
  final int facilityId;
  final int orderCode;
  final String guestName;
  final int balance;
  final String? note;
  final String status;
  final bool urgent;
  final String? nextCheckInAt;
}

/// Một phòng trong cơ sở dữ liệu giả.
class QaRoom {
  QaRoom(
    this.id,
    this.code,
    this.status, {
    this.facilityId = 1,
    this.changedAt,
    this.changedBy,
    this.salesSuspended = false,
    this.guestName,
    this.foodNote,
    this.foodReportedAt,
    this.foodReportedBy,
  });

  final int id;
  final String code;
  final int facilityId;

  /// CLEAN hoặc DIRTY.
  String status;
  DateTime? changedAt;
  String? changedBy;
  final bool salesSuspended;

  /// Khác null là đang có khách.
  final String? guestName;
  final String? foodNote;
  final DateTime? foodReportedAt;
  final String? foodReportedBy;
}

/// Một lần bảng phòng thật sự bị ghi.
typedef QaWrite = ({int roomId, String status, String by});

/// Lý do máy chủ từ chối một lệnh báo phòng mà chưa ghi gì.
enum QaRefusal { busy, inProgress, internal }

class QaCall {
  QaCall(
    this.method,
    this.path,
    this.query,
    this.bearer,
    this.body, {
    this.raw = '',
    this.key,
  });

  final String method;
  final String path;
  final Map<String, String> query;
  final String? bearer;
  final Map<String, Object?> body;

  /// Thân đúng như gửi trên đường truyền.
  final String raw;

  /// Tiêu đề Idempotency-Key.
  final String? key;

  /// null: máy chủ chưa xử lý hoặc yêu cầu không tới nơi.
  int? status;
}

class _Family {
  _Family(this.user, this.remember);
  final QaUser user;
  final bool remember;
  bool revoked = false;
}

class _Refresh {
  _Refresh(this.family, this.expiresAt);
  final _Family family;
  final DateTime expiresAt;
  bool used = false;
}

class _Access {
  _Access(this.family, this.expiresAt);
  final _Family family;
  DateTime expiresAt;
}

class _Reply {
  _Reply(this.status, [this.json, this.headers = const {}]);
  final int status;
  final Object? json;
  final Map<String, String> headers;
}

class QaServer extends http.BaseClient {
  QaServer({List<QaUser>? users}) : users = users ?? [fullUser()];

  static const accessTtl = Duration(seconds: 900);

  final List<QaUser> users;
  final List<QaCall> calls = [];
  final _refresh = <String, _Refresh>{};
  final _access = <String, _Access>{};
  int _serial = 0;

  /// Số lần app gửi lại refresh token đã dùng. Luôn phải là 0.
  int reusedRefreshTokens = 0;

  /// Mất mạng: yêu cầu không tới máy chủ.
  bool offline = false;

  /// Máy chủ xử lý xong nhưng câu trả lời không về tới app.
  final Set<String> loseReplyOnce = {};

  /// Yêu cầu kế tiếp tới đường dẫn này bị rơi trước khi tới máy chủ.
  final Set<String> dropRequestOnce = {};

  /// Như [loseReplyOnce] nhưng chọn theo câu trả lời; tự gỡ sau lần đầu.
  bool Function(QaCall call)? loseReplyWhen;

  /// Lệnh báo phòng kế tiếp bị từ chối, giao dịch huỷ nên không ghi gì.
  QaRefusal? refuseWriteOnce;

  /// Đường dẫn đang trả 503.
  final Set<String> down = {};

  /// Máy chủ lỡ trả thừa dữ liệu khách ở bản SHORT: app vẫn không được hiện.
  bool leakInShort = false;

  /// Khoá tạm đăng nhập (429).
  int? loginRetryAfter;

  Duration uplink = const Duration(milliseconds: 20);
  Duration downlink = const Duration(milliseconds: 20);

  /// Giữ câu trả lời (sau khi đã xử lý) tới khi completer xong.
  Completer<void>? Function(QaCall call)? holdReply;

  List<QaOrder> Function(String date) orders = (_) => const [];

  /// Theo thứ tự máy chủ trả về.
  List<QaRoom> rooms = [];

  /// Mọi lần ghi thật, kể cả lần CLEAN lên CLEAN chỉ đổi giờ dọn.
  final List<QaWrite> writes = [];
  final _idempotency = <(String, String, String), (String, Object)>{};
  String Function(String date, String view)? text;

  List<Map<String, Object?>> facilities = [
    facility(1, 'Cơ sở Mẫu Một'),
    facility(2, 'Cơ sở Mẫu Hai'),
  ];

  static Map<String, Object?> facility(
    int id,
    String name, {
    bool active = true,
  }) => {
    'id': id,
    'name': name,
    'shortName': 'M$id',
    'address': null,
    'holidayFactor': 1.25,
    'sortOrder': id,
    'active': active,
    'version': 0,
  };

  static QaUser fullUser() => QaUser(
    id: 1,
    username: 'nhanvien.a',
    password: 'mat-khau-mau-a',
    displayName: 'Nhân Viên A',
    permissions: {permShort, permFull, permMoney},
  );

  static QaUser shortUser() => QaUser(
    id: 2,
    username: 'donphong.b',
    password: 'mat-khau-mau-b',
    displayName: 'Dọn Phòng B',
    permissions: {permShort},
  );

  /// Vai trò Dọn phòng mặc định.
  static QaUser cleaner() => QaUser(
    id: 3,
    username: 'donphong.c',
    password: 'mat-khau-mau-c',
    displayName: 'Dọn Phòng C',
    permissions: {permShort, permClean, permDirty},
  );

  // Đồng hồ giả của testWidgets, tiến theo pump.
  DateTime get _now => TestWidgetsFlutterBinding.instance.clock.now();

  Iterable<QaCall> to(String path) => calls.where((c) => c.path == path);
  Iterable<QaCall> get schedules => to('/api/checkout-schedule');
  Iterable<QaCall> get refreshes => to('/api/auth/app/refresh');
  Iterable<QaCall> get logins => to('/api/auth/app/login');
  Iterable<QaCall> get roomLists => to('/api/housekeeping/rooms');
  Iterable<QaCall> get puts => calls.where((c) => c.method == 'PUT');

  QaRoom room(int id) => rooms.singleWhere((r) => r.id == id);

  /// Người khác báo phòng từ máy của họ.
  void markByOther(int roomId, String status) =>
      _setRoom(room(roomId), status, 'nguoi.khac');

  /// Mọi access token đang có hết hạn ngay, phiên vẫn sống.
  void expireAccessTokens() {
    for (final a in _access.values) {
      a.expiresAt = _now;
    }
  }

  /// Quản lý khoá phiên từ xa: cả access lẫn refresh đều chết.
  void revokeAllSessions() {
    for (final r in _refresh.values) {
      r.family.revoked = true;
    }
  }

  bool isLiveRefreshToken(String? token) {
    final r = _refresh[token];
    return r != null && !r.used && !r.family.revoked;
  }

  int get liveSessions => _refresh.values
      .where((r) => !r.used && !r.family.revoked)
      .map((r) => r.family)
      .toSet()
      .length;

  /// Phiên có sẵn từ lần mở app trước; trả refresh token.
  String issueRefreshFor(QaUser user) =>
      (_issue(_Family(user, true)).json! as Map)['refreshToken'] as String;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final raw = utf8.decode(await request.finalize().toBytes());
    final auth = request.headers.entries
        .where((h) => h.key.toLowerCase() == 'authorization')
        .map((h) => h.value)
        .firstOrNull;
    final call = QaCall(
      request.method,
      request.url.path,
      request.url.queryParameters,
      auth?.replaceFirst('Bearer ', ''),
      raw.isEmpty ? const {} : (jsonDecode(raw) as Map<String, Object?>),
      raw: raw,
      key: request.headers.entries
          .where((h) => h.key.toLowerCase() == 'idempotency-key')
          .map((h) => h.value)
          .firstOrNull,
    );
    calls.add(call);
    if (offline) throw http.ClientException('mất mạng', request.url);
    await Future<void>.delayed(uplink);
    if (offline || dropRequestOnce.remove(call.path)) {
      throw http.ClientException('mất mạng', request.url);
    }

    final reply = _handle(call);
    call.status = reply.status;
    final hold = holdReply?.call(call);
    if (hold != null) await hold.future;
    await Future<void>.delayed(downlink);
    final lost = loseReplyWhen?.call(call) ?? false;
    if (lost) loseReplyWhen = null;
    if (loseReplyOnce.remove(call.path) || lost || offline) {
      throw http.ClientException('đứt kết nối', request.url);
    }
    final bytes = reply.json == null
        ? const <int>[]
        : utf8.encode(jsonEncode(reply.json));
    return http.StreamedResponse(
      Stream.value(bytes),
      reply.status,
      request: request,
      headers: {'content-type': 'application/json', ...reply.headers},
    );
  }

  _Reply _error(int status, String code, String message) =>
      _Reply(status, {'code': code, 'message': message});

  _Reply _handle(QaCall call) {
    if (down.contains(call.path)) {
      return _Reply(503, {
        'code': 'INTERNAL_ERROR',
        'message': 'Máy chủ đang bận.',
        'traceId': 'vet-mau-1',
      });
    }
    switch ('${call.method} ${call.path}') {
      case 'POST /api/auth/app/login':
        return _login(call);
      case 'POST /api/auth/app/refresh':
        return _rotate(call);
    }

    final access = _access[call.bearer];
    if (access == null ||
        access.family.revoked ||
        !access.expiresAt.isAfter(_now)) {
      return _error(401, 'UNAUTHENTICATED', 'Bạn cần đăng nhập để tiếp tục.');
    }
    final user = access.family.user;
    switch ('${call.method} ${call.path}') {
      case 'GET /api/auth/me':
        return _Reply(200, {
          'id': user.id,
          'username': user.username,
          'displayName': user.displayName,
          'role': {'id': 1, 'code': 'MAU', 'name': 'Vai trò mẫu'},
          'permissions': user.permissions.toList()..sort(),
          'facilityScope': {'all': true, 'facilityIds': <int>[]},
          'mustChangePassword': user.mustChangePassword,
          'tenant': {'id': 1, 'name': 'Doanh nghiệp mẫu'},
        });
      case 'POST /api/auth/app/logout':
        access.family.revoked = true;
        final sent = _refresh[call.body['refreshToken']];
        if (sent != null && sent.family.user == user) {
          sent.family.revoked = true;
        }
        return _Reply(204);
      case 'POST /api/auth/app/change-password':
        return _changePassword(user, access.family, call);
    }
    if (user.mustChangePassword) {
      return _error(
        403,
        'PASSWORD_CHANGE_REQUIRED',
        'Bạn cần đổi mật khẩu trước khi tiếp tục.',
      );
    }
    switch ('${call.method} ${call.path}') {
      case 'GET /api/facilities':
        return _Reply(200, {'items': facilities});
      case 'GET /api/checkout-schedule':
        return _schedule(user, call);
      case 'GET /api/housekeeping/rooms':
        return _rooms(user, call);
    }
    final target = RegExp(r'^/api/rooms/(\d+)/housekeeping-status$')
        .firstMatch(call.path);
    if (call.method == 'PUT' && target != null) {
      return _setStatus(user, int.parse(target[1]!), call);
    }
    return _error(404, 'NOT_FOUND', 'Không tìm thấy.');
  }

  _Reply _login(QaCall call) {
    final wait = loginRetryAfter;
    if (wait != null) {
      return _Reply(
        429,
        {
          'code': 'TOO_MANY_ATTEMPTS',
          'message': 'Bạn đã nhập sai quá nhiều lần. Hãy thử lại sau 1 phút.',
          'details': {'retryAfterSeconds': wait},
        },
        {'retry-after': '$wait'},
      );
    }
    final name = (call.body['username']! as String).trim().toLowerCase();
    final user = users.where((u) => u.username == name).firstOrNull;
    if (user == null || user.password != call.body['password']) {
      return _error(
        401,
        'INVALID_CREDENTIALS',
        'Sai tên đăng nhập hoặc mật khẩu.',
      );
    }
    return _issue(_Family(user, call.body['rememberMe'] == true));
  }

  _Reply _rotate(QaCall call) {
    final token = _refresh[call.body['refreshToken']];
    final dead = _error(
      401,
      'INVALID_REFRESH_TOKEN',
      'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.',
    );
    if (token == null) return dead;
    if (token.used) {
      reusedRefreshTokens++;
      token.family.revoked = true;
      return dead;
    }
    if (token.family.revoked || !token.expiresAt.isAfter(_now)) return dead;
    token.used = true;
    return _issue(token.family);
  }

  _Reply _changePassword(QaUser user, _Family old, QaCall call) {
    final next = call.body['newPassword']! as String;
    if (next.length < 10 || next.length > 64) {
      return _error(
        422,
        'WEAK_PASSWORD',
        'Mật khẩu mới cần từ 10 đến 64 ký tự.',
      );
    }
    if (call.body['currentPassword'] != user.password) {
      return _error(
        422,
        'INVALID_CURRENT_PASSWORD',
        'Mật khẩu hiện tại không đúng.',
      );
    }
    user
      ..password = next
      ..mustChangePassword = false;
    for (final r in _refresh.values.where((r) => r.family.user == user)) {
      r.family.revoked = true;
    }
    return _issue(_Family(user, old.remember));
  }

  _Reply _issue(_Family family) {
    final n = ++_serial;
    final idle = family.remember
        ? const Duration(days: 30)
        : const Duration(hours: 12);
    _refresh['test-refresh-$n'] = _Refresh(family, _now.add(idle));
    _access['test-access-$n'] = _Access(family, _now.add(accessTtl));
    return _Reply(200, {
      'accessToken': 'test-access-$n',
      'tokenType': 'Bearer',
      'expiresIn': accessTtl.inSeconds,
      'mustChangePassword': family.user.mustChangePassword,
      'refreshToken': 'test-refresh-$n',
      'refreshExpiresIn': idle.inSeconds,
    });
  }

  _Reply _schedule(QaUser user, QaCall call) {
    final view = call.query['view'];
    final full = view == 'FULL';
    if (!user.permissions.contains(permShort) ||
        (full && !user.permissions.contains(permFull))) {
      return _error(
        403,
        'FORBIDDEN',
        'Bạn không có quyền thực hiện thao tác này.',
      );
    }
    final time = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$');
    final date = call.query['date'] ?? '';
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        !time.hasMatch(call.query['fromTime'] ?? '') ||
        !time.hasMatch(call.query['toTime'] ?? '') ||
        !(full || view == 'SHORT')) {
      return _error(400, 'VALIDATION_FAILED', 'Dữ liệu không hợp lệ.');
    }
    final facilityId = int.tryParse(call.query['facilityId'] ?? '');
    final detail = full || leakInShort;
    final money = leakInShort || user.permissions.contains(permMoney);
    final rows = [
      for (final o in orders(date))
        if (facilityId == null || o.facilityId == facilityId)
          // NON_NULL: trường rỗng bị bỏ hẳn khỏi JSON.
          <String, Object?>{
            'checkOutAt': o.checkOutAt,
            'roomCode': o.roomCode,
            'facilityId': o.facilityId,
            if (detail) 'orderCode': o.orderCode,
            if (detail) 'guestName': o.guestName,
            if (detail && money) 'balance': o.balance,
            if (detail) 'note': ?o.note,
            if (detail) 'status': o.status,
            'urgent': o.urgent,
            'nextCheckInAt': ?o.nextCheckInAt,
          },
    ];
    return _Reply(200, {
      'view': view,
      'rows': rows,
      'roomCount': rows.length,
      'text': text?.call(date, view!) ?? 'Lịch out $date\nTổng: ${rows.length}',
    });
  }

  _Reply get _forbidden =>
      _error(403, 'FORBIDDEN', 'Bạn không có quyền thực hiện thao tác này.');

  _Reply _rooms(QaUser user, QaCall call) {
    if (!user.permissions.contains(permShort)) return _forbidden;
    final facility = call.query['facilityId'];
    final facilityId = int.tryParse(facility ?? '');
    final status = call.query['status'];
    if ((facility != null && (facilityId == null || facilityId < 1)) ||
        !const [null, 'CLEAN', 'DIRTY'].contains(status)) {
      return _error(400, 'BAD_REQUEST', 'Dữ liệu gửi lên chưa hợp lệ.');
    }
    final names = leakInShort || user.permissions.contains(permBooking);
    return _Reply(200, {
      'items': [
        for (final r in rooms)
          if ((facilityId == null || r.facilityId == facilityId) &&
              (status == null || r.status == status))
            <String, Object?>{
              'roomId': r.id,
              'roomCode': r.code,
              'facilityId': r.facilityId,
              'housekeepingStatus': r.status,
              'changedAt': r.changedAt?.toUtc().toIso8601String(),
              'changedBy': r.changedBy,
              'salesSuspended': r.salesSuspended,
              'occupied': r.guestName != null,
              if (names) 'guestName': ?r.guestName,
              'foodNote': r.foodNote,
              'foodReportedAt': r.foodReportedAt?.toUtc().toIso8601String(),
              'foodReportedBy': r.foodReportedBy,
            },
      ],
    });
  }

  /// Thứ tự kiểm như máy chủ: thân, quyền, khoá, rồi mới tới phòng. Lỗi thì
  /// giao dịch huỷ, khoá không được lưu.
  _Reply _setStatus(QaUser user, int id, QaCall call) {
    final target = call.body['status'];
    if (target == null) {
      return _error(400, 'VALIDATION_FAILED', 'Dữ liệu gửi lên chưa hợp lệ.');
    }
    if (target is! String || !const ['CLEAN', 'DIRTY'].contains(target)) {
      return _error(400, 'BAD_REQUEST', 'Dữ liệu gửi lên chưa hợp lệ.');
    }
    if (!user.permissions.contains(permClean) ||
        (target == 'DIRTY' && !user.permissions.contains(permDirty))) {
      return _forbidden;
    }
    final key = call.key;
    if (key == null || !RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(key)) {
      return _error(
        400,
        'IDEMPOTENCY_KEY_INVALID',
        'Thiếu hoặc sai tiêu đề Idempotency-Key (8 đến 128 ký tự chữ, số, '
            'gạch ngang, gạch dưới).',
      );
    }
    final refusal = refuseWriteOnce;
    refuseWriteOnce = null;
    switch (refusal) {
      case QaRefusal.busy:
        return _Reply(
          503,
          {'code': 'BUSY', 'message': 'Hệ thống đang bận, bấm thử lại.'},
          {'retry-after': '1'},
        );
      case QaRefusal.inProgress:
        return _error(
          409,
          'IN_PROGRESS',
          'Yêu cầu này đang được xử lý, vui lòng chờ giây lát.',
        );
      case QaRefusal.internal:
        return _Reply(500, {
          'code': 'INTERNAL_ERROR',
          'message':
              'Hệ thống gặp lỗi. Hãy thử lại; nếu vẫn lỗi, báo kèm mã tra cứu.',
          'traceId': 'vet-mau-2',
        });
      case null:
        break;
    }
    final slot = (user.username, call.path, key);
    final stored = _idempotency[slot];
    if (stored != null) {
      final (sent, result) = stored;
      return sent == target
          ? _Reply(200, result)
          : _error(
              422,
              'IDEMPOTENCY_KEY_REUSED',
              'Khoá chống trùng này đã được dùng cho một yêu cầu có nội dung '
                  'khác.',
            );
    }
    final room = rooms.where((r) => r.id == id).firstOrNull;
    if (room == null) return _error(404, 'NOT_FOUND', 'Không tìm thấy phòng.');
    final result = {
      'roomId': id,
      'status': target,
      'changed': _setRoom(room, target, user.username),
    };
    _idempotency[slot] = (target, result);
    return _Reply(200, result);
  }

  /// Trả true khi trạng thái đổi thật. CLEAN lên CLEAN vẫn ghi lại giờ dọn.
  bool _setRoom(QaRoom room, String status, String by) {
    final changed = room.status != status;
    if (!changed && status == 'DIRTY') return false;
    room
      ..status = status
      // Giờ thật như app đọc; đồng hồ giả của testWidgets bắt đầu từ 2015
      ..changedAt = DateTime.now()
      ..changedBy = by;
    writes.add((roomId: room.id, status: status, by: by));
    return changed;
  }
}
