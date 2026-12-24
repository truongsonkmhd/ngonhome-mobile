import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/orders/data/order.dart';
import 'package:ngonhome_mobile/features/orders/data/order_repository.dart';

import '../../core/support/fake_server.dart';
import 'order_test_support.dart';

const _view = 'booking.view';
final _none = OrderAccess.of({_view});
final _all = OrderAccess.of({
  _view,
  'money.view',
  'guest.contact_view',
  'payment.create',
});

void main() {
  late FakeServer server;
  late HttpOrderRepository repo;

  setUp(() async {
    server = FakeServer();
    repo = HttpOrderRepository(server.api);
    await server.signIn();
    server.requests.clear();
  });

  test('D1: gửi đúng bộ lọc, ngày là từ 0 giờ tới 0 giờ hôm sau giờ Việt Nam, '
      'chỉ GET', () async {
    server.routes['/api/orders'] = (_) =>
        jsonResponse({'items': <Object>[], 'total': 0});
    await repo.list(
      OrderQuery(
        keyword: 'Khách Mẫu & 1',
        status: OrderStatus.inStay,
        facilityId: 2,
        checkInDate: DateTime.utc(2026, 12, 31),
        checkOutDate: DateTime.utc(2027, 1, 2),
        unsettledOnly: true,
      ),
      _all,
      page: 2,
      size: 20,
    );
    final request = server.requests.single;
    expect(request.method, 'GET');
    expect(request.url.queryParametersAll, {
      'q': ['Khách Mẫu & 1'],
      'facilityId': ['2'],
      'status': ['IN_STAY'],
      'checkInFrom': ['2026-12-30T17:00:00.000Z'],
      'checkInTo': ['2026-12-31T17:00:00.000Z'],
      'checkOutFrom': ['2027-01-01T17:00:00.000Z'],
      'checkOutTo': ['2027-01-02T17:00:00.000Z'],
      'balance': ['OUTSTANDING'],
      'sort': ['upcoming'],
      'page': ['2'],
      'size': ['20'],
    });
  });

  test('D1: không lọc thì chỉ gửi thứ tự và trang', () async {
    server.routes['/api/orders'] = (_) =>
        jsonResponse({'items': <Object>[], 'total': 0});
    await repo.list(const OrderQuery(), _all, page: 0, size: 20);
    expect(server.requests.single.url.queryParameters, {
      'sort': 'upcoming',
      'page': '0',
      'size': '20',
    });
  });

  test('D3: thiếu quyền tiền thì không gửi lọc chưa tất toán', () async {
    server.routes['/api/orders'] = (_) =>
        jsonResponse({'items': <Object>[], 'total': 0});
    await repo.list(
      const OrderQuery(unsettledOnly: true),
      _none,
      page: 0,
      size: 20,
    );
    expect(
      server.requests.single.url.queryParameters.keys,
      isNot(contains('balance')),
    );
  });

  test('D3: máy chủ trả thừa tiền thì danh sách vẫn bỏ', () async {
    server.routes['/api/orders'] = (_) => jsonResponse({
      'items': [
        {...summaryJson(1), 'money': moneyJson()},
      ],
      'total': 1,
      'totals': {'orderTotal': 1, 'paid': 1, 'balance': 0},
    });
    Future<OrderPage> load(OrderAccess access) =>
        repo.list(const OrderQuery(), access, page: 0, size: 20);
    expect((await load(_none)).items.single.money, isNull);
    expect((await load(_all)).items.single.money!.balance, 300000);
  });

  test('D2: trường tuỳ chọn thiếu hẳn, trạng thái lạ vẫn đọc được', () async {
    server.routes['/api/orders'] = (_) => jsonResponse({
      'items': [
        summaryJson(1)
          ..remove('money')
          ..remove('groupSize')
          ..['status'] = 'TRANG_THAI_MOI',
      ],
      'total': 1,
    });
    final order = (await repo.list(
      const OrderQuery(),
      _all,
      page: 0,
      size: 20,
    )).items.single;
    expect(order.status, isNull);
    expect(order.statusCode, 'TRANG_THAI_MOI');
    expect(order.money, isNull);
    expect(order.groupSize, 1);
  });

  group('D4: chi tiết trả thừa mọi thứ:', () {
    Future<OrderDetail> load(Set<String> permissions) {
      server.routes['/api/orders/1'] = (_) => jsonResponse(detailJson(1));
      return repo.detail(1, OrderAccess.of({_view, ...permissions}));
    }

    test('chỉ booking.view thì bỏ số điện thoại và mọi thứ về tiền', () async {
      final d = await load({});
      expect(d.phone, isNull);
      expect(d.summary.money, isNull);
      expect(d.systemPrice, isNull);
      expect(d.priceOverridden, isFalse);
      expect(d.priceOverrideReason, isNull);
      expect(d.payments, isNull);
      expect(d.serviceLines, isNull);
      expect(d.note, 'Ghi chú mẫu');
    });

    test('guest.contact_view chỉ thêm số điện thoại', () async {
      final d = await load({'guest.contact_view'});
      expect(d.phone, '0900000000');
      expect(d.payments, isNull);
    });

    test('money.view thêm tiền, chưa thêm ảnh bill', () async {
      final d = await load({'money.view'});
      expect(d.phone, isNull);
      expect(d.summary.money!.orderTotal, 1000000);
      expect(d.payments!.single.amount, 700000);
      expect(d.payments!.single.billIds, isEmpty);
      expect(d.serviceLines!.single.serviceDate, DateTime.utc(2026, 12, 23));
    });

    test('payment.create mà thiếu money.view thì không có ảnh bill', () async {
      expect((await load({'payment.create'})).payments, isNull);
    });

    test('đủ cả hai mới có ảnh bill', () async {
      final d = await load({'money.view', 'payment.create'});
      expect(d.payments!.single.billIds, ['bill-mau-1']);
    });
  });

  test('D5: quá giờ: thiếu quyền tiền thì gộp hai nhóm trả, theo giờ trả, '
      'không còn dấu vết đơn nào còn nợ', () async {
    server.routes['/api/orders/overdue'] = (_) => jsonResponse({
      'withBalance': [
        {...summaryJson(1), 'checkOutAt': '2026-12-23T05:00:00Z'},
      ],
      'paidAwaitingCheckout': [
        {...summaryJson(2), 'checkOutAt': '2026-12-23T04:00:00Z'},
      ],
      'notCheckedIn': [summaryJson(3)],
    });
    final hidden = await repo.overdue(_none);
    expect(hidden.withBalance, isEmpty);
    expect(hidden.paid, isEmpty);
    expect([for (final o in hidden.lateCheckOut) o.code], [2, 1]);
    expect(hidden.lateCheckOut.first.money, isNull);
    expect(hidden.count, 3);

    final full = await repo.overdue(_all, facilityId: 2);
    expect(full.withBalance.single.code, 1);
    expect(full.paid.single.code, 2);
    expect(full.lateCheckOut, isEmpty);
    expect(server.requests.last.url.queryParameters, {'facilityId': '2'});
  });

  test(
    'D6: phản hồi sai kiểu thành lỗi đọc được, không mang dữ liệu',
    () async {
      server.routes['/api/orders/1'] = (_) =>
          jsonResponse({...detailJson(1), 'guestCount': 'hai'});
      await expectLater(
        repo.detail(1, _all),
        throwsA(
          isA<ApiException>().having(
            (e) => '$e ${errorMessage(e)}',
            'nội dung',
            isNot(contains('Khách Mẫu')),
          ),
        ),
      );
    },
  );

  test('D7: mất mạng khi tìm: lỗi không chứa từ khoá', () async {
    server.routes['/api/orders'] = (r) =>
        throw http.ClientException('hỏng', r.url);
    await expectLater(
      repo.list(
        const OrderQuery(keyword: '0900000000'),
        _all,
        page: 0,
        size: 20,
      ),
      throwsA(
        isA<ApiException>().having(
          (e) => '$e ${errorMessage(e)}',
          'nội dung',
          isNot(contains('0900000000')),
        ),
      ),
    );
  });
}
