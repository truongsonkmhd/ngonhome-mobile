import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ngonhome_mobile/core/api/api_client.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search.dart';
import 'package:ngonhome_mobile/features/room_search/data/room_search_repository.dart';

import '../../../core/support/fake_server.dart';

final _throwsBadResponse = throwsA(
  isA<ApiException>().having((e) => e.code, 'code', 'BAD_RESPONSE'),
);

Map<String, Object?> _room([Map<String, Object?> extra = const {}]) => {
  'roomId': 11,
  'roomCode': '301',
  'facilityId': 1,
  'facilityName': 'Cơ sở Mẫu 1',
  'roomTypeName': 'Loại Mẫu',
  'standardCapacity': 2,
  'housekeepingStatus': 'CLEAN',
  ...extra,
};

RoomSearchQuery _query({int? facilityId}) => RoomSearchQuery(
  checkInAt: DateTime.utc(2026, 12, 23, 7),
  checkOutAt: DateTime.utc(2026, 12, 24, 5),
  guestCount: 3,
  facilityId: facilityId,
);

void main() {
  late List<http.Request> requests;

  HttpRoomSearchRepository repo(Object? body, {int status = 200}) {
    requests = [];
    return HttpRoomSearchRepository(
      ApiClient(
        baseUrl: Uri.parse('https://api.example.test'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return jsonResponse(body, status: status);
        }),
      ),
    );
  }

  Map<String, Object?> result(List<Object?> rooms) => {
    'checkInAt': '2026-12-23T07:00:00Z',
    'checkOutAt': '2026-12-24T05:00:00Z',
    'rooms': rooms,
  };

  test('G1: đúng đường dẫn, giờ UTC, không có cơ sở thì bỏ tham số', () async {
    expect(await repo(result([])).search(_query()), isEmpty);
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/availability');
    expect(requests.single.url.queryParameters, {
      'checkInAt': '2026-12-23T07:00:00.000Z',
      'checkOutAt': '2026-12-24T05:00:00.000Z',
      'guestCount': '3',
    });
  });

  test('G1: có cơ sở thì gửi kèm', () async {
    await repo(result([])).search(_query(facilityId: 2));
    expect(requests.single.url.queryParameters['facilityId'], '2');
  });

  test('G2: đọc phòng, giá có thể thiếu hẳn hoặc null', () async {
    final rooms = await repo(
      result([
        _room({'quotedPrice': 550000}),
        _room({'roomCode': '302', 'housekeepingStatus': 'DIRTY'}),
        _room({'roomCode': '303', 'quotedPrice': null}),
      ]),
    ).search(_query());
    expect([for (final r in rooms) r.roomCode], ['301', '302', '303']);
    expect([for (final r in rooms) r.quotedPrice], [550000, null, null]);
    expect(
      [for (final r in rooms) r.status],
      [
        HousekeepingStatus.clean,
        HousekeepingStatus.dirty,
        HousekeepingStatus.clean,
      ],
    );
    expect(rooms.first.facilityName, 'Cơ sở Mẫu 1');
    expect(rooms.first.roomTypeName, 'Loại Mẫu');
    expect(rooms.first.standardCapacity, 2);
  });

  for (final (name, body) in <(String, Object?)>[
    ('thiếu rooms', <String, Object?>{}),
    ('rooms không phải mảng', {'rooms': 'x'}),
    (
      'thiếu số phòng',
      result([
        _room({'roomCode': null}),
      ]),
    ),
    (
      'giá là số lẻ',
      result([
        _room({'quotedPrice': 1.5}),
      ]),
    ),
    (
      'tình trạng lạ',
      result([
        _room({'housekeepingStatus': 'LA'}),
      ]),
    ),
  ]) {
    test('G2: $name thì báo không đọc được', () async {
      await expectLater(repo(body).search(_query()), _throwsBadResponse);
    });
  }
}
