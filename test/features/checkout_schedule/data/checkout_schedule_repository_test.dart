import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/core/api/api_client.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule_repository.dart';

import '../../../core/support/fake_server.dart';

final _throwsBadResponse = throwsA(
  isA<ApiException>().having((e) => e.code, 'code', 'BAD_RESPONSE'),
);

Map<String, Object?> _shortRow() => {
  'checkOutAt': '2026-01-01T07:00:00Z',
  'roomCode': '301',
  'facilityId': 1,
  'urgent': false,
};

Map<String, Object?> _fullRow() => {
  ..._shortRow(),
  'orderCode': 101,
  'guestName': 'Khách Mẫu A',
  'balance': -50000,
  'note': 'ghi chú mẫu',
  'status': 'OVERDUE',
  'urgent': true,
  'nextCheckInAt': '2026-01-01T14:30:00+07:00',
};

Map<String, Object?> _schedule(
  List<Object?> rows, {
  String view = 'FULL',
  String text = 'văn bản',
}) => {'view': view, 'rows': rows, 'roomCount': rows.length, 'text': text};

CheckoutScheduleQuery _query({
  CheckoutScheduleView view = CheckoutScheduleView.full,
  int? facilityId,
}) => CheckoutScheduleQuery(
  date: DateTime.utc(2026, 1, 2),
  fromTime: '22:30',
  toTime: '00:59',
  view: view,
  facilityId: facilityId,
);

void main() {
  late List<http.Request> requests;

  HttpCheckoutScheduleRepository repo(Object? body) {
    requests = [];
    return HttpCheckoutScheduleRepository(
      ApiClient(
        baseUrl: Uri.parse('https://api.example.test'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return jsonResponse(body);
        }),
      ),
    );
  }

  test('B6: gửi nguyên khung vắt nửa đêm với ngày đang chọn', () async {
    await repo(_schedule([])).get(_query());
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/checkout-schedule');
    expect(requests.single.url.queryParameters, {
      'date': '2026-01-02',
      'fromTime': '22:30',
      'toTime': '00:59',
      'view': 'FULL',
    });
  });

  test('B6: có cơ sở và bản rút gọn thì gửi kèm', () async {
    await repo(_schedule([], view: 'SHORT'))
        .get(_query(view: CheckoutScheduleView.short, facilityId: 2));
    final sent = requests.single.url.queryParameters;
    expect(sent['view'], 'SHORT');
    expect(sent['facilityId'], '2');
  });

  test('Đọc bản đầy đủ, giữ nguyên văn bản sao chép', () async {
    const text = 'Lịch out 02/01/2026\n14:00 | 301 | Khách Mẫu A \nTổng: 1 ';
    final result = await repo(_schedule([_fullRow()], text: text))
        .get(_query());
    expect(result.view, CheckoutScheduleView.full);
    expect(result.roomCount, 1);
    expect(result.text, text);
    final row = result.rows.single;
    expect(row.checkOutAt, DateTime.utc(2026, 1, 1, 7));
    expect(row.nextCheckInAt, DateTime.utc(2026, 1, 1, 7, 30));
    expect(row.roomCode, '301');
    expect(row.facilityId, 1);
    expect(row.orderCode, 101);
    expect(row.guestName, 'Khách Mẫu A');
    expect(row.balance, -50000);
    expect(row.note, 'ghi chú mẫu');
    expect(row.status, CheckoutRowStatus.overdue);
    expect(row.urgent, isTrue);
  });

  test('Thiếu hẳn trường tuỳ chọn, hoặc null, đều là null', () async {
    final withNulls = {
      ..._shortRow(),
      for (final key in [
        'orderCode',
        'guestName',
        'balance',
        'note',
        'status',
        'nextCheckInAt',
      ])
        key: null,
    };
    final result = await repo(
      _schedule([_shortRow(), withNulls], view: 'SHORT'),
    ).get(_query());
    for (final row in result.rows) {
      expect(row.orderCode, isNull);
      expect(row.guestName, isNull);
      expect(row.balance, isNull);
      expect(row.note, isNull);
      expect(row.status, isNull);
      expect(row.nextCheckInAt, isNull);
    }
  });

  test('Trạng thái lạ là null, không phải lỗi', () async {
    final result = await repo(
      _schedule([
        {..._fullRow(), 'status': 'MOI'},
        {..._fullRow(), 'status': 'CHECKED_OUT'},
        {..._fullRow(), 'status': 'PENDING'},
      ]),
    ).get(_query());
    expect(result.rows.map((r) => r.status), [
      null,
      CheckoutRowStatus.checkedOut,
      CheckoutRowStatus.pending,
    ]);
  });

  test('Trường bắt buộc thiếu hoặc sai kiểu là BAD_RESPONSE', () async {
    final rows = [
      for (final key in _shortRow().keys) {..._shortRow()}..remove(key),
      {..._shortRow(), 'facilityId': '1'},
      {..._shortRow(), 'checkOutAt': 'hôm nay'},
      'không phải đối tượng',
    ];
    final bodies = [
      null,
      _schedule([], view: 'KHAC'),
      {..._schedule([]), 'rows': 'x'},
      {..._schedule([]), 'text': null},
      for (final row in rows) _schedule([row]),
    ];
    for (final body in bodies) {
      await expectLater(
        repo(body).get(_query()),
        _throwsBadResponse,
        reason: '$body',
      );
    }
  });

  test('B7: giờ không kèm múi giờ bị từ chối, không đoán theo máy', () async {
    await expectLater(
      repo(
        _schedule([
          {..._shortRow(), 'checkOutAt': '2026-01-01T07:00:00'},
        ]),
      ).get(_query()),
      _throwsBadResponse,
    );
  });

  test('Cơ sở đọc từ items, giữ cả cơ sở ngừng dùng', () async {
    Map<String, Object?> item(int id, bool active) => {
      'id': id,
      'name': 'Cơ sở Mẫu $id',
      'shortName': 'M$id',
      'address': null,
      'active': active,
    };
    final result = await repo({
      'items': [item(1, true), item(2, false)],
    }).facilities();
    expect(requests.single.url.path, '/api/facilities');
    expect(result.map((f) => f.shortName), ['M1', 'M2']);
    expect(result.map((f) => f.active), [true, false]);
    await expectLater(repo(<Object>[]).facilities(), _throwsBadResponse);
  });

  test('Hai điều kiện giống nhau thì bằng nhau', () {
    expect(_query(), _query());
    expect(_query().hashCode, _query().hashCode);
    expect(_query(), isNot(_query(facilityId: 1)));
  });
}
