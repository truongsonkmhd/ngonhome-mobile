import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/core/api/api_error.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/cleaning_task.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/food.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_repository.dart';
import 'package:ngonhome_mobile/features/housekeeping/data/housekeeping_room.dart';

import '../../../core/support/fake_server.dart';

const _rooms = '/api/housekeeping/rooms';
const _status = '/api/rooms/11/housekeeping-status';
const _key = 'khoa-mau-0001';
const _tasks = '/api/cleaning-tasks';
const _food = '/api/rooms/11/food-note';
const _items = '/api/service-items';
final _date = DateTime.utc(2026, 12, 23);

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

/// Việc theo đơn chưa ai sửa, đủ trường như máy chủ trả.
Map<String, Object?> _task() => {
  'taskId': null,
  'orderCode': 9001,
  'roomId': 11,
  'roomCode': '301',
  'type': 'CHECKOUT',
  'taskDate': '2026-12-23',
  'scheduledAt': '2026-12-23T12:00:00+07:00',
  'status': 'PENDING',
  'assigneeId': null,
  'assigneeName': null,
  'note': null,
  'version': 0,
  'orderStatus': 'COMPLETED',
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

  group('cleaningTasks', () {
    Future<List<CleaningTask>> load(List<Object?> items) {
      server.routes[_tasks] = (_) => jsonResponse({'items': items});
      return repo.cleaningTasks(date: _date);
    }

    test('D1: hỏi đúng ngày; chỉ gửi facilityId khi có chọn', () async {
      await load([]);
      await repo.cleaningTasks(date: _date, facilityId: 2);
      final [all, one] = server.to(_tasks);
      expect(all.method, 'GET');
      expect(all.url.queryParameters, {
        'from': '2026-12-23',
        'to': '2026-12-23',
      });
      expect(one.url.queryParameters['facilityId'], '2');
    });

    test('D1: đọc đủ trường, giữ nguyên chuỗi giờ', () async {
      final [task] = await load([
        {
          ..._task(),
          'taskId': 5,
          'checkOutAt': '2026-12-23T13:00:00+07:00',
          'status': 'IN_PROGRESS',
          'assigneeId': 7,
          'assigneeName': 'Lan',
          'note': 'ghi chú mẫu',
          'version': 3,
        },
      ]);
      expect((task.taskId, task.orderCode, task.roomId), (5, 9001, 11));
      expect(task.type, CleaningTaskType.checkout);
      expect(task.status, CleaningTaskStatus.inProgress);
      expect(task.scheduledAt, DateTime.utc(2026, 12, 23, 5));
      expect(task.scheduledAtText, '2026-12-23T12:00:00+07:00');
      expect(task.checkOutAt, DateTime.utc(2026, 12, 23, 6));
      expect((task.assigneeId, task.assigneeName), (7, 'Lan'));
      expect((task.note, task.version), ('ghi chú mẫu', 3));
      expect(task.orderStatus, 'COMPLETED');
    });

    test('D11: bỏ việc thuộc ngày khác', () async {
      final tasks = await load([
        {..._task(), 'type': 'STAYOVER', 'taskDate': '2026-12-22'},
        _task(),
      ]);
      expect(tasks.single.type, CleaningTaskType.checkout);
    });

    test(
      'D23: không đọc guestName, toString không lộ mã đơn, ghi chú',
      () async {
        final [task] = await load([
          {..._task(), 'guestName': 1, 'note': 'ghi chú riêng'},
        ]);
        expect('$task', isNot(contains('9001')));
        expect('$task', isNot(contains('riêng')));
      },
    );

    test('D10: dữ liệu lạ là BAD_RESPONSE', () async {
      for (final item in [
        {..._task(), 'type': 'DEEP'},
        {..._task(), 'status': 'PAUSED'},
        {..._task(), 'orderCode': null},
        {..._task(), 'orderCode': '9001'},
        {..._task(), 'scheduledAt': '2026-12-23T12:00:00'},
        for (final key in [
          'roomId',
          'type',
          'taskDate',
          'scheduledAt',
          'status',
          'version',
        ])
          _task()..remove(key),
      ]) {
        await expectLater(
          load([item]),
          _throwsCode('BAD_RESPONSE'),
          reason: '$item',
        );
      }
    });
  });

  group('startCleaning', () {
    const orderPath = '/api/orders/9001/cleaning-task';

    Future<void> start(Map<String, Object?> json) async {
      server.routes[_tasks] = (_) => jsonResponse({
        'items': [json],
      });
      final [task] = await repo.cleaningTasks(date: _date);
      await repo.startCleaning(task, idempotencyKey: _key);
    }

    for (final (name, json, path, query) in [
      ('việc theo đơn', _task(), orderPath, {'type': 'CHECKOUT'}),
      (
        'Dọn lưu',
        {..._task(), 'type': 'STAYOVER'},
        orderPath,
        {'type': 'STAYOVER', 'date': '2026-12-23'},
      ),
      (
        'việc tạo tay',
        {..._task(), 'taskId': 5, 'orderCode': null, 'type': 'OTHER'},
        '$_tasks/5',
        <String, String>{},
      ),
    ]) {
      test('D3: $name: đúng đường dẫn, thân giữ nguyên các ô', () async {
        final task = {
          ...json,
          'version': 4,
          'assigneeId': 7,
          'note': 'ghi chú mẫu',
        };
        server.routes[path] = (_) =>
            jsonResponse({...task, 'status': 'IN_PROGRESS', 'version': 5});
        await start(task);
        final request = server.to(path).single;
        expect(request.method, 'PUT');
        expect(request.url.queryParameters, query);
        expect(request.headers['Idempotency-Key'], _key);
        expect(bodyOf(request), {
          'version': 4,
          'scheduledAt': '2026-12-23T12:00:00+07:00',
          'status': 'IN_PROGRESS',
          'assigneeId': 7,
          'note': 'ghi chú mẫu',
        });
      });
    }

    test('D3: chưa giao ai, không ghi chú thì gửi null', () async {
      server.routes[orderPath] = (_) =>
          jsonResponse({..._task(), 'status': 'IN_PROGRESS'});
      await start(_task());
      final body = bodyOf(server.to(orderPath).single);
      expect(body, containsPair('assigneeId', null));
      expect(body, containsPair('note', null));
    });

    test('D5: trả lời khác phòng, khác trạng thái là BAD_RESPONSE', () async {
      for (final reply in [
        null,
        _task(),
        {..._task(), 'status': 'IN_PROGRESS', 'roomId': 12},
      ]) {
        server.routes[orderPath] = (_) => jsonResponse(reply);
        await expectLater(start(_task()), _throwsCode('BAD_RESPONSE'));
      }
    });

    test('D6: 403, 409 giữ nguyên mã, không tự gửi lại', () async {
      for (final (status, code) in [
        (403, 'CLEANING_TASK_NOT_YOURS'),
        (409, 'STALE_VERSION'),
      ]) {
        server.requests.clear();
        server.routes[orderPath] = (_) => errorResponse(status, code);
        await expectLater(start(_task()), _throwsCode(code));
        expect(server.to(orderPath), hasLength(1));
      }
    });
  });

  group('Đồ ăn', () {
    Future<FoodResult> report() =>
        repo.reportFood(roomId: 11, note: 'Mì tôm × 2', idempotencyKey: _key);
    Future<FoodResult> clear() =>
        repo.clearFood(roomId: 11, idempotencyKey: _key);

    test('D13: báo đồ ăn gửi PUT đúng thân và khoá', () async {
      server.routes[_food] = (r) => jsonResponse({
        'roomId': 11,
        'foodNote': bodyOf(r)['note'],
        'changed': false,
      });
      final result = await report();
      expect((result.foodNote, result.changed), ('Mì tôm × 2', false));
      final request = server.to(_food).single;
      expect(request.method, 'PUT');
      expect(request.body, '{"note":"Mì tôm × 2"}');
      expect(request.headers['Idempotency-Key'], _key);
    });

    test('D17: đã xử lý gửi DELETE có khoá, không thân', () async {
      server.routes[_food] = (_) =>
          jsonResponse({'roomId': 11, 'foodNote': null, 'changed': true});
      expect((await clear()).changed, isTrue);
      final request = server.to(_food).single;
      expect(request.method, 'DELETE');
      expect(request.body, isEmpty);
      expect(request.headers['Idempotency-Key'], _key);
    });

    test('D17: trả lời khác phòng hoặc còn ghi chú: BAD_RESPONSE', () async {
      server.routes[_food] = (_) =>
          jsonResponse({'roomId': 12, 'foodNote': null, 'changed': true});
      await expectLater(report(), _throwsCode('BAD_RESPONSE'));
      await expectLater(clear(), _throwsCode('BAD_RESPONSE'));
      server.routes[_food] = (_) =>
          jsonResponse({'roomId': 11, 'foodNote': 'còn', 'changed': true});
      await expectLater(clear(), _throwsCode('BAD_RESPONSE'));
    });

    test(
      'D13, D23: chỉ món đang bán nhóm FOOD, DRINK; không đọc giá',
      () async {
        Map<String, Object?> item(
          int id,
          String category, [
          bool active = true,
        ]) => {
          'id': id,
          'name': 'Món $id',
          'category': category,
          'active': active,
          'unitPrice': 'không đọc',
        };
        server.routes[_items] = (_) => jsonResponse({
          'items': [
            item(3, 'DRINK'),
            item(1, 'FOOD'),
            item(2, 'FOOD', false),
            item(4, 'EXTRA_HOUR'),
            item(5, 'NHOM_LA'),
          ],
        });
        expect((await repo.foodItems()).map((i) => i.id), [3, 1]);
        server.routes[_items] = (_) => jsonResponse({
          'items': [item(1, 'FOOD')..remove('name')],
        });
        await expectLater(repo.foodItems(), _throwsCode('BAD_RESPONSE'));
      },
    );

    test('D13: ghép ghi chú như web, gộp khoảng trắng', () {
      const items = [
        (name: 'Mì tôm', quantity: 2),
        (name: 'Nước  suối', quantity: 1),
      ];
      expect(
        composeFoodNote(items, '  trên \n bàn '),
        'Mì tôm × 2, Nước suối × 1; trên bàn',
      );
      expect(composeFoodNote(items, ' '), 'Mì tôm × 2, Nước suối × 1');
      expect(composeFoodNote([], ' trên  bàn'), 'trên bàn');
      expect(composeFoodNote([], ' \n '), '');
    });
  });
}
