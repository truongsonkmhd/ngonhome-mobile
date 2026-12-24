import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/ui/state_widgets.dart';
import 'package:ngonhome_mobile/features/housekeeping/ui/room_board_filter.dart';
import 'package:ngonhome_mobile/core/ui/write_dialog.dart';
import 'package:ngonhome_mobile/features/notifications/data/app_notification.dart';
import 'package:ngonhome_mobile/features/notifications/data/notification_repository.dart';
import 'package:ngonhome_mobile/features/notifications/ui/notifications_controller.dart';
import 'package:ngonhome_mobile/features/notifications/ui/notifications_page.dart';

import '../../core/support/fake_server.dart';
import '../auth/ui/ui_test_support.dart';
import '../checkout_schedule/ui/schedule_test_support.dart';

const _view = 'booking.view';
const _money = 'money.view';
const _clean = 'housekeeping.mark_clean';
const _offline = ApiException.network();

AppNotification notice(
  int id, {
  String type = 'BOOKING_CREATED',
  String? title,
  String message = 'Câu mẫu',
  DateTime? at,
  bool read = false,
  int? facilityId = 1,
  int? orderCode,
  bool owes = false,
  List<NotificationRow> rows = const [],
}) => AppNotification(
  id: id,
  type: type,
  title: title ?? 'Tin $id',
  message: message,
  occurredAt: at ?? DateTime.utc(2026, 12, 23, 2),
  read: read,
  facilityId: facilityId,
  orderCode: orderCode,
  owes: owes,
  rows: rows,
);

/// Kho thông báo giả theo luật máy chủ: mã giảm dần, con trỏ, mốc đã đọc.
class FakeNotifications implements NotificationRepository {
  List<AppNotification> all = [];
  final read = <int>{};
  final lists = <({NotificationFilter filter, int limit, int? before})>[];
  final reads = <({int id, String key})>[];
  final readAlls = <({int upToId, String key})>[];

  /// Chờ hoặc ném lỗi trước khi trả lời. Kết quả đã chốt trước đó.
  FutureOr<void> Function()? onList;
  FutureOr<void> Function()? onSummary;

  /// Chạy sau khi máy chủ đã ghi, như câu trả lời bị mất.
  FutureOr<void> Function()? afterWrite;

  /// Chạy trước khi ghi, như bị từ chối.
  FutureOr<void> Function()? beforeWrite;

  bool isRead(AppNotification n) => n.read || read.contains(n.id);
  int get unread => all.where((n) => !isRead(n)).length;

  @override
  Future<NotificationPage> list(
    NotificationFilter filter, {
    required int limit,
    int? beforeId,
  }) async {
    lists.add((filter: filter, limit: limit, before: beforeId));
    final items = [
      for (final n in all..sort((a, b) => b.id - a.id))
        if (beforeId == null || n.id < beforeId)
          if (filter == NotificationFilter.all || !isRead(n))
            notice(
              n.id,
              type: n.type,
              title: n.title,
              message: n.message,
              at: n.occurredAt,
              read: isRead(n),
              facilityId: n.facilityId,
              orderCode: n.orderCode,
              owes: n.owes,
              rows: n.rows,
            ),
    ].take(limit).toList();
    await onList?.call();
    return NotificationPage(
      items: items,
      nextBeforeId: items.length == limit ? items.last.id : null,
    );
  }

  @override
  Future<NotificationSummary> summary() async {
    final result = NotificationSummary(
      total: all.length,
      unread: UnreadCount(unread),
      action: const UnreadCount(3),
    );
    await onSummary?.call();
    return result;
  }

  @override
  Future<void> markRead(int id, {required String idempotencyKey}) async {
    reads.add((id: id, key: idempotencyKey));
    await beforeWrite?.call();
    read.add(id);
    await afterWrite?.call();
  }

  @override
  Future<UnreadCount> markAllRead({
    required int upToId,
    required String idempotencyKey,
  }) async {
    readAlls.add((upToId: upToId, key: idempotencyKey));
    await beforeWrite?.call();
    read.addAll(all.where((n) => n.id <= upToId).map((n) => n.id));
    final left = UnreadCount(unread);
    await afterWrite?.call();
    return left;
  }
}

