import '../../../core/api/json_read.dart';
import '../../../core/paged_controller.dart';

/// Phần dữ liệu đơn người xem được đọc. Máy chủ đã lọc; app lọc lại ngay lúc đọc
/// phản hồi, nên thứ không được xem không bao giờ vào bộ nhớ của màn.
class OrderAccess {
  const OrderAccess({
    required this.money,
    required this.contact,
    required this.bills,
  });

  factory OrderAccess.of(Set<String> permissions) {
    final money = permissions.contains('money.view');
    return OrderAccess(
      money: money,
      contact: permissions.contains('guest.contact_view'),
      // Máy chủ đòi payment.create để tải ảnh; ảnh nào cũng có số tiền
      bills: money && permissions.contains('payment.create'),
    );
  }

  final bool money;

  /// Số điện thoại khách.
  final bool contact;
  final bool bills;
}

enum OrderStatus {
  isNew('NEW', 'Mới'),
  inStay('IN_STAY', 'Đang lưu trú'),
  completed('COMPLETED', 'Hoàn thành'),
  cancelled('CANCELLED', 'Đã huỷ'),
  noShow('NO_SHOW', 'Khách không đến');

  const OrderStatus(this.wire, this.label);

  final String wire;
  final String label;

  static OrderStatus? fromWire(String wire) {
    for (final status in values) {
      if (status.wire == wire) return status;
    }
    return null;
  }
}

/// Các số tiền của đơn, đồng. Máy chủ tính, app chỉ tự trừ ở [held].
class OrderMoney {
  const OrderMoney({
    required this.roomCharge,
    required this.serviceTotal,
    required this.orderTotal,
    required this.paid,
    required this.refunded,
    required this.balance,
  });

  factory OrderMoney.fromJson(JsonObject o) => OrderMoney(
    roomCharge: o.required<int>('roomCharge'),
    serviceTotal: o.required<int>('serviceTotal'),
    orderTotal: o.required<int>('orderTotal'),
    paid: o.required<int>('paid'),
    refunded: o.required<int>('refunded'),
    balance: o.required<int>('balance'),
  );

  final int roomCharge;
  final int serviceTotal;
  final int orderTotal;
  final int paid;
  final int refunded;

  /// Âm là còn phải hoàn khách.
  final int balance;

  /// Tiền của khách đang giữ. Khác với [paid] khi đã hoàn một phần.
  int get held => paid - refunded;
}

/// Một đơn trong danh sách.
class OrderSummary {
  const OrderSummary({
    required this.code,
    required this.statusCode,
    required this.facilityId,
    required this.roomCode,
    required this.guestName,
    required this.sourceName,
    required this.checkInAt,
    required this.checkOutAt,
    this.money,
    this.groupSize = 1,
    this.unassigned = false,
  });

  factory OrderSummary.fromJson(JsonObject o, OrderAccess access) {
    final money = access.money ? o.optional<Object>('money') : null;
    return OrderSummary(
      code: o.required<int>('code'),
      statusCode: o.required<String>('status'),
      facilityId: o.required<int>('facilityId'),
      roomCode: o.required<String>('roomCode'),
      guestName: o.optional<String>('guestName') ?? '',
      sourceName: o.optional<String>('bookingSourceName') ?? '',
      checkInAt: o.requiredInstant('checkInAt'),
      checkOutAt: o.requiredInstant('checkOutAt'),
      money: money == null ? null : OrderMoney.fromJson(JsonObject.of(money)),
      groupSize: o.optional<int>('groupSize') ?? 1,
      unassigned: o.optional<bool>('unassigned') ?? false,
    );
  }

  final int code;

  /// Mã của máy chủ, có thể là trạng thái mới app chưa biết.
  final String statusCode;
  final int facilityId;

  /// Đơn [unassigned] thì đây là phòng trước khi bị rời ra.
  final String roomCode;
  final String guestName;
  final String sourceName;
  final DateTime checkInAt;
  final DateTime checkOutAt;

  /// Null khi thiếu quyền xem tiền.
  final OrderMoney? money;

  /// Số phòng của lần đặt, 1 là đơn lẻ.
  final int groupSize;

  /// Đang ở "Phòng chưa xếp".
  final bool unassigned;

  OrderStatus? get status => OrderStatus.fromWire(statusCode);
}

class OrderPage extends PagedList<OrderSummary> {
  const OrderPage({required super.items, required super.total});

  factory OrderPage.fromJson(JsonObject o, OrderAccess access) => OrderPage(
    items: _summaries(o, 'items', access),
    total: o.required<int>('total'),
  );
}

