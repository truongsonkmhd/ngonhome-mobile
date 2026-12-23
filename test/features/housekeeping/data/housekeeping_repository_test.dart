import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_repository.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';

import '../../../core/support/fake_server.dart';

const _rooms = '/api/housekeeping/rooms';
const _status = '/api/rooms/11/housekeeping-status';
const _key = 'khoa-mau-0001';

Matcher _throwsCode(String code) =>
    throwsA(isA<ApiException>().having((e) => e.code, 'code', code));

Map<String, Object?> _room() => {
  'roomId': 11,
  'roomCode': '301',
  'facilityId': 1,
  'housekeepingStatus': 'CLEAN',
  'salesSuspended': false,
  'occupied': true,
};

Map<String, Object?> _result() => {
  'roomId': 11,
  'status': 'CLEAN',
  'changed': true,
};

void main() {
  late FakeServer server;
  late HousekeepingRepository repo;

  setUp(() {
    server = FakeServer();
    repo = HttpHousekeepingRepository(server.api);
  });

  void replyRooms(Object? body) =>
      server.routes[_rooms] = (_) => jsonResponse(body);

  Future<HousekeepingResult> setClean() => repo.setStatus(
    roomId: 11,
    target: HousekeepingStatus.clean,
    idempotencyKey: _key,
  );

  group('rooms', () {
    test('Đường dẫn; chỉ gửi facilityId khi có chọn', () async {
      replyRooms({'items': <Object>[]});
      expect(await repo.rooms(), isEmpty);
      await repo.rooms(facilityId: 2);
      final [all, one] = server.to(_rooms);
      expect(all.method, 'GET');
      expect(all.url.hasQuery, isFalse);
      expect(one.url.queryParameters, {'facilityId': '2'});
    });

    test('Đọc đủ trường, giữ thứ tự máy chủ', () async {
      replyRooms({
        'items': [
          {
            ..._room(),
            'changedAt': '2026-01-01T07:00:00Z',
            'foodNote': 'đồ ăn mẫu',
            'foodReportedAt': '2026-01-01T15:30:00+07:00',
          },
          {
            ..._room(),
            'roomId': 9,
            'housekeepingStatus': 'DIRTY',
            'occupied': false,
          },
        ],
      });
      final [first, second] = await repo.rooms();
      expect(first.roomId, 11);
      expect(first.roomCode, '301');
      expect(first.facilityId, 1);
      expect(first.status, HousekeepingStatus.clean);
      expect(first.salesSuspended, isFalse);
      expect(first.occupied, isTrue);
      expect(first.changedAt, DateTime.utc(2026, 1, 1, 7));
      expect(first.foodNote, 'đồ ăn mẫu');
      expect(first.foodReportedAt, DateTime.utc(2026, 1, 1, 8, 30));
      expect(second.roomId, 9);
      expect(second.status, HousekeepingStatus.dirty);
      expect(second.occupied, isFalse);
    });

    test('Trường tuỳ chọn thiếu hẳn hoặc null đều là null', () async {
      replyRooms({
        'items': [
          _room(),
          {
            ..._room(),
            'changedAt': null,
            'foodNote': null,
            'foodReportedAt': null,
          },
        ],
      });
      final rooms = await repo.rooms();
      expect(rooms, hasLength(2));
      for (final room in rooms) {
        expect(room.changedAt, isNull);
        expect(room.foodNote, isNull);
        expect(room.foodReportedAt, isNull);
      }
    });

    test('C7: phòng khoá vẫn trả về kèm cờ để màn tự bỏ', () async {
      replyRooms({
        'items': [
          {..._room(), 'salesSuspended': true},
        ],
      });
      expect((await repo.rooms()).single.salesSuspended, isTrue);
    });

    test('C8: không đọc guestName, foodReportedBy', () async {
      // Sai kiểu mà không báo lỗi nghĩa là app không đụng tới trường đó
      replyRooms({
        'items': [
          {..._room(), 'guestName': 1, 'foodReportedBy': 2},
        ],
      });
      expect(await repo.rooms(), hasLength(1));
    });

    test('Thiếu trường, sai kiểu, trạng thái lạ là BAD_RESPONSE', () async {
      final items = <Object?>[
        for (final key in _room().keys) ...[
          _room()..remove(key),
          {..._room(), key: null},
        ],
        {..._room(), 'roomId': '11'},
        {..._room(), 'roomCode': 301},
        {..._room(), 'occupied': 'true'},
        {..._room(), 'housekeepingStatus': 'CLEANING'},
        {..._room(), 'housekeepingStatus': 'clean'},
        {..._room(), 'changedAt': '2026-01-01T07:00:00'},
        {..._room(), 'foodNote': 5},
        'không phải đối tượng',
      ];
      final bodies = <Object?>[
        null,
        <Object>[],
        <String, Object?>{},
        {'items': 'x'},
        for (final item in items)
          {
            'items': [_room(), item],
          },
      ];
      for (final body in bodies) {
        replyRooms(body);
        await expectLater(
          repo.rooms(),
          _throwsCode('BAD_RESPONSE'),
          reason: '$body',
        );
      }
    });

    test('403 giữ nguyên mã của máy chủ', () async {
      server.routes[_rooms] = (_) => errorResponse(403, 'FORBIDDEN');
      await expectLater(repo.rooms(), _throwsCode('FORBIDDEN'));
    });
  });

  group('setStatus', () {
    test('C16: PUT đúng đường dẫn, thân và khoá', () async {
      server.routes[_status] = (r) =>
          jsonResponse({..._result(), 'status': bodyOf(r)['status']});
      final clean = await setClean();
      expect(clean.roomId, 11);
      expect(clean.status, HousekeepingStatus.clean);
      expect(clean.changed, isTrue);
      final dirty = await repo.setStatus(
        roomId: 11,
        target: HousekeepingStatus.dirty,
        idempotencyKey: 'khoa-mau-0002',
      );
      expect(dirty.status, HousekeepingStatus.dirty);

      final [first, second] = server.to(_status);
      expect(first.method, 'PUT');
      expect(first.url.hasQuery, isFalse);
      expect(first.body, '{"status":"CLEAN"}');
      expect(first.headers['Idempotency-Key'], _key);
      expect(second.body, '{"status":"DIRTY"}');
      expect(second.headers['Idempotency-Key'], 'khoa-mau-0002');
    });

    test('C21: changed = false vẫn là thành công', () async {
      server.routes[_status] = (_) =>
          jsonResponse({..._result(), 'changed': false});
      expect((await setClean()).changed, isFalse);
    });

    test('C18: mất câu trả lời thì gửi lại được cùng khoá, thân', () async {
      var lost = true;
      server.routes[_status] = (_) {
        if (lost) {
          lost = false;
          throw const SocketException('x');
        }
        return jsonResponse(_result());
      };
      await expectLater(setClean(), _throwsCode('NETWORK_ERROR'));
      expect(server.to(_status), hasLength(1));
      await setClean();
      final [first, second] = server.to(_status);
      expect(second.body, first.body);
      expect(second.headers['Idempotency-Key'], _key);
      expect(first.headers['Idempotency-Key'], _key);
    });

    test('C20: token hết hạn thì làm mới, gửi lại đúng một lần', () async {
      await server.signIn();
      server.routes[_status] = (r) => bearerOf(r) == 'access-1'
          ? errorResponse(401, 'UNAUTHENTICATED')
          : jsonResponse(_result());
      expect((await setClean()).changed, isTrue);
      final sent = server.to(_status);
      expect(sent.map(bearerOf), ['access-1', 'access-2']);
      expect(sent.map((r) => r.headers['Idempotency-Key']), [_key, _key]);
      expect(sent.map((r) => r.body).toSet(), {'{"status":"CLEAN"}'});
      expect(server.to(FakeServer.refresh), hasLength(1));
    });

    test('C23, C24: lỗi máy chủ giữ nguyên mã, không tự gửi lại', () async {
      for (final (status, code) in [
        (503, 'BUSY'),
        (409, 'IN_PROGRESS'),
        (403, 'FORBIDDEN'),
        (404, 'NOT_FOUND'),
      ]) {
        server.requests.clear();
        server.routes[_status] = (_) => errorResponse(status, code);
        await expectLater(setClean(), _throwsCode(code));
        expect(server.to(_status), hasLength(1), reason: code);
      }
    });

    test('Trả lời sai khuôn, khác phòng, khác đích: BAD_RESPONSE', () async {
      final bodies = <Object?>[
        null,
        <Object>[],
        for (final key in _result().keys) _result()..remove(key),
        {..._result(), 'changed': 'true'},
        {..._result(), 'status': 'CLEANING'},
        {..._result(), 'status': 'DIRTY'},
        {..._result(), 'roomId': 12},
      ];
      for (final body in bodies) {
        server.routes[_status] = (_) => jsonResponse(body);
        await expectLater(
          setClean(),
          _throwsCode('BAD_RESPONSE'),
          reason: '$body',
        );
      }
    });
  });
}