void main() {
  late FakeNotifications repo;
  late FakeScheduleRepository schedules;
  late DateTime now;
  late NotificationFilterMemory memory;
  late List<int> orders;
  late List<(RoomChip, int?)> rooms;
  late FakeServer server;

  setUpAll(loadRealFonts);

  setUp(() {
    repo = FakeNotifications();
    schedules = FakeScheduleRepository()
      ..onFacilities = () => [facility(1), facility(2)];
    now = morning;
    memory = NotificationFilterMemory();
    orders = [];
    rooms = [];
  });

  Future<void> open(
    WidgetTester tester, {
    List<String> permissions = const [_view, _money, _clean],
    bool tall = true,
    bool canOpenOrder = true,
    bool canOpenRooms = true,
  }) async {
    if (tall) {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 20000);
      addTearDown(tester.view.reset);
    }
    server = FakeServer();
    server.routes[FakeServer.me] = (_) =>
        jsonResponse({...meJson(), 'permissions': permissions});
    await server.signIn();
    addTearDown(server.session.dispose);
    await tester.pumpWidget(
      testApp(
        NotificationsPage(
          session: server.session,
          repository: repo,
          schedules: schedules,
          memory: memory,
          now: () => now,
          onOpenOrder: canOpenOrder ? (_, code) => orders.add(code) : null,
          onOpenRooms: canOpenRooms ? (c, f) => rooms.add((c, f)) : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Finder chip(String label) => find.byWidgetPredicate(
    (w) => w is ChoiceChip && (w.label as Text).data!.startsWith(label),
  );
  final readAll = find.widgetWithText(OutlinedButton, 'Đánh dấu tất cả đã đọc');
  final dialog = find.byType(AlertDialog);
  final submit = find.descendant(
    of: dialog,
    matching: find.byType(FilledButton),
  );
  Finder dotOf(int id) => find.descendant(
    of: find.byKey(ValueKey(id)),
    matching: find.byIcon(Icons.circle),
  );

  group('Gọi máy chủ:', () {
    late FakeServer server;
    late NotificationRepository http;

    setUp(() async {
      server = FakeServer();
      await server.signIn();
      server.requests.clear();
      http = HttpNotificationRepository(server.api);
    });

    const item = {
      'id': 7,
      'type': 'ORDER_OVERDUE',
      'title': 'Đơn quá giờ',
      'facilityId': 2,
      'orderCode': 900001,
      'roomId': null,
      'roomCode': null,
      'actor': 'system',
      'occurredAt': '2026-12-23T09:15:00+07:00',
      'read': false,
      'guestName': 'Khách Mẫu',
      'guestPhone': '0900000000',
      'amount': null,
      'detail': {'alertKind': 'OVERDUE_WITH_BALANCE'},
      'message': 'Đơn 900001 quá giờ, khách còn nợ',
      'sections': [
        {
          'title': null,
          'rows': [
            {'label': 'Phòng', 'value': '301'},
            {
              'label': 'Giờ trả',
              'value': null,
              'oldValue': '10:00',
              'newValue': '12:00',
              'danger': true,
              'divider': true,
            },
          ],
        },
      ],
    };

    test('N1: danh sách: tham số từng bộ lọc, đọc đủ trường', () async {
      server.routes['/api/notifications'] = (_) => jsonResponse({
        'items': [item],
        'nextBeforeId': 7,
      });
      final page = await http.list(
        NotificationFilter.all,
        limit: 20,
        beforeId: 9,
      );
      expect(server.requests.last.url.queryParametersAll, {
        'limit': ['20'],
        'beforeId': ['9'],
      });
      expect(page.nextBeforeId, 7);
      final n = page.items.single;
      expect(n.occurredAt, DateTime.utc(2026, 12, 23, 2, 15));
      expect((n.id, n.facilityId, n.orderCode, n.owes), (7, 2, 900001, true));
      expect(n.rows.first.value, '301');
      expect(n.rows.last.change, (from: '10:00', to: '12:00'));
      expect((n.rows.last.danger, n.rows.last.divider), (true, true));

      await http.list(NotificationFilter.unread, limit: 20);
      expect(server.requests.last.url.queryParametersAll, {
        'limit': ['20'],
        'unreadOnly': ['true'],
      });
      await http.list(NotificationFilter.action, limit: 20);
      expect(server.requests.last.url.queryParametersAll, {
        'limit': ['20'],
        'unreadOnly': ['true'],
        'type': ['ORDER_OVERDUE', 'ORDER_OVERLAP', 'ROOM_DIRTY_GUEST_SOON'],
      });
    });

    test('N1: thiếu trường tuỳ chọn vẫn đọc được, thiếu trường chính là lỗi, '
        'loại lạ vẫn nhận', () async {
      server.routes['/api/notifications'] = (_) => jsonResponse({
        'items': [
          {
            'id': 1,
            'type': 'LOAI_MOI',
            'title': 'Tin mới',
            'occurredAt': '2026-12-23T02:15:00Z',
            'read': true,
          },
        ],
      });
      final page = await http.list(NotificationFilter.all, limit: 20);
      expect(page.items.single.rows, isEmpty);
      expect(page.nextBeforeId, isNull);
      server.routes['/api/notifications'] = (_) => jsonResponse({
        'items': [
          {...item}..remove('read'),
        ],
      });
      await expectLater(
        http.list(NotificationFilter.all, limit: 20),
        throwsA(isA<ApiException>()),
      );
    });

    test('N1: số đếm', () async {
      server.routes['/api/notifications/summary'] = (_) => jsonResponse({
        'total': 1234,
        'unread': {'count': 100, 'capped': true},
        'action': {'count': 4, 'capped': false},
      });
      final s = await http.summary();
      expect((s.total, s.unread.label, s.action.label), (1234, '99+', '4'));
      expect(const UnreadCount(99).label, '99');
    });

    test('N1: lệnh đã đọc: đúng đường dẫn, khoá, thân', () async {
      server.routes['/api/notifications/7/read'] = (_) =>
          jsonResponse({'id': 7, 'read': true, 'changed': true});
      await http.markRead(7, idempotencyKey: 'khoa-mau-01');
      final one = server.requests.last;
      expect((one.method, one.body), ('POST', ''));
      expect(one.headers['Idempotency-Key'], 'khoa-mau-01');
      server.routes['/api/notifications/read-all'] = (_) => jsonResponse({
        'upToId': 9,
        'unread': {'count': 2, 'capped': false},
      });
      final left = await http.markAllRead(
        upToId: 9,
        idempotencyKey: 'khoa-mau-02',
      );
      expect(left.count, 2);
      expect(server.requests.last.method, 'POST');
      expect(bodyOf(server.requests.last), {'upToId': 9});
      expect(server.requests.last.headers['Idempotency-Key'], 'khoa-mau-02');
    });
  });

  group('Danh sách:', () {
    testWidgets('N2: nhóm theo ngày Việt Nam, giờ tương đối, số ở ô lọc', (
      tester,
    ) async {
      repo.all = [
        notice(6, at: now.subtract(const Duration(seconds: 20))),
        notice(5, at: now.subtract(const Duration(minutes: 59))),
        // 00:30 hôm nay giờ Việt Nam
        notice(4, at: DateTime.utc(2026, 12, 22, 17, 30), read: true),
        // 23:59 hôm qua
        notice(3, at: DateTime.utc(2026, 12, 22, 16, 59)),
        notice(2, at: DateTime.utc(2026, 12, 1, 3)),
      ];
      await open(tester);
      expect(find.text('Hôm nay'), findsOneWidget);
      expect(find.text('Hôm qua'), findsOneWidget);
      expect(find.text('01/12/2026'), findsOneWidget);
      expect(find.text('Vừa xong, Cơ sở Mẫu 1'), findsOneWidget);
      expect(find.text('59 phút trước, Cơ sở Mẫu 1'), findsOneWidget);
      expect(find.text('9 giờ trước, Cơ sở Mẫu 1'), findsOneWidget);
      expect(find.text('23:59, Cơ sở Mẫu 1'), findsOneWidget);
      expect(find.text('Tất cả (5)'), findsOneWidget);
      expect(find.text('Cần xử lý (3)'), findsOneWidget);
      expect(find.text('Chưa đọc (4)'), findsOneWidget);
      expect(find.text('Cập nhật lúc 10:00'), findsOneWidget);
      expect(find.byIcon(Icons.circle), findsNWidgets(4));
      expect(dotOf(4), findsNothing);
    });

    testWidgets('N2: rỗng theo từng bộ lọc, không có nút đánh dấu tất cả', (
      tester,
    ) async {
      await open(tester);
      expect(find.text('Có việc mới sẽ hiện ở đây.'), findsOneWidget);
      expect(readAll, findsNothing);
      await tap(tester, chip('Cần xử lý'));
      expect(find.text('Không có việc cần xử lý.'), findsOneWidget);
      await tap(tester, chip('Chưa đọc'));
      expect(find.text('Bạn đã đọc hết thông báo.'), findsOneWidget);
    });

    testWidgets('N3: Xem thêm nối theo con trỏ, tự tải giữ đủ phần đang xem, '
        'có thông báo mới không trùng', (tester) async {
      repo.all = [for (var i = 1; i <= 130; i++) notice(i)];
      await open(tester);
      final more = find.text('Xem thêm thông báo');
      for (var i = 0; i < 5; i++) {
        await tap(tester, more);
      }
      expect(repo.lists.last.before, 31);
      expect(find.text('Tin 11'), findsOneWidget);
      repo.lists.clear();
      repo.all.add(notice(131));
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(repo.lists.map((l) => (l.limit, l.before)), [
        (100, null),
        (20, 32),
      ]);
      expect(find.text('Tin 131'), findsOneWidget);
      expect(find.text('Tin 12'), findsOneWidget);
      expect(find.byType(TapCard), findsNWidgets(120));
      await tap(tester, more);
      expect(find.text('Tin 1'), findsOneWidget);
      expect(more, findsNothing);
      expect(find.byType(TapCard), findsNWidgets(131));
    });

    testWidgets('N3: Xem thêm lỗi thì báo, bấm lại được; bấm đúp chỉ gọi một '
        'lần', (tester) async {
      repo.all = [for (var i = 1; i <= 30; i++) notice(i)];
      await open(tester);
      repo.onList = () => throw _offline;
      await tap(tester, find.text('Xem thêm thông báo'));
      expect(find.text(_offline.displayMessage), findsOneWidget);
      expect(find.text('Tin 30'), findsOneWidget);
      final gate = Completer<void>();
      repo
        ..onList = (() => gate.future)
        ..lists.clear();
      final button = find.text('Xem thêm thông báo');
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(repo.lists, hasLength(1));
      expect(find.text('Tin 1'), findsOneWidget);
    });

    testWidgets('N3: tới kỳ tự tải lúc đang Xem thêm thì vẫn có thêm dòng', (
      tester,
    ) async {
      repo.all = [for (var i = 1; i <= 60; i++) notice(i)];
      await open(tester);
      final gate = Completer<void>();
      repo.onList = () => gate.future;
      await tester.tap(find.text('Xem thêm thông báo'));
      await tester.pump();
      repo.onList = null;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.byType(TapCard), findsNWidgets(40));
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.byType(TapCard), findsNWidgets(40));
    });

    testWidgets('N4: số đếm treo thì danh sách vẫn hiện', (tester) async {
      repo
        ..all = [notice(1)]
        ..onSummary = () => Completer<void>().future;
      await open(tester);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Tin 1'), findsOneWidget);
    });

    testWidgets('N4: nhớ bộ lọc theo người, thiếu quyền thì về Tất cả', (
      tester,
    ) async {
      memory.save(1, NotificationFilter.action);
      await open(tester, permissions: const [_clean]);
      expect(repo.lists.single.filter, NotificationFilter.all);
      await tap(tester, chip('Chưa đọc'));
      expect(memory.read(1), NotificationFilter.unread);
      expect(memory.read(2), isNull);
    });

    testWidgets('N3: tới mức tối đa thì ngừng và nói rõ', (tester) async {
      repo.all = [for (var i = 1; i <= 400; i++) notice(i)];
      final c = NotificationsController(
        repository: repo,
        facilitiesOf: schedules.facilities,
        reloadPermissions: () async => const {},
        user: userWith(const {_view}),
        memory: memory,
        now: () => now,
      );
      await c.refresh();
      while (c.hasMore) {
        await c.loadMore();
      }
      expect(c.items, hasLength(NotificationsController.max));
      expect(c.reachedMax, isTrue);
      repo.lists.clear();
      await c.refresh();
      expect(repo.lists, hasLength(3));
      expect(c.items, hasLength(NotificationsController.max));
      c.dispose();
    });

    testWidgets('N4: lỗi lần đầu có Thử lại; lỗi lần sau giữ dữ liệu; đếm lỗi '
        'vẫn hiện danh sách', (tester) async {
      repo.onList = () => throw _offline;
      await open(tester);
      expect(find.text(_offline.displayMessage), findsOneWidget);
      repo
        ..onList = null
        ..onSummary = (() => throw _offline)
        ..all = [notice(1)];
      await tap(tester, find.text('Thử lại'));
      expect(find.text('Tin 1'), findsOneWidget);
      expect(find.text('Tất cả'), findsOneWidget);
      repo.onList = () => throw _offline;
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('Tin 1'), findsOneWidget);
      expect(find.byType(StaleBanner), findsOneWidget);
    });

    testWidgets('N4: đổi bộ lọc bỏ danh sách cũ, kết quả muộn bị bỏ', (
      tester,
    ) async {
      repo.all = [notice(1, read: true), notice(2)];
      await open(tester);
      final late = Completer<void>();
      repo.onList = () => late.future;
      await tester.tap(chip('Chưa đọc'));
      await tester.pump();
      expect(find.text('Tin 1'), findsNothing);
      repo.onList = null;
      await tester.tap(chip('Tất cả'));
      await tester.pump();
      await tester.pump();
      late.complete();
      await tester.pumpAndSettle();
      expect(find.text('Tin 1'), findsOneWidget);
    });
  });

  group('Đánh dấu một:', () {
    testWidgets('N5: mở chi tiết thì gửi đúng một lệnh, chờ máy chủ nhận mới '
        'đổi', (tester) async {
      repo.all = [notice(1), notice(2)];
      await open(tester);
      final gate = Completer<void>();
      repo.beforeWrite = () => gate.future;
      final card = find.text('Tin 2');
      await tester.tap(card);
      await tester.tap(card, warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Chi tiết'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Chi tiết'), findsNothing);
      expect(dotOf(2), findsOneWidget);
      // Mở lại khi lệnh trước chưa xong: không gửi thêm
      await tester.tap(card);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      gate.complete();
      await tester.pumpAndSettle();
      expect(repo.reads.single.id, 2);
      expect(repo.reads.single.key, matches(RegExp(r'^[A-Za-z0-9_-]{8,128}$')));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dotOf(2), findsNothing);
      expect(dotOf(1), findsOneWidget);
      expect(find.text('Chưa đọc (1)'), findsOneWidget);
      // Đã đọc rồi thì mở lại không gửi
      await tap(tester, card);
      expect(repo.reads, hasLength(1));
    });

    testWidgets('N6: mất câu trả lời: vẫn là chưa đọc, gửi lại cùng khoá', (
      tester,
    ) async {
      repo
        ..all = [notice(1)]
        ..afterWrite = () => throw _offline;
      await open(tester);
      await tap(tester, find.text('Tin 1'));
      expect(find.textContaining('Chưa đánh dấu đã đọc được.'), findsOneWidget);
      expect(find.text('Câu mẫu'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dotOf(1), findsOneWidget);
      await tap(tester, find.text('Tin 1'));
      repo.afterWrite = null;
      await tap(tester, find.text('Đánh dấu lại'));
      expect(find.textContaining('Chưa đánh dấu đã đọc được.'), findsNothing);
      expect(repo.reads, hasLength(3));
      expect(repo.reads.map((r) => r.key).toSet(), hasLength(1));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(dotOf(1), findsNothing);
    });

    testWidgets('N6: danh sách tải từ trước lệnh ghi về muộn không làm nó '
        'thành chưa đọc', (tester) async {
      repo.all = [notice(1)];
      final c = NotificationsController(
        repository: repo,
        facilitiesOf: schedules.facilities,
        reloadPermissions: () async => const {},
        user: userWith(const {_view}),
        memory: memory,
        now: () => now,
      );
      await c.refresh();
      final item = c.items!.single;
      final gate = Completer<void>();
      repo.onList = () => gate.future;
      unawaited(c.refresh());
      await tester.pump();
      // Lần tải sau lệnh ghi cũng mang trạng thái cũ
      repo.afterWrite = repo.read.clear;
      final reading = c.markRead(item);
      await tester.pump();
      gate.complete();
      expect(await reading, isNull);
      await tester.pump();
      expect(c.loading, isFalse);
      expect(c.items!.single.read, isFalse);
      expect(c.isRead(c.items!.single), isTrue);
      c.dispose();
    });

    testWidgets('N6: đọc ở lọc Chưa đọc: chi tiết còn nguyên, danh sách bớt '
        'dòng', (tester) async {
      repo.all = [notice(1), notice(2)];
      await open(tester);
      await tap(tester, chip('Chưa đọc'));
      await tap(tester, find.text('Tin 2'));
      expect(find.text('Tin 2'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Tin 2'), findsNothing);
      expect(find.text('Tin 1'), findsOneWidget);
    });

    testWidgets('N7: máy chủ báo không còn được xem: bỏ nội dung', (
      tester,
    ) async {
      repo
        ..all = [notice(1, message: 'Nội dung riêng')]
        ..beforeWrite = () {
          repo.all = [];
          throw const ApiException(
            status: 404,
            code: 'NOT_FOUND',
            message: 'Không tìm thấy thông báo.',
          );
        };
      await open(tester);
      await tap(tester, find.text('Tin 1'));
      expect(find.text('Nội dung riêng', skipOffstage: false), findsNothing);
      expect(find.text('Bạn không còn xem được thông báo này'), findsOneWidget);
    });
  });

  group('Đánh dấu tất cả:', () {
    testWidgets('N8: hỏi lại, gửi mốc là thông báo mới nhất lúc mở hộp; cái '
        'đến sau vẫn chưa đọc', (tester) async {
      repo.all = [for (var i = 1; i <= 25; i++) notice(i)];
      await open(tester);
      await tester.tap(readAll);
      await tester.tap(readAll, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      expect(repo.readAlls, isEmpty);
      // Thông báo mới đến và danh sách tự tải trong lúc hộp đang mở
      repo.all.add(notice(26));
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(find.text('Tin 26'), findsOneWidget);
      await tap(tester, submit);
      expect(repo.readAlls.single.upToId, 25);
      expect(dialog, findsNothing);
      expect(dotOf(26), findsOneWidget);
      expect(find.byIcon(Icons.circle), findsOneWidget);
      expect(
        find.text('Đã đánh dấu. Còn 1 thông báo mới hơn chưa đọc'),
        findsOneWidget,
      );
      expect(find.text('Chưa đọc (1)'), findsOneWidget);
      expect(readAll, findsOneWidget);
    });

    testWidgets('N9: mất câu trả lời: hộp ở lại, gửi lại cùng khoá, cùng mốc', (
      tester,
    ) async {
      repo
        ..all = [notice(1), notice(2)]
        ..afterWrite = () => throw _offline;
      await open(tester);
      await tap(tester, readAll);
      await tap(tester, submit);
      expect(find.text(uncertainWriteText), findsOneWidget);
      expect(find.byIcon(Icons.circle), findsNWidgets(2));
      repo.all.add(notice(3));
      repo.afterWrite = null;
      await tap(tester, submit);
      expect(repo.readAlls, hasLength(2));
      expect(repo.readAlls.toSet(), hasLength(1));
      expect(repo.readAlls.first.upToId, 2);
      expect(find.byIcon(Icons.circle), findsOneWidget);
    });

    testWidgets('N9: bấm đúp nút gửi chỉ một lệnh; bỏ dở khi chưa rõ kết quả '
        'thì tải lại', (tester) async {
      repo.all = [notice(1)];
      await open(tester);
      await tap(tester, readAll);
      final gate = Completer<void>();
      repo.afterWrite = () async {
        await gate.future;
        throw _offline;
      };
      await tester.tap(submit);
      await tester.tap(submit);
      await tester.pump();
      gate.complete();
      await tester.pumpAndSettle();
      expect(repo.readAlls, hasLength(1));
      await tap(tester, find.widgetWithText(TextButton, 'Đóng'));
      expect(find.byIcon(Icons.circle), findsNothing);
      expect(readAll, findsNothing);
    });

    testWidgets(
      'N9: Huỷ thì không gửi, không đổi; lọc Cần xử lý không có nút',
      (tester) async {
        repo.all = [notice(1)];
        await open(tester);
        await tap(tester, readAll);
        await tap(tester, find.widgetWithText(TextButton, 'Huỷ'));
        expect(repo.readAlls, isEmpty);
        expect(dotOf(1), findsOneWidget);
        await tap(tester, chip('Cần xử lý'));
        expect(find.text('Tin 1'), findsOneWidget);
        expect(readAll, findsNothing);
      },
    );
  });

  group('Mở màn liên quan:', () {
    for (final (type, code, order, room, expected) in [
      ('BOOKING_CREATED', 900001, true, true, 900001),
      ('ORDER_OVERDUE', 900001, true, true, 900001),
      ('GUEST_CHECKED_OUT', 900001, true, true, 900001),
      ('GUEST_CHECKED_OUT', 900001, false, true, (RoomChip.all, 1)),
      ('CHECKOUT_SOON', 900001, false, true, (RoomChip.all, 1)),
      ('ROOM_STATUS_CHANGED', null, true, true, (RoomChip.all, 1)),
      ('ROOM_DIRTY_GUEST_SOON', 900001, true, true, (RoomChip.dirty, 1)),
      ('ROOM_DIRTY_GUEST_SOON', 900001, true, false, 900001),
      ('ROOM_SOON_DIRTY', null, false, true, (RoomChip.soon, 1)),
      ('ROOM_DIRTY_WAITING', null, false, true, (RoomChip.dirty, 1)),
      ('BOOKING_CREATED', 900001, false, true, null),
      ('BOOKING_CREATED', null, true, true, null),
      ('PRICE_CHANGED', null, true, true, null),
      ('ROOM_CREATED', null, true, true, null),
      ('LOAI_MOI', null, true, true, null),
    ]) {
      testWidgets('N10: $type, mã $code, có màn đơn $order, dọn $room', (
        tester,
      ) async {
        repo.all = [notice(1, type: type, orderCode: code)];
        await open(tester, canOpenOrder: order, canOpenRooms: room);
        await tap(tester, find.text('Tin 1'));
        final button = find.byType(FilledButton);
        if (expected == null) {
          expect(button, findsNothing);
          return;
        }
        await tap(tester, button);
        expect([...orders, ...rooms], [expected]);
      });
    }
  });

  group('Quyền:', () {
    testWidgets('N11: mất quyền dọn khi chi tiết đang mở thì nút Mở Dọn phòng '
        'mất theo', (tester) async {
      repo.all = [notice(1, type: 'ROOM_DIRTY_WAITING')];
      await open(tester);
      await tap(tester, find.text('Tin 1'));
      expect(find.text('Mở Dọn phòng'), findsOneWidget);
      server.routes[FakeServer.me] = (_) => jsonResponse({
        ...meJson(),
        'permissions': [_view, _money],
      });
      await server.session.reloadPermissions();
      await tester.pumpAndSettle();
      expect(find.text('Mở Dọn phòng'), findsNothing);
      expect(find.textContaining('Quyền của bạn vừa thay đổi'), findsOneWidget);
      expect(rooms, isEmpty);
    });

    testWidgets('N11: không có loại nào để xem thì không gọi máy chủ', (
      tester,
    ) async {
      await open(tester, permissions: const [_money, viewShort]);
      expect(find.byType(NotAllowedMessage), findsOneWidget);
      expect(repo.lists, isEmpty);
    });

    testWidgets('N11: thiếu booking.view thì không có ô Cần xử lý', (
      tester,
    ) async {
      repo.all = [notice(1)];
      await open(tester, permissions: const [_clean]);
      expect(find.text('Tin 1'), findsOneWidget);
      expect(chip('Cần xử lý'), findsNothing);
    });

    for (final money in [true, false]) {
      testWidgets('N11: đơn quá giờ còn nợ, xem tiền: $money', (tester) async {
        repo.all = [
          notice(
            1,
            type: 'ORDER_OVERDUE',
            message: 'Đơn 900001 đã quá giờ trả, khách còn nợ',
            owes: true,
          ),
        ];
        await open(tester, permissions: [_view, if (money) _money]);
        void check() {
          expect(
            find.textContaining('còn nợ'),
            money ? findsOneWidget : findsNothing,
          );
          expect(
            find.textContaining('Đơn 900001 đã quá giờ trả'),
            findsOneWidget,
          );
        }

        check();
        expect(
          find.byIcon(Icons.error_outline),
          money ? findsOneWidget : findsNothing,
        );
        await tap(tester, find.text('Tin 1'));
        check();
      });
    }

    test(
      'N11: thiếu quyền xem tiền: đơn còn nợ và đã đủ tiền đọc như nhau',
      () {
        const text = 'Đơn 900001 đã quá giờ trả';
        for (final tail in ['khách còn nợ', 'chưa bấm trả phòng']) {
          final n = notice(1, type: 'ORDER_OVERDUE', message: '$text, $tail');
          expect(n.messageFor(const {_view}), text);
          expect(n.messageFor(const {_view, _money}), '$text, $tail');
        }
      },
    );

    testWidgets('N11: tải lại có chữ mới thì chi tiết đang mở đổi theo', (
      tester,
    ) async {
      repo.all = [notice(1, message: 'Khách Mẫu trả phòng')];
      await open(tester);
      await tap(tester, find.text('Tin 1'));
      repo.all = [notice(1, message: 'Đơn 900001 trả phòng')];
      await tester.pump(const Duration(seconds: 30));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Khách Mẫu', skipOffstage: false),
        findsNothing,
      );
    });
  });

  testWidgets('N14: chi tiết: đủ dòng, đổi cũ sang mới, giờ, cơ sở', (
    tester,
  ) async {
    repo.all = [
      notice(
        1,
        facilityId: 2,
        rows: const [
          NotificationRow(label: 'Phòng', value: '301'),
          NotificationRow(
            label: 'Giờ trả',
            change: (from: '10:00', to: '12:00'),
          ),
          NotificationRow(
            label: 'Còn lại',
            value: '500.000đ',
            danger: true,
            divider: true,
          ),
        ],
      ),
    ];
    await open(tester);
    await tap(tester, find.text('Tin 1'));
    expect(find.text('09:00 23/12/2026, Cơ sở Mẫu 2'), findsOneWidget);
    expect(find.text('301'), findsOneWidget);
    expect(find.text('10:00 đổi thành 12:00'), findsOneWidget);
    expect(find.text('500.000đ'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);
  });

  testWidgets('N15: trình đọc màn hình: thẻ là nút, đọc cả chưa đọc', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    repo.all = [notice(1), notice(2, read: true)];
    await open(tester);
    final data = tester.getSemantics(find.text('Tin 1')).getSemanticsData();
    expect(data.label, allOf(contains('Chưa đọc'), contains('Câu mẫu')));
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('N15: 360 dp, chữ 200%: danh sách, hộp, chi tiết', (
    tester,
  ) async {
    useSmallScreenLargeText(tester);
    repo.all = [
      notice(
        1,
        type: 'ORDER_OVERDUE',
        title: 'Đổi ngày, đổi phòng',
        message: 'Câu mẫu khá dài của máy chủ ' * 5,
        owes: true,
        orderCode: 900001,
        rows: const [
          NotificationRow(
            label: 'Đã thu / tổng',
            value: '1.234.567.890đ / 1.234.567.890đ',
          ),
        ],
      ),
    ];
    await open(tester, tall: false);
    expectNoClippedText(tester);
    await tap(tester, readAll);
    expectNoClippedText(tester);
    await tap(tester, find.widgetWithText(TextButton, 'Huỷ'));
    await tap(tester, find.text('Đổi ngày, đổi phòng'));
    for (var i = 0; i < 6; i++) {
      expectNoClippedText(tester);
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    expect(find.text('Mở đơn'), findsOneWidget);
  });
}
