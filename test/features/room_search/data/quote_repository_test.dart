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

final _query = RoomSearchQuery(
  checkInAt: DateTime.utc(2026, 12, 23, 7),
  checkOutAt: DateTime.utc(2026, 12, 24, 5),
  guestCount: 3,
  facilityId: 2,
);

const _stay = {
  'checkInAt': '2026-12-23T07:00:00.000Z',
  'checkOutAt': '2026-12-24T05:00:00.000Z',
  'guestCount': '3',
};

Map<String, Object?> _suggestion([Map<String, Object?> extra = const {}]) => {
  'roomId': 11,
  'roomCode': '301',
  'facilityId': 1,
  'facilityName': 'Cơ sở Mẫu 1',
  'roomTypeName': 'Loại Mẫu',
  'standardCapacity': 2,
  'housekeepingStatus': 'DIRTY',
  'reason': 'Lý do mẫu',
  'photoIds': ['anh-1', 'anh-2'],
  ...extra,
};

Map<String, Object?> _quote([Map<String, Object?> extra = const {}]) => {
  'roomId': 11,
  'roomCode': '301',
  'price': 900000,
  'deposit': 300000,
  'qrAmount': 300000,
  'text': 'Dòng một\nDòng hai',
  'currentShift': 'NIGHT',
  'warnings': <String>[],
  ...extra,
};

void main() {
  late List<http.Request> requests;

  HttpRoomSearchRepository repo(http.Response response) {
    requests = [];
    return HttpRoomSearchRepository(
      ApiClient(
        baseUrl: Uri.parse('https://api.example.test'),
        httpClient: MockClient((request) async {
          requests.add(request);
          return response;
        }),
      ),
    );
  }

  test('H1: gợi ý gửi đúng tham số, đọc đủ trường', () async {
    final items = await repo(
      jsonResponse({
        'items': [
          _suggestion({'price': 550000}),
          _suggestion({'photoIds': <String>[]}),
        ],
      }),
    ).suggest(_query);
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/room-suggestions');
    expect(requests.single.url.queryParameters, {..._stay, 'facilityId': '2'});
    final first = items.first;
    expect((first.roomId, first.roomCode, first.price), (11, '301', 550000));
    expect(first.status, HousekeepingStatus.dirty);
    expect(first.reason, 'Lý do mẫu');
    expect(first.photoIds, ['anh-1', 'anh-2']);
    expect(items.last.price, isNull);
    expect(items.last.photoIds, isEmpty);
  });

  test('H1: báo giá gửi đúng tham số, giữ nguyên văn tin', () async {
    final quote = await repo(
      jsonResponse(
        _quote({
          'account': {
            'paymentMethodId': 1,
            'methodName': 'Tài khoản giả',
            'accountName': 'CHU TK GIA',
          },
          'qrPayload': 'QR-GIA',
          'transferNote': 'NOI DUNG GIA',
          'warnings': ['Cảnh báo mẫu'],
        }),
      ),
    ).quote(_query, roomId: 11, payFull: true);
    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/api/quote-message');
    expect(requests.single.url.queryParameters, {
      ..._stay,
      'roomId': '11',
      'payFull': 'true',
    });
    expect(quote.text, 'Dòng một\nDòng hai');
    expect((quote.price, quote.deposit), (900000, 300000));
    expect((quote.shift, quote.methodName), ('NIGHT', 'Tài khoản giả'));
    expect(quote.transfer, (
      qrPayload: 'QR-GIA',
      amount: 300000,
      note: 'NOI DUNG GIA',
    ));
    expect(quote.warnings, ['Cảnh báo mẫu']);
  });

  test('H1: chưa có tài khoản nhận hay QR vẫn đọc được', () async {
    final quote = await repo(jsonResponse(_quote({'account': null})))
        .quote(_query, roomId: 11, payFull: false);
    expect((quote.methodName, quote.transfer), (null, null));
  });

  for (final (name, body) in [
    ('thiếu tin', _quote({'text': null})),
    ('giá là chữ', _quote({'price': '900000'})),
    (
      'cảnh báo không phải chữ',
      _quote({
        'warnings': [1],
      }),
    ),
    ('có QR mà thiếu nội dung chuyển khoản', _quote({'qrPayload': 'x'})),
    ('tài khoản sai dạng', _quote({'account': 'x'})),
  ]) {
    test('H1: báo giá $name thì báo không đọc được', () async {
      await expectLater(
        repo(jsonResponse(body)).quote(_query, roomId: 11, payFull: false),
        _throwsBadResponse,
      );
    });
  }

  test('H1: gợi ý thiếu danh sách ảnh thì báo không đọc được', () async {
    await expectLater(
      repo(
        jsonResponse({
          'items': [
            _suggestion({'photoIds': null}),
          ],
        }),
      ).suggest(_query),
      _throwsBadResponse,
    );
  });

  test('H2: ảnh trả nguyên byte; lỗi thì ném câu của máy chủ', () async {
    final bytes = [137, 80, 0, 255];
    expect(await repo(http.Response.bytes(bytes, 200)).photo('a/b'), bytes);
    expect(requests.single.url.path, '/api/room-photos/a%2Fb');
    expect(requests.single.headers['Accept'], 'image/*');
    await expectLater(
      repo(errorResponse(404, 'NOT_FOUND', 'Không có ảnh')).photo('x'),
      throwsA(
        isA<ApiException>().having((e) => e.message, 'message', 'Không có ảnh'),
      ),
    );
  });
}
