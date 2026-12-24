import '../../../core/api/api_client.dart';
import '../../../core/api/json_read.dart';

enum ServiceGroup {
  drink('Đồ uống'),
  food('Đồ ăn'),
  extraGuest('Thêm người'),
  other('Khác');

  const ServiceGroup(this.label);

  final String label;
}

typedef ServiceItem = ({
  int id,
  String name,
  ServiceGroup group,
  int unitPrice,
});

/// Cách ghi khi đơn đã có dịch vụ đó cùng ngày.
enum OnExisting {
  /// Cộng số lượng vào dòng cũ, chỉ khi cùng đơn giá.
  merge('MERGE'),
  newLine('NEW_LINE');

  const OnExisting(this.wire);

  final String wire;
}

/// Một dòng gửi đi, so sánh được. [onExisting] null thì máy chủ từ chối cả lệnh
/// khi trùng.
typedef NewServiceLine = ({
  int itemId,
  int quantity,

  /// Giá người bấm đã thấy. Bỏ trống thì máy chủ lấy giá lúc ghi.
  int unitPrice,
  String? note,
  OnExisting? onExisting,
});

abstract interface class ServiceRepository {
  /// Dịch vụ đang bán, trừ phí thêm giờ, theo thứ tự của máy chủ.
  Future<List<ServiceItem>> items();

  /// Ghi hết [lines] hoặc không dòng nào, vào ngày hôm nay của máy chủ. Gửi lại
  /// cùng khoá thì máy chủ trả bản cũ, phải tải lại đơn.
  Future<void> add(
    int code,
    List<NewServiceLine> lines, {
    required String idempotencyKey,
  });

  /// Dòng đã xoá sẵn thì máy chủ vẫn nhận mà không ghi gì.
  Future<void> delete(
    int code,
    int lineId, {
    required String reason,
    required String idempotencyKey,
  });
}

class HttpServiceRepository implements ServiceRepository {
  const HttpServiceRepository(this._api);

  final ApiClient _api;

  @override
  Future<List<ServiceItem>> items() async {
    final body = JsonObject.of(await _api.get('/api/service-items'));
    final all = readJsonList(
      body.required<Object>('items'),
      (o) => (
        item: (
          id: o.required<int>('id'),
          name: o.required<String>('name'),
          group: switch (o.required<String>('category')) {
            'DRINK' => ServiceGroup.drink,
            'FOOD' => ServiceGroup.food,
            'EXTRA_GUEST' => ServiceGroup.extraGuest,
            _ => ServiceGroup.other,
          },
          unitPrice: o.required<int>('unitPrice'),
        ),
        // Phí thêm giờ phải đi cùng lệnh dời giờ trả
        sold:
            o.required<bool>('active') &&
            o.required<String>('category') != 'EXTRA_HOUR',
      ),
    );
    return [
      for (final entry in all)
        if (entry.sold) entry.item,
    ];
  }

  @override
  Future<void> add(
    int code,
    List<NewServiceLine> lines, {
    required String idempotencyKey,
  }) => _api.post(
    '/api/orders/$code/service-lines',
    idempotencyKey: idempotencyKey,
    body: {
      'lines': [
        for (final line in lines)
          {
            'serviceItemId': line.itemId,
            'quantity': line.quantity,
            'unitPrice': line.unitPrice,
            'note': ?line.note,
            'onExisting': ?line.onExisting?.wire,
          },
      ],
    },
  );

  @override
  Future<void> delete(
    int code,
    int lineId, {
    required String reason,
    required String idempotencyKey,
  }) => _api.delete(
    '/api/orders/$code/service-lines/$lineId',
    query: {'reason': reason},
    idempotencyKey: idempotencyKey,
  );
}
