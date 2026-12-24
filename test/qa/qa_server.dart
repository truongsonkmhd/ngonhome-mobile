// Máy chủ giả của QA, viết theo docs/api/openapi.yaml, AppAuthController,
// AuthService, RefreshTokenService, PasswordChangeRequiredFilter,
// CheckoutScheduleService, HousekeepingService, CleaningTaskService,
// ServiceItemService, IdempotencyService, và phần tìm phòng trống của
// BookingQueryService, PricingService. Không dùng lại đồ giả của các test khác.
// Không dựng: phạm vi cơ sở của người dùng, đơn chưa xếp phòng, báo xong từng
// việc dọn, bảng giá thật (giá là số đặt sẵn ở phòng).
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
const permAllTasks = 'housekeeping.view_all_tasks';
const permGuestName = 'housekeeping.view_guest_name';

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
    this.price,
    this.capacity = 2,
    this.typeActive = true,
    this.parentId,
  });

  /// Phụ thu cho mỗi khách vượt [capacity], để giá đổi theo số khách.
  static const extraGuestPrice = 111000;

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
  String? foodNote;
  DateTime? foodReportedAt;
  String? foodReportedBy;

  /// Giá của lượt ở cho [capacity] khách; null là máy chủ không tự tính được.
  int? price;
  final int capacity;
  final bool typeActive;

  /// Khác null thì đây là giường, còn phòng [parentId] chỉ là chỗ chứa giường.
  final int? parentId;
}

/// Một dòng room_lock.
class QaLock {
  QaLock(this.roomId, this.startsAt, this.endsAt, {this.deleted = false});

  final int roomId;
  final DateTime startsAt;
  final DateTime endsAt;
  bool deleted;
}

/// Một dòng booking_order. Lịch out và việc dọn theo đơn đều suy ra từ đây.
class QaBooking {
  QaBooking(
    this.code,
    this.roomId, {
    required DateTime checkIn,
    required DateTime checkOut,
    this.status = 'NEW',
    DateTime? actualOut,
    this.guestName = 'Khách Mẫu B',
  }) : checkIn = _seconds(checkIn),
       checkOut = _seconds(checkOut),
       actualOut = status == 'COMPLETED'
           ? _seconds(actualOut ?? checkOut)
           : null;

  final int code;
  final int roomId;
  DateTime checkIn;
  DateTime checkOut;

  /// NEW, IN_STAY, COMPLETED, CANCELLED hoặc NO_SHOW.
  String status;
  DateTime? actualOut;
  final String guestName;

  bool get _closed => status == 'CANCELLED' || status == 'NO_SHOW';
}

/// Một dòng cleaning_task.
class QaTask {
  QaTask(
    this.id,
    this.type, {
    this.orderCode,
    this.roomId,
    this.date,
    DateTime? scheduledAt,
    this.status = 'PENDING',
    this.assigneeId,
    this.note,
    this.version = 1,
  }) : assert((orderCode == null) == (roomId != null && scheduledAt != null)),
       assert((type == 'STAYOVER') == (date != null)),
       scheduledAt = scheduledAt == null ? null : _seconds(scheduledAt);

  final int id;

  /// CHECKOUT, ARRIVAL, STAYOVER, OTHER hoặc INSPECT.
  final String type;

  /// Null là việc tạo tay, khi đó phải có [roomId] và [scheduledAt].
  final int? orderCode;
  final int? roomId;

  /// `yyyy-MM-dd`, chỉ Dọn lưu.
  final String? date;

  /// Null là đi theo giờ của đơn.
  DateTime? scheduledAt;
  String status;
  int? assigneeId;
  String? note;
  int version;
}

/// Một dòng của câu TASKS: việc theo đơn, có hoặc chưa có [row], hoặc việc tay.
class _TaskView {
  _TaskView(this.type, this.at, {this.order, this.row, this.stayDate});

  final String type;
  final DateTime at;
  final QaBooking? order;
  final QaTask? row;
  final String? stayDate;

  int get roomId => order?.roomId ?? row!.roomId!;
  String get status => row?.status ?? 'PENDING';
  int get version => row?.version ?? 0;
  int? get assigneeId => row?.assigneeId;
}

/// Một lần bảng phòng thật sự bị ghi.
typedef QaWrite = ({int roomId, String status, String by});

/// Một lần bảng việc dọn thật sự bị ghi, kể cả do báo sạch.
typedef QaTaskWrite = ({
  int? orderCode,
  String type,
  String status,
  int version,
  String by,
});

/// Một lần ghi chú đồ ăn thật sự đổi; note null là xoá.
typedef QaFoodWrite = ({int roomId, String? note, String by});

DateTime _seconds(DateTime t) => DateTime.fromMillisecondsSinceEpoch(
  t.millisecondsSinceEpoch ~/ 1000 * 1000,
  isUtc: true,
);

