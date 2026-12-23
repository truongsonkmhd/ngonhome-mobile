import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ngonhome_mobile/features/auth/data/auth_repository.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule.dart';
import 'package:ngonhome_mobile/features/checkout_schedule/data/checkout_schedule_repository.dart';

const viewShort = 'checkout_schedule.view_short';
const viewFull = 'checkout_schedule.view_full';

/// 10:00 ngày 23/12/2026 giờ Việt Nam.
final morning = DateTime.utc(2026, 12, 23, 3);

CurrentUser userWith(Set<String> permissions, {int id = 1}) => CurrentUser(
  id: id,
  username: 'nhanvien.mau',
  displayName: 'Nhân Viên Mẫu $id',
  permissions: permissions,
  mustChangePassword: false,
);

CheckoutScheduleRow row(
  String room, {
  int facilityId = 1,
  DateTime? checkOutAt,
  bool urgent = false,
  DateTime? nextCheckInAt,
  int? orderCode,
  String? guestName,
  int? balance,
  String? note,
  CheckoutRowStatus? status,
}) => CheckoutScheduleRow(
  checkOutAt: checkOutAt ?? DateTime.utc(2026, 12, 23, 7),
  roomCode: room,
  facilityId: facilityId,
  urgent: urgent,
  nextCheckInAt: nextCheckInAt,
  orderCode: orderCode,
  guestName: guestName,
  balance: balance,
  note: note,
  status: status,
);

CheckoutSchedule schedule(
  List<CheckoutScheduleRow> rows, {
  CheckoutScheduleView view = CheckoutScheduleView.full,
  int? roomCount,
  String text = 'văn bản mẫu',
}) => CheckoutSchedule(
  view: view,
  rows: rows,
  roomCount: roomCount ?? rows.length,
  text: text,
);

Facility facility(int id, {String? name, bool active = true}) => Facility(
  id: id,
  name: name ?? 'Cơ sở Mẫu $id',
  shortName: 'M$id',
  active: active,
);

/// Repo giả: ghi lại mọi lần gọi, trả lời theo [onGet] và [onFacilities].
class FakeScheduleRepository implements CheckoutScheduleRepository {
  final List<CheckoutScheduleQuery> queries = [];
  int facilityCalls = 0;

  FutureOr<CheckoutSchedule> Function(CheckoutScheduleQuery query) onGet = (
    _,
  ) => schedule([row('301')]);
  FutureOr<List<Facility>> Function() onFacilities = () => [facility(1)];

  @override
  Future<CheckoutSchedule> get(CheckoutScheduleQuery query) async {
    queries.add(query);
    return onGet(query);
  }

  @override
  Future<List<Facility>> facilities() async {
    facilityCalls++;
    return onFacilities();
  }
}

/// Đưa app xuống nền hoặc mở lại, đi đủ các bước như máy thật.
void sendToBackground(WidgetTester tester) => _lifecycle(tester, const [
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
]);

void bringToFront(WidgetTester tester) => _lifecycle(tester, const [
  AppLifecycleState.hidden,
  AppLifecycleState.inactive,
  AppLifecycleState.resumed,
]);

void _lifecycle(WidgetTester tester, List<AppLifecycleState> states) {
  for (final state in states) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
}