List<OrderSummary> _summaries(JsonObject o, String key, OrderAccess access) =>
    readJsonList(
      o.required<Object>(key),
      (item) => OrderSummary.fromJson(item, access),
    );

/// Đơn quá giờ, máy chủ chia sẵn. Tổng cả ba nhóm tối đa [limit] đơn.
class OverdueOrders {
  const OverdueOrders({
    required this.withBalance,
    required this.paid,
    required this.lateCheckOut,
    required this.notCheckedIn,
  });

  factory OverdueOrders.fromJson(JsonObject o, OrderAccess access) {
    final withBalance = _summaries(o, 'withBalance', access);
    final paid = _summaries(o, 'paidAwaitingCheckout', access);
    return OverdueOrders(
      withBalance: access.money ? withBalance : const [],
      paid: access.money ? paid : const [],
      // Máy chủ chia "còn tiền" và "đã thu đủ" cả cho người không được xem
      // tiền. Gộp lại để không lộ đơn nào còn nợ
      lateCheckOut: access.money
          ? const []
          : List.unmodifiable(
              [...withBalance, ...paid]..sort((a, b) {
                final byTime = a.checkOutAt.compareTo(b.checkOutAt);
                return byTime != 0 ? byTime : a.code.compareTo(b.code);
              }),
            ),
      notCheckedIn: _summaries(o, 'notCheckedIn', access),
    );
  }

  static const limit = 300;

  final List<OrderSummary> withBalance;
  final List<OrderSummary> paid;

  /// Quá giờ trả, không rõ còn tiền hay không: dành cho người thiếu quyền tiền.
  final List<OrderSummary> lateCheckOut;
  final List<OrderSummary> notCheckedIn;

  int get count =>
      withBalance.length +
      paid.length +
      lateCheckOut.length +
      notCheckedIn.length;
}

/// Một dòng sổ thanh toán.
class OrderPayment {
  const OrderPayment({
    required this.id,
    required this.kind,
    required this.amount,
    required this.methodName,
    required this.receivedAt,
    required this.recordedAt,
    required this.recordedBy,
    this.note,
    this.reason,
    this.bankRef,
    this.reversesId,
    this.reversed = false,
    this.missingBill = false,
    this.billIds = const [],
  });

  factory OrderPayment.fromJson(JsonObject o, OrderAccess access) =>
      OrderPayment(
        id: o.required<int>('id'),
        kind: o.required<String>('kind'),
        amount: o.required<int>('amount'),
        methodName: o.optional<String>('paymentMethodName') ?? '',
        receivedAt: o.requiredInstant('receivedAt'),
        recordedAt: o.requiredInstant('recordedAt'),
        recordedBy: o.optional<String>('recordedBy') ?? '',
        note: o.optional<String>('note'),
        reason: o.optional<String>('reason'),
        bankRef: o.optional<String>('bankTransactionRef'),
        reversesId: o.optional<int>('reversesPaymentId'),
        reversed: o.optional<bool>('reversed') ?? false,
        missingBill: o.optional<bool>('missingBill') ?? false,
        billIds: access.bills && o.optional<Object>('billFileIds') != null
            ? o.requiredStrings('billFileIds')
            : const [],
      );

  final int id;

  /// PAYMENT, REFUND hoặc REVERSAL.
  final String kind;
  final int amount;
  final String methodName;
  final DateTime receivedAt;
  final DateTime recordedAt;
  final String recordedBy;
  final String? note;
  final String? reason;
  final String? bankRef;
  final int? reversesId;

  /// Khoản này đã bị một khoản khác đảo.
  final bool reversed;
  final bool missingBill;

  /// Rỗng khi người xem không được mở ảnh.
  final List<String> billIds;
}

class OrderServiceLine {
  const OrderServiceLine({
    required this.id,
    required this.itemId,
    required this.name,
    required this.quantity,
    required this.unitPrice,
    required this.lineTotal,
    required this.serviceDate,
    required this.createdBy,
    this.createdAt,
    this.extraHourFrom,
    this.extraHourTo,
    this.note,
    this.reason,
    this.deleted = false,
  });

  factory OrderServiceLine.fromJson(JsonObject o) => OrderServiceLine(
    id: o.required<int>('id'),
    itemId: o.required<int>('serviceItemId'),
    name: o.required<String>('serviceName'),
    quantity: o.required<int>('quantity'),
    unitPrice: o.required<int>('unitPrice'),
    lineTotal: o.required<int>('lineTotal'),
    serviceDate: _date(o.required<String>('serviceDate')),
    createdBy: o.optional<String>('createdBy') ?? '',
    createdAt: o.optionalInstant('createdAt'),
    extraHourFrom: o.optionalInstant('extraHourFrom'),
    extraHourTo: o.optionalInstant('extraHourTo'),
    note: o.optional<String>('note'),
    reason: o.optional<String>('reason'),
    deleted: o.optional<bool>('deleted') ?? false,
  );