/// Như Jackson ghi OffsetDateTime đọc từ PostgreSQL.
String qaInstant(DateTime t) =>
    '${t.toUtc().toIso8601String().substring(0, 19)}Z';

/// Ngày Việt Nam của một thời điểm, `yyyy-MM-dd`.
String qaDay(DateTime t) =>
    t.toUtc().add(const Duration(hours: 7)).toIso8601String().substring(0, 10);

/// 00:00 giờ Việt Nam của ngày [day].
DateTime qaDayStart(String day) => DateTime.parse('${day}T00:00:00+07:00');

String _nextDay(String day, [int n = 1]) =>
    qaDay(qaDayStart(day).add(Duration(days: n)));

/// Lý do máy chủ từ chối một lệnh ghi mà chưa ghi gì.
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

  /// Lệnh ghi kế tiếp, lệnh nào cũng vậy, bị từ chối: giao dịch huỷ nên không
  /// ghi gì và khoá không được lưu.
  QaRefusal? refuseWriteOnce;

  /// Đường dẫn đang trả 503.
  final Set<String> down = {};

  /// Đường dẫn trả 200 kèm thân này thay cho dữ liệu thật.
  final Map<String, Object?> replyInstead = {};

  /// Máy chủ lỡ trả thừa dữ liệu khách ở bản SHORT: app vẫn không được hiện.
  bool leakInShort = false;

  /// Máy chủ lỡ trả giá phòng cho người thiếu money.view.
  bool leakPrice = false;

  List<QaLock> locks = [];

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

  /// Đồng hồ của cơ sở dữ liệu; đồng hồ giả của testWidgets bắt đầu từ 2015.
  DateTime Function() wallClock = DateTime.now;

  List<QaBooking> bookings = [];

  /// Chỉ các dòng đã có trong bảng cleaning_task.
  List<QaTask> tasks = [];
  final List<QaTaskWrite> taskWrites = [];
  final List<QaFoodWrite> foodWrites = [];

  /// Bảng idempotency_key: (khoá, người gọi, api) tới (thân, kết quả).
  final _idempotency = <(String, String, String), (String, String)>{};

  List<Map<String, Object?>> serviceItems = [
    serviceItem(1, 'Mì tôm', 'FOOD'),
    serviceItem(2, 'Nước suối', 'DRINK'),
    serviceItem(3, 'Bánh đã ngưng', 'FOOD', active: false),
    serviceItem(4, 'Phụ thu giờ', 'EXTRA_HOUR'),
    serviceItem(5, 'Thêm khách', 'EXTRA_GUEST'),
    serviceItem(6, 'Giặt đồ', 'OTHER'),
  ];

  /// Giá đặc biệt để dò rò rỉ.
  static const itemPrice = 45678;

  static Map<String, Object?> serviceItem(
    int id,
    String name,
    String category, {
    bool active = true,
  }) => {
    'id': id,
    'name': name,
    'category': category,
    'unitPrice': itemPrice,
    'sortOrder': id,
    'active': active,
    'version': 0,
  };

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
    permissions: {permShort, permClean, permDirty, permGuestName},
  );

  // Đồng hồ giả của testWidgets, tiến theo pump.
  DateTime get _now => TestWidgetsFlutterBinding.instance.clock.now();

  Iterable<QaCall> to(String path) => calls.where((c) => c.path == path);
  Iterable<QaCall> get schedules => to('/api/checkout-schedule');
  Iterable<QaCall> get refreshes => to('/api/auth/app/refresh');
  Iterable<QaCall> get logins => to('/api/auth/app/login');
  Iterable<QaCall> get roomLists => to('/api/housekeeping/rooms');
  Iterable<QaCall> get taskLists => to('/api/cleaning-tasks');
  Iterable<QaCall> get searches => to('/api/availability');
  Iterable<QaCall> get puts => calls.where((c) => c.method == 'PUT');

  /// Mọi lệnh ghi nghiệp vụ, không tính đăng nhập và làm mới.
  Iterable<QaCall> get commands =>
      calls.where((c) => c.method == 'PUT' || c.method == 'DELETE');

  QaRoom room(int id) => rooms.singleWhere((r) => r.id == id);

  /// Người khác báo phòng từ máy của họ.
  void markByOther(int roomId, String status) =>
      _setRoom(room(roomId), status, 'nguoi.khac');

  int _others = 0;

  /// [user] gửi một lệnh từ máy của họ: xử lý ngay, không vào [calls].
  (int, Object?) act(
    QaUser user,
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, Object?> body = const {},
  }) {
    final reply = _business(
      user,
      QaCall(method, path, query, null, body, key: 'may-khac-${++_others}'),
    );
    return (reply.status, reply.json);
  }

  QaBooking booking(int code) => bookings.singleWhere((b) => b.code == code);

  QaTask? taskOf(int orderCode, String type, [String? date]) => tasks
      .where(
        (t) => t.orderCode == orderCode && t.type == type && t.date == date,
      )
      .firstOrNull;

  /// Lễ tân nhận phòng cho khách (StayService): phòng phải sạch.
  void checkIn(int code) {
    final order = booking(code);
    if (order.status != 'NEW' || room(order.roomId).status != 'CLEAN') {
      throw StateError('Không nhận phòng được.');
    }
    order.status = 'IN_STAY';
  }

  /// Lễ tân trả phòng cho khách (StayService): phòng sang Bẩn. Dọn trả bắt đầu
  /// trễ, khi phòng đã được báo sạch sau giờ trả, thì về chờ.
  void checkOut(int code) {
    final order = booking(code);
    if (order.status != 'IN_STAY') throw StateError('Không trả phòng được.');
    order
      ..status = 'COMPLETED'
      ..actualOut = _seconds(wallClock());
    final place = room(order.roomId);
    final row = taskOf(code, 'CHECKOUT');
    final changedAt = place.changedAt;
    if (row?.status == 'IN_PROGRESS' &&
        place.status == 'CLEAN' &&
        changedAt != null &&
        !changedAt.isBefore(order.checkOut)) {
      _writeRow(row!, 'PENDING', 'le.tan');
    }
    _setRoom(place, 'DIRTY', 'le.tan');
  }

  /// Lễ tân hoàn tác trả phòng: phòng giữ nguyên trạng thái.
  void undoCheckOut(int code) {
    final order = booking(code);
    if (order.status != 'COMPLETED') throw StateError('Không hoàn tác được.');
    order
      ..status = 'IN_STAY'
      ..actualOut = null;
  }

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
    if (replyInstead.containsKey(call.path)) {
      return _Reply(200, replyInstead[call.path]);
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
    return _business(user, call);
  }

  _Reply _business(QaUser user, QaCall call) {
    switch ('${call.method} ${call.path}') {
      case 'GET /api/facilities':
        return _Reply(200, {'items': facilities});
      case 'GET /api/checkout-schedule':
        return _schedule(user, call);
      case 'GET /api/housekeeping/rooms':
        return _rooms(user, call);
      case 'GET /api/cleaning-tasks':
        return _taskList(user, call);
      case 'GET /api/availability':
        return _availability(user, call);
      case 'GET /api/service-items':
        return _Reply(200, {'items': serviceItems});
    }
    int? idIn(String pattern) {
      final match = RegExp('^$pattern\$').firstMatch(call.path);
      return match == null ? null : int.parse(match[1]!);
    }

    final status = idIn(r'/api/rooms/(\d+)/housekeeping-status');
    final food = idIn(r'/api/rooms/(\d+)/food-note');
    final order = idIn(r'/api/orders/(\d+)/cleaning-task');
    final task = idIn(r'/api/cleaning-tasks/(\d+)');
    return switch (call.method) {
      'PUT' when status != null => _setStatus(user, status, call),
      'PUT' when food != null => _reportFood(user, food, call),
      'DELETE' when food != null => _clearFood(user, food, call),
      'PUT' when order != null => _updateOrderTask(user, order, call),
      'PUT' when task != null => _updateTask(user, task, call),
      _ => _error(404, 'NOT_FOUND', 'Không tìm thấy.'),
    };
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
      for (final o in [...orders(date), ..._outsOf(date)])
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

  /// Chưa tính khách sau vào lúc mấy giờ: màn Dọn phòng không dùng.
  List<QaOrder> _outsOf(String date) => [
    for (final b in bookings)
      if (!b._closed && qaDay(b.checkOut) == date)
        QaOrder(
          checkOutAt: qaInstant(b.checkOut),
          roomCode: room(b.roomId).code,
          facilityId: room(b.roomId).facilityId,
          orderCode: b.code,
          guestName: b.guestName,
          status: b.status == 'COMPLETED'
              ? 'CHECKED_OUT'
              : b.checkOut.isBefore(wallClock())
              ? 'OVERDUE'
              : 'PENDING',
        ),
  ]..sort((a, b) => a.checkOutAt.compareTo(b.checkOutAt));

  _Reply get _forbidden =>
      _error(403, 'FORBIDDEN', 'Bạn không có quyền thực hiện thao tác này.');

  /// Tên khách đang ở, theo CURRENT_STAY.
  String? _staying(int roomId) {
    final now = wallClock();
    return bookings
        .where(
          (b) =>
              b.roomId == roomId &&
              (b.status == 'IN_STAY' &&
                      b.checkOut.isAfter(
                        now.subtract(const Duration(hours: 12)),
                      ) ||
                  b.status == 'NEW' &&
                      !b.checkIn.isAfter(now) &&
                      b.checkOut.isAfter(now)),
        )
        .firstOrNull
        ?.guestName;
  }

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
              'occupied': r.guestName != null || _staying(r.id) != null,
              if (names) 'guestName': ?(r.guestName ?? _staying(r.id)),
              'foodNote': r.foodNote,
              'foodReportedAt': r.foodReportedAt?.toUtc().toIso8601String(),
              'foodReportedBy': r.foodReportedBy,
            },
      ],
    });
  }

  // ----------------------------------------------------------- Tìm phòng

  /// Đệm dọn mặc định, cả ở đơn đã có lẫn ở khoảng đang tìm.
  static const buffer = Duration(minutes: 30);

  /// Quyền kiểm trước tham số, như RequirePreAuthorizeInterceptor.
  _Reply _availability(QaUser user, QaCall call) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    final facility = call.query['facilityId'] ?? '';
    final guestText = call.query['guestCount'] ?? '';
    final facilityId = int.tryParse(facility);
    final guestCount = int.tryParse(guestText);
    if ((facility.isNotEmpty && facilityId == null) ||
        (guestText.isNotEmpty && guestCount == null)) {
      return _badRequest;
    }
    _Reply bad(String message) => _error(400, 'VALIDATION_FAILED', message);
    final times = <DateTime?>[];
    for (final field in const ['checkInAt', 'checkOutAt']) {
      final raw = (call.query[field] ?? '').trim();
      final time = _parseTime(raw);
      if (raw.isNotEmpty && time == null) {
        return bad(
          '$field không đúng định dạng thời điểm, '
          'ví dụ 2027-03-05T14:00:00+07:00.',
        );
      }
      times.add(time);
    }
    final [from, to] = times;
    if (from == null || to == null) {
      return bad(
        'Nhập giờ nhận và giờ trả (có múi giờ, '
        'ví dụ 2027-03-05T14:00:00+07:00).',
      );
    }
    if (!to.isAfter(from)) return bad('Giờ trả phải sau giờ nhận.');
    if (to.difference(from).inDays > 31) {
      return bad('Khoảng thời gian tối đa 31 ngày.');
    }
    final guests = guestCount ?? 2;
    if (guests < 1 || guests > 50) return bad('Số người từ 1 đến 50.');

    // Hai khoảng nửa mở [đầu, cuối) có chồng nhau không
    bool overlaps(DateTime start, DateTime end) =>
        start.isBefore(to.add(buffer)) && from.isBefore(end);
    bool free(QaRoom r) =>
        r.typeActive &&
        !r.salesSuspended &&
        !rooms.any((bed) => bed.parentId == r.id) &&
        !bookings.any(
          (b) =>
              b.roomId == r.id &&
              !b._closed &&
              overlaps(b.checkIn, b.checkOut.add(buffer)),
        ) &&
        !locks.any(
          (l) =>
              l.roomId == r.id && !l.deleted && overlaps(l.startsAt, l.endsAt),
        );
    final money = leakPrice || user.permissions.contains(permMoney);
    int? quote(QaRoom r) {
      final price = r.price;
      if (!money || price == null) return null;
      final extra = guests > r.capacity ? guests - r.capacity : 0;
      return price + extra * QaRoom.extraGuestPrice;
    }

    final places =
        [
          for (final f in facilities)
            if (f['active'] == true &&
                (facilityId == null || f['id'] == facilityId))
              f,
        ]..sort((a, b) {
          final by = (a['sortOrder']! as int).compareTo(b['sortOrder']! as int);
          return by != 0 ? by : (a['id']! as int).compareTo(b['id']! as int);
        });
    return _Reply(200, {
      'checkInAt': qaInstant(from),
      'checkOutAt': qaInstant(to),
      'rooms': [
        for (final f in places)
          for (final r in rooms)
            if (r.facilityId == f['id'] && free(r))
              <String, Object?>{
                'roomId': r.id,
                'roomCode': r.code,
                'facilityId': r.facilityId,
                'facilityName': f['name'],
                'roomTypeName': 'Loại mẫu',
                'standardCapacity': r.capacity,
                'housekeepingStatus': r.status,
                // Không có NON_NULL: thiếu giá thì vẫn có trường, bằng null
                'quotedPrice': quote(r),
              },
      ],
    });
  }

  /// PricingService.parseTime; không có múi giờ thì hiểu là giờ Việt Nam.
  static DateTime? _parseTime(String raw) {
    final match = RegExp(
      r'^(\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d(?:\.\d{1,9})?)?)'
      r'(Z|[+ ]\d\d(?::?\d\d)?|-\d\d:\d\d)?$',
    ).firstMatch(raw);
    if (match == null) return null;
    final zone = (match[2] ?? '+07:00').replaceFirst(' ', '+');
    return DateTime.tryParse('${match[1]}$zone')?.toUtc();
  }

  _Reply _invalid(String message) => _error(422, 'INVALID', message);

  _Reply get _badRequest =>
      _error(400, 'BAD_REQUEST', 'Dữ liệu gửi lên chưa hợp lệ.');

  _Reply get _badBody =>
      _error(400, 'VALIDATION_FAILED', 'Dữ liệu gửi lên chưa hợp lệ.');

  _Reply get _noRoom => _error(404, 'NOT_FOUND', 'Không tìm thấy phòng.');

  /// IdempotencyService.runOnce. [api] và [payload] là đúng chuỗi từng service
  /// truyền vào; so nguyên chuỗi thay cho băm. Lỗi thì giao dịch huỷ, khoá không
  /// được lưu.
  _Reply _runOnce(
    QaUser user,
    QaCall call,
    String api,
    Object payload,
    _Reply Function() action,
  ) {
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
    final slot = (key, user.username, api);
    final sent = jsonEncode(payload);
    if (_idempotency[slot] case (final before, final result)) {
      return before == sent
          ? _Reply(200, jsonDecode(result))
          : _error(
              422,
              'IDEMPOTENCY_KEY_REUSED',
              'Khoá chống trùng này đã được dùng cho một yêu cầu có nội dung '
                  'khác.',
            );
    }
    final reply = action();
    if (reply.status == 200) {
      _idempotency[slot] = (sent, jsonEncode(reply.json));
    }
    return reply;
  }

  /// Thứ tự kiểm như máy chủ: thân, quyền, khoá, rồi mới tới phòng.
  _Reply _setStatus(QaUser user, int id, QaCall call) {
    final target = call.body['status'];
    if (target == null) return _badBody;
    if (target is! String || !const ['CLEAN', 'DIRTY'].contains(target)) {
      return _badRequest;
    }
    if (!user.permissions.contains(permClean) ||
        (target == 'DIRTY' && !user.permissions.contains(permDirty))) {
      return _forbidden;
    }
    return _runOnce(
      user,
      call,
      'PUT /api/rooms/$id/housekeeping-status',
      {'status': target},
      () {
        final room = rooms.where((r) => r.id == id).firstOrNull;
        if (room == null) return _noRoom;
        return _Reply(200, {
          'roomId': id,
          'status': target,
          'changed': _setRoom(room, target, user.username),
        });
      },
    );
  }

  /// Trả true khi trạng thái đổi thật. CLEAN lên CLEAN vẫn ghi lại giờ dọn và
  /// đóng việc dọn.
  bool _setRoom(QaRoom room, String status, String by) {
    final changed = room.status != status;
    if (!changed && status == 'DIRTY') return false;
    room
      ..status = status
      ..changedAt = wallClock()
      ..changedBy = by;
    writes.add((roomId: room.id, status: status, by: by));
    if (status == 'CLEAN') _closeTasks(room.id, by);
    return changed;
  }

  // ---------------------------------------------------------------- Đồ ăn

  _Reply _reportFood(QaUser user, int id, QaCall call) {
    final raw = call.body['note'];
    if (raw != null && raw is! String) return _badRequest;
    if (raw is! String || raw.trim().isEmpty || raw.length > 300) {
      return _badBody;
    }
    if (!user.permissions.contains(permClean)) return _forbidden;
    // \s của Java chỉ gồm khoảng trắng ASCII
    final note = raw.trim().replaceAll(RegExp(r'[ \t\n\x0B\f\r]+'), ' ');
    return _runOnce(
      user,
      call,
      'PUT /api/rooms/$id/food-note',
      {'note': note},
      () {
        final room = rooms.where((r) => r.id == id).firstOrNull;
        if (room == null) return _noRoom;
        final changed = room.foodNote != note;
        if (changed) _setFood(room, note, user.username);
        return _Reply(200, {
          'roomId': id,
          'foodNote': note,
          'changed': changed,
        });
      },
    );
  }

  _Reply _clearFood(QaUser user, int id, QaCall call) {
    if (!user.permissions.contains(permClean)) return _forbidden;
    return _runOnce(
      user,
      call,
      'DELETE /api/rooms/$id/food-note',
      const {},
      () {
        final room = rooms.where((r) => r.id == id).firstOrNull;
        if (room == null) return _noRoom;
        final changed = room.foodNote != null;
        if (changed) _setFood(room, null, user.username);
        return _Reply(200, {
          'roomId': id,
          'foodNote': null,
          'changed': changed,
        });
      },
    );
  }

  void _setFood(QaRoom room, String? note, String by) {
    room
      ..foodNote = note
      ..foodReportedAt = note == null ? null : wallClock()
      ..foodReportedBy = note == null ? null : by;
    foodWrites.add((roomId: room.id, note: note, by: by));
  }

  // ------------------------------------------------------------- Việc dọn

  /// Câu TASKS khi không lọc thời gian: mọi việc theo đơn và việc tạo tay.
  List<_TaskView> _allTasks() {
    final views = <_TaskView>[];
    for (final o in bookings.where((o) => !o._closed)) {
      void add(String type, DateTime at, [String? date]) {
        final row = taskOf(o.code, type, date);
        views.add(
          _TaskView(
            type,
            row?.scheduledAt ?? at,
            order: o,
            row: row,
            stayDate: date,
          ),
        );
      }

      add('CHECKOUT', o.checkOut);
      if (o.status == 'NEW' || taskOf(o.code, 'ARRIVAL') != null) {
        add('ARRIVAL', o.checkIn);
      }
      final last = qaDay(o.checkOut);
      for (
        var day = _nextDay(qaDay(o.checkIn));
        day.compareTo(last) < 0;
        day = _nextDay(day)
      ) {
        if (o.status != 'COMPLETED' ||
            taskOf(o.code, 'STAYOVER', day) != null) {
          add('STAYOVER', _stayoverAt(day), day);
        }
      }
    }
    return [
      ...views,
      for (final t in tasks)
        if (t.orderCode == null) _TaskView(t.type, t.scheduledAt!, row: t),
    ];
  }

  static DateTime _stayoverAt(String day) =>
      qaDayStart(day).add(const Duration(hours: 10));

  Map<String, Object?> _taskJson(QaUser user, _TaskView t) {
    final r = room(t.roomId);
    final o = t.order;
    final names =
        user.permissions.contains(permBooking) ||
        user.permissions.contains(permGuestName);
    final stayDate = t.stayDate;
    return {
      'taskId': t.row?.id,
      'orderCode': o?.code,
      'roomId': r.id,
      'roomCode': r.code,
      'facilityId': r.facilityId,
      'roomTypeId': 1,
      'roomTypeName': 'Loại mẫu',
      'type': t.type,
      'taskDate': stayDate ?? qaDay(t.at),
      'scheduledAt': qaInstant(t.at),
      'status': t.status,
      'assigneeId': t.assigneeId,
      'assigneeName': users
          .where((u) => u.id == t.assigneeId)
          .firstOrNull
          ?.displayName,
      'note': t.row?.note,
      'version': t.version,
      'roomStatus': r.status,
      // NON_NULL: trường rỗng bị bỏ hẳn khỏi JSON
      if (o != null) ...{
        if (names) 'guestName': o.guestName,
        'orderStatus': o.status,
        'checkInAt': qaInstant(o.checkIn),
        'checkOutAt': qaInstant(o.checkOut),
        if (stayDate != null)
          'stayDay':
              qaDayStart(stayDate)
                  .difference(qaDayStart(qaDay(o.checkIn)))
                  .inDays +
              1,
      },
    };
  }

  _Reply _taskList(QaUser user, QaCall call) {
    final from = call.query['from'] ?? '';
    final to = call.query['to'] ?? '';
    final date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    final facility = call.query['facilityId'];
    final facilityId = int.tryParse(facility ?? '');
    if (!date.hasMatch(from) ||
        !date.hasMatch(to) ||
        (facility != null && (facilityId == null || facilityId < 1))) {
      return _badRequest;
    }
    if (call.query.keys.any((k) => k == 'assignee' || k == 'type')) {
      throw UnimplementedError('QaServer chưa lọc theo người làm, loại dọn.');
    }
    if (!user.permissions.contains(permShort)) return _forbidden;
    if (to.compareTo(from) < 0 || to.compareTo(_nextDay(from, 30)) > 0) {
      return _invalid('Khoảng ngày không hợp lệ (tối đa 31 ngày).');
    }
    final start = qaDayStart(from);
    final end = qaDayStart(_nextDay(to));
    final seesAll = user.permissions.contains(permAllTasks);
    final items =
        [
          for (final t in _allTasks())
            if (!t.at.isBefore(start) &&
                t.at.isBefore(end) &&
                (seesAll || t.assigneeId == null || t.assigneeId == user.id) &&
                (facilityId == null || room(t.roomId).facilityId == facilityId))
              t,
        ]..sort((a, b) {
          int order(_TaskView t) => t.order?.code ?? 1 << 40;
          final by = [
            a.at.compareTo(b.at),
            room(a.roomId).code.compareTo(room(b.roomId).code),
            order(a).compareTo(order(b)),
            a.type.compareTo(b.type),
          ];
          return by.firstWhere((c) => c != 0, orElse: () => 0);
        });
    return _Reply(200, {
      'items': [for (final t in items) _taskJson(user, t)],
    });
  }

  /// Đọc thân TaskUpdate; null khi đã trả lỗi qua [fail].
  ({int version, DateTime at, String status, int? assignee, String? note})?
  _taskBody(QaCall call, void Function(_Reply reply) fail) {
    final body = call.body;
    final at = body['scheduledAt'];
    final instant = at is String ? DateTime.tryParse(at) : null;
    final version = body['version'];
    final status = body['status'];
    final assignee = body['assigneeId'];
    final note = body['note'];
    if ((at != null && (instant == null || !instant.isUtc)) ||
        (version != null && version is! int) ||
        (assignee != null && assignee is! int) ||
        (note != null && note is! String) ||
        !const [
          null,
          'PENDING',
          'IN_PROGRESS',
          'DONE',
          'CANCELLED',
        ].contains(status)) {
      fail(_badRequest);
      return null;
    }
    if (version == null ||
        instant == null ||
        status == null ||
        (note is String && note.length > 500)) {
      fail(_badBody);
      return null;
    }
    return (
      version: version as int,
      at: _seconds(instant),
      status: status as String,
      assignee: assignee as int?,
      note: note as String?,
    );
  }

  _Reply _updateOrderTask(QaUser user, int code, QaCall call) {
    final type = call.query['type'] ?? 'CHECKOUT';
    final date = call.query['date'];
    if (!const [
          'CHECKOUT',
          'ARRIVAL',
          'STAYOVER',
          'OTHER',
          'INSPECT',
        ].contains(type) ||
        (date != null && !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date))) {
      return _badRequest;
    }
    return _writeTask(
      user,
      call,
      'PUT /api/orders/$code/cleaning-task?type=$type&date=$date',
      (req) => _saveOrderTask(user, code, type, date, req),
    );
  }

  _Reply _updateTask(QaUser user, int id, QaCall call) =>
      _writeTask(user, call, 'PUT /api/cleaning-tasks/$id', (req) {
        final before = _allTasks().where((t) => t.row?.id == id).firstOrNull;
        if (before == null) {
          return _error(404, 'NOT_FOUND', 'Không tìm thấy việc dọn.');
        }
        final order = before.order;
        if (order != null) {
          return _saveOrderTask(
            user,
            order.code,
            before.type,
            before.stayDate,
            req,
          );
        }
        final refused = _scope(user, before, req.assignee);
        if (refused != null) return refused;
        if (before.version != req.version) return _stale;
        final row = before.row!..scheduledAt = req.at;
        return _applyTask(user, row, req);
      });

  _Reply _writeTask(
    QaUser user,
    QaCall call,
    String api,
    _Reply Function(
      ({int version, DateTime at, String status, int? assignee, String? note})
      req,
    )
    save,
  ) {
    late _Reply failure;
    final req = _taskBody(call, (reply) => failure = reply);
    if (req == null) return failure;
    if (!user.permissions.contains(permClean)) return _forbidden;
    // Thân đã đọc rồi ghi lại nên cách viết giờ, thứ tự ô không ảnh hưởng
    final payload = {
      'version': req.version,
      'scheduledAt': qaInstant(req.at),
      'status': req.status,
      'assigneeId': req.assignee,
      'note': req.note,
    };
    return _runOnce(user, call, api, payload, () => save(req));
  }

  _Reply get _stale => _error(
    409,
    'STALE_VERSION',
    'Việc dọn này vừa được người khác sửa. Tải lại rồi làm tiếp.',
  );

  /// requireScope rồi requireStaff; null là được sửa.
  _Reply? _scope(QaUser user, _TaskView before, int? assignee) {
    if (!user.permissions.contains(permAllTasks)) {
      final message = before.assigneeId != null && before.assigneeId != user.id
          ? 'Việc này đã giao cho người khác.'
          : assignee != null && assignee != user.id
          ? 'Bạn chỉ nhận việc cho chính mình.'
          : null;
      if (message != null) {
        return _error(403, 'CLEANING_TASK_NOT_YOURS', message);
      }
    }
    final staff = users.any(
      (u) => u.id == assignee && u.permissions.contains(permClean),
    );
    return assignee == null || staff
        ? null
        : _invalid('Nhân viên được chọn không nhận việc dọn được.');
  }

  _Reply _saveOrderTask(
    QaUser user,
    int code,
    String type,
    String? date,
    ({int version, DateTime at, String status, int? assignee, String? note})
    req,
  ) {
    if (type == 'OTHER' || type == 'INSPECT') {
      return _invalid('Loại dọn này không đi theo đơn.');
    }
    if (type == 'STAYOVER' && date == null) {
      return _invalid('Thiếu ngày của việc dọn lưu.');
    }
    final taskDate = type == 'STAYOVER' ? date : null;
    final o = bookings.where((b) => b.code == code).firstOrNull;
    if (o == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
    }
    if (o._closed) {
      final why = o.status == 'NO_SHOW' ? 'khách không đến' : 'đã huỷ';
      return _error(
        409,
        'CLEANING_TASK_ORDER_CANCELLED',
        'Đơn $code $why, không còn việc dọn.',
      );
    }
    if (taskDate != null &&
        (taskDate.compareTo(qaDay(o.checkIn)) <= 0 ||
            taskDate.compareTo(qaDay(o.checkOut)) >= 0)) {
      return _invalid(
        'Ngày dọn lưu phải nằm giữa ngày nhận và ngày trả phòng.',
      );
    }
    final before = _allTasks()
        .where(
          (t) =>
              t.order?.code == code && t.type == type && t.stayDate == taskDate,
        )
        .firstOrNull;
    if (before == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy việc dọn của đơn $code.');
    }
    final refused = _scope(user, before, req.assignee);
    if (refused != null) return refused;
    if (before.version != req.version) return _stale;
    final usual = switch (type) {
      'CHECKOUT' => o.checkOut,
      'ARRIVAL' => o.checkIn,
      _ => _stayoverAt(taskDate!),
    };
    var row = before.row;
    if (row == null) {
      row = QaTask(
        _nextTaskId(),
        type,
        orderCode: code,
        date: taskDate,
        version: 0,
      );
      tasks.add(row);
    }
    // Đúng giờ của đơn thì lưu trống để việc đi theo đơn
    row.scheduledAt = req.at.isAtSameMomentAs(usual) ? null : req.at;
    return _applyTask(user, row, req);
  }

  int _nextTaskId() =>
      tasks.fold(7000, (max, t) => t.id > max ? t.id : max) + 1;

  /// Thay cả bộ: ô nào không gửi thì thành trống.
  _Reply _applyTask(
    QaUser user,
    QaTask row,
    ({int version, DateTime at, String status, int? assignee, String? note})
    req,
  ) {
    if (req.status == 'DONE' || row.status == 'DONE') {
      throw UnimplementedError('QaServer chưa dựng báo xong từng việc dọn.');
    }
    final note = req.note?.trim() ?? '';
    row
      ..assigneeId = req.assignee
      ..note = note.isEmpty ? null : note;
    _writeRow(row, req.status, user.username);
    return _Reply(
      200,
      _taskJson(user, _allTasks().singleWhere((t) => t.row == row)),
    );
  }

  void _writeRow(QaTask row, String status, String by) {
    row
      ..status = status
      ..version += 1;
    taskWrites.add((
      orderCode: row.orderCode,
      type: row.type,
      status: status,
      version: row.version,
      by: by,
    ));
  }

  /// closeCleaningTask: đóng Dọn trả của mọi đơn đã trả (chỉ đơn trả gần nhất
  /// được tạo dòng mới, không lọc ngày), Dọn nhận hôm nay của đơn chưa nhận
  /// phòng, Phát sinh và Kiểm tra hôm nay. Dọn trả đang làm của đơn chưa trả
  /// phòng thì về chờ.
  void _closeTasks(int roomId, String by) {
    final today = qaDay(wallClock());
    void close(int code, String type) {
      var row = taskOf(code, type);
      if (row == null) {
        row = QaTask(_nextTaskId(), type, orderCode: code, version: 0);
        tasks.add(row);
      }
      if (_isOpen(row)) _writeRow(row, 'DONE', by);
    }

    final here = bookings.where((b) => b.roomId == roomId).toList();
    final out = here.where((b) => b.status == 'COMPLETED').toList()
      ..sort((a, b) => b.actualOut!.compareTo(a.actualOut!));
    if (out.isNotEmpty) close(out.first.code, 'CHECKOUT');
    for (final b in here) {
      final row = taskOf(b.code, 'CHECKOUT');
      if (row == null) continue;
      if (b.status == 'COMPLETED' && _isOpen(row)) {
        _writeRow(row, 'DONE', by);
      } else if ((b.status == 'NEW' || b.status == 'IN_STAY') &&
          row.status == 'IN_PROGRESS') {
        _writeRow(row, 'PENDING', by);
      }
    }
    for (final b in here) {
      if (b.status == 'NEW' && qaDay(b.checkIn) == today) {
        close(b.code, 'ARRIVAL');
      }
    }
    for (final t in tasks.toList()) {
      if (t.roomId == roomId &&
          const ['OTHER', 'INSPECT'].contains(t.type) &&
          _isOpen(t) &&
          qaDay(t.scheduledAt!) == today) {
        _writeRow(t, 'DONE', by);
      }
    }
  }

  static bool _isOpen(QaTask t) =>
      t.status == 'PENDING' || t.status == 'IN_PROGRESS';
}
