import 'dart:async';

import 'package:ngonhome_mobile/features/overview/data/overview.dart';
import 'package:ngonhome_mobile/features/overview/data/overview_repository.dart';

Dashboard dashboardWith({int occupied = 5, int alerts = 1, int? outstanding}) =>
    Dashboard(
      occupiedRooms: occupied,
      arrivalsToday: 3,
      departuresToday: 4,
      dirtyRooms: 2,
      openAlerts: alerts,
      outstandingTotal: outstanding,
    );

OpenAlert alert(int id, String kind, {String? message}) => OpenAlert(
  id: id,
  kindCode: kind,
  message: message ?? 'Câu mẫu $id',
  openedAt: DateTime.utc(2026, 12, 23, 2, 15),
);

/// Repo giả: ghi lại cơ sở của mọi lần gọi.
class FakeOverviewRepository implements OverviewRepository {
  final List<int?> dashboardCalls = [];
  final List<int?> alertCalls = [];

  FutureOr<Dashboard> Function(int? facilityId) onDashboard = (_) =>
      dashboardWith();
  FutureOr<OpenAlerts> Function(int? facilityId) onAlerts = (_) =>
      const OpenAlerts(items: [], count: 0);

  @override
  Future<Dashboard> dashboard({int? facilityId}) async {
    dashboardCalls.add(facilityId);
    return onDashboard(facilityId);
  }

  @override
  Future<OpenAlerts> alerts({int? facilityId}) async {
    alertCalls.add(facilityId);
    return onAlerts(facilityId);
  }
}