  /// `yyyy-MM-dd`.
  static DateTime _date(String text) {
    final date = DateTime.parse(text);
    return DateTime.utc(date.year, date.month, date.day);
  }

  final int id;

  /// Mã dịch vụ trong danh mục.
  final int itemId;
  final String name;
  final int quantity;
  final int unitPrice;
  final int lineTotal;

  /// Ngày Việt Nam.
  final DateTime serviceDate;
  final String createdBy;
  final DateTime? createdAt;

  /// Chỉ dòng phí thêm giờ mới có.
  final DateTime? extraHourFrom;
  final DateTime? extraHourTo;
  final String? note;

  /// Lý do thêm giờ. Lý do xoá thì máy chủ có lưu nhưng không trả.
  final String? reason;
  final bool deleted;

  bool get isExtraHour => extraHourFrom != null;
}

/// Phòng khác cùng lần đặt.
typedef GroupMember = ({int code, String roomCode});

typedef NextOrder = ({int code, DateTime checkInAt});

class OrderDetail {
  const OrderDetail({
    required this.summary,
    required this.version,
    required this.roomId,
    required this.sourceId,
    required this.guestCount,
    this.phone,
    this.roomTypeName,
    this.actualCheckInAt,
    this.actualCheckOutAt,
    this.systemPrice,
    this.priceOverridden = false,
    this.priceOverrideReason,
    this.cancelReason,
    this.note,
    this.nextOrder,
    this.sameBooking = const [],
    this.payments,
    this.serviceLines,
  });

  factory OrderDetail.fromJson(JsonObject o, OrderAccess access) {
    final next = o.optional<Object>('nextOrder');
    final group = o.optional<Object>('sameBooking');
    return OrderDetail(
      summary: OrderSummary.fromJson(o, access),
      version: o.required<int>('version'),
      roomId: o.required<int>('roomId'),
      sourceId: o.required<int>('bookingSourceId'),
      guestCount: o.required<int>('guestCount'),
      phone: access.contact ? o.optional<String>('customerPhone') : null,
      roomTypeName: o.optional<String>('roomTypeName'),
      actualCheckInAt: o.optionalInstant('actualCheckInAt'),
      actualCheckOutAt: o.optionalInstant('actualCheckOutAt'),
      systemPrice: access.money ? o.optional<int>('systemPrice') : null,
      priceOverridden:
          access.money && (o.optional<bool>('priceOverridden') ?? false),
      priceOverrideReason: access.money
          ? o.optional<String>('priceOverrideReason')
          : null,
      cancelReason: o.optional<String>('cancelReason'),
      note: o.optional<String>('note'),
      nextOrder: next == null ? null : _next(JsonObject.of(next)),
      sameBooking: group == null
          ? const []
          : readJsonList(
              group,
              (m) => (
                code: m.required<int>('code'),
                roomCode: m.required<String>('roomCode'),
              ),
            ),
      payments: access.money
          ? readJsonList(
              o.required<Object>('payments'),
              (p) => OrderPayment.fromJson(p, access),
            )
          : null,
      serviceLines: access.money
          ? readJsonList(
              o.required<Object>('serviceLines'),
              OrderServiceLine.fromJson,
            )
          : null,
    );
  }

  static NextOrder _next(JsonObject o) => (
    code: o.required<int>('code'),
    checkInAt: o.requiredInstant('checkInAt'),
  );

  final OrderSummary summary;

  /// Gửi kèm khi sửa, hoàn tác trả phòng, huỷ, báo khách không đến.
  final int version;

  /// Đơn chưa xếp phòng thì đây là phòng trước khi bị rời ra.
  final int roomId;
  final int sourceId;
  final int guestCount;

  /// Null khi khách không có số hoặc người xem thiếu quyền.
  final String? phone;
  final String? roomTypeName;
  final DateTime? actualCheckInAt;
  final DateTime? actualCheckOutAt;
  final int? systemPrice;
  final bool priceOverridden;
  final String? priceOverrideReason;
  final String? cancelReason;
  final String? note;
  final NextOrder? nextOrder;
  final List<GroupMember> sameBooking;

  /// Null khi thiếu quyền xem tiền, khác với danh sách rỗng.
  final List<OrderPayment>? payments;
  final List<OrderServiceLine>? serviceLines;
}
