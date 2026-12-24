import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/core/api/api_client.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/overview/data/overview.dart';
import 'package:ngonhome_mobile/features/overview/data/overview_repository.dart';

import '../../core/support/fake_server.dart';

final _throwsBadResponse = throwsA(
  isA<ApiException>().having((e) => e.code, 'code', 'BAD_RESPONSE'),
);

const _dashboard = {
  'occupiedRooms': 5,
  'arrivalsToday': 3,
  'departuresToday': 4,
  'dirtyRooms': 2,
  'openAlerts': 1,
};

Map<String, Object?> _alert(int id, String kind) => {
  'id': id,
  'kind': kind,
  'subjectKey': 'mau:$id',
  'message': 'Câu mẫu $id',
  'openedAt': '2026-12-23T02:15:00Z',
};

void main() {
  late List<http.Request> requests;

  HttpOverviewRepository repo(Object? body) {
    requests = [];
    return HttpOverviewRepository(
      ApiClient(
        baseUrl: Uri.parse('https://api.example.test'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return jsonResponse(body);
        }),
      ),
    );
  }

  test('T1: đúng đường dẫn, chỉ gửi cơ sở khi đang lọc, chỉ GET', () async {
    await repo(_dashboard).dashboard();
    expect(requests.single.method, 'GET');
    expect('${requests.single.url}', 'https://api.example.test/api/dashboard');
    await repo(_dashboard).dashboard(facilityId: 2);
    expect(requests.single.url.queryParameters, {'facilityId': '2'});

    const empty = {'items': <Object>[], 'count': 0};
    await repo(empty).alerts();
    expect(requests.single.method, 'GET');
    expect('${requests.single.url}', 'https://api.example.test/api/alerts');
    await repo(empty).alerts(facilityId: 2);
    expect(requests.single.url.queryParameters, {'facilityId': '2'});
  });

  test('T2: đọc đủ ô số; thiếu tiền hoặc null đều được', () async {
    final data = await repo({..._dashboard, 'outstandingTotal': 1500000})
        .dashboard();
    expect(
      [
        data.occupiedRooms,
        data.arrivalsToday,
        data.departuresToday,
        data.dirtyRooms,
        data.openAlerts,
        data.outstandingTotal,
      ],
      [5, 3, 4, 2, 1, 1500000],
    );
    expect((await repo(_dashboard).dashboard()).outstandingTotal, isNull);
    expect(
      (await repo({
        ..._dashboard,
        'outstandingTotal': null,
      }).dashboard()).outstandingTotal,
      isNull,
    );
  });

  test('T2: thiếu hoặc sai kiểu thì báo lỗi, không hiện số 0', () async {
    for (final key in _dashboard.keys) {
      await expectLater(
        repo({..._dashboard}..remove(key)).dashboard(),
        _throwsBadResponse,
        reason: key,
      );
    }
    await expectLater(
      repo({..._dashboard, 'outstandingTotal': 'x'}).dashboard(),
      _throwsBadResponse,
    );
    await expectLater(repo({'items': <Object>[]}).alerts(), _throwsBadResponse);
    for (final key in ['id', 'kind', 'message', 'openedAt']) {
      await expectLater(
        repo({
          'items': [_alert(1, 'OVERLAP')..remove(key)],
          'count': 1,
        }).alerts(),
        _throwsBadResponse,
        reason: key,
      );
    }
  });

  test('T3: xếp việc gấp trước, loại lạ đầu tiên, cùng loại giữ thứ tự; '
      'trường tuỳ chọn thiếu hẳn vẫn đọc được', () async {
    final alerts = await repo({
      'items': [
        _alert(1, 'NO_SHOW'),
        _alert(2, 'ORDER_ON_SUSPENDED_ROOM'),
        _alert(3, 'UNASSIGNED_SOON'),
        _alert(4, 'OVERDUE_NOT_CHECKED_OUT'),
        _alert(5, 'OVERDUE_WITH_BALANCE'),
        _alert(6, 'OVERLAP'),
        _alert(7, 'LOAI_MOI'),
        _alert(8, 'NO_SHOW'),
        _alert(9, 'OVERLAP'),
      ],
      'count': 120,
    }).alerts();
    expect([for (final a in alerts.items) a.id], [7, 6, 9, 5, 4, 3, 2, 1, 8]);
    expect(alerts.count, 120);
    expect(alerts.items.first.kind, isNull);
    expect(alerts.items.first.openedAt, DateTime.utc(2026, 12, 23, 2, 15));
    expect(alerts.items[1].kind, AlertKind.overlap);
  });
}
