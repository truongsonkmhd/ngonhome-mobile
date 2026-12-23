import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';
import '../../../core/time/vietnam_time.dart';
import 'checkout_schedule.dart';

abstract interface class CheckoutScheduleRepository {
  Future<CheckoutSchedule> get(CheckoutScheduleQuery query);

  /// Mọi cơ sở, kể cả cơ sở ngừng dùng ([Facility.active] là false).
  Future<List<Facility>> facilities();
}

class HttpCheckoutScheduleRepository implements CheckoutScheduleRepository {
  const HttpCheckoutScheduleRepository(this._api);

  final ApiClient _api;

  @override
  Future<CheckoutSchedule> get(CheckoutScheduleQuery query) async {
    final facilityId = query.facilityId;
    return CheckoutSchedule.fromJson(
      await _api.get(
        '/api/checkout-schedule',
        query: {
          'date': isoDate(query.date),
          'fromTime': query.fromTime,
          'toTime': query.toTime,
          'view': query.view.wire,
          if (facilityId != null) 'facilityId': '$facilityId',
        },
      ),
    );
  }

  @override
  Future<List<Facility>> facilities() async {
    final body = JsonObject.of(await _api.get('/api/facilities'));
    return readJsonList(body.required<Object>('items'), Facility.fromJson);
  }
}
