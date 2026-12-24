import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/core/paged_controller.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';
import 'package:ngonhome_mobile/features/orders/ui/orders_controller.dart';

import '../checkout_schedule/ui/schedule_test_support.dart';
import 'order_test_support.dart';

const _down = ApiException(code: 'INTERNAL_ERROR', status: 503, message: 'Bận');
const _forbidden = ApiException(
  code: 'FORBIDDEN',
  status: 403,
  message: 'Không có quyền',
);

void main() {
  late FakeOrderRepository repo;
  late OrderFilterMemory memory;
  late List<Facility> facilities;

  OrdersController create({int userId = 1}) {
    final c = OrdersController(
      repository: repo,
      fetchFacilities: () async => facilities,
      user: userWith({'booking.view', 'money.view'}, id: userId),
      memory: memory,
      now: () => morning,
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<OrdersController> loaded(int count) async {
    repo = FakeOrderRepository(count);
    final c = create();
    c.loadNow();
    await pumpEventQueue();
    return c;
  }

  List<int> codesOf(OrdersController c) => [for (final o in c.items!) o.code];

  setUp(() {
    repo = FakeOrderRepository();
    memory = OrderFilterMemory();
    facilities = [facility(1), facility(2)];
  });

  test('D8: trang kế luôn gồm dòng cuối đang có, thêm ít nhất một phần, không '
      'quá giới hạn máy chủ', () {
    for (var loaded = 1; loaded <= 5000; loaded++) {
      final (:page, :size) = nextPage(loaded);
      final offset = page * size;
      expect(size, inInclusiveRange(20, 100), reason: '$loaded');
      expect(offset, lessThan(loaded), reason: '$loaded');
      expect(
        offset + size,
        greaterThanOrEqualTo(loaded + 20),
        reason: '$loaded',
      );
    }
  });

  test('D8: tải hết bằng Xem thêm: đủ, đúng thứ tự, không trùng', () async {
    final c = await loaded(273);
    expect(c.items, hasLength(20));
    while (c.hasMore) {
      final before = c.items!.length;
      await c.loadMore();
      expect(c.items!.length, greaterThan(before));
    }
    expect(codesOf(c), repo.codes);
    expect(c.changedWhilePaging, isFalse);
  });

  for (final (name, change) in [
    ('đơn mới chen vào đầu', (List<int> l) => [999, ...l]),
    ('đơn bị rút khỏi đầu', (List<int> l) => l.sublist(1)),
    ('dòng cuối đang có biến mất', (List<int> l) => [...l]..removeAt(19)),
    ('danh sách ngắn hẳn lại', (List<int> l) => l.sublist(0, 5)),
    (
      'đơn đã hiện chuyển xuống dưới',
      (List<int> l) => [...l]
        ..removeAt(3)
        ..insert(25, 4),
    ),
  ]) {
    test('D9: $name giữa hai lần tải: tải lại từ đầu và báo', () async {
      final c = await loaded(60);
      repo.codes = change(repo.codes);
      await c.loadMore();
      expect(c.changedWhilePaging, isTrue);
      expect(codesOf(c), repo.codes.take(codesOf(c).length));
      expect(c.total, repo.codes.length);
      while (c.hasMore) {
        await c.loadMore();
      }
      expect(codesOf(c), repo.codes);
    });
  }

  test('D9: tải lại từ đầu mà lỗi thì không báo là đã tải lại', () async {
    final c = await loaded(60);
    repo.codes = [999, ...repo.codes];
    var calls = 0;
    repo.beforeList = (_) {
      if (++calls == 2) throw _down;
    };
    await c.loadMore();
    expect(c.changedWhilePaging, isFalse);
    expect(c.staleSince, isNotNull);
  });

  test('D10: Xem thêm lỗi thì giữ danh sách, thử lại được', () async {
    final c = await loaded(60);
    repo.beforeList = (_) => throw _down;
    await c.loadMore();
    expect(c.moreError, contains('Bận'));
    expect(c.items, hasLength(20));
    expect(c.loadingMore, isFalse);
    repo.beforeList = null;
    await c.loadMore();
    expect(c.moreError, isNull);
    expect(c.items!.length, greaterThan(20));
  });

  test('D10: Xem thêm bị 403 thì bỏ hết dữ liệu khách', () async {
    final c = await loaded(60);
    repo.beforeList = (_) => throw _forbidden;
    await c.loadMore();
    expect(c.items, isNull);
    expect(c.total, 0);
    expect(c.error, contains('Không có quyền'));
  });

  test(
    'D10: Xem thêm bị 403 rồi tải lại mất mạng: không giữ dữ liệu',
    () async {
      final c = await loaded(60);
      var calls = 0;
      repo.beforeList = (_) => throw calls++ == 0 ? _forbidden : _down;
      final done = c.loadMore();
      await done;
      expect(calls, 2);
      expect(c.items, isNull);
      expect(c.staleSince, isNull);
    },
  );

  test('D10: bấm Xem thêm hai lần chỉ gọi một lần', () async {
    final c = await loaded(60);
    repo.lists.clear();
    await Future.wait([c.loadMore(), c.loadMore()]);
    expect(repo.lists, hasLength(1));
  });

  test('D11: đổi bộ lọc khi đang Xem thêm: phần về muộn bị bỏ', () async {
    final c = await loaded(60);
    final gate = Completer<void>();
    repo.beforeList = (q) => q.status == null ? gate.future : null;
    final more = c.loadMore();
    c.setFilter(c.filter.copyWith(status: () => OrderStatus.isNew));
    expect(c.items, isNull);
    await pumpEventQueue();
    gate.complete();
    await more;
    expect(c.items, hasLength(20));
    expect(c.loadingMore, isFalse);
    await c.loadMore();
    expect(repo.lists.last.query.status, OrderStatus.isNew);
  });

  test(
    'D11: hai từ khoá liên tiếp: chỉ hiện kết quả của từ khoá sau',
    () async {
      final c = await loaded(3);
      final gates = {'cũ': Completer<void>(), 'mới': Completer<void>()};
      repo.beforeList = (q) => gates[q.keyword]?.future;
      c.setFilter(c.filter.copyWith(keyword: 'cũ'));
      c.setFilter(c.filter.copyWith(keyword: 'mới'));
      repo.codes = [7];
      gates['mới']!.complete();
      await pumpEventQueue();
      expect(codesOf(c), [7]);
      repo.codes = [8];
      gates['cũ']!.complete();
      await pumpEventQueue();
      expect(codesOf(c), [7]);
    },
  );

  test(
    'D12: tải lại giữ đủ số dòng đang xem trong một lần gọi, tới 100',
    () async {
      final c = await loaded(273);
      while (c.items!.length < 120) {
        await c.loadMore();
      }
      repo.lists.clear();
      await c.refresh();
      expect(repo.lists.single.size, 100);
      expect(c.items, hasLength(100));
      expect(c.hasMore, isTrue);
    },
  );

  testWidgets('D12: danh sách không tự tải định kỳ', (tester) async {
    repo = FakeOrderRepository(3);
    final c = create()
      ..loadNow()
      ..setAutoRefresh(true);
    await tester.pump(const Duration(minutes: 5));
    expect(repo.lists, hasLength(1));
    expect(c.items, hasLength(3));
  });

  test('D13: nhớ bộ lọc, không nhớ từ khoá; người khác thì về mặc định', () {
    create().setFilter(
      const OrderQuery(keyword: 'Khách Mẫu', status: OrderStatus.isNew),
    );
    expect(memory.read(1)!.keyword, isEmpty);
    expect(create().filter, const OrderQuery(status: OrderStatus.isNew));
    expect(create(userId: 2).filter, const OrderQuery());
    expect(memory.read(1), isNull);
  });

  test('D13: cơ sở đang lọc đã ngừng thì bỏ lọc và tải lại', () async {
    memory.save(1, const OrderQuery(facilityId: 9));
    repo = FakeOrderRepository(2);
    final c = create()..loadNow();
    await pumpEventQueue();
    expect(c.facilityId, isNull);
    expect(repo.lists.last.query.facilityId, isNull);
  });
}
