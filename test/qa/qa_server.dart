// Máy chủ giả của QA, viết theo docs/api/openapi.yaml, AppAuthController,
// AuthService, RefreshTokenService, PasswordChangeRequiredFilter,
// CheckoutScheduleService, HousekeepingService, CleaningTaskService,
// ServiceItemService, IdempotencyService, phần tìm phòng trống của
// BookingQueryService, PricingService, và gợi ý, báo giá, ảnh phòng của
// GuestMessageService, VietQr, RoomProfileService, và DashboardService,
// AlertService, và OrderReader, OrderModels.forCaller, StayController,
// BillFileService, và BookingQueryService.calendar, và CustomerService.search,
// CustomerStayService, và ReportOverviewService, ReportService,
// ReportLedgerService, và NotificationService, NotificationType,
// NotificationText, và StayService, OrderAccess (nhận, trả, hoàn tác trả
// phòng), OrderWriter.cancel, noShow, và RoomLockController, RoomLockService
// (khoá, mở khoá phòng), và PricingController.quote, BookingSourceService.list,
// OrderWriter.create, OrderService.overlap (tạo một đơn, không kèm khoản thu),
// và OrderController.update, OrderWriter.update (sửa đơn), và
// ServiceLineService, StayController.addLines, deleteLine (thêm, xoá dịch vụ;
// không dựng lệnh Thêm giờ, dòng phí thêm giờ đặt sẵn ở đơn), và
// PaymentMethodService.list, PaymentController.create, PaymentService,
// PaymentLedger.record (ghi một khoản thu), và BillFileService.upload,
// UploadRateLimiter, BillImageType, BillOrphanMarker (tải ảnh bill).
// Không dùng lại đồ giả của các test khác, trừ hàm bóc multipart.
// [QaServer.backend] chọn bản máy chủ.
// Không dựng: lọc thông báo theo ngày,
// phạm vi cơ sở của người dùng, báo xong từng việc dọn, bảng giá
// thật (giá là số đặt sẵn ở phòng), luật riêng của đơn nhập GoHost ở cảnh báo.
// Đơn chưa xếp phòng chỉ có ở Tổng quan, Cảnh báo và Lịch phòng.
import 'dart:async';
import 'dart:convert';
import 'dart:math' show max;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../features/payments/bill_test_support.dart' show readUpload;

const permShort = 'checkout_schedule.view_short';
const permFull = 'checkout_schedule.view_full';
const permMoney = 'money.view';
const permBooking = 'booking.view';
const permProfile = 'room_profile.manage';
const permClean = 'housekeeping.mark_clean';
const permDirty = 'housekeeping.mark_dirty';
const permAllTasks = 'housekeeping.view_all_tasks';
const permGuestName = 'housekeeping.view_guest_name';
const permContact = 'guest.contact_view';
const permPay = 'payment.create';
const permReport = 'report.view';
const permCreate = 'booking.create';
const permUpdate = 'booking.update';
const permPrice = 'price.manage';
const permCheckIn = 'stay.check_in';
const permCheckOut = 'stay.check_out';
const permUndo = 'stay.undo_check_out';
const permCancel = 'booking.cancel';
const permRefund = 'payment.refund';
const permOverride = 'booking.override_price';
const permService = 'booking_service.manage';

/// Bản máy chủ đang được chép; bản sau có đủ luật của bản trước.
enum QaBackend {
  /// 1bc63da.
  old,

  /// origin/main 878b628: hoàn tác hỏi lại khi phòng đã có khách sau, trả lại
  /// thì mở lại việc Dọn trả và không đụng phòng của khách sau, đơn vừa quá giờ
  /// đứng đầu. Không có 4b51f1a: Dọn trả đang làm không về chờ.
  current,

  /// PR 13: danh bạ cần guest.contact_view, báo cáo nợ cần booking.view mới có
  /// từng đơn, khách ở lố dưới 12 giờ thì phòng chưa trống.
  next;

  bool get asksWhenOccupied => this != old;
  bool get guardsContacts => this == next;
}

class QaUser {
  QaUser({
    required this.id,
    required this.username,
    required this.password,
    required this.displayName,
    required this.permissions,
    this.mustChangePassword = false,
  });

  final int id;
  final String username;
  final String displayName;
  String password;
  Set<String> permissions;
  bool mustChangePassword;
}

/// Một đơn trong cơ sở dữ liệu giả, còn đủ dữ liệu khách.
class QaOrder {
  const QaOrder({
    required this.checkOutAt,
    required this.roomCode,
    this.facilityId = 1,
    this.orderCode = 900001,
    this.guestName = 'Khách Mẫu A',
    this.balance = 0,
    this.note,
    this.status = 'PENDING',
    this.urgent = false,
    this.nextCheckInAt,
  });

  final String checkOutAt;
  final String roomCode;
  final int facilityId;
  final int orderCode;
  final String guestName;
  final int balance;
  final String? note;
  final String status;
  final bool urgent;
  final String? nextCheckInAt;
}

/// Một phòng trong cơ sở dữ liệu giả.
class QaRoom {
  QaRoom(
    this.id,
    this.code,
    this.status, {
    this.facilityId = 1,
    this.changedAt,
    this.changedBy,
    this.salesSuspended = false,
    this.guestName,
    this.foodNote,
    this.foodReportedAt,
    this.foodReportedBy,
    this.price,
    this.capacity = 2,
    this.typeActive = true,
    this.parentId,
    this.photoIds = const [],
  });

  /// Phụ thu cho mỗi khách vượt [capacity], để giá đổi theo số khách.
  static const extraGuestPrice = 111000;

  final int id;
  final String code;
  final int facilityId;

  /// CLEAN hoặc DIRTY.
  String status;
  DateTime? changedAt;
  String? changedBy;
  bool salesSuspended;

  /// Khác null là đang có khách.
  final String? guestName;
  String? foodNote;
  DateTime? foodReportedAt;
  String? foodReportedBy;

  /// Giá của lượt ở cho [capacity] khách; null là máy chủ không tự tính được.
  int? price;
  final int capacity;
  final bool typeActive;

  /// Khác null thì đây là giường, còn phòng [parentId] chỉ là chỗ chứa giường.
  final int? parentId;

  /// Ảnh chuẩn, theo thứ tự; nội dung ở [QaServer.photos].
  List<String> photoIds;
}

/// Một phương thức chuyển khoản. Tên, ngân hàng, số tài khoản đều là giả.
class QaBank {
  QaBank(
    this.id,
    this.name, {
    required this.accountName,
    this.bin,
    this.accountNumber,
    this.shift,
    this.active = true,
  }) : assert((bin == null) == (accountNumber == null));

  final int id;
  final String name;
  final String accountName;
  final String? bin;
  final String? accountNumber;

  /// MORNING_AFTERNOON, EVENING, NIGHT; null là dùng cho mọi ca.
  final String? shift;
  bool active;
}

/// Một dòng payment_method. Tên, ngân hàng, số tài khoản đều là giả.
class QaMethod {
  QaMethod(
    this.id,
    this.name,
    this.kind, {
    this.account,
    this.shift,
    this.bin,
    this.accountNumber,
    this.active = true,
  });

  final int id;
  String name;

  /// CASH, BANK_TRANSFER, E_WALLET, CARD hoặc DEBT.
  final String kind;
  String? account;
  final String? shift;
  final String? bin;
  final String? accountNumber;
  bool active;

  Map<String, Object?> get _json => {
    'id': id,
    'name': name,
    'kind': kind,
    'receivingAccountName': account,
    'shift': shift,
    'sortOrder': id,
    'active': active,
    'version': 0,
    'bankBin': bin,
    'accountNumber': accountNumber,
  };
}

/// Một dòng room_lock.
class QaLock {
  QaLock(
    this.roomId,
    this.startsAt,
    this.endsAt, {
    this.kind = 'OTHER',
    this.note,
    this.deleted = false,
    this.by = 'user:nguoi.mau',
    this.createdAt,
  });

  final int roomId;
  final DateTime startsAt;
  final DateTime endsAt;

  /// MAINTENANCE, GUEST_HOLD hoặc OTHER.
  final String kind;
  final String? note;
  bool deleted;

  /// created_by, dạng CurrentActor.name().
  final String by;
  final DateTime? createdAt;
}

/// Một dòng booking_order. Lịch out và việc dọn theo đơn đều suy ra từ đây.
class QaBooking {
  QaBooking(
    this.code,
    this.roomId, {
    required DateTime checkIn,
    required DateTime checkOut,
    this.status = 'NEW',
    DateTime? actualOut,
    this.guestName = 'Khách Mẫu B',
    this.balance = 0,
    this.unassigned = false,
    this.phone,
    this.note,
    this.cancelReason,
    this.groupKey,
    this.roomCharge = 1000000,
    int? systemPrice,
    this.priceOverrideReason,
    DateTime? actualIn,
    this.payments = const [],
    this.lines = const [],
    this.bufferMinutes = 30,
    this.imported = false,
    this.pastCheckout = false,
    this.customerId,
    this.sourceId = 1,
    this.guestCount = 2,
    this.version = 1,
  }) : actualIn = actualIn == null ? null : _seconds(actualIn),
       systemPrice = systemPrice ?? roomCharge,
       unpriced = systemPrice == 0,
       checkIn = _seconds(checkIn),
       checkOut = _seconds(checkOut),
       actualOut = status == 'COMPLETED'
           ? _seconds(actualOut ?? checkOut)
           : null;

  final int code;
  int roomId;
  DateTime checkIn;
  DateTime checkOut;

  /// NEW, IN_STAY, COMPLETED, CANCELLED hoặc NO_SHOW.
  String status;
  DateTime? actualOut;
  String guestName;

  /// Còn lại, đồng; âm là thu thừa.
  int balance;

  /// Đang nằm ở "Phòng chưa xếp".
  bool unassigned;

  /// Số của khách, người thiếu quyền không được nhận.
  String? phone;
  String? note;
  String? cancelReason;

  /// Cột retained_amount, ghi lúc huỷ hoặc báo không đến.
  int? retained;

  /// booking_group: các đơn cùng một lần đặt.
  final String? groupKey;
  int roomCharge;
  int systemPrice;

  /// price_formula ghi là loại phòng chưa có bảng giá.
  bool unpriced;
  String? priceOverrideReason;
  DateTime? actualIn;

  /// Tăng một mỗi lần đơn bị ghi.
  int version;

  /// before.actualCheckOutAt của lần ORDER_CHECK_OUT_UNDONE sau cùng.
  DateTime? undoneOut;

  /// Sổ thanh toán. Để trống mà [balance] khác tiền phòng thì coi như đã thu
  /// phần chênh; không trống thì phải khớp [balance].
  List<QaPayment> payments;

  /// Phần đã thu không có dòng trong [payments], có từ lúc lệnh thu đầu tiên
  /// ghi vào đơn đang để trống sổ.
  int _unlisted = 0;
  List<QaLine> lines;

  /// buffer_minutes: giờ dọn sau khách, mỗi đơn một số.
  final int bufferMinutes;

  /// gohost_untouched: đơn nhập từ GoHost, chưa ai sửa giờ hay phòng.
  bool imported;

  /// Cột past_checkout: lúc nhập đã quá ngày trả mà GoHost còn ghi đang ở.
  final bool pastCheckout;

  /// Hồ sơ [QaCustomer]. Để trống thì đơn không thuộc hồ sơ nào đã dựng.
  int? customerId;

  /// Nguồn đặt, trong [QaServer.sources].
  int sourceId;
  int guestCount;

  /// Hết khoảng occupancy, không tính lúc này.
  DateTime get occupiedUntil => checkOut.add(Duration(minutes: bufferMinutes));

  /// View booking_order_balance.
  Map<String, int> get _money {
    final service = lines
        .where((l) => !l.deleted)
        .fold(0, (sum, l) => sum + l.quantity * l.unitPrice);
    final total = roomCharge + service;
    int sum(String kind) => payments
        .where(
          (p) => p.kind == kind && !payments.any((r) => r.reversesId == p.id),
        )
        .fold(0, (sum, p) => sum + p.amount);
    final paid = payments.isEmpty
        ? total - balance
        : _unlisted + sum('PAYMENT');
    final refunded = -sum('REFUND');
    if (total - paid + refunded != balance) {
      throw StateError('Đơn $code: sổ thanh toán không khớp Còn lại.');
    }
    return {
      'roomCharge': roomCharge,
      'serviceTotal': service,
      'orderTotal': total,
      'paid': paid,
      'refunded': refunded,
      'balance': balance,
    };
  }

  void _record(QaPayment p) {
    if (payments.isEmpty) _unlisted = _money['paid']!;
    payments = [...payments, p];
    balance -= p.amount;
  }

  /// Đã thu trừ đã hoàn.
  int get _held => _money['paid']! - _money['refunded']!;

  bool get _closed => status == 'CANCELLED' || status == 'NO_SHOW';
  bool get _open => status == 'NEW' || status == 'IN_STAY';
}

/// Một hồ sơ khách, bảng customer.
class QaCustomer {
  QaCustomer(
    this.id,
    this.name, {
    this.phone,
    this.contactChannel,
    this.note,
    this.deleted = false,
  });

  final int id;
  String name;
  final String? phone;
  final String? contactChannel;
  final String? note;
  bool deleted;
}

/// Một dòng payment. Hoàn và đảo có [amount] âm, như cơ sở dữ liệu.
class QaPayment {
  const QaPayment(
    this.id,
    this.amount, {
    this.kind = 'PAYMENT',
    this.transfer = true,
    this.note,
    this.reason,
    this.bankRef,
    this.reversesId,
    this.billIds = const [],
    this.receivedAt,
    this.recordedAt,
    this.recordedBy = 'user:thungan.mau',
    this.methodName,
    this.duplicateReason,
    int? method,
  }) : method = method ?? (transfer ? 1 : 2);

  final int id;
  final int amount;
  final String kind;
  final bool transfer;
  final String? note;
  final String? reason;
  final String? bankRef;
  final int? reversesId;
  final List<String> billIds;

  /// Giờ nhận tiền; null là giờ ghi chung của máy chủ giả.
  final DateTime? receivedAt;

  /// Null là giờ ghi chung của máy chủ giả.
  final DateTime? recordedAt;
  final String recordedBy;

  /// Null thì theo [transfer].
  final String? methodName;

  /// Cột duplicate_confirmed_reason: có lưu, không trả ra ở đâu.
  final String? duplicateReason;

  /// Phương thức, trong [QaServer.methods] hoặc [QaServer.payMethods].
  final int method;
}

/// Một dòng order_service_line.
class QaLine {
  const QaLine(
    this.id,
    this.name,
    this.quantity,
    this.unitPrice, {
    this.note,
    this.reason,
    this.deleted = false,
    this.serviceDate = '2026-12-23',
    this.itemId = 1,
    this.createdBy = 'user:thungan.mau',
    this.createdAt,
    this.extraFrom,
    this.extraTo,
    this.deleteReason,
    this.deletedBy,
  });

  final int id;
  final String name;
  final int quantity;
  final int unitPrice;
  final String? note;
  final String? reason;
  final bool deleted;

  /// Ngày sử dụng, `yyyy-MM-dd`.
  final String serviceDate;

  /// Mã trong [QaServer.serviceItems].
  final int itemId;
  final String createdBy;

  /// Null là giờ ghi chung của máy chủ giả.
  final DateTime? createdAt;

  /// extra_hour_range, chỉ dòng phí thêm giờ mới có.
  final DateTime? extraFrom;
  final DateTime? extraTo;

  /// Cột delete_reason, deleted_by: có lưu, không trả ra ở đâu.
  final String? deleteReason;
  final String? deletedBy;

  /// Trigger order_service_line_guard: chỉ đánh dấu xoá được, một lần.
  QaLine _delete(String reason, String by) => QaLine(
    id,
    name,
    quantity,
    unitPrice,
    note: note,
    reason: this.reason,
    deleted: true,
    serviceDate: serviceDate,
    itemId: itemId,
    createdBy: createdBy,
    createdAt: createdAt,
    extraFrom: extraFrom,
    extraTo: extraTo,
    deleteReason: reason,
    deletedBy: by,
  );
}

/// Một dòng bill_file kèm nội dung.
class QaBill {
  QaBill(
    this.bytes, {
    this.attached = true,
    this.uploadedBy = 1,
    this.uploadedAt,
  });

  final Uint8List bytes;

  /// Null là giờ ghi chung của máy chủ giả.
  final DateTime? uploadedAt;

  /// Cột orphaned_at khác null: quá 24 giờ chưa gắn vào khoản nào.
  bool orphaned = false;

  /// Đã từng gắn vào một khoản thu không dựng trong sổ của đơn nào.
  final bool attached;
  final int uploadedBy;
}

/// Một dòng cleaning_task.
class QaTask {
  QaTask(
    this.id,
    this.type, {
    this.orderCode,
    this.roomId,
    this.date,
    DateTime? scheduledAt,
    this.status = 'PENDING',
    this.assigneeId,
    this.note,
    this.version = 1,
  }) : assert((orderCode == null) == (roomId != null && scheduledAt != null)),
       assert((type == 'STAYOVER') == (date != null)),
       scheduledAt = scheduledAt == null ? null : _seconds(scheduledAt);

  final int id;

  /// CHECKOUT, ARRIVAL, STAYOVER, OTHER hoặc INSPECT.
  final String type;

  /// Null là việc tạo tay, khi đó phải có [roomId] và [scheduledAt].
  final int? orderCode;
  final int? roomId;

  /// `yyyy-MM-dd`, chỉ Dọn lưu.
  final String? date;

  /// Null là đi theo giờ của đơn.
  DateTime? scheduledAt;
  String status;
  int? assigneeId;
  String? note;
  int version;
}

/// Một dòng của câu TASKS: việc theo đơn, có hoặc chưa có [row], hoặc việc tay.
class _TaskView {
  _TaskView(this.type, this.at, {this.order, this.row, this.stayDate});

  final String type;
  final DateTime at;
  final QaBooking? order;
  final QaTask? row;
  final String? stayDate;

  int get roomId => order?.roomId ?? row!.roomId!;
  String get status => row?.status ?? 'PENDING';
  int get version => row?.version ?? 0;
  int? get assigneeId => row?.assigneeId;
}

/// Một dòng alert.
class QaAlert {
  QaAlert(
    this.id,
    this.kind,
    this.subjectKey, {
    required this.openedAt,
    this.facilityId = 1,
    this.orderCode,
    this.roomId,
    this.message,
  });

  final int id;
  final String kind;
  final String subjectKey;
  final int facilityId;
  final int? orderCode;
  final int? roomId;
  final DateTime openedAt;

  /// Câu của loại mà bản máy chủ đang chép chưa có.
  final String? message;
  bool resolved = false;
}

/// Một dòng notification: dữ liệu gốc, chưa lọc theo quyền. Đơn, phòng, cơ sở
/// lấy từ [QaServer.bookings] lúc đọc, như máy chủ.
class QaNotification {
  const QaNotification(
    this.id,
    this.type, {
    required this.occurredAt,
    this.facilityId = 1,
    this.orderCode,
    this.roomCode,
    this.actor = 'system',
    this.guestName,
    this.guestPhone,
    this.amount,
    this.detail = const {},
  });

  final int id;
  final String type;
  final DateTime occurredAt;
  final int? facilityId;
  final int? orderCode;
  final String? roomCode;
  final String actor;
  final String? guestName;
  final String? guestPhone;
  final int? amount;

  /// Máy chủ trả nguyên, không lọc.
  final Map<String, String> detail;
}

/// NotificationType: đủ mọi quyền ở all, một quyền ở any, không quyền nào ở
/// none.
typedef _Visibility = ({
  String label,
  Set<String> all,
  Set<String> any,
  Set<String> none,
});

_Visibility _seenBy(
  String label, {
  Set<String> all = const {},
  Set<String> any = const {},
  Set<String> none = const {},
}) => (label: label, all: all, any: any, none: none);

const _bookingOnly = {permBooking};
const _bookingMoney = {permBooking, permMoney};
const _bookingOrClean = {permBooking, permClean};

final _notificationTypes = <String, _Visibility>{
  'BOOKING_CREATED': _seenBy('Đặt phòng mới', all: _bookingOnly),
  'BOOKING_RESCHEDULED': _seenBy('Đổi ngày/đổi phòng', all: _bookingOnly),
  'BOOKING_CANCELLED': _seenBy('Huỷ đơn', all: _bookingOnly),
  'GUEST_CHECKED_IN': _seenBy('Khách nhận phòng', all: _bookingOnly),
  'GUEST_CHECKED_OUT': _seenBy('Khách trả phòng', any: _bookingOrClean),
  'PAYMENT_RECEIVED': _seenBy('Thu tiền', all: _bookingMoney),
  'ORDER_OVERDUE': _seenBy('Đơn quá giờ', all: _bookingOnly),
  'ORDER_OVERLAP': _seenBy('Chồng giờ', all: _bookingOnly),
  'ROOM_DIRTY_GUEST_SOON': _seenBy(
    'Phòng bẩn sắp có khách',
    any: _bookingOrClean,
  ),
  'CHECKOUT_SOON': _seenBy('Sắp tới giờ out', any: _bookingOrClean),
  'ROOM_SOON_DIRTY': _seenBy(
    'Phòng sắp bẩn',
    all: {permClean},
    none: {permCreate},
  ),
  'ROOM_DIRTY_WAITING': _seenBy(
    'Phòng bẩn – chờ dọn',
    all: {permClean},
    none: {permCreate},
  ),
  'ROOM_STATUS_CHANGED': _seenBy(
    'Cập nhật trạng thái phòng',
    all: _bookingOnly,
  ),
  'SERVICE_USED': _seenBy('Sử dụng dịch vụ', all: _bookingOnly),
  'PRICE_CHANGED': _seenBy('Thay đổi giá', all: {permPrice}),
  'REFUND': _seenBy('Hoàn tiền', all: _bookingMoney),
  'ORDER_PRICE_CHANGED': _seenBy('Thay đổi giá phòng', all: _bookingMoney),
  'ORDER_NOTE_UPDATED': _seenBy('Cập nhật ghi chú', all: _bookingOnly),
  'ROOM_CREATED': _seenBy('Phòng mới', all: _bookingOnly),
};

/// NotificationText.Rows: dòng trống bị bỏ, gạch ngăn gắn vào dòng kế tiếp.
class _NoticeRows {
  final list = <Map<String, Object?>>[];
  bool _divider = false;

  void _put(Map<String, Object?> row) {
    list.add({...row, if (_divider) 'divider': true});
    _divider = false;
  }

  void add(String label, String? value, {bool danger = false}) {
    if (value == null || value.trim().isEmpty) return;
    _put({'label': label, 'value': value, if (danger) 'danger': true});
  }

  void change(String label, String from, String to) => _put({
    'label': label,
    'value': '$from → $to',
    'oldValue': from,
    'newValue': to,
  });

  void divider() => _divider = list.isNotEmpty;
}

/// Một lần bảng phòng thật sự bị ghi.
typedef QaWrite = ({int roomId, String status, String by});

/// Một lần bảng việc dọn thật sự bị ghi, kể cả do báo sạch.
typedef QaTaskWrite = ({
  int? orderCode,
  String type,
  String status,
  int version,
  String by,
});

/// Một lần đơn thật sự đổi trạng thái: check-in, check-out, undo-check-out,
/// cancel, no-show.
typedef QaStayWrite = ({int code, String command, String by});

/// Một dòng nhật ký ORDER_CREATED.
typedef QaCreateWrite = ({int code, String by});

/// Một dòng nhật ký SERVICE_LINE_ADDED hoặc SERVICE_LINE_DELETED.
typedef QaLineWrite = ({int code, int lineId, String action, String by});

/// Một dòng nhật ký ROOM_LOCKED hoặc ROOM_UNLOCKED.
typedef QaLockWrite = ({int id, String action, String by});

/// Một lần ghi chú đồ ăn thật sự đổi; note null là xoá.
typedef QaFoodWrite = ({int roomId, String? note, String by});

DateTime _seconds(DateTime t) => DateTime.fromMillisecondsSinceEpoch(
  t.millisecondsSinceEpoch ~/ 1000 * 1000,
  isUtc: true,
);

/// Như Jackson ghi OffsetDateTime đọc từ PostgreSQL.
String qaInstant(DateTime t) =>
    '${t.toUtc().toIso8601String().substring(0, 19)}Z';

/// Ngày Việt Nam của một thời điểm, `yyyy-MM-dd`.
String qaDay(DateTime t) =>
    t.toUtc().add(const Duration(hours: 7)).toIso8601String().substring(0, 10);

/// 00:00 giờ Việt Nam của ngày [day].
DateTime qaDayStart(String day) => DateTime.parse('${day}T00:00:00+07:00');

String _nextDay(String day, [int n = 1]) =>
    qaDay(qaDayStart(day).add(Duration(days: n)));

/// CRC-16/CCITT-FALSE, bốn chữ hex hoa, như VietQr.crc16.
String qaCrc16(String text) {
  var crc = 0xFFFF;
  for (final byte in utf8.encode(text)) {
    crc ^= byte << 8;
    for (var i = 0; i < 8; i++) {
      crc = ((crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1) & 0xFFFF;
    }
  }
  return crc.toRadixString(16).toUpperCase().padLeft(4, '0');
}

typedef _Stay = ({DateTime from, DateTime to, int guests, int? facilityId});
typedef _FreeRoom = ({QaRoom room, String facilityName, int? price});

/// Lý do máy chủ từ chối một lệnh ghi mà chưa ghi gì.
enum QaRefusal { busy, inProgress, internal }

class QaCall {
  QaCall(
    this.method,
    this.path,
    this.query,
    this.bearer,
    this.body, {
    this.raw = '',
    this.key,
    this.file,
    Map<String, List<String>>? queryAll,
  }) : queryAll =
           queryAll ??
           {
             for (final e in query.entries) e.key: [e.value],
           };

  final String method;
  final String path;
  final Map<String, String> query;

  /// Như [query], giữ đủ mọi giá trị của tham số lặp lại.
  final Map<String, List<String>> queryAll;
  final String? bearer;
  final Map<String, Object?> body;

  /// Thân đúng như gửi trên đường truyền.
  final String raw;

  /// Tiêu đề Idempotency-Key.
  final String? key;

  /// Phần `file` của thân multipart và Content-Type app khai cho nó.
  final ({Uint8List bytes, String type})? file;

  /// null: máy chủ chưa xử lý hoặc yêu cầu không tới nơi.
  int? status;
}

class _Family {
  _Family(this.user, this.remember);
  final QaUser user;
  final bool remember;
  bool revoked = false;
}

class _Refresh {
  _Refresh(this.family, this.expiresAt);
  final _Family family;
  final DateTime expiresAt;
  bool used = false;
}

class _Access {
  _Access(this.family, this.expiresAt);
  final _Family family;
  DateTime expiresAt;
}

class _Reply {
  _Reply(this.status, [this.json, this.headers = const {}]) : image = null;
  _Reply.image(Uint8List this.image, [String type = 'image/png'])
    : status = 200,
      json = null,
      headers = {'content-type': type};

  final int status;
  final Object? json;
  final Uint8List? image;
  final Map<String, String> headers;
}

class QaServer extends http.BaseClient {
  QaServer({List<QaUser>? users}) : users = users ?? [fullUser()];

  static const accessTtl = Duration(seconds: 900);

  final List<QaUser> users;
  final List<QaCall> calls = [];
  QaBackend backend = QaBackend.old;
  final _refresh = <String, _Refresh>{};
  final _access = <String, _Access>{};
  int _serial = 0;

  /// Số lần app gửi lại refresh token đã dùng. Luôn phải là 0.
  int reusedRefreshTokens = 0;

  /// Mất mạng: yêu cầu không tới máy chủ.
  bool offline = false;

  /// Máy chủ xử lý xong nhưng câu trả lời không về tới app.
  final Set<String> loseReplyOnce = {};

  /// Yêu cầu kế tiếp tới đường dẫn này bị rơi trước khi tới máy chủ.
  final Set<String> dropRequestOnce = {};

  /// App thấy đứt mạng, còn yêu cầu vẫn trên đường tới máy chủ cho tới khi gọi
  /// [deliverLate].
  final Set<String> delayRequestOnce = {};
  final List<QaCall> _late = [];

  /// Các yêu cầu bị trễ giờ mới tới; trả trạng thái máy chủ đã trả lời.
  List<int> deliverLate() {
    final arrived = [..._late];
    _late.clear();
    return [for (final call in arrived) call.status = _handle(call).status];
  }

  /// Như [loseReplyOnce] nhưng chọn theo câu trả lời; tự gỡ sau lần đầu.
  bool Function(QaCall call)? loseReplyWhen;

  /// Lệnh ghi kế tiếp, lệnh nào cũng vậy, bị từ chối: giao dịch huỷ nên không
  /// ghi gì và khoá không được lưu.
  QaRefusal? refuseWriteOnce;

  /// Đường dẫn đang trả 503.
  final Set<String> down = {};

  /// Đường dẫn trả 200 kèm thân này thay cho dữ liệu thật.
  final Map<String, Object?> replyInstead = {};

  /// Đường dẫn trả lỗi này: trạng thái, mã, câu báo.
  final Map<String, (int, String, String)> failWith = {};

  /// Máy chủ lỡ trả thừa dữ liệu khách ở bản SHORT: app vẫn không được hiện.
  bool leakInShort = false;

  /// Máy chủ lỡ trả giá phòng cho người thiếu money.view.
  bool leakPrice = false;

  /// Máy chủ lỡ trả tiền ở Tổng quan, Cảnh báo cho người thiếu money.view.
  bool leakMoney = false;

  /// Máy chủ lỡ trả số điện thoại khách cho người thiếu guest.contact_view.
  bool leakContact = false;

  /// Máy chủ lỡ cho tải ảnh bill khi thiếu payment.create.
  bool leakBill = false;

  /// Tệp ảnh bill theo mã. Ảnh tải lên có mã dạng UUID.
  final Map<String, QaBill> bills = {};

  /// Giờ các lần tải ảnh còn trong cửa sổ 60 giây, theo tên người dùng.
  final Map<String, List<DateTime>> _uploadHits = {};

  /// Đồng hồ của bộ giới hạn tải ảnh; mặc định tiến theo pump. Test không có
  /// màn thì phải đặt.
  DateTime Function()? uploadClock;

  /// BillOrphanMarker.markOrphans, lúc [now]: đánh dấu ảnh tải quá 24 giờ mà
  /// chưa từng gắn vào khoản nào.
  int markOrphanBills(DateTime now) {
    final before = now.subtract(const Duration(hours: 24));
    var marked = 0;
    for (final MapEntry(key: id, value: bill) in bills.entries) {
      if (bill.orphaned ||
          !(bill.uploadedAt ?? _recorded).isBefore(before) ||
          _everAttached(id)) {
        continue;
      }
      bill.orphaned = true;
      marked++;
    }
    return marked;
  }

  /// Đơn mà sổ và dòng dịch vụ được ghi vào lúc này.
  static final _recorded = DateTime.utc(2026, 12, 22, 7, 5);

  /// Mã của khoá là số thứ tự trong danh sách, tính từ 1: không gỡ khỏi đây.
  List<QaLock> locks = [];

  /// Bảng alert, kể cả dòng đã đóng. Đọc Tổng quan hay Cảnh báo là đồng bộ lại.
  final List<QaAlert> alerts = [];

  /// Nguồn đặt và phương thức thu, theo thứ tự sort_order.
  List<(int, String)> sources = [(1, 'Nguồn mẫu')];

  /// Mã các nguồn đã ngừng dùng: vẫn nằm trong danh sách, active là false.
  final Set<int> inactiveSources = {};
  List<(int, String)> methods = [(1, 'Chuyển khoản'), (2, 'Tiền mặt')];

  /// Theo thứ tự sort_order.
  List<QaBank> banks = [];

  /// Tệp trong kho ảnh theo mã ảnh.
  final Map<String, Uint8List> photos = {};

  /// Cảnh báo của bộ tính giá.
  List<String> priceWarnings = [];

  /// Khoá tạm đăng nhập (429).
  int? loginRetryAfter;

  Duration uplink = const Duration(milliseconds: 20);
  Duration downlink = const Duration(milliseconds: 20);

  /// Giữ câu trả lời (sau khi đã xử lý) tới khi completer xong.
  Completer<void>? Function(QaCall call)? holdReply;

  List<QaOrder> Function(String date) orders = (_) => const [];

  /// Theo thứ tự máy chủ trả về.
  List<QaRoom> rooms = [];

  /// Mọi lần ghi thật, kể cả lần CLEAN lên CLEAN chỉ đổi giờ dọn.
  final List<QaWrite> writes = [];

  /// Đồng hồ của cơ sở dữ liệu; đồng hồ giả của testWidgets bắt đầu từ 2015.
  DateTime Function() wallClock = DateTime.now;

  List<QaBooking> bookings = [];
  List<QaCustomer> customers = [];

  /// Chỉ các dòng đã có trong bảng cleaning_task.
  List<QaTask> tasks = [];
  final List<QaTaskWrite> taskWrites = [];
  final List<QaFoodWrite> foodWrites = [];
  final List<QaStayWrite> stayWrites = [];
  final List<QaCreateWrite> createWrites = [];

  /// Mỗi lần sửa đơn ghi thật, kèm version sau khi ghi.
  final List<({int code, String by, int version})> updateWrites = [];
  final List<QaLockWrite> lockWrites = [];
  final List<QaLineWrite> lineWrites = [];

  /// Mỗi khoản thu ghi thật, qua lệnh.
  final List<({int code, int paymentId, int amount, String by})> payWrites = [];

  /// Bảng payment_method, theo thứ tự máy chủ trả về.
  List<QaMethod> payMethods = [];

  /// Bảng notification, thứ tự nào cũng được.
  List<QaNotification> notifications = [];

  /// notification_read_mark: mốc "đọc hết" theo mã người dùng.
  final Map<int, int> readMarks = {};

  /// notification_read: (mã người dùng, mã thông báo), chỉ gồm dòng đã ghi thật.
  final Set<(int, int)> readRows = {};

  /// Bảng idempotency_key: (khoá, người gọi, api) tới (thân, kết quả).
  final _idempotency = <(String, String, String), (String, String)>{};

  List<Map<String, Object?>> serviceItems = [
    serviceItem(1, 'Mì tôm', 'FOOD'),
    serviceItem(2, 'Nước suối', 'DRINK'),
    serviceItem(3, 'Bánh đã ngưng', 'FOOD', active: false),
    serviceItem(4, 'Phụ thu giờ', 'EXTRA_HOUR'),
    serviceItem(5, 'Thêm khách', 'EXTRA_GUEST'),
    serviceItem(6, 'Giặt đồ', 'OTHER'),
  ];

  /// Giá đặc biệt để dò rò rỉ.
  static const itemPrice = 45678;

  static Map<String, Object?> serviceItem(
    int id,
    String name,
    String category, {
    bool active = true,
  }) => {
    'id': id,
    'name': name,
    'category': category,
    'unitPrice': itemPrice,
    'sortOrder': id,
    'active': active,
    'version': 0,
  };

  String Function(String date, String view)? text;

  List<Map<String, Object?>> facilities = [
    facility(1, 'Cơ sở Mẫu Một'),
    facility(2, 'Cơ sở Mẫu Hai'),
  ];

  static Map<String, Object?> facility(
    int id,
    String name, {
    bool active = true,
  }) => {
    'id': id,
    'name': name,
    'shortName': 'M$id',
    'address': null,
    'holidayFactor': 1.25,
    'sortOrder': id,
    'active': active,
    'version': 0,
  };

  static QaUser fullUser() => QaUser(
    id: 1,
    username: 'nhanvien.a',
    password: 'mat-khau-mau-a',
    displayName: 'Nhân Viên A',
    permissions: {permShort, permFull, permMoney},
  );

  static QaUser shortUser() => QaUser(
    id: 2,
    username: 'donphong.b',
    password: 'mat-khau-mau-b',
    displayName: 'Dọn Phòng B',
    permissions: {permShort},
  );

  /// Vai trò Dọn phòng mặc định.
  static QaUser cleaner() => QaUser(
    id: 3,
    username: 'donphong.c',
    password: 'mat-khau-mau-c',
    displayName: 'Dọn Phòng C',
    permissions: {permShort, permClean, permDirty, permGuestName},
  );

  // Đồng hồ giả của testWidgets, tiến theo pump.
  DateTime get _now => TestWidgetsFlutterBinding.instance.clock.now();

  Iterable<QaCall> to(String path) => calls.where((c) => c.path == path);
  Iterable<QaCall> get schedules => to('/api/checkout-schedule');
  Iterable<QaCall> get refreshes => to('/api/auth/app/refresh');
  Iterable<QaCall> get logins => to('/api/auth/app/login');
  Iterable<QaCall> get roomLists => to('/api/housekeeping/rooms');
  Iterable<QaCall> get taskLists => to('/api/cleaning-tasks');
  Iterable<QaCall> get searches => to('/api/availability');
  Iterable<QaCall> get dashboards => to('/api/dashboard');
  Iterable<QaCall> get alertLists => to('/api/alerts');
  Iterable<QaCall> get calendars => to('/api/room-calendar');
  Iterable<QaCall> get orderLists =>
      to('/api/orders').where((c) => c.method == 'GET');
  Iterable<QaCall> get createCalls =>
      to('/api/orders').where((c) => c.method == 'POST');
  Iterable<QaCall> get updateCalls =>
      orderDetails.where((c) => c.method == 'PATCH');
  Iterable<QaCall> get priceQuotes => to('/api/price-quote');
  Iterable<QaCall> get overdues => to('/api/orders/overdue');
  Iterable<QaCall> get orderDetails =>
      calls.where((c) => RegExp(r'^/api/orders/\d+$').hasMatch(c.path));
  Iterable<QaCall> get stayCalls => calls.where(
    (c) => RegExp(r'^/api/orders/\d+/(check-|undo-)').hasMatch(c.path),
  );
  Iterable<QaCall> get closeCalls => calls.where(
    (c) => RegExp(r'^/api/orders/\d+/(cancel|no-show)$').hasMatch(c.path),
  );
  Iterable<QaCall> get lineCalls => calls.where(
    (c) => RegExp(r'^/api/orders/\d+/service-lines').hasMatch(c.path),
  );
  Iterable<QaCall> get addLineCalls =>
      lineCalls.where((c) => c.method == 'POST');
  Iterable<QaCall> get deleteLineCalls =>
      lineCalls.where((c) => c.method == 'DELETE');
  Iterable<QaCall> get payCalls => calls.where(
    (c) => RegExp(r'^/api/orders/\d+/payments$').hasMatch(c.path),
  );
  Iterable<QaCall> get lockCalls =>
      calls.where((c) => RegExp(r'^/api/room-locks(/|$)').hasMatch(c.path));
  Iterable<QaCall> get customerLists => to('/api/customers');
  Iterable<QaCall> get customerStays => calls.where(
    (c) => RegExp(r'^/api/customers/\d+/stays$').hasMatch(c.path),
  );
  Iterable<QaCall> get billCalls =>
      calls.where((c) => c.path.startsWith('/api/bill-files/'));
  Iterable<QaCall> get uploadCalls => to('/api/bill-files');
  Iterable<QaCall> get suggests => to('/api/room-suggestions');
  Iterable<QaCall> get quotes => to('/api/quote-message');
  Iterable<QaCall> get photoCalls =>
      calls.where((c) => c.path.startsWith('/api/room-photos/'));
  Iterable<QaCall> get reports =>
      calls.where((c) => c.path.startsWith('/api/reports/'));
  Iterable<QaCall> get notificationLists => to('/api/notifications');
  Iterable<QaCall> get notificationWrites => calls.where(
    (c) => c.method == 'POST' && c.path.startsWith('/api/notifications/'),
  );
  Iterable<QaCall> get puts => calls.where((c) => c.method == 'PUT');

  /// Mọi lệnh ghi nghiệp vụ, không tính đăng nhập và làm mới.
  Iterable<QaCall> get commands =>
      calls.where((c) => c.method == 'PUT' || c.method == 'DELETE');

  QaRoom room(int id) => rooms.singleWhere((r) => r.id == id);

  /// Người khác báo phòng từ máy của họ.
  void markByOther(int roomId, String status) =>
      _setRoom(room(roomId), status, 'nguoi.khac');

  int _others = 0;

  /// [user] gửi một lệnh từ máy của họ: xử lý ngay, không vào [calls].
  (int, Object?) act(
    QaUser user,
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, Object?> body = const {},
    String? key,
    Uint8List? file,
  }) {
    final reply = _business(
      user,
      QaCall(
        method,
        path,
        query,
        null,
        body,
        key: key ?? 'may-khac-${++_others}',
        file: file == null ? null : (bytes: file, type: 'image/jpeg'),
      ),
    );
    return (reply.status, reply.json);
  }

  QaBooking booking(int code) => bookings.singleWhere((b) => b.code == code);

  QaTask? taskOf(int orderCode, String type, [String? date]) => tasks
      .where(
        (t) => t.orderCode == orderCode && t.type == type && t.date == date,
      )
      .firstOrNull;

  /// Lễ tân nhận phòng cho khách (StayService): phòng phải sạch.
  void checkIn(int code) {
    final order = booking(code);
    if (order.status != 'NEW' || room(order.roomId).status != 'CLEAN') {
      throw StateError('Không nhận phòng được.');
    }
    _doCheckIn(order, 'le.tan');
  }

  /// Lễ tân trả phòng cho khách, đơn đã cân tiền.
  void checkOut(int code) {
    final order = booking(code);
    if (order.status != 'IN_STAY') throw StateError('Không trả phòng được.');
    _doCheckOut(order, 'le.tan');
  }

  /// Lễ tân hoàn tác trả phòng: phòng giữ nguyên trạng thái.
  void undoCheckOut(int code) {
    final order = booking(code);
    if (order.status != 'COMPLETED') throw StateError('Không hoàn tác được.');
    _doUndoCheckOut(order, 'le.tan');
  }

  /// Việc của người khác chen vào ngay lúc lệnh huỷ, không đến tới nơi, sau khi
  /// app đã đọc lại đơn. Chạy một lần.
  void Function()? beforeClose;

  void _raceClose() {
    final race = beforeClose;
    beforeClose = null;
    race?.call();
  }

  /// Như [beforeClose], cho lệnh tạo đơn: sau lần app đọc lại giá sau cùng.
  void Function()? beforeCreate;

  /// Như [beforeClose], cho lệnh sửa đơn.
  void Function()? beforeUpdate;

  /// Như [beforeClose], cho lệnh thêm, xoá dịch vụ.
  void Function()? beforeServiceWrite;

  /// Như [beforeClose], cho lệnh ghi khoản thu.
  void Function()? beforePay;

  /// Thu ngân thu [amount] trên máy khác. Không đổi version của đơn.
  void collect(int code, int amount) {
    final b = booking(code)..balance -= amount;
    if (b.payments.isNotEmpty) b._unlisted += amount;
  }

  /// Thu ngân đảo khoản [paymentId] trên web (PaymentService.reverse).
  void reversePayment(int code, int paymentId) {
    final b = booking(code);
    final p = b.payments.singleWhere((p) => p.id == paymentId);
    b
      ..payments = [
        ...b.payments,
        QaPayment(
          _nextPaymentId,
          -p.amount,
          kind: 'REVERSAL',
          method: p.method,
          transfer: p.transfer,
          methodName: p.methodName,
          reason: 'Ghi nhầm',
          reversesId: p.id,
          receivedAt: _seconds(wallClock()),
          recordedAt: _seconds(wallClock()),
        ),
      ]
      ..balance += p.amount;
  }

  int get _nextPaymentId =>
      bookings.expand((o) => o.payments).fold(4000, (m, p) => max(m, p.id)) + 1;

  /// Mọi access token đang có hết hạn ngay, phiên vẫn sống.
  void expireAccessTokens() {
    for (final a in _access.values) {
      a.expiresAt = _now;
    }
  }

  /// Quản lý khoá phiên từ xa: cả access lẫn refresh đều chết.
  void revokeAllSessions() {
    for (final r in _refresh.values) {
      r.family.revoked = true;
    }
  }

  bool isLiveRefreshToken(String? token) {
    final r = _refresh[token];
    return r != null && !r.used && !r.family.revoked;
  }

  int get liveSessions => _refresh.values
      .where((r) => !r.used && !r.family.revoked)
      .map((r) => r.family)
      .toSet()
      .length;

  /// Phiên có sẵn từ lần mở app trước; trả refresh token.
  String issueRefreshFor(QaUser user) =>
      (_issue(_Family(user, true)).json! as Map)['refreshToken'] as String;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytesIn = await request.finalize().toBytes();
    final multipart = (request.headers['Content-Type'] ?? '').startsWith(
      'multipart/form-data',
    );
    final file = multipart
        ? readUpload(
            http.Request(request.method, request.url)
              ..headers.addAll(request.headers)
              ..bodyBytes = bytesIn,
          )
        : null;
    final raw = multipart ? latin1.decode(bytesIn) : utf8.decode(bytesIn);
    final auth = request.headers.entries
        .where((h) => h.key.toLowerCase() == 'authorization')
        .map((h) => h.value)
        .firstOrNull;
    final call = QaCall(
      request.method,
      request.url.path,
      request.url.queryParameters,
      auth?.replaceFirst('Bearer ', ''),
      raw.isEmpty || multipart
          ? const {}
          : (jsonDecode(raw) as Map<String, Object?>),
      raw: raw,
      file: file,
      queryAll: request.url.queryParametersAll,
      key: request.headers.entries
          .where((h) => h.key.toLowerCase() == 'idempotency-key')
          .map((h) => h.value)
          .firstOrNull,
    );
    calls.add(call);
    if (offline) throw http.ClientException('mất mạng', request.url);
    await Future<void>.delayed(uplink);
    if (offline || dropRequestOnce.remove(call.path)) {
      throw http.ClientException('mất mạng', request.url);
    }
    if (delayRequestOnce.remove(call.path)) {
      _late.add(call);
      throw http.ClientException('đứt kết nối', request.url);
    }

    final reply = _handle(call);
    call.status = reply.status;
    final hold = holdReply?.call(call);
    if (hold != null) await hold.future;
    await Future<void>.delayed(downlink);
    final lost = loseReplyWhen?.call(call) ?? false;
    if (lost) loseReplyWhen = null;
    if (loseReplyOnce.remove(call.path) || lost || offline) {
      throw http.ClientException('đứt kết nối', request.url);
    }
    final bytes =
        reply.image ??
        (reply.json == null
            ? const <int>[]
            : utf8.encode(jsonEncode(reply.json)));
    return http.StreamedResponse(
      Stream.value(bytes),
      reply.status,
      request: request,
      headers: {'content-type': 'application/json', ...reply.headers},
    );
  }

  _Reply _error(int status, String code, String message) =>
      _Reply(status, {'code': code, 'message': message});

  _Reply _handle(QaCall call) {
    if (down.contains(call.path)) {
      return _Reply(503, {
        'code': 'INTERNAL_ERROR',
        'message': 'Máy chủ đang bận.',
        'traceId': 'vet-mau-1',
      });
    }
    if (failWith[call.path] case (final status, final code, final message)) {
      return _error(status, code, message);
    }
    if (replyInstead.containsKey(call.path)) {
      return _Reply(200, replyInstead[call.path]);
    }
    switch ('${call.method} ${call.path}') {
      case 'POST /api/auth/app/login':
        return _login(call);
      case 'POST /api/auth/app/refresh':
        return _rotate(call);
    }

    final access = _access[call.bearer];
    if (access == null ||
        access.family.revoked ||
        !access.expiresAt.isAfter(_now)) {
      return _error(401, 'UNAUTHENTICATED', 'Bạn cần đăng nhập để tiếp tục.');
    }
    final user = access.family.user;
    switch ('${call.method} ${call.path}') {
      case 'GET /api/auth/me':
        return _Reply(200, {
          'id': user.id,
          'username': user.username,
          'displayName': user.displayName,
          'role': {'id': 1, 'code': 'MAU', 'name': 'Vai trò mẫu'},
          'permissions': user.permissions.toList()..sort(),
          'facilityScope': {'all': true, 'facilityIds': <int>[]},
          'mustChangePassword': user.mustChangePassword,
          'tenant': {'id': 1, 'name': 'Doanh nghiệp mẫu'},
        });
      case 'POST /api/auth/app/logout':
        access.family.revoked = true;
        final sent = _refresh[call.body['refreshToken']];
        if (sent != null && sent.family.user == user) {
          sent.family.revoked = true;
        }
        return _Reply(204);
      case 'POST /api/auth/app/change-password':
        return _changePassword(user, access.family, call);
    }
    if (user.mustChangePassword) {
      return _error(
        403,
        'PASSWORD_CHANGE_REQUIRED',
        'Bạn cần đổi mật khẩu trước khi tiếp tục.',
      );
    }
    return _business(user, call);
  }

  _Reply _business(QaUser user, QaCall call) {
    switch ('${call.method} ${call.path}') {
      case 'GET /api/facilities':
        return _Reply(200, {'items': facilities});
      case 'GET /api/checkout-schedule':
        return _schedule(user, call);
      case 'GET /api/housekeeping/rooms':
        return _rooms(user, call);
      case 'GET /api/cleaning-tasks':
        return _taskList(user, call);
      case 'GET /api/availability':
        return _availability(user, call);
      case 'GET /api/room-suggestions':
        return _suggestions(user, call);
      case 'GET /api/quote-message':
        return _quoteMessage(user, call);
      case 'GET /api/dashboard':
        return _forFacility(user, call, (id) => _dashboard(user, id));
      case 'GET /api/alerts':
        return _forFacility(user, call, (id) => _alertList(user, id));
      case 'GET /api/room-calendar':
        return _calendar(user, call);
      case 'GET /api/orders':
        return _orderList(user, call);
      case 'GET /api/customers':
        return _customerList(user, call);
      case 'GET /api/orders/overdue':
        return _forFacility(user, call, (id) => _overdue(user, id));
      case 'GET /api/reports/overview':
        return _reportOverview(user, call);
      case 'GET /api/reports/collections':
        return _reportCollections(user, call);
      case 'GET /api/reports/occupancy':
        return _reportOccupancy(user, call);
      case 'GET /api/reports/debts':
        return _reportDebts(user, call);
      case 'GET /api/service-items':
        return _Reply(200, {'items': serviceItems});
      case 'GET /api/notifications':
        return _notificationList(user, call);
      case 'GET /api/notifications/summary':
        return _notificationSummary(user, call);
      case 'POST /api/notifications/read-all':
        return _readAllNotifications(user, call);
      case 'POST /api/room-locks':
        return _createLocks(user, call);
      case 'GET /api/price-quote':
        return _priceQuote(user, call);
      case 'GET /api/booking-sources':
        return _sourceList();
      case 'GET /api/payment-methods':
        // Ai đăng nhập cũng đọc được, kể cả số tài khoản
        return _Reply(200, {
          'items': [for (final m in payMethods) m._json],
        });
      case 'POST /api/orders':
        return _createOrder(user, call);
      case 'POST /api/bill-files':
        return _uploadBill(user, call);
    }
    const photoPath = '/api/room-photos/';
    if (call.method == 'GET' && call.path.startsWith(photoPath)) {
      return _photo(user, call.path.substring(photoPath.length));
    }
    const billPath = '/api/bill-files/';
    if (call.method == 'GET' && call.path.startsWith(billPath)) {
      return _bill(user, call.path.substring(billPath.length));
    }
    int? idIn(String pattern) {
      final match = RegExp('^$pattern\$').firstMatch(call.path);
      return match == null ? null : int.parse(match[1]!);
    }

    final status = idIn(r'/api/rooms/(\d+)/housekeeping-status');
    final food = idIn(r'/api/rooms/(\d+)/food-note');
    final order = idIn(r'/api/orders/(\d+)/cleaning-task');
    final task = idIn(r'/api/cleaning-tasks/(\d+)');
    final detail = idIn(r'/api/orders/(\d+)');
    final stays = idIn(r'/api/customers/(\d+)/stays');
    final notice = idIn(r'/api/notifications/(\d+)/read');
    final checkIn = idIn(r'/api/orders/(\d+)/check-in');
    final checkOut = idIn(r'/api/orders/(\d+)/check-out');
    final undo = idIn(r'/api/orders/(\d+)/undo-check-out');
    final cancel = idIn(r'/api/orders/(\d+)/cancel');
    final noShow = idIn(r'/api/orders/(\d+)/no-show');
    final lock = idIn(r'/api/room-locks/(\d+)');
    final lines = idIn(r'/api/orders/(\d+)/service-lines');
    final pay = idIn(r'/api/orders/(\d+)/payments');
    final line = RegExp(r'^/api/orders/(\d+)/service-lines/(\d+)$')
        .firstMatch(call.path);
    return switch (call.method) {
      'POST' when checkIn != null => _checkIn(user, checkIn, call),
      'POST' when checkOut != null => _checkOut(user, checkOut, call),
      'POST' when undo != null => _undoCheckOut(user, undo, call),
      'POST' when cancel != null => _cancelOrder(user, cancel, call),
      'POST' when noShow != null => _noShow(user, noShow, call),
      'POST' when lines != null => _addLines(user, lines, call),
      'POST' when pay != null => _pay(user, pay, call),
      'DELETE' when line != null => _deleteLine(
        user,
        int.parse(line[1]!),
        int.parse(line[2]!),
        call,
      ),
      'POST' when notice != null => _readNotification(user, notice, call),
      'GET' when detail != null => _orderDetail(user, detail),
      'PATCH' when detail != null => _updateOrder(user, detail, call),
      'GET' when stays != null => _customerStays(user, stays),
      'PUT' when status != null => _setStatus(user, status, call),
      'PUT' when food != null => _reportFood(user, food, call),
      'DELETE' when lock != null => _deleteLock(user, lock, call),
      'DELETE' when food != null => _clearFood(user, food, call),
      'PUT' when order != null => _updateOrderTask(user, order, call),
      'PUT' when task != null => _updateTask(user, task, call),
      _ => _error(404, 'NOT_FOUND', 'Không tìm thấy.'),
    };
  }

  _Reply _login(QaCall call) {
    final wait = loginRetryAfter;
    if (wait != null) {
      return _Reply(
        429,
        {
          'code': 'TOO_MANY_ATTEMPTS',
          'message': 'Bạn đã nhập sai quá nhiều lần. Hãy thử lại sau 1 phút.',
          'details': {'retryAfterSeconds': wait},
        },
        {'retry-after': '$wait'},
      );
    }
    final name = (call.body['username']! as String).trim().toLowerCase();
    final user = users.where((u) => u.username == name).firstOrNull;
    if (user == null || user.password != call.body['password']) {
      return _error(
        401,
        'INVALID_CREDENTIALS',
        'Sai tên đăng nhập hoặc mật khẩu.',
      );
    }
    return _issue(_Family(user, call.body['rememberMe'] == true));
  }

  _Reply _rotate(QaCall call) {
    final token = _refresh[call.body['refreshToken']];
    final dead = _error(
      401,
      'INVALID_REFRESH_TOKEN',
      'Phiên đăng nhập đã hết hạn. Hãy đăng nhập lại.',
    );
    if (token == null) return dead;
    if (token.used) {
      reusedRefreshTokens++;
      token.family.revoked = true;
      return dead;
    }
    if (token.family.revoked || !token.expiresAt.isAfter(_now)) return dead;
    token.used = true;
    return _issue(token.family);
  }

  _Reply _changePassword(QaUser user, _Family old, QaCall call) {
    final next = call.body['newPassword']! as String;
    if (next.length < 10 || next.length > 64) {
      return _error(
        422,
        'WEAK_PASSWORD',
        'Mật khẩu mới cần từ 10 đến 64 ký tự.',
      );
    }
    if (call.body['currentPassword'] != user.password) {
      return _error(
        422,
        'INVALID_CURRENT_PASSWORD',
        'Mật khẩu hiện tại không đúng.',
      );
    }
    user
      ..password = next
      ..mustChangePassword = false;
    for (final r in _refresh.values.where((r) => r.family.user == user)) {
      r.family.revoked = true;
    }
    return _issue(_Family(user, old.remember));
  }

  _Reply _issue(_Family family) {
    final n = ++_serial;
    final idle = family.remember
        ? const Duration(days: 30)
        : const Duration(hours: 12);
    _refresh['test-refresh-$n'] = _Refresh(family, _now.add(idle));
    _access['test-access-$n'] = _Access(family, _now.add(accessTtl));
    return _Reply(200, {
      'accessToken': 'test-access-$n',
      'tokenType': 'Bearer',
      'expiresIn': accessTtl.inSeconds,
      'mustChangePassword': family.user.mustChangePassword,
      'refreshToken': 'test-refresh-$n',
      'refreshExpiresIn': idle.inSeconds,
    });
  }

  _Reply _schedule(QaUser user, QaCall call) {
    final view = call.query['view'];
    final full = view == 'FULL';
    if (!user.permissions.contains(permShort) ||
        (full && !user.permissions.contains(permFull))) {
      return _error(
        403,
        'FORBIDDEN',
        'Bạn không có quyền thực hiện thao tác này.',
      );
    }
    final time = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$');
    final date = call.query['date'] ?? '';
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        !time.hasMatch(call.query['fromTime'] ?? '') ||
        !time.hasMatch(call.query['toTime'] ?? '') ||
        !(full || view == 'SHORT')) {
      return _error(400, 'VALIDATION_FAILED', 'Dữ liệu không hợp lệ.');
    }
    final facilityId = int.tryParse(call.query['facilityId'] ?? '');
    final detail = full || leakInShort;
    final money = leakInShort || user.permissions.contains(permMoney);
    final rows = [
      for (final o in [...orders(date), ..._outsOf(date)])
        if (facilityId == null || o.facilityId == facilityId)
          // NON_NULL: trường rỗng bị bỏ hẳn khỏi JSON.
          <String, Object?>{
            'checkOutAt': o.checkOutAt,
            'roomCode': o.roomCode,
            'facilityId': o.facilityId,
            if (detail) 'orderCode': o.orderCode,
            if (detail) 'guestName': o.guestName,
            if (detail && money) 'balance': o.balance,
            if (detail) 'note': ?o.note,
            if (detail) 'status': o.status,
            'urgent': o.urgent,
            'nextCheckInAt': ?o.nextCheckInAt,
          },
    ];
    return _Reply(200, {
      'view': view,
      'rows': rows,
      'roomCount': rows.length,
      'text': text?.call(date, view!) ?? 'Lịch out $date\nTổng: ${rows.length}',
    });
  }

  /// Chưa tính khách sau vào lúc mấy giờ: màn Dọn phòng không dùng.
  List<QaOrder> _outsOf(String date) => [
    for (final b in bookings)
      if (!b._closed && qaDay(b.checkOut) == date)
        QaOrder(
          checkOutAt: qaInstant(b.checkOut),
          roomCode: room(b.roomId).code,
          facilityId: room(b.roomId).facilityId,
          orderCode: b.code,
          guestName: b.guestName,
          status: b.status == 'COMPLETED'
              ? 'CHECKED_OUT'
              : b.checkOut.isBefore(wallClock())
              ? 'OVERDUE'
              : 'PENDING',
        ),
  ]..sort((a, b) => a.checkOutAt.compareTo(b.checkOutAt));

  _Reply get _forbidden =>
      _error(403, 'FORBIDDEN', 'Bạn không có quyền thực hiện thao tác này.');

  /// HousekeepingService.CURRENT_STAY.
  static bool _isCurrentStay(QaBooking b, DateTime now) =>
      b.status == 'IN_STAY' &&
          b.checkOut.isAfter(now.subtract(const Duration(hours: 12))) ||
      b.status == 'NEW' &&
          !b.unassigned &&
          !b.checkIn.isAfter(now) &&
          b.checkOut.isAfter(now);

  /// Tên khách đang ở.
  String? _staying(int roomId) {
    final now = wallClock();
    return bookings
        .where((b) => b.roomId == roomId && _isCurrentStay(b, now))
        .firstOrNull
        ?.guestName;
  }

  _Reply _rooms(QaUser user, QaCall call) {
    if (!user.permissions.contains(permShort)) return _forbidden;
    final facility = call.query['facilityId'];
    final facilityId = int.tryParse(facility ?? '');
    final status = call.query['status'];
    if ((facility != null && (facilityId == null || facilityId < 1)) ||
        !const [null, 'CLEAN', 'DIRTY'].contains(status)) {
      return _error(400, 'BAD_REQUEST', 'Dữ liệu gửi lên chưa hợp lệ.');
    }
    final names = leakInShort || user.permissions.contains(permBooking);
    return _Reply(200, {
      'items': [
        for (final r in rooms)
          if ((facilityId == null || r.facilityId == facilityId) &&
              (status == null || r.status == status))
            <String, Object?>{
              'roomId': r.id,
              'roomCode': r.code,
              'facilityId': r.facilityId,
              'housekeepingStatus': r.status,
              'changedAt': r.changedAt?.toUtc().toIso8601String(),
              'changedBy': r.changedBy,
              'salesSuspended': r.salesSuspended,
              'occupied': r.guestName != null || _staying(r.id) != null,
              if (names) 'guestName': ?(r.guestName ?? _staying(r.id)),
              'foodNote': r.foodNote,
              'foodReportedAt': r.foodReportedAt?.toUtc().toIso8601String(),
              'foodReportedBy': r.foodReportedBy,
            },
      ],
    });
  }

  // ---------------------------------------------------------- Thông báo

  /// NotificationService.typeCodes: loại được hỏi giao với loại người này thấy.
  static Set<String> _noticeTypes(QaUser user, [Iterable<String>? wanted]) => {
    for (final MapEntry(key: type, value: v) in _notificationTypes.entries)
      if (user.permissions.containsAll(v.all) &&
          !v.none.any(user.permissions.contains) &&
          (v.any.isEmpty || v.any.any(user.permissions.contains)) &&
          (wanted == null || wanted.isEmpty || wanted.contains(type)))
        type,
  };

  bool _isNoticeRead(QaUser user, int id) =>
      id <= (readMarks[user.id] ?? 0) || readRows.contains((user.id, id));

  /// Mã giảm dần.
  List<QaNotification> _noticesFor(
    QaUser user, {
    Iterable<String>? types,
    int? facilityId,
    bool unread = false,
  }) {
    final seen = _noticeTypes(user, types);
    return [
      for (final n in notifications)
        if (seen.contains(n.type) &&
            (facilityId == null || n.facilityId == facilityId) &&
            !(unread && _isNoticeRead(user, n.id)))
          n,
    ]..sort((a, b) => b.id.compareTo(a.id));
  }

  Map<String, Object?> _unreadCount(
    QaUser user, {
    Iterable<String>? types,
    int? facilityId,
  }) {
    final count = _noticesFor(
      user,
      types: types,
      facilityId: facilityId,
      unread: true,
    ).length;
    return {'count': count > 100 ? 100 : count, 'capped': count >= 100};
  }

  _Reply _notificationList(QaUser user, QaCall call) {
    const known = {'type', 'facilityId', 'limit', 'beforeId', 'unreadOnly'};
    if (!known.containsAll(call.query.keys)) {
      throw UnimplementedError('QaServer chưa dựng: ${call.query.keys}');
    }
    final types = [
      for (final value in call.queryAll['type'] ?? const <String>[])
        ...value.split(',').where((t) => t.isNotEmpty),
    ];
    if (!types.every(_notificationTypes.containsKey)) return _badRequest;
    int? number(String name) => int.tryParse(call.query[name] ?? '');
    for (final name in ['facilityId', 'limit', 'beforeId']) {
      final raw = call.query[name] ?? '';
      if (raw.isEmpty) continue;
      final value = number(name);
      if (value == null) return _badRequest;
      if (value < 1 || (name == 'limit' && value > 100)) return _badBody;
    }
    final unread = call.query['unreadOnly'] ?? '';
    if (!const {'', 'true', 'false'}.contains(unread)) return _badRequest;
    final limit = number('limit') ?? 20;
    final before = number('beforeId');
    final page = _noticesFor(
      user,
      types: types,
      facilityId: number('facilityId'),
      unread: unread == 'true',
    ).where((n) => before == null || n.id < before).take(limit).toList();
    return _Reply(200, {
      'items': [for (final n in page) _notice(user, n)],
      'nextBeforeId': page.length == limit ? page.last.id : null,
    });
  }

  _Reply _notificationSummary(QaUser user, QaCall call) {
    final raw = call.query['facilityId'] ?? '';
    final facilityId = int.tryParse(raw);
    if (raw.isNotEmpty && facilityId == null) return _badRequest;
    if (facilityId != null && facilityId < 1) return _badBody;
    const action = ['ORDER_OVERDUE', 'ORDER_OVERLAP', 'ROOM_DIRTY_GUEST_SOON'];
    return _Reply(200, {
      'total': _noticesFor(user, facilityId: facilityId).length,
      'unread': _unreadCount(user, facilityId: facilityId),
      // Không thấy loại nào thì 0, không thành "mọi loại"
      'action': _unreadCount(user, types: action, facilityId: facilityId),
    });
  }

  /// Khoá kiểm trước, rồi mới tới thông báo.
  _Reply _readNotification(QaUser user, int id, QaCall call) =>
      _runOnce(user, call, 'POST /api/notifications/$id/read', const {}, () {
        if (!_noticesFor(user).any((n) => n.id == id)) {
          return _error(404, 'NOT_FOUND', 'Không tìm thấy thông báo.');
        }
        final changed = !_isNoticeRead(user, id);
        if (changed) readRows.add((user.id, id));
        return _Reply(200, {'id': id, 'read': true, 'changed': changed});
      });

  /// doMarkAllRead: mốc chỉ nâng tới thông báo cũ hơn 60 giây, phần mới hơn ghi
  /// từng dòng người này thấy.
  _Reply _readAllNotifications(QaUser user, QaCall call) {
    // Lệnh qua mạng mà không có thân
    if (call.bearer != null && call.raw.isEmpty) return _badRequest;
    final upToId = call.body['upToId'];
    if (upToId is! int?) return _badRequest;
    if (upToId != null && upToId < 0) return _badBody;
    return _runOnce(
      user,
      call,
      'POST /api/notifications/read-all',
      {'upToId': upToId},
      () {
        final highest = notifications.fold(0, (m, n) => max(m, n.id));
        final upTo = upToId == null || upToId > highest ? highest : upToId;
        final cut = wallClock().subtract(const Duration(seconds: 60));
        final mark = notifications
            .where((n) => n.id <= upTo && !n.occurredAt.isAfter(cut))
            .fold(0, (m, n) => max(m, n.id));
        readMarks[user.id] = max(readMarks[user.id] ?? 0, mark);
        for (final n in _noticesFor(user, unread: true)) {
          if (n.id <= upTo) readRows.add((user.id, n.id));
        }
        return _Reply(200, {'upToId': upTo, 'unread': _unreadCount(user)});
      },
    );
  }

  /// NotificationService.toItem. ALWAYS: trường trống vẫn có, bằng null.
  Map<String, Object?> _notice(QaUser user, QaNotification n) {
    final name = user.permissions.contains(permContact) ? n.guestName : null;
    final money = user.permissions.contains(permMoney);
    final (title, message, rows) = _noticeText(n, name, money);
    return {
      'id': n.id,
      'type': n.type,
      'title': title,
      'facilityId': n.facilityId,
      'orderCode': n.orderCode,
      'roomId': rooms.where((r) => r.code == n.roomCode).firstOrNull?.id,
      'roomCode': n.roomCode,
      'actor': n.actor,
      'occurredAt': qaInstant(n.occurredAt),
      'read': _isNoticeRead(user, n.id),
      'guestName': leakContact ? n.guestName : name,
      'guestPhone': leakContact || user.permissions.contains(permContact)
          ? n.guestPhone
          : null,
      'amount': leakMoney || money ? n.amount : null,
      'detail': n.detail,
      'message': message,
      'sections': [
        if (rows.isNotEmpty) {'rows': rows},
      ],
    };
  }

  /// NotificationText.compose: tiêu đề, câu, bảng chi tiết.
  (String, String, List<Map<String, Object?>>) _noticeText(
    QaNotification n,
    String? guest,
    bool money,
  ) {
    String? join(String by, List<String?> parts) {
      final kept = [
        for (final p in parts)
          if (p != null && p.trim().isNotEmpty) p,
      ];
      return kept.isEmpty ? null : kept.join(by);
    }

    String two(int v) => '$v'.padLeft(2, '0');
    String day(DateTime t) {
      final v = t.toUtc().add(const Duration(hours: 7));
      return '${two(v.day)}/${two(v.month)}';
    }

    String clock(DateTime t) {
      final v = t.toUtc().add(const Duration(hours: 7));
      return '${two(v.hour)}:${two(v.minute)}';
    }

    String? timeDay(DateTime? t) => t == null ? null : '${clock(t)} ${day(t)}';
    String? range(DateTime? a, DateTime? b) =>
        a == null || b == null ? null : '${day(a)}-${day(b)}';
    String? stay(DateTime? a, DateTime? b, [int? guests]) {
      if (a == null || b == null) return null;
      final nights = qaDayStart(qaDay(b)).difference(qaDayStart(qaDay(a)));
      return join(' · ', [
        nights.inDays >= 1
            ? '${day(a)} → ${day(b)} · ${nights.inDays} đêm'
            : '${timeDay(a)} → ${clock(b)}',
        if (guests != null) '$guests khách',
      ]);
    }

    String? vnd(int? v) => v == null ? null : _dong(v);
    final d = n.detail;
    DateTime? time(String key, [DateTime? fallback]) =>
        DateTime.tryParse(d[key] ?? '') ?? fallback;

    final o = bookings.where((b) => b.code == n.orderCode).firstOrNull;
    final facilityId = n.facilityId;
    final facility =
        facilities.where((f) => f['id'] == facilityId).firstOrNull?['name']
            as String?;
    final code = n.orderCode == null ? 'Đơn' : 'Đơn ${n.orderCode}';
    final roomCode = n.roomCode;
    final roomText = roomCode ?? '';
    final roomAt = join(' · ', [facility, roomCode]);
    final who = n.actor.startsWith('system')
        ? 'Hệ thống'
        : users
                  .where((u) => 'user:${u.username}' == n.actor)
                  .firstOrNull
                  ?.displayName ??
              n.actor.split(':').last;
    final by = ' bởi $who';
    final source = o == null
        ? null
        : sources.where((s) => s.$1 == o.sourceId).firstOrNull?.$2;
    final sums = o?._money;
    final total = sums?['orderTotal'];
    final paid = sums == null ? null : sums['paid']! - sums['refunded']!;
    final amount = money ? n.amount : null;
    final method = d['paymentMethodName'];
    final rows = _NoticeRows();
    void moneyRows({bool divider = false}) {
      if (!money || paid == null || total == null) return;
      if (divider) rows.divider();
      final left = total - paid;
      rows
        ..add('Đã thu / tổng', '${vnd(paid)} / ${vnd(total)}')
        ..add('Còn lại', vnd(left), danger: left > 0);
    }

    var title = _notificationTypes[n.type]!.label;
    final String text;
    switch (n.type) {
      case 'BOOKING_CREATED':
        final from = time('checkInAt', o?.checkIn);
        final to = time('checkOutAt', o?.checkOut);
        final channel = d['bookingSourceName'] ?? source;
        final dates = range(from, to);
        final sum = money ? vnd(amount ?? total) : null;
        text = join(' - ', [
          code,
          channel,
          if (guest != null) 'từ $guest',
          if (dates != null) 'Ngày $dates',
          sum,
        ])!;
        rows
          ..add('Kênh · Khách', join(' · ', [channel, guest]))
          ..add('Lưu trú', stay(from, to, o?.guestCount))
          ..add('Phòng', roomAt)
          ..add('Tổng tiền', sum)
          ..add('Đã thu', money ? vnd(paid) : null);
      case 'BOOKING_CANCELLED':
        title = 'Hủy phòng';
        final dates = range(
          time('checkInAt', o?.checkIn),
          time('checkOutAt', o?.checkOut),
        );
        text =
            '${join(' - ', [code, source, if (guest != null) 'từ $guest', if (dates != null) 'Ngày $dates'])} đã bị huỷ';
        rows
          ..add('Người huỷ', who)
          ..add('Phòng vừa trả về', roomAt)
          ..add(
            'Số tiền giữ lại',
            money && paid != null && paid > 0 ? vnd(paid) : null,
          );
      case 'GUEST_CHECKED_IN' || 'GUEST_CHECKED_OUT':
        final into = n.type == 'GUEST_CHECKED_IN';
        text = '$code - phòng $roomText đã ${into ? 'nhận' : 'trả'} phòng$by';
        rows
          ..add('Phòng', roomAt)
          ..add(
            into ? 'Giờ nhận thực tế' : 'Giờ trả thực tế',
            timeDay(time(into ? 'actualCheckInAt' : 'actualCheckOutAt')),
          );
        moneyRows();
      case 'PAYMENT_RECEIVED':
        title = 'Thêm thanh toán';
        text =
            '$code thêm thanh toán${amount == null ? '' : ' ${vnd(amount)}'}'
            '${method == null ? '' : ' ($method)'}$by'
            '${!money || paid == null ? '' : ', còn lại ${vnd(total! - paid)}'}';
        rows
          ..add('Số tiền', vnd(amount))
          ..add('Hình thức', method)
          ..add('Ghi nhận bởi', who);
        moneyRows(divider: true);
      case 'REFUND':
        text =
            '$code hoàn tiền${amount == null ? '' : ' ${vnd(amount)}'}'
            '${method == null ? '' : ' ($method)'}$by';
        rows
          ..add('Số tiền hoàn', vnd(amount))
          ..add('Hình thức', method)
          ..add('Người thực hiện', who);
      case 'SERVICE_USED':
        final name = d['serviceName'] ?? 'dịch vụ';
        final quantity = d['quantity'];
        final q = int.tryParse(quantity ?? '') ?? 0;
        text =
            '$code - phòng $roomText ghi thêm dịch vụ $name'
            '${quantity == null ? '' : ' ×$quantity'}'
            '${amount == null ? '' : ' - ${vnd(amount)}'}$by';
        rows
          ..add(
            'Dịch vụ',
            join(' · ', [
              name,
              if (quantity != null) '×$quantity',
              if (amount != null && q > 0 && amount % q == 0)
                '${vnd(amount ~/ q)}/lần',
            ]),
          )
          ..add('Ghi vào', roomText.isEmpty ? null : 'Phòng $roomText')
          ..add('Người ghi', who);
        if (money && sums != null) {
          rows
            ..divider()
            ..add('Tổng dịch vụ của đơn', vnd(sums['serviceTotal']));
        }
      case 'BOOKING_RESCHEDULED':
        final (oldRoom, newRoom) = (d['oldRoomCode'], d['newRoomCode']);
        final (oldIn, oldOut) = (time('oldCheckInAt'), time('oldCheckOutAt'));
        final newIn = time('newCheckInAt', o?.checkIn);
        final newOut = time('newCheckOutAt', o?.checkOut);
        bool same(DateTime? a, DateTime? b) =>
            a == null || b == null || a.isAtSameMomentAs(b);
        final moved = oldRoom != null && newRoom != null;
        if (moved && same(oldIn, newIn) && same(oldOut, newOut)) {
          title = 'Đổi phòng';
          String at(String r) => facility == null ? r : '$r ($facility)';
          text = '$code đổi phòng từ ${at(oldRoom)} sang ${at(newRoom)}$by';
          rows
            ..change('Phòng', oldRoom, newRoom)
            ..add('Loại phòng', facility);
        } else {
          title = moved ? 'Đổi ngày, đổi phòng' : 'Đổi ngày';
          final (from, to) = (range(oldIn, oldOut), range(newIn, newOut));
          text =
              '$code - phòng ${newRoom ?? roomText} - đổi ngày'
              '${from == null || to == null ? '' : ' từ $from sang $to'}'
              '${d['change'] == 'EXTEND' ? ' (thêm giờ)' : ''}$by';
          if (!same(oldIn, newIn)) {
            rows.change('Giờ nhận', timeDay(oldIn)!, timeDay(newIn)!);
          }
          if (!same(oldOut, newOut)) {
            rows.change('Giờ trả', timeDay(oldOut)!, timeDay(newOut)!);
          }
          if (moved) rows.change('Phòng', oldRoom, newRoom);
          rows
            ..divider()
            ..add('Phòng', roomAt)
            ..add('Lưu trú', stay(newIn, newOut));
        }
        rows.add('Người thực hiện', who);
      case 'ROOM_STATUS_CHANGED':
        String name(String? s) => switch (s) {
          'CLEAN' => 'Sẵn sàng',
          'DIRTY' => 'Phòng bẩn',
          _ => s ?? '?',
        };
        text =
            'Phòng $roomText đổi trạng thái từ ${name(d['oldStatus'])} sang '
            '${name(d['newStatus'])}$by';
      case 'ORDER_OVERDUE':
        final out = o?.checkOut;
        // Máy chủ nói "khách còn nợ" với cả người thiếu money.view
        text =
            '$code - phòng $roomText đã quá giờ trả'
            '${out == null ? '' : ' ${timeDay(out)}'}'
            '${d['alertKind'] == 'OVERDUE_WITH_BALANCE' ? ', khách còn nợ' : ', chưa bấm trả phòng'}';
        rows
          ..add('Phòng', roomAt)
          ..add('Giờ trả', timeDay(out));
        moneyRows();
      case 'ORDER_OVERLAP':
        final other = d['otherOrderCode'];
        text =
            'Phòng $roomText: $code chồng giờ'
            '${other == null ? '' : ' với đơn $other'}';
        rows
          ..add('Phòng', roomAt)
          ..add('Lưu trú', stay(o?.checkIn, o?.checkOut))
          ..add('Đơn trùng', other);
      case 'ROOM_DIRTY_GUEST_SOON':
        final at = timeDay(time('checkInAt', o?.checkIn));
        text =
            'Phòng $roomText chưa dọn, khách '
            '${code.replaceFirst('Đơn', 'đơn')} vào lúc $at';
        rows
          ..add('Phòng', roomAt)
          ..add('Giờ khách vào', at);
      case 'CHECKOUT_SOON':
        final at = timeDay(time('checkOutAt', o?.checkOut));
        text = '$code - phòng $roomText sắp tới giờ trả $at';
        rows
          ..add('Phòng', roomAt)
          ..add('Giờ trả', at);
      case 'PRICE_CHANGED':
        final what = [
          if (d['roomTypeName'] case final v?) 'loại phòng $v',
          if (d['date'] case final v?) 'ngày $v',
          if (d['parameterLabel'] case final v?) 'tham số $v',
        ].firstOrNull;
        text = 'Thay đổi giá${what == null ? '' : ' $what'}$by';
        rows.add('Người thực hiện', who);
      case 'ORDER_PRICE_CHANGED':
        title = 'Thay đổi giá';
        final was = money ? vnd(int.tryParse(d['oldRoomCharge'] ?? '')) : null;
        final now = money ? vnd(int.tryParse(d['newRoomCharge'] ?? '')) : null;
        final known = was != null && now != null;
        text =
            '$code${roomText.isEmpty ? '' : ' phòng $roomText'} đổi giá'
            '${known ? ' $was thành $now' : ''}$by';
        if (known) rows.change('Giá phòng', was, now);
        if (amount != null) {
          rows
            ..divider()
            ..add('Tổng đơn', vnd(amount));
        }
        rows.add('Người thực hiện', who);
      case 'ORDER_NOTE_UPDATED':
        text =
            '$code${roomText.isEmpty ? '' : ' - phòng $roomText'} cập nhật '
            'ghi chú$by';
        rows
          ..add('Phòng', roomAt)
          ..add('Người thực hiện', who);
      case 'ROOM_CREATED':
        final at = d['facilityName'] ?? facility;
        text = 'Phòng $roomText${at == null ? '' : ' ($at)'} được tạo$by';
      default:
        text = join(' - ', [code, if (roomText.isNotEmpty) 'phòng $roomText'])!;
    }
    return (title, text, rows.list);
  }

  // ------------------------------------------------- Tổng quan, Cảnh báo

  /// Quyền kiểm trước tham số; facilityId là @Positive Long, trống là null.
  _Reply _forFacility(
    QaUser user,
    QaCall call,
    _Reply Function(int? facilityId) then,
  ) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    final raw = call.query['facilityId'] ?? '';
    final id = int.tryParse(raw);
    if (raw.isNotEmpty && (id == null || id < 1)) return _badRequest;
    return then(id);
  }

  bool _seesMoney(QaUser user) =>
      leakMoney || user.permissions.contains(permMoney);

  /// DashboardService.get.
  _Reply _dashboard(QaUser user, int? facilityId) {
    _refreshAlerts();
    final now = wallClock();
    final today = qaDay(now);
    final dayEnd = qaDayStart(_nextDay(today));
    final orders = [
      for (final b in bookings)
        if (facilityId == null || room(b.roomId).facilityId == facilityId) b,
    ];
    bool isActive(int id) =>
        facilities.any((f) => f['id'] == id && f['active'] == true);
    // HousekeepingService.WAITING_CLEAN: có việc hôm nay đang làm thì không kể
    bool cleaning(QaRoom r) => _allTasks().any(
      (t) =>
          t.status == 'IN_PROGRESS' &&
          t.roomId == r.id &&
          !(t.order?.unassigned ?? false) &&
          qaDay(t.at) == today,
    );
    return _Reply(200, {
      'occupiedRooms': {
        for (final b in orders)
          if (_isCurrentStay(b, now)) b.roomId,
      }.length,
      'arrivalsToday': orders
          .where((b) => b.status == 'NEW' && qaDay(b.checkIn) == today)
          .length,
      'departuresToday': orders
          .where((b) => b._open && !b.unassigned && qaDay(b.checkOut) == today)
          .length,
      'dirtyRooms': rooms
          .where(
            (r) =>
                isActive(r.facilityId) &&
                (facilityId == null || r.facilityId == facilityId) &&
                r.status == 'DIRTY' &&
                !r.salesSuspended &&
                !cleaning(r),
          )
          .length,
      'openAlerts': _openAlerts(facilityId).length,
      // NON_NULL: thiếu quyền thì bỏ hẳn trường
      if (_seesMoney(user))
        'outstandingTotal': orders
            .where(
              (b) => b._open && b.checkIn.isBefore(dayEnd) && b.balance > 0,
            )
            .fold(0, (sum, b) => sum + b.balance),
    });
  }

  /// AlertService.SYNC: mở cảnh báo cho nguyên nhân mới, đóng cảnh báo hết
  /// nguyên nhân. NO_SHOW không do câu này mở hay đóng.
  void _refreshAlerts() {
    final now = wallClock();
    final causes = <(String, String), ({QaBooking order, int? roomId})>{};
    void add(String kind, String key, QaBooking o, {bool inRoom = true}) =>
        causes.putIfAbsent((
          kind,
          key,
        ), () => (order: o, roomId: inRoom ? o.roomId : null));
    for (final o in bookings.where((b) => b._open)) {
      final key = 'order:${o.code}';
      if (o.status == 'IN_STAY' && o.checkOut.isBefore(now)) {
        add(
          o.balance == 0 ? 'OVERDUE_NOT_CHECKED_OUT' : 'OVERDUE_WITH_BALANCE',
          key,
          o,
        );
      }
      if (room(o.roomId).salesSuspended && !o.unassigned) {
        add('ORDER_ON_SUSPENDED_ROOM', key, o);
      }
      for (final x in bookings) {
        if (o.unassigned ||
            x.unassigned ||
            x == o ||
            x.roomId != o.roomId ||
            x._closed ||
            !x.checkIn.isBefore(o.occupiedUntil) ||
            !o.checkIn.isBefore(x.occupiedUntil)) {
          continue;
        }
        final [low, high] = [o.code, x.code]..sort();
        add('OVERLAP', 'order:$low|order:$high', o);
      }
      if (o.unassigned &&
          o.status == 'NEW' &&
          o.checkIn.isBefore(now.add(const Duration(hours: 6)))) {
        add('UNASSIGNED_SOON', key, o, inRoom: false);
      }
    }
    final open = alerts.where((a) => !a.resolved).toList();
    for (final a in open) {
      if (a.kind != 'NO_SHOW' &&
          a.message == null &&
          !causes.containsKey((a.kind, a.subjectKey))) {
        a.resolved = true;
      }
    }
    final had = {for (final a in open) (a.kind, a.subjectKey)};
    for (final MapEntry(key: (kind, key), value: cause) in causes.entries) {
      if (had.contains((kind, key))) continue;
      alerts.add(
        QaAlert(
          alerts.fold(5000, (max, a) => a.id > max ? a.id : max) + 1,
          kind,
          key,
          facilityId: room(cause.order.roomId).facilityId,
          orderCode: cause.order.code,
          roomId: cause.roomId,
          openedAt: now,
        ),
      );
    }
  }

  List<QaAlert> _openAlerts(int? facilityId) =>
      [
        for (final a in alerts)
          if (!a.resolved && (facilityId == null || a.facilityId == facilityId))
            a,
      ]..sort((a, b) {
        final by = a.openedAt.compareTo(b.openedAt);
        return by != 0 ? by : a.id.compareTo(b.id);
      });

  /// AlertService.list.
  _Reply _alertList(QaUser user, int? facilityId) {
    _refreshAlerts();
    final open = _openAlerts(facilityId);
    return _Reply(200, {
      'items': [
        for (final a in open.take(100))
          // ALWAYS: trường rỗng vẫn có, bằng null
          {
            'id': a.id,
            'kind': a.kind,
            'subjectKey': a.subjectKey,
            'facilityId': a.facilityId,
            'orderCode': a.orderCode,
            'roomId': a.roomId,
            'message': a.message ?? _alertText(a, _seesMoney(user)),
            'openedAt': a.openedAt.toUtc().toIso8601String(),
          },
      ],
      'count': open.length,
    });
  }

  /// AlertService.message.
  String _alertText(QaAlert a, bool money) {
    String vn(DateTime t) {
      final v = t.toUtc().add(const Duration(hours: 7));
      String two(int n) => '$n'.padLeft(2, '0');
      return '${two(v.hour)}:${two(v.minute)} '
          '${two(v.day)}/${two(v.month)}/${v.year}';
    }

    String dong(int v) => _dong(v).replaceFirst(' đ', ' đồng');
    final o = bookings.where((b) => b.code == a.orderCode).firstOrNull;
    final roomId = a.roomId;
    final code = roomId == null ? null : room(roomId).code;
    final guest = o == null ? '' : ' (${o.guestName})';
    final order = 'Đơn ${a.orderCode} phòng $code$guest';
    switch (a.kind) {
      case 'OVERDUE_WITH_BALANCE':
        final balance = o!.balance;
        final rest = !money
            ? 'chưa thu đủ tiền.'
            : balance > 0
            ? 'còn thiếu ${dong(balance)}.'
            : 'đang thu thừa ${dong(-balance)}, cần đảo khoản thừa.';
        return '$order quá giờ trả ${vn(o.checkOut)}, $rest';
      case 'OVERDUE_NOT_CHECKED_OUT':
        return '$order quá giờ trả ${vn(o!.checkOut)}, đã đủ tiền, chưa bấm trả '
            'phòng.';
      case 'ORDER_ON_SUSPENDED_ROOM':
        return '$order (nhận ${vn(o!.checkIn)}) nằm trên phòng đang ngừng bán, '
            'cần chuyển phòng.';
      case 'OVERLAP':
        final pair = a.subjectKey
            .replaceAll('order:', 'đơn ')
            .replaceAll('|', ' và ');
        return 'Chồng giờ trên phòng $code: $pair.';
      case 'NO_SHOW':
        return '$order quá giờ nhận phòng.';
      case 'UNASSIGNED_SOON':
        return 'Đơn ${a.orderCode}$guest chưa xếp phòng, nhận lúc '
            '${vn(o!.checkIn)}: đổi sang phòng trống.';
      default:
        throw StateError('Loại ${a.kind} cần có câu đặt sẵn.');
    }
  }

  // ---------------------------------------------- Đơn, quá giờ, ảnh bill

  /// OrderReader.summary, withoutMoney: ALWAYS, trường trống vẫn có, bằng null.
  Map<String, Object?> _summary(QaUser user, QaBooking b) => {
    ..._fullSummary(b),
    if (!_seesMoney(user)) 'money': null,
  };

  Map<String, Object?> _fullSummary(QaBooking b) {
    final size = b.groupKey == null
        ? 1
        : bookings.where((o) => o.groupKey == b.groupKey).length;
    final r = room(b.roomId);
    return {
      'code': b.code,
      'status': b.status,
      'facilityId': r.facilityId,
      'roomId': r.id,
      'roomCode': r.code,
      'guestName': b.guestName,
      'bookingSourceName': _sourceName(b.sourceId),
      'checkInAt': qaInstant(b.checkIn),
      'checkOutAt': qaInstant(b.checkOut),
      'money': b._money,
      'version': b.version,
      'groupKey': size > 1 ? b.groupKey : null,
      'groupSize': size,
      'unassigned': b.unassigned,
    };
  }

  /// translate() của vn_fold, bỏ dấu cho bộ chữ của dữ liệu mẫu.
  static String _fold(String text) {
    const from =
        'àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđ';
    const to =
        'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';
    return [
      for (final c in text.toLowerCase().split(''))
        from.contains(c) ? to[from.indexOf(c)] : c,
    ].join().trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  /// SORTS['upcoming']: chưa qua ngày trả trước, theo giờ nhận tính từ hôm nay;
  /// đã qua thì xuống cuối, mới nhất trước.
  int _upcoming(QaBooking a, QaBooking b) {
    final today = qaDayStart(qaDay(wallClock()));
    bool past(QaBooking o) => o.checkOut.isBefore(today);
    if (past(a) != past(b)) return past(a) ? 1 : -1;
    DateTime from(QaBooking o) => o.checkIn.isBefore(today) ? today : o.checkIn;
    return [
      from(a).compareTo(from(b)),
      if (past(a)) b.checkIn.compareTo(a.checkIn),
      a.checkIn.compareTo(b.checkIn),
      a.code.compareTo(b.code),
    ].firstWhere((c) => c != 0, orElse: () => 0);
  }

  /// SORTS['checkInAt'].
  static int _byCheckIn(QaBooking a, QaBooking b) {
    final by = a.checkIn.compareTo(b.checkIn);
    return by != 0 ? by : a.code.compareTo(b.code);
  }

  /// Số điện thoại chuẩn hoá: bỏ dấu cách, chấm, ngoặc, gạch; +84 thành 0.
  static String _digits(String text) => text
      .replaceAll(RegExp(r'[\s.()-]'), '')
      .replaceFirst(RegExp(r'^\+84'), '0');

  /// Quyền đọc danh bạ khách; trước PR 13 chỉ đòi booking.view.
  bool _seesCustomers(QaUser user) =>
      user.permissions.contains(permBooking) &&
      (!backend.guardsContacts || user.permissions.contains(permContact));

  /// CustomerController.search, CustomerService.search. Trước PR 13, thiếu
  /// guest.contact_view thì mất đúng số điện thoại, còn tên, kênh liên hệ, ghi
  /// chú vẫn trả.
  _Reply _customerList(QaUser user, QaCall call) {
    if (!_seesCustomers(user)) return _forbidden;
    final query = call.query;
    if (!const {'q', 'page', 'size'}.containsAll(query.keys)) {
      throw UnimplementedError('QaServer chưa dựng: ${query.keys}');
    }
    for (final name in ['page', 'size']) {
      final raw = query[name] ?? '';
      if (raw.isNotEmpty && int.tryParse(raw) == null) return _badRequest;
    }
    final q = query['q'] ?? '';
    if (q.length > 100) {
      return _invalidParam('Từ khoá tìm khách tối đa 100 ký tự.');
    }
    final page = int.tryParse(query['page'] ?? '') ?? 0;
    final size = int.tryParse(query['size'] ?? '') ?? 20;
    if (page < 0 || size < 1 || size > 100) {
      return _invalidParam('Trang bắt đầu từ 0, mỗi trang từ 1 đến 100 dòng.');
    }
    final contact = user.permissions.contains(permContact);
    final term = q.trim();
    final digits = _digits(term);
    final byPhone = contact && RegExp(r'^[0-9]{2,15}$').hasMatch(digits);
    final rows =
        [
          for (final c in customers)
            if (!c.deleted &&
                (term.isEmpty ||
                    _fold(c.name).contains(_fold(term)) ||
                    byPhone && _digits(c.phone ?? '').startsWith(digits)))
              c,
        ]..sort((a, b) {
          // Không từ khoá: mới nhất trước. Có từ khoá: theo tên bỏ dấu
          if (term.isEmpty) return b.id.compareTo(a.id);
          final by = _fold(a.name).compareTo(_fold(b.name));
          return by != 0 ? by : a.id.compareTo(b.id);
        });
    return _Reply(200, {
      'items': [
        for (final c in rows.skip(page * size).take(size))
          {
            'id': c.id,
            'name': c.name,
            'phone': contact || leakContact ? c.phone : null,
            'contactChannel': c.contactChannel,
            'note': c.note,
            'existing': false,
            'version': 0,
          },
      ],
      'page': page,
      'size': size,
      'total': rows.length,
    });
  }

  /// ReportController.customerStays, CustomerStayService.get. NON_NULL: thiếu money.view thì vắng hẳn các trường tiền.
  _Reply _customerStays(QaUser user, int id) {
    if (!_seesCustomers(user)) return _forbidden;
    final customer = customers
        .where((c) => c.id == id && !c.deleted)
        .firstOrNull;
    if (customer == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy khách.');
    }
    final money = _seesMoney(user);
    final all = [
      for (final b in bookings)
        if (b.customerId == id) b,
    ]..sort((a, b) => _byCheckIn(b, a));
    final live = [
      for (final b in all)
        if (!b._closed) b,
    ];
    int paid(QaBooking b) => b._money['paid']! - b._money['refunded']!;
    return _Reply(200, {
      'customerId': id,
      'customerName': customer.name,
      'note': customer.note,
      'summary': {
        'orderCount': all.length,
        'completedCount': all.where((b) => b.status == 'COMPLETED').length,
        'cancelledCount': all.length - live.length,
        if (live.isNotEmpty) ...{
          'firstCheckInAt': qaInstant(live.last.checkIn),
          'lastCheckInAt': qaInstant(live.first.checkIn),
        },
        if (money) 'totalSpent': live.fold(0, (sum, b) => sum + paid(b)),
      },
      'items': [
        for (final b in all.take(100))
          {
            'code': b.code,
            'facilityName': facilities.singleWhere(
              (f) => f['id'] == room(b.roomId).facilityId,
            )['name'],
            'roomCode': room(b.roomId).code,
            'sourceName': 'Nguồn mẫu',
            'checkInAt': qaInstant(b.checkIn),
            'checkOutAt': qaInstant(b.checkOut),
            'status': b.status,
            if (money) ...{
              'orderTotal': b._money['orderTotal'],
              'paid': paid(b),
              'balance': b.balance,
            },
          },
      ],
    });
  }

  /// OrderController.list, OrderReader.list.
  _Reply _orderList(QaUser user, QaCall call) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    final query = call.query;
    const known = {
      ...{'q', 'facilityId', 'status', 'balance', 'sort', 'page', 'size'},
      ...{'checkInFrom', 'checkInTo', 'checkOutFrom', 'checkOutTo'},
    };
    final sorts = <String, int Function(QaBooking a, QaBooking b)>{
      'upcoming': _upcoming,
      'checkInAt': _byCheckIn,
    };
    final sort = sorts[query['sort']];
    if (!known.containsAll(query.keys) || sort == null) {
      throw UnimplementedError('QaServer chưa dựng: ${query.keys}');
    }
    for (final name in ['facilityId', 'page', 'size']) {
      final raw = query[name] ?? '';
      if (raw.isNotEmpty && int.tryParse(raw) == null) return _badRequest;
    }
    int? number(String name) => int.tryParse(query[name] ?? '');
    final times = <String, DateTime>{};
    for (final name in known.where((k) => k.startsWith('check'))) {
      final raw = (query[name] ?? '').trim();
      if (raw.isEmpty) continue;
      final time = _parseTime(raw);
      if (time == null) {
        return _invalidParam(
          '$name không đúng định dạng thời điểm, '
          'ví dụ 2027-03-05T14:00:00+07:00.',
        );
      }
      times[name] = time;
    }
    final page = number('page') ?? 0;
    final size = number('size') ?? 20;
    if (page < 0 || size < 1 || size > 100) {
      return _invalidParam('Trang bắt đầu từ 0, mỗi trang từ 1 đến 100 dòng.');
    }
    final q = query['q'] ?? '';
    if (q.length > 100) return _invalidParam('Từ khoá tối đa 100 ký tự.');
    // List<String> của Spring: tách theo dấu phẩy
    final status = [
      if (query['status'] case final raw? when raw.isNotEmpty)
        for (final s in raw.split(',')) s.trim(),
    ];
    const statuses = ['NEW', 'IN_STAY', 'COMPLETED', 'CANCELLED', 'NO_SHOW'];
    if (!status.every(statuses.contains)) {
      return _invalidParam('Trạng thái chỉ nhận: ${statuses.join(', ')}.');
    }
    final balance = query['balance'];
    if (!const [null, 'OUTSTANDING', 'SETTLED'].contains(balance)) {
      return _invalidParam('Lọc còn tiền chỉ nhận OUTSTANDING hoặc SETTLED.');
    }
    final facilityId = number('facilityId');
    final contact = user.permissions.contains(permContact);
    final digits = _digits(q.trim());
    final isNumber = RegExp(r'^[0-9]{1,18}$').hasMatch(digits);
    bool found(QaBooking b) =>
        q.trim().isEmpty ||
        _fold(b.guestName).contains(_fold(q)) ||
        isNumber && b.code == int.parse(digits) ||
        isNumber &&
            contact &&
            digits.length >= 3 &&
            _digits(b.phone ?? '').startsWith(digits);
    // Nửa mở [từ, tới)
    bool within(DateTime at, String name) {
      final from = times['${name}From'];
      final to = times['${name}To'];
      return (from == null || !at.isBefore(from)) &&
          (to == null || at.isBefore(to));
    }

    final rows = [
      for (final b in bookings)
        if (found(b) &&
            (facilityId == null || room(b.roomId).facilityId == facilityId) &&
            (status.isEmpty || status.contains(b.status)) &&
            within(b.checkIn, 'checkIn') &&
            within(b.checkOut, 'checkOut') &&
            // Không xét money.view, đúng như máy chủ
            (balance == null || (b.balance != 0) == (balance == 'OUTSTANDING')))
          b,
    ]..sort(sort);
    int sum(String key) => rows.fold(0, (sum, b) => sum + b._money[key]!);
    return _Reply(200, {
      'items': [
        for (final b in rows.skip(page * size).take(size)) _summary(user, b),
      ],
      'page': page,
      'size': size,
      'total': rows.length,
      // NON_NULL: thiếu quyền thì bỏ hẳn trường
      if (_seesMoney(user))
        'totals': {
          for (final key in ['orderTotal', 'paid', 'balance']) key: sum(key),
        },
    });
  }

  /// OrderReader.overdue: 300 dòng tính trước khi chia nhóm; chia nhóm theo
  /// tiền kể cả khi người gọi thiếu money.view.
  _Reply _overdue(QaUser user, int? facilityId) {
    final now = wallClock();
    if (backend.asksWhenOccupied) return _overdueNewestFirst(user, facilityId);
    final rows =
        [
          for (final b in bookings)
            if ((b.status == 'IN_STAY' && b.checkOut.isBefore(now) ||
                    b.status == 'NEW' && b.checkIn.isBefore(now)) &&
                (facilityId == null || room(b.roomId).facilityId == facilityId))
              b,
        ]..sort((a, b) {
          final by = a.checkOut.compareTo(b.checkOut);
          return by != 0 ? by : a.code.compareTo(b.code);
        });
    List<Object?> group(bool Function(QaBooking b) test) => [
      for (final b in rows.take(300))
        if (test(b)) _summary(user, b),
    ];
    return _Reply(200, {
      'paidAwaitingCheckout': group(
        (b) => b.status == 'IN_STAY' && b.balance == 0,
      ),
      'withBalance': group((b) => b.status == 'IN_STAY' && b.balance != 0),
      'notCheckedIn': group((b) => b.status == 'NEW'),
    });
  }

  /// OrderReader.overdue từ 4845cff: mỗi trạng thái 300 đơn mới quá giờ nhất.
  _Reply _overdueNewestFirst(QaUser user, int? facilityId) {
    final now = wallClock();
    DateTime lateAt(QaBooking b) => b.status == 'NEW' ? b.checkIn : b.checkOut;
    List<QaBooking> late(String status) =>
        ([
              for (final b in bookings)
                if (b.status == status &&
                    lateAt(b).isBefore(now) &&
                    (facilityId == null ||
                        room(b.roomId).facilityId == facilityId))
                  b,
            ]..sort((a, b) {
              final by = lateAt(b).compareTo(lateAt(a));
              return by != 0 ? by : b.code.compareTo(a.code);
            }))
            .take(300)
            .toList();
    final out = late('IN_STAY');
    return _Reply(200, {
      'paidAwaitingCheckout': [
        for (final b in out)
          if (b.balance == 0) _summary(user, b),
      ],
      'withBalance': [
        for (final b in out)
          if (b.balance != 0) _summary(user, b),
      ],
      'notCheckedIn': [for (final b in late('NEW')) _summary(user, b)],
    });
  }

  /// OrderReader.detail rồi OrderDetail.forCaller.
  _Reply _orderDetail(QaUser user, int code) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    final b = bookings.where((b) => b.code == code).firstOrNull;
    if (b == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
    }
    return _Reply(200, _forCaller(user, _detail(b)));
  }

  /// OrderDetail.forCaller.
  Map<String, Object?> _forCaller(QaUser user, Map<String, Object?> full) => {
    ...full,
    if (!leakContact && !user.permissions.contains(permContact))
      'customerPhone': null,
    if (!_seesMoney(user)) ...{
      'money': null,
      'systemPrice': null,
      'priceOverrideReason': null,
      'priceFormula': <String>[],
      'payments': <Object>[],
      'serviceLines': <Object>[],
    },
  };

  /// OrderReader.detail, chưa lọc theo quyền.
  Map<String, Object?> _detail(QaBooking b) {
    final next = [
      if (!b.unassigned)
        for (final o in bookings)
          if (o != b &&
              o.roomId == b.roomId &&
              !o._closed &&
              !o.unassigned &&
              !o.checkIn.isBefore(b.checkOut))
            o,
    ]..sort((a, b) => a.checkIn.compareTo(b.checkIn));
    final at = qaInstant(_recorded);
    String? instant(DateTime? t) => t == null ? null : qaInstant(t);
    return {
      ..._fullSummary(b),
      'customerId': b.customerId ?? 5000 + b.code,
      'customerPhone': b.phone,
      'bookingSourceId': b.sourceId,
      'guestCount': b.guestCount,
      'systemPrice': b.systemPrice,
      // Không xét money.view, đúng như máy chủ
      'priceOverridden': b.roomCharge != b.systemPrice,
      'priceOverrideReason': b.priceOverrideReason,
      'priceFormula': ['Công thức mẫu'],
      'actualCheckInAt': instant(b.actualIn),
      'actualCheckOutAt': instant(b.actualOut),
      'cancelReason': b.cancelReason,
      'note': b.note,
      'gohostCode': null,
      'nextOrder': next.isEmpty
          ? null
          : {
              'code': next.first.code,
              'checkInAt': qaInstant(next.first.checkIn),
            },
      'payments': [for (final p in b.payments) _paymentJson(b, p)],
      'serviceLines': [
        // ORDER BY created_at, id
        for (final l
            in [...b.lines]..sort((x, y) {
              final by = (x.createdAt ?? _recorded).compareTo(
                y.createdAt ?? _recorded,
              );
              return by != 0 ? by : x.id.compareTo(y.id);
            }))
          _lineJson(l),
      ],
      'createdAt': at,
      'createdBy': 'user:thungan.mau',
      'roomTypeName': 'Loại mẫu',
      'sameBooking': [
        if (b.groupKey != null)
          for (final o in bookings)
            if (o != b && o.groupKey == b.groupKey)
              {
                'code': o.code,
                'roomCode': room(o.roomId).code,
                'status': o.status,
              },
      ],
    };
  }

  // ------------------------------------------------ Ghi khoản thu

  /// OrderReader.payment. Lý do vượt nghi trùng không có trong câu trả lời.
  static Map<String, Object?> _paymentJson(QaBooking b, QaPayment p) => {
    'id': p.id,
    'kind': p.kind,
    'amount': p.amount,
    'paymentMethodId': p.methodName == null ? (p.transfer ? 1 : 2) : p.method,
    'paymentMethodName':
        p.methodName ?? (p.transfer ? 'Chuyển khoản' : 'Tiền mặt'),
    'receivedAt': qaInstant(p.receivedAt ?? _recorded),
    'recordedAt': qaInstant(p.recordedAt ?? _recorded),
    'recordedBy': p.recordedBy,
    'note': p.note,
    'reason': p.reason,
    'bankTransactionRef': p.bankRef,
    'reversesPaymentId': p.reversesId,
    'reversed': b.payments.any((r) => r.reversesId == p.id),
    'billFileIds': _billsOf(b, p),
    'missingBill': p.kind == 'PAYMENT' && p.transfer && _billsOf(b, p).isEmpty,
  };

  /// payment_bill còn gắn: đảo khoản là gỡ ảnh.
  static List<String> _billsOf(QaBooking b, QaPayment p) =>
      b.payments.any((r) => r.reversesId == p.id) ? const [] : p.billIds;

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  /// PaymentController.create: thân hợp lệ, rồi quyền, rồi khoá, rồi đơn.
  _Reply _pay(QaUser user, int code, QaCall call) {
    final race = beforePay;
    beforePay = null;
    race?.call();
    final body = call.body;
    final (amount, methodId) = (body['amount'], body['paymentMethodId']);
    if ((amount != null && amount is! int) ||
        (methodId != null && methodId is! int)) {
      return _badRequest;
    }
    final texts = {
      'bankTransactionRef': 100,
      'note': 500,
      'duplicateConfirmedReason': 500,
    };
    if (texts.keys.any((k) => body[k] != null && body[k] is! String)) {
      return _badRequest;
    }
    if (body['receivedAt'] != null) {
      throw UnimplementedError('QaServer chưa dựng: giờ nhận');
    }
    final sentBills = body['billFileIds'];
    if (sentBills is! List? ||
        (sentBills ?? const []).any(
          (id) => id != null && (id is! String || !_uuid.hasMatch(id)),
        )) {
      return _badRequest;
    }
    if (amount is! int ||
        amount < 1 ||
        amount > 10000000000 ||
        methodId is! int ||
        methodId < 1 ||
        (sentBills?.length ?? 0) > 10 ||
        (sentBills?.contains(null) ?? false) ||
        texts.entries.any(
          (e) => ((body[e.key] as String?)?.length ?? 0) > e.value,
        )) {
      return _badBody;
    }
    if (!user.permissions.contains(permPay)) return _forbidden;
    final billIds = sentBills
        ?.map((id) => (id! as String).toLowerCase())
        .toList();
    final reply = _runOnce(
      user,
      call,
      'POST /api/orders/$code/payments',
      // Thứ tự trường của record NewPayment
      {
        'amount': amount,
        'paymentMethodId': methodId,
        'receivedAt': null,
        'billFileIds': billIds,
        for (final k in texts.keys) k: body[k],
      },
      () => _doPay(
        user,
        code,
        amount: amount,
        methodId: methodId,
        bankRef: _blankToNull(body['bankTransactionRef'] as String?),
        note: _blankToNull(body['note'] as String?),
        reason: _blankToNull(body['duplicateConfirmedReason'] as String?),
        billIds: {...?billIds},
      ),
    );
    if (reply.status != 200) return reply;
    // PaymentResult.forCaller, áp cả lên kết quả lưu theo khoá
    return _Reply(
      201,
      user.permissions.contains(permMoney)
          ? reply.json
          : const {'payments': <Object>[], 'balance': null},
    );
  }

  /// OrderAccess.lock, requireOpen rồi PaymentLedger.record, đúng thứ tự.
  _Reply _doPay(
    QaUser user,
    int code, {
    required int amount,
    required int methodId,
    required String? bankRef,
    required String? note,
    required String? reason,
    required Set<String> billIds,
  }) {
    final b = bookings.where((b) => b.code == code).firstOrNull;
    if (b == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
    }
    if (!b._open) return _closedForService(b);
    String money(int v) => _dong(v).replaceFirst(' đ', ' đồng');
    if (amount > b.balance) {
      return _conflict(
        'PAYMENT_EXCEEDS_BALANCE',
        'Số tiền ${money(amount)} vượt số còn lại '
            '${money(max(b.balance, 0))} của đơn $code.',
        {'balance': b.balance},
      );
    }
    final method = payMethods
        .where((m) => m.id == methodId && m.active)
        .firstOrNull;
    if (method == null) {
      return _error(
        404,
        'NOT_FOUND',
        'Không tìm thấy phương thức thanh toán đang dùng.',
      );
    }
    final now = _seconds(wallClock());
    if (bankRef != null) {
      for (final o in bookings) {
        for (final p in o.payments) {
          if (p.bankRef?.trim().toLowerCase() != bankRef.toLowerCase()) {
            continue;
          }
          return _conflict(
            'DUPLICATE',
            'Mã giao dịch ngân hàng $bankRef đã ghi ở khoản ${p.id} của đơn '
                '${o.code}.',
            {'paymentId': p.id, 'orderCode': o.code},
          );
        }
      }
    }
    if (reason == null) {
      final since = now.subtract(const Duration(minutes: 10));
      QaPayment? hit;
      for (final p in b.payments) {
        final at = p.recordedAt ?? _recorded;
        if (p.kind == 'PAYMENT' &&
            p.amount == amount &&
            !at.isBefore(since) &&
            !b.payments.any((r) => r.reversesId == p.id) &&
            (hit == null || !at.isBefore(hit.recordedAt ?? _recorded))) {
          hit = p;
        }
      }
      if (hit != null) {
        final at = hit.recordedAt ?? _recorded;
        final v = at.toUtc().add(const Duration(hours: 7));
        String two(int n) => '$n'.padLeft(2, '0');
        return _conflict(
          'SUSPECTED_DUPLICATE_PAYMENT',
          'Đơn $code vừa ghi ${money(amount)} lúc '
              '${two(v.hour)}:${two(v.minute)} bởi ${hit.recordedBy} (khoản '
              '${hit.id}). Nếu đúng là khoản khác, nhập lý do để ghi.',
          {
            'paymentId': hit.id,
            'recordedBy': hit.recordedBy,
            'recordedAt': qaInstant(at),
          },
        );
      }
    }
    for (final id in billIds) {
      final refusal = _requireAttachable(id);
      if (refusal != null) return refusal;
    }
    final by = 'user:${user.username}';
    final payment = QaPayment(
      _nextPaymentId,
      amount,
      billIds: [...billIds],
      transfer: method.kind == 'BANK_TRANSFER',
      method: method.id,
      methodName: method.name,
      note: note,
      bankRef: bankRef,
      duplicateReason: reason,
      receivedAt: now,
      recordedAt: now,
      recordedBy: by,
    );
    b._record(payment);
    payWrites.add((
      code: code,
      paymentId: payment.id,
      amount: amount,
      by: user.username,
    ));
    notifications = [
      ...notifications,
      QaNotification(
        notifications.fold(8000, (m, n) => max(m, n.id)) + 1,
        'PAYMENT_RECEIVED',
        occurredAt: wallClock(),
        facilityId: room(b.roomId).facilityId,
        orderCode: code,
        roomCode: room(b.roomId).code,
        actor: by,
        amount: amount,
        detail: {
          'paymentId': '${payment.id}',
          'paymentMethodName': method.name,
          'receivedAt': qaInstant(now),
        },
      ),
    ];
    return _Reply(200, {
      'payments': [_paymentJson(b, payment)],
      'balance': b._money,
    });
  }

  // ------------------------------------------------ Ảnh bill

  /// Khoản đang giữ ảnh [id]: chỉ một, chưa bị đảo.
  (QaBooking, QaPayment)? _holderOf(String id) {
    for (final b in bookings) {
      for (final p in b.payments) {
        if (_billsOf(b, p).contains(id)) return (b, p);
      }
    }
    return null;
  }

  bool _everAttached(String id) =>
      bills[id]!.attached ||
      bookings.any((b) => b.payments.any((p) => p.billIds.contains(id)));

  /// PaymentLedger.requireAttachable. Không dựng khoá API.
  _Reply? _requireAttachable(String id) {
    final bill = bills[id];
    if (bill == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy ảnh bill $id.');
    }
    if (bill.orphaned) {
      return _error(
        422,
        'INVALID',
        'Ảnh bill $id tải lên quá 24 giờ chưa gắn vào khoản nào; hãy tải lại '
            'ảnh.',
      );
    }
    if (_holderOf(id) case (final b, final p)) {
      return _conflict(
        'BILL_ALREADY_ATTACHED',
        'Ảnh bill này đã gắn vào khoản ${p.id} của đơn ${b.code}.',
        {'orderCode': b.code, 'paymentId': p.id, 'billFileId': id},
      );
    }
    return null;
  }

  static const _maxBillBytes = 10 * 1024 * 1024;

  /// BillImageType.sniff.
  static String? _billTypeOf(Uint8List b) {
    bool at(int from, List<int> sign) =>
        b.length >= from + sign.length &&
        listEquals(b.sublist(from, from + sign.length), sign);
    if (at(0, [0xFF, 0xD8, 0xFF])) return 'image/jpeg';
    if (at(0, [0x89, ...'PNG'.codeUnits, 0x0D, 0x0A, 0x1A, 0x0A])) {
      return 'image/png';
    }
    if (at(0, 'RIFF'.codeUnits) && at(8, 'WEBP'.codeUnits)) return 'image/webp';
    return null;
  }

  /// PaymentController.upload rồi BillFileService.upload. Quá cỡ thì bộ đọc
  /// multipart chặn trước cả quyền; lần bị từ chối vì kiểu vẫn tính vào giới
  /// hạn. Kiểu app khai không được xét.
  _Reply _uploadBill(QaUser user, QaCall call) {
    final bytes = call.file?.bytes;
    if ((bytes?.length ?? 0) > _maxBillBytes) {
      return _error(
        413,
        'BILL_TOO_LARGE',
        'Ảnh quá 10MB, hãy chụp lại hoặc giảm kích thước.',
      );
    }
    if (!user.permissions.contains(permPay)) return _forbidden;
    if (bytes == null || bytes.isEmpty) {
      return _error(
        400,
        'VALIDATION_FAILED',
        'Chưa chọn ảnh bill (phần "file").',
      );
    }
    final now = (uploadClock ?? () => _now)();
    const window = Duration(seconds: 60);
    final hits = _uploadHits.putIfAbsent(user.username, () => [])
      ..removeWhere((at) => !at.isAfter(now.subtract(window)));
    if (hits.length >= 30) {
      final left = hits.first.add(window).difference(now).inMilliseconds;
      final wait = max(1, (left + 999) ~/ 1000);
      return _Reply(
        429,
        {
          'code': 'TOO_MANY_REQUESTS',
          'message': 'Bạn tải ảnh quá nhanh, hãy thử lại sau $wait giây.',
          'details': {'retryAfterSeconds': wait},
        },
        {'retry-after': '$wait'},
      );
    }
    hits.add(now);
    final type = _billTypeOf(bytes);
    if (type == null) {
      return _error(
        415,
        'BILL_TYPE_NOT_ALLOWED',
        'Chỉ nhận ảnh JPEG, PNG hoặc WebP.',
      );
    }
    var id = bills.entries
        .where((e) => listEquals(e.value.bytes, bytes))
        .firstOrNull
        ?.key;
    final created = id == null;
    if (id == null) {
      id = '0b111000-0000-4000-8000-${'${bills.length + 1}'.padLeft(12, '0')}';
      bills[id] = QaBill(
        bytes,
        attached: false,
        uploadedBy: user.id,
        uploadedAt: _seconds(wallClock()),
      );
    }
    final bill = bills[id]!..orphaned = false;
    final holder = _holderOf(id);
    return _Reply(created ? 201 : 200, {
      'id': id,
      // Không băm thật: app không đọc trường này
      'sha256': 'bam-gia-$id',
      'contentType': type,
      'sizeBytes': bytes.length,
      'uploadedAt': qaInstant(bill.uploadedAt ?? _recorded),
      'uploadedBy':
          'user:${users.where((u) => u.id == bill.uploadedBy).firstOrNull?.username}',
      'attachedTo': holder == null
          ? null
          : {
              'orderCode': holder.$1.code,
              'paymentId': holder.$2.id,
              'recordedBy': holder.$2.recordedBy,
              'recordedAt': qaInstant(holder.$2.recordedAt ?? _recorded),
            },
    });
  }

  // ------------------------------------------------ Thêm, xoá dịch vụ

  /// OrderReader.serviceLine. Lý do xoá không có trong câu trả lời.
  static Map<String, Object?> _lineJson(QaLine l) => {
    'id': l.id,
    'serviceItemId': l.itemId,
    'serviceName': l.name,
    'quantity': l.quantity,
    'unitPrice': l.unitPrice,
    'lineTotal': l.quantity * l.unitPrice,
    'serviceDate': l.serviceDate,
    'extraHourFrom': l.extraFrom == null ? null : qaInstant(l.extraFrom!),
    'extraHourTo': l.extraTo == null ? null : qaInstant(l.extraTo!),
    'note': l.note,
    'reason': l.reason,
    'deleted': l.deleted,
    'createdAt': qaInstant(l.createdAt ?? _recorded),
    'createdBy': l.createdBy,
  };

  void _raceService() {
    final race = beforeServiceWrite;
    beforeServiceWrite = null;
    race?.call();
  }

  /// ServiceLinesResult, chưa lọc: các dòng [ids] theo thứ tự id, và số dư.
  Map<String, Object?> _linesResult(QaBooking b, List<int> ids) => {
    'lines': [
      for (final l in [...b.lines]..sort((x, y) => x.id.compareTo(y.id)))
        if (ids.contains(l.id)) _lineJson(l),
    ],
    'balance': b._money,
  };

  /// ServiceLinesResult.forCaller, áp cả lên kết quả lưu theo khoá.
  _Reply _linesReply(QaUser user, _Reply reply, int status) =>
      reply.status != 200
      ? reply
      : _Reply(
          status,
          user.permissions.contains(permMoney)
              ? reply.json
              : const {'lines': <Object>[], 'balance': null},
        );

  /// OrderAccess.requireOpen.
  _Reply _closedForService(QaBooking b) => _error(
    409,
    'ORDER_CLOSED',
    'Đơn ${b.code} đã ${_closedLabel(b)}, không thêm dịch vụ hay sửa tiền '
        'được.',
  );

  /// StayController.addLines: thân hợp lệ, rồi quyền, rồi khoá, rồi đơn.
  _Reply _addLines(QaUser user, int code, QaCall call) {
    _raceService();
    final raw = call.body['lines'];
    if (raw != null && raw is! List) return _badRequest;
    if (raw is! List || raw.isEmpty || raw.length > 50) return _badBody;
    final inputs = <Map<String, Object?>>[];
    for (final line in raw) {
      if (line == null) return _badBody;
      if (line is! Map) return _badRequest;
      final (id, quantity, price) = (
        line['serviceItemId'],
        line['quantity'],
        line['unitPrice'],
      );
      final (date, note, how) = (
        line['serviceDate'],
        line['note'],
        line['onExisting'],
      );
      if ((id != null && id is! int) ||
          (quantity != null && quantity is! int) ||
          (price != null && price is! int) ||
          (note != null && note is! String) ||
          (date != null &&
              (date is! String ||
                  !RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(date))) ||
          !const [null, 'MERGE', 'NEW_LINE'].contains(how)) {
        return _badRequest;
      }
      if (id is! int ||
          id < 1 ||
          quantity is! int ||
          quantity < 1 ||
          quantity > 1000 ||
          (price is int && (price < 0 || price > 1000000000)) ||
          (note is String && note.length > 500)) {
        return _badBody;
      }
      // Thứ tự trường của record LineInput
      inputs.add({
        'serviceItemId': id,
        'quantity': quantity,
        'unitPrice': price,
        'serviceDate': date,
        'note': note,
        'onExisting': how,
      });
    }
    if (!user.permissions.contains(permService)) return _forbidden;
    final reply = _runOnce(
      user,
      call,
      'POST /api/orders/$code/service-lines',
      inputs,
      () => _doAddLines(user, code, inputs),
    );
    return _linesReply(user, reply, 201);
  }

  /// ServiceLineService.doAdd: một giao dịch cho cả lệnh, một dòng hỏng là
  /// không dòng nào được ghi, không thông báo nào được gửi.
  _Reply _doAddLines(QaUser user, int code, List<Map<String, Object?>> inputs) {
    final b = bookings.where((b) => b.code == code).firstOrNull;
    if (b == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
    }
    if (!b._open) return _closedForService(b);
    final now = _seconds(wallClock());
    final by = 'user:${user.username}';
    var lines = [...b.lines];
    var added = 0;
    final ids = <int>[];
    final writes = <QaLineWrite>[];
    final notices = <(int, Map<String, String>)>[];
    var nextId = bookings
        .expand((o) => o.lines)
        .fold(9000, (m, l) => max(m, l.id));
    for (final input in inputs) {
      final itemId = input['serviceItemId']! as int;
      final item = serviceItems.where((i) => i['id'] == itemId).firstOrNull;
      if (item == null) {
        return _error(404, 'NOT_FOUND', 'Không tìm thấy dịch vụ $itemId.');
      }
      final name = item['name']! as String;
      if (item['active'] != true) {
        return _invalid(
          'Dịch vụ $name đã ngừng dùng, không thêm vào đơn được.',
        );
      }
      final price = (input['unitPrice'] ?? item['unitPrice'])! as int;
      final quantity = input['quantity']! as int;
      final date = (input['serviceDate'] ?? qaDay(now)) as String;
      final how = input['onExisting'];
      QaLine? old;
      for (final l in lines) {
        if (l.itemId == itemId &&
            l.serviceDate == date &&
            !l.deleted &&
            l.extraFrom == null &&
            (old == null || l.id > old.id)) {
          old = l;
        }
      }
      String money(int v) => _dong(v).replaceFirst(' đ', ' đồng');
      var total = quantity;
      int? merged;
      if (old != null && how != 'NEW_LINE') {
        final before = old;
        if (how == null) {
          final day = date.substring(5).split('-').reversed.join('/');
          return _conflict(
            'SERVICE_LINE_EXISTS',
            'Đơn đã có $name ngày $day (${before.quantity} × '
                '${money(before.unitPrice)}). Cộng số lượng hay thêm dòng mới?',
            {
              'lineId': before.id,
              'serviceItemId': itemId,
              'quantity': before.quantity,
              'unitPrice': before.unitPrice,
            },
          );
        }
        if (price != before.unitPrice) {
          return _invalid(
            'Đơn giá khác dòng đang có (${money(before.unitPrice)}), không '
            'cộng số lượng được; hãy chọn thêm dòng mới.',
          );
        }
        total = merged = before.quantity + quantity;
        if (total > 1000) {
          return _invalid('Tổng số lượng sau khi cộng vượt 1000.');
        }
        lines = [
          for (final l in lines)
            l.id == before.id ? l._delete('Gộp số lượng vào dòng mới', by) : l,
        ];
        writes.add((
          code: code,
          lineId: before.id,
          action: 'DELETED',
          by: user.username,
        ));
      }
      final id = ++nextId;
      lines = [
        ...lines,
        QaLine(
          id,
          name,
          total,
          price,
          note: _blankToNull(input['note'] as String?)?.trim(),
          serviceDate: date,
          itemId: itemId,
          createdBy: by,
          createdAt: now,
        ),
      ];
      added += quantity * price;
      ids.add(id);
      writes.add((code: code, lineId: id, action: 'ADDED', by: user.username));
      // Thông báo mang phần VỪA THÊM, tổng sau khi gộp chỉ ở chi tiết
      notices.add((
        quantity * price,
        {
          'lineId': '$id',
          'serviceName': name,
          'quantity': '$quantity',
          'serviceDate': date,
          if (merged != null) 'mergedQuantity': '$merged',
        },
      ));
    }
    b
      ..lines = lines
      ..balance += added;
    lineWrites.addAll(writes);
    for (final (amount, detail) in notices) {
      notifications = [
        ...notifications,
        QaNotification(
          notifications.fold(8000, (m, n) => max(m, n.id)) + 1,
          'SERVICE_USED',
          occurredAt: wallClock(),
          facilityId: room(b.roomId).facilityId,
          orderCode: code,
          roomCode: room(b.roomId).code,
          actor: by,
          amount: amount,
          detail: detail,
        ),
      ];
    }
    return _Reply(200, _linesResult(b, ids));
  }

  /// StayController.deleteLine, ServiceLineService.delete: dòng đã xoá thì trả
  /// như thành công, kể cả khi đơn đã đóng hay không có lý do. Dòng phí thêm
  /// giờ cũng xoá được.
  _Reply _deleteLine(QaUser user, int code, int lineId, QaCall call) {
    _raceService();
    if (!user.permissions.contains(permService)) return _forbidden;
    final reason = call.query['reason'];
    final reply = _runOnce(
      user,
      call,
      'DELETE /api/orders/$code/service-lines/$lineId',
      {'reason': reason ?? ''},
      () {
        final b = bookings.where((b) => b.code == code).firstOrNull;
        if (b == null) {
          return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
        }
        final line = b.lines.where((l) => l.id == lineId).firstOrNull;
        if (line == null) {
          return _error(
            404,
            'NOT_FOUND',
            'Không tìm thấy dòng dịch vụ $lineId của đơn $code.',
          );
        }
        if (!line.deleted) {
          if (!b._open) return _closedForService(b);
          final why = _blankToNull(reason)?.trim();
          if (why == null) return _invalid('Nhập lý do xoá dòng dịch vụ.');
          // varchar(500): lỗi cơ sở dữ liệu, máy chủ trả 500
          if (why.runes.length > 500) {
            return _error(500, 'INTERNAL_ERROR', 'Hệ thống gặp lỗi.');
          }
          b
            ..lines = [
              for (final l in b.lines)
                l.id == lineId ? l._delete(why, 'user:${user.username}') : l,
            ]
            ..balance -= line.quantity * line.unitPrice;
          lineWrites.add((
            code: code,
            lineId: lineId,
            action: 'DELETED',
            by: user.username,
          ));
        }
        return _Reply(200, _linesResult(b, [lineId]));
      },
    );
    return _linesReply(user, reply, 200);
  }

  // ------------------------------------------- Nhận, trả, hoàn tác trả phòng

  /// StayService.STALE_STAY_HOURS.
  static const _staleStay = Duration(hours: 12);

  _Reply _checkIn(QaUser user, int code, QaCall call) =>
      _stay(user, code, 'check-in', permCheckIn, call, const {}, (b) {
        if (b.status == 'IN_STAY') return null;
        if (b.status != 'NEW') {
          return _invalidStatus(
            'Đơn $code đã ${_closedLabel(b)}, không nhận phòng được.',
          );
        }
        if (b.unassigned) {
          return _error(
            409,
            'ORDER_UNASSIGNED',
            'Đơn $code đang ở Phòng chưa xếp, chưa nhận phòng được. Đổi sang '
                'phòng trống trước.',
          );
        }
        final place = room(b.roomId);
        if (place.status != 'CLEAN') {
          return _conflict(
            'ROOM_NOT_CLEAN',
            'Phòng ${place.code} chưa dọn, chưa nhận phòng được.',
            {'roomId': place.id},
          );
        }
        _doCheckIn(b, user.username);
        return null;
      });

  _Reply _checkOut(QaUser user, int code, QaCall call) => _stay(
    user,
    code,
    'check-out',
    permCheckOut,
    call,
    const {},
    (b) {
      if (b.status == 'COMPLETED') return null;
      if (b.status != 'IN_STAY') {
        return _invalidStatus(
          b.status == 'NEW'
              ? 'Đơn $code chưa nhận phòng, chưa trả phòng được.'
              : 'Đơn $code đã huỷ, không trả phòng được.',
        );
      }
      final balance = b._money['balance']!;
      if (balance != 0) {
        String dong(int v) => _dong(v).replaceFirst(' đ', ' đồng');
        // Số tiền có cả trong câu lẫn details, không xét money.view
        return _conflict(
          'BALANCE_NOT_ZERO',
          balance > 0
              ? 'Đơn $code còn thiếu ${dong(balance)}, chưa trả phòng được.'
              : 'Đơn $code đang thu thừa ${dong(-balance)}, hãy đảo khoản thu '
                    'thừa trước khi trả phòng.',
          {'balance': balance},
        );
      }
      _doCheckOut(b, user.username);
      return null;
    },
  );

  _Reply _undoCheckOut(QaUser user, int code, QaCall call) {
    if (!user.permissions.contains(permUndo)) return _forbidden;
    final body = call.body;
    final (version, reason) = (body['version'], body['reason']);
    // Bản cũ không có trường này và bỏ qua trường lạ
    final confirm = backend.asksWhenOccupied ? body['confirm'] : null;
    if ((version != null && version is! int) ||
        (reason != null && reason is! String) ||
        (confirm != null && confirm is! bool)) {
      return _badRequest;
    }
    if (version is! int || version < 0) return _badBody;
    if (reason is! String || reason.trim().isEmpty || reason.length > 500) {
      return _badBody;
    }
    return _stay(
      user,
      code,
      'undo-check-out',
      permUndo,
      call,
      {
        'version': version,
        'reason': reason,
        if (backend.asksWhenOccupied) 'confirm': confirm == true,
      },
      (b) {
        if (b.status == 'IN_STAY') return null;
        if (b.status != 'COMPLETED') {
          return _invalidStatus(
            b.status == 'NEW'
                ? 'Đơn $code chưa nhận phòng, không có gì để hoàn tác.'
                : 'Đơn $code đã ${_closedLabel(b)}, không hoàn tác trả phòng '
                      'được.',
          );
        }
        if (b.version != version) {
          return _error(
            409,
            'VERSION_CONFLICT',
            'Mục này vừa được người khác sửa. Hãy tải lại trang rồi sửa tiếp.',
          );
        }
        final next = backend.asksWhenOccupied ? _nextGuest(b) : null;
        if (next != null && confirm != true) {
          return _conflict(
            'CONFIRMATION_REQUIRED',
            'Phòng ${room(b.roomId).code} đang có khách của đơn ${next.code}. '
                'Xác nhận nếu vẫn muốn hoàn tác trả phòng đơn $code.',
            {'orderCode': next.code, 'roomId': b.roomId},
          );
        }
        _doUndoCheckOut(b, user.username);
        return null;
      },
    );
  }

  // ------------------------------------------ Báo giá phòng, nguồn, tạo đơn

  /// PricingController.quote: có tiền mà chỉ đòi booking.view, không xét
  /// money.view, phòng ngừng bán hay đang khoá.
  _Reply _priceQuote(QaUser user, QaCall call) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    final raw = call.query['roomId'] ?? '';
    final roomId = int.tryParse(raw);
    if (raw.isNotEmpty && roomId == null) return _badRequest;
    return _withStay(
      call,
      first: () => roomId == null || roomId < 1
          ? _invalidParam('Chọn phòng cần tính giá.')
          : null,
      (stay) {
        final place = rooms.where((r) => r.id == roomId).firstOrNull;
        if (place == null) return _noRoom;
        final price = _priceOf(place, stay.guests);
        if (price == null) return _invalid(_noPriceTable);
        return _Reply(200, {
          'roomId': roomId,
          'price': price,
          'priceBeforeRounding': '$price',
          'deposit': _deposit(price),
          'formula': ['Công thức mẫu'],
          'warnings': priceWarnings,
        });
      },
    );
  }

  static const _noPriceTable = 'Loại phòng chưa có bảng giá; cần chốt tay.';

  /// BookingSourceService.list: ai đăng nhập cũng đọc được, có cả nguồn đã
  /// ngừng dùng.
  _Reply _sourceList() => _Reply(200, {
    'items': [
      for (final (i, (id, name)) in sources.indexed)
        {
          'id': id,
          'name': name,
          'sortOrder': i + 1,
          'active': !inactiveSources.contains(id),
          'version': 0,
        },
    ],
  });

  String _sourceName(int id) =>
      sources.where((s) => s.$1 == id).firstOrNull?.$2 ?? 'Nguồn mẫu';

  /// OrderController.create: quyền, dạng thân (OrderCreateBody), khoá chống
  /// trùng, rồi [_doCreate]. Không xét money.view.
  _Reply _createOrder(QaUser user, QaCall call) {
    final race = beforeCreate;
    beforeCreate = null;
    race?.call();
    if (!user.permissions.contains(permCreate)) return _forbidden;
    final body = call.body;
    for (final k in ['bookingSourceId', 'roomId', 'guestCount', 'roomCharge']) {
      if (body[k] is! int?) return _badRequest;
    }
    for (final k in ['guestName', 'phone', 'priceOverrideReason', 'note']) {
      if (body[k] is! String?) return _badRequest;
    }
    final from = _bodyTime(body['checkInAt']);
    final to = _bodyTime(body['checkOutAt']);
    if ((body['checkInAt'] != null && from == null) ||
        (body['checkOutAt'] != null && to == null)) {
      return _badRequest;
    }
    if (body['initialPayment'] != null) {
      throw UnimplementedError('Máy chủ giả không thu tiền lúc tạo đơn.');
    }
    final sourceId = body['bookingSourceId'] as int?;
    final roomId = body['roomId'] as int?;
    final guests = body['guestCount'] as int? ?? 2;
    final charge = body['roomCharge'] as int?;
    final name = body['guestName'] as String?;
    final phone = body['phone'] as String?;
    final reason = body['priceOverrideReason'] as String?;
    final note = body['note'] as String?;
    if (sourceId == null ||
        sourceId < 1 ||
        roomId == null ||
        roomId < 1 ||
        from == null ||
        to == null ||
        guests < 1 ||
        guests > 50 ||
        charge == null ||
        charge < 0 ||
        charge > 10000000000 ||
        name == null ||
        name.trim().isEmpty ||
        name.length > 150 ||
        (phone != null &&
            (phone.length > 30 ||
                !RegExp(r'^[0-9+ .()-]*$').hasMatch(phone))) ||
        (reason != null && reason.length > 500) ||
        (note != null && note.length > 2000)) {
      return _badBody;
    }
    final reply = _runOnce(
      user,
      call,
      'POST /api/orders',
      {
        'bookingSourceId': sourceId,
        'guestName': name,
        'phone': phone,
        'roomId': roomId,
        'checkInAt': from.toIso8601String(),
        'checkOutAt': to.toIso8601String(),
        'guestCount': guests,
        'roomCharge': charge,
        'priceOverrideReason': reason,
        'note': note,
      },
      () => _doCreate(
        user,
        roomId: roomId,
        sourceId: sourceId,
        from: from,
        to: to,
        guests: guests,
        charge: charge,
        name: name.trim(),
        phone: _blankToNull(phone),
        reason: _blankToNull(reason),
        note: _blankToNull(note),
      ),
    );
    return reply.status == 200
        ? _Reply(201, _forCaller(user, (reply.json! as Map).cast()))
        : reply;
  }

  static String? _blankToNull(String? s) {
    final text = s?.trim() ?? '';
    return text.isEmpty ? null : text;
  }

  /// OrderWriter.doCreate, đúng thứ tự kiểm: giờ, phòng, nguồn, khoá phòng,
  /// giá, rồi mới tới trùng giờ (ràng buộc booking_order_no_overlap).
  _Reply _doCreate(
    QaUser user, {
    required int roomId,
    required int sourceId,
    required DateTime from,
    required DateTime to,
    required int guests,
    required int charge,
    required String name,
    required String? phone,
    required String? reason,
    required String? note,
  }) {
    if (!to.isAfter(from)) return _invalidParam('Giờ trả phải sau giờ nhận.');
    if (to.difference(from).inDays > 31) {
      return _invalidParam('Khoảng thời gian tối đa 31 ngày.');
    }
    final place = rooms.where((r) => r.id == roomId).firstOrNull;
    if (place == null) return _noRoom;
    if (rooms.any((bed) => bed.parentId == roomId)) {
      return _invalid(
        'Phòng ${place.code} là phòng chứa giường, hãy chọn từng giường.',
      );
    }
    if (place.salesSuspended) {
      return _conflict(
        'ROOM_SUSPENDED',
        'Phòng ${place.code} đang ngừng bán.',
        {'roomId': roomId},
      );
    }
    if (!sources.any((s) => s.$1 == sourceId) ||
        inactiveSources.contains(sourceId)) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy nguồn khách đang dùng.');
    }
    String vn(DateTime t) {
      final v = t.toUtc().add(const Duration(hours: 7)).toIso8601String();
      final [y, m, d] = v.substring(0, 10).split('-');
      return '${v.substring(11, 16)} $d/$m/$y';
    }

    // Nửa mở [giờ nhận, giờ trả + phút dọn)
    final until = to.add(buffer);
    bool overlaps(DateTime start, DateTime end) =>
        start.isBefore(until) && from.isBefore(end);
    final locked = [
      for (final (i, l) in locks.indexed)
        if (l.roomId == roomId && !l.deleted && overlaps(l.startsAt, l.endsAt))
          (id: i + 1, lock: l),
    ]..sort((a, b) => a.lock.startsAt.compareTo(b.lock.startsAt));
    if (locked.firstOrNull case (:final id, :final lock)) {
      final kind = switch (lock.kind) {
        'MAINTENANCE' => 'Sửa phòng',
        'GUEST_HOLD' => 'Khách đặt',
        _ => 'Khác',
      };
      return _conflict(
        'ROOM_LOCKED',
        'Phòng ${place.code} đang khoá ($kind) từ ${vn(lock.startsAt)} đến '
            '${vn(lock.endsAt)}.',
        {'roomId': roomId, 'lockId': id},
      );
    }
    // checkOverride. Chưa có bảng giá thì giá hệ thống là 0
    final quoted = _priceOf(place, guests);
    final system = quoted ?? 0;
    String? kept;
    if (charge != system) {
      if (!user.permissions.contains(permOverride)) {
        return _error(
          403,
          'FORBIDDEN',
          'Bạn không có quyền chốt giá khác giá hệ thống ($system đồng).',
        );
      }
      kept =
          reason ??
          (quoted == null
              ? 'Chưa có giá hệ thống (loại phòng chưa có bảng giá)'
              : null);
      if (kept == null) {
        return _invalid(
          'Giá chốt $charge đồng khác giá hệ thống $system đồng: nhập lý do.',
        );
      }
    }
    final hits = [
      for (final b in bookings)
        if (b.roomId == roomId &&
            !b._closed &&
            !b.unassigned &&
            overlaps(b.checkIn, b.occupiedUntil))
          b,
    ]..sort(_byCheckIn);
    if (hits.firstOrNull case final hit?) {
      return _conflict(
        'ORDER_OVERLAP',
        'Phòng ${place.code} đã có đơn ${hit.code} từ ${vn(hit.checkIn)} đến '
            '${vn(hit.checkOut)} (tính cả ${hit.bufferMinutes} phút dọn).',
        {
          'orderCode': hit.code,
          'checkInAt': qaInstant(hit.checkIn),
          'checkOutAt': qaInstant(hit.checkOut),
        },
      );
    }
    final order = QaBooking(
      bookings.fold(9000, (m, b) => max(m, b.code)) + 1,
      roomId,
      checkIn: from,
      checkOut: to,
      guestName: name,
      phone: phone,
      note: note,
      roomCharge: charge,
      systemPrice: system,
      priceOverrideReason: kept,
      balance: charge,
      bufferMinutes: buffer.inMinutes,
      customerId: _attachCustomer(name, phone),
      sourceId: sourceId,
      guestCount: guests,
      version: 0,
    );
    bookings = [...bookings, order];
    createWrites.add((code: order.code, by: user.username));
    notifications = [
      ...notifications,
      QaNotification(
        notifications.fold(8000, (m, n) => max(m, n.id)) + 1,
        'BOOKING_CREATED',
        occurredAt: wallClock(),
        facilityId: place.facilityId,
        orderCode: order.code,
        roomCode: place.code,
        actor: 'user:${user.username}',
        guestName: name,
        guestPhone: phone,
        amount: charge,
        detail: {
          'checkInAt': qaInstant(from),
          'checkOutAt': qaInstant(to),
          'bookingSourceName': _sourceName(sourceId),
        },
      ),
    ];
    return _Reply(200, _detail(order));
  }

  /// PricingService.requireTimes.
  _Reply? _requireTimes(DateTime from, DateTime to) => !to.isAfter(from)
      ? _invalidParam('Giờ trả phải sau giờ nhận.')
      : to.difference(from).inDays > 31
      ? _invalidParam('Khoảng thời gian tối đa 31 ngày.')
      : null;

  /// OrderWriter.lockSellableRoom.
  _Reply? _requireSellable(int roomId) {
    final place = rooms.where((r) => r.id == roomId).firstOrNull;
    if (place == null) return _noRoom;
    if (rooms.any((bed) => bed.parentId == roomId)) {
      return _invalid(
        'Phòng ${place.code} là phòng chứa giường, hãy chọn từng giường.',
      );
    }
    return place.salesSuspended
        ? _conflict('ROOM_SUSPENDED', 'Phòng ${place.code} đang ngừng bán.', {
            'roomId': roomId,
          })
        : null;
  }

  /// OrderWriter.requireActiveSource.
  _Reply? _requireSource(int id) =>
      !sources.any((s) => s.$1 == id) || inactiveSources.contains(id)
      ? _error(404, 'NOT_FOUND', 'Không tìm thấy nguồn khách đang dùng.')
      : null;

  /// HH:mm dd/MM/yyyy giờ Việt Nam.
  static String _vn(DateTime t) {
    final v = t.toUtc().add(const Duration(hours: 7)).toIso8601String();
    final [y, m, d] = v.substring(0, 10).split('-');
    return '${v.substring(11, 16)} $d/$m/$y';
  }

  /// RoomLockService.rejectIfLocked. Nửa mở [giờ nhận, giờ trả + phút dọn).
  _Reply? _rejectIfLocked(
    int roomId,
    DateTime from,
    DateTime to,
    Duration buffer,
  ) {
    final until = to.add(buffer);
    final locked = [
      for (final (i, l) in locks.indexed)
        if (l.roomId == roomId &&
            !l.deleted &&
            l.startsAt.isBefore(until) &&
            from.isBefore(l.endsAt))
          (id: i + 1, lock: l),
    ]..sort((a, b) => a.lock.startsAt.compareTo(b.lock.startsAt));
    if (locked.firstOrNull case (:final id, :final lock)) {
      final kind = switch (lock.kind) {
        'MAINTENANCE' => 'Sửa phòng',
        'GUEST_HOLD' => 'Khách đặt',
        _ => 'Khác',
      };
      return _conflict(
        'ROOM_LOCKED',
        'Phòng ${room(roomId).code} đang khoá ($kind) từ '
            '${_vn(lock.startsAt)} đến ${_vn(lock.endsAt)}.',
        {'roomId': roomId, 'lockId': id},
      );
    }
    return null;
  }

  /// OrderWriter.checkOverride: lý do được giữ, hoặc câu từ chối.
  ({String? reason, _Reply? refused}) _checkOverride(
    QaUser user, {
    required int charge,
    required int system,
    required bool unpriced,
    required String? reason,
    required bool changed,
  }) {
    if (charge == system) return (reason: null, refused: null);
    if (changed && !user.permissions.contains(permOverride)) {
      return (
        reason: null,
        refused: _error(
          403,
          'FORBIDDEN',
          'Bạn không có quyền chốt giá khác giá hệ thống ($system đồng).',
        ),
      );
    }
    final kept =
        _blankToNull(reason) ??
        (unpriced
            ? 'Chưa có giá hệ thống (loại phòng chưa có bảng giá)'
            : null);
    return (
      reason: kept,
      refused: kept == null
          ? _invalid(
              'Giá chốt $charge đồng khác giá hệ thống $system đồng: '
              'nhập lý do.',
            )
          : null,
    );
  }

  /// Ràng buộc booking_order_no_overlap và câu của OrderWriter.overlapOr, bỏ
  /// qua [self].
  _Reply? _overlap(
    int roomId,
    DateTime from,
    DateTime to,
    Duration buffer, {
    QaBooking? self,
  }) {
    final until = to.add(buffer);
    final hits = [
      for (final b in bookings)
        if (b != self &&
            b.roomId == roomId &&
            !b._closed &&
            !b.unassigned &&
            b.checkIn.isBefore(until) &&
            from.isBefore(b.occupiedUntil))
          b,
    ]..sort(_byCheckIn);
    final hit = hits.firstOrNull;
    return hit == null
        ? null
        : _conflict(
            'ORDER_OVERLAP',
            'Phòng ${room(roomId).code} đã có đơn ${hit.code} từ '
                '${_vn(hit.checkIn)} đến ${_vn(hit.checkOut)} (tính cả '
                '${hit.bufferMinutes} phút dọn).',
            {
              'orderCode': hit.code,
              'checkInAt': qaInstant(hit.checkIn),
              'checkOutAt': qaInstant(hit.checkOut),
            },
          );
  }

  // ---------------------------------------------------------------- Sửa đơn

  /// OrderController.update: quyền, dạng thân (OrderUpdate), khoá chống trùng,
  /// rồi [_doUpdate]. Không xét money.view hay guest.contact_view.
  _Reply _updateOrder(QaUser user, int code, QaCall call) {
    final race = beforeUpdate;
    beforeUpdate = null;
    race?.call();
    if (!user.permissions.contains(permUpdate)) return _forbidden;
    final body = call.body;
    const ints = [
      ...['version', 'roomId', 'guestCount', 'bookingSourceId', 'roomCharge'],
    ];
    const texts = ['guestName', 'phone', 'priceOverrideReason', 'note'];
    const times = ['checkInAt', 'checkOutAt'];
    if (ints.any((k) => body[k] is! int?) ||
        texts.any((k) => body[k] is! String?) ||
        times.any((k) => body[k] != null && _bodyTime(body[k]) == null) ||
        body['unassigned'] is! bool?) {
      return _badRequest;
    }
    bool within(String key, int min, int max) {
      final value = body[key] as int?;
      return value == null || value >= min && value <= max;
    }

    bool fits(String key, int max) =>
        ((body[key] as String?)?.length ?? 0) <= max;
    const big = 1 << 52;
    if (body['version'] == null ||
        !within('version', 0, big) ||
        !within('roomId', 1, big) ||
        !within('guestCount', 1, 50) ||
        !within('bookingSourceId', 1, big) ||
        !within('roomCharge', 0, 10000000000) ||
        body['guestName'] == '' ||
        !fits('guestName', 150) ||
        !fits('phone', 30) ||
        !RegExp(r'^[0-9+ .()-]*$').hasMatch(body['phone'] as String? ?? '') ||
        !fits('priceOverrideReason', 500) ||
        !fits('note', 2000)) {
      return _badBody;
    }
    final reply = _runOnce(user, call, 'PATCH /api/orders/$code', {
      for (final k in [...ints, ...texts, 'unassigned']) k: body[k],
      for (final k in times) k: _bodyTime(body[k])?.toIso8601String(),
    }, () => _doUpdate(user, code, body));
    return reply.status == 200
        ? _Reply(200, _forCaller(user, (reply.json! as Map).cast()))
        : reply;
  }

  /// OrderWriter.doUpdate, đúng thứ tự kiểm.
  _Reply _doUpdate(QaUser user, int code, Map<String, Object?> req) {
    final o = bookings.where((b) => b.code == code).firstOrNull;
    if (o == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
    }
    if (o.version != req['version']) return _staleOrder;
    final askedRoom = req['roomId'] as int?;
    final toUnassigned = req['unassigned'] == true;
    if (toUnassigned && askedRoom != null) {
      return _invalid('Chọn một trong hai: một phòng, hoặc Phòng chưa xếp.');
    }
    final unassigned = toUnassigned || o.unassigned && askedRoom == null;
    final assigning = o.unassigned && !unassigned;
    final roomId = askedRoom ?? o.roomId;
    DateTime time(String key, DateTime old) {
      final sent = _bodyTime(req[key]);
      return sent == null ? old : _seconds(sent);
    }

    final from = time('checkInAt', o.checkIn);
    final to = time('checkOutAt', o.checkOut);
    final guests = req['guestCount'] as int? ?? o.guestCount;
    final sourceId = req['bookingSourceId'] as int? ?? o.sourceId;
    final name = (req['guestName'] as String?)?.trim() ?? o.guestName;
    final phone = req['phone'] as String?;
    final charge = req['roomCharge'] as int?;
    final timesChanged =
        !from.isAtSameMomentAs(o.checkIn) || !to.isAtSameMomentAs(o.checkOut);
    final stayChanged = timesChanged || guests != o.guestCount;
    final repriced = stayChanged || roomId != o.roomId;
    final bookingChanged =
        repriced ||
        unassigned != o.unassigned ||
        sourceId != o.sourceId ||
        name != o.guestName ||
        phone != null ||
        charge != null && charge != o.roomCharge;
    final note = req['note'] == null
        ? o.note
        : _blankToNull(req['note']! as String);
    if (!bookingChanged && note == o.note) return _Reply(200, _detail(o));
    if (bookingChanged && !o._open) {
      return _error(
        409,
        'ORDER_CLOSED',
        'Đơn $code đã ${_closedLabel(o)}, chỉ sửa được ghi chú, không sửa '
            'phòng, giờ, khách hay tiền.',
      );
    }
    if (toUnassigned && !o.unassigned && o.status != 'NEW') {
      return _invalidStatus(
        'Đơn $code đã nhận phòng, không chuyển sang Phòng chưa xếp được. '
        'Chỉ đơn Mới mới chuyển được.',
      );
    }
    if (unassigned && stayChanged) {
      return _invalid(
        o.unassigned
            ? 'Đơn $code đang ở Phòng chưa xếp: đổi sang phòng trống trước rồi '
                  'mới sửa giờ, số người.'
            : 'Chuyển sang Phòng chưa xếp giữ nguyên giờ và số người; sửa giờ, '
                  'số người sau khi xếp phòng.',
      );
    }
    final moving = !unassigned && (roomId != o.roomId || assigning);
    final occupies = moving || !unassigned && timesChanged;
    final buffer = Duration(minutes: o.bufferMinutes);
    final refused =
        _requireTimes(from, to) ??
        (moving ? _requireSellable(roomId) : null) ??
        (occupies ? _rejectIfLocked(roomId, from, to, buffer) : null) ??
        (sourceId != o.sourceId ? _requireSource(sourceId) : null);
    if (refused != null) return refused;

    var (system, unpriced) = (o.systemPrice, o.unpriced);
    var (roomCharge, reason) = (o.roomCharge, o.priceOverrideReason);
    var keepCharge = false;
    if (repriced) {
      final quoted = _priceOf(room(roomId), guests);
      (system, unpriced) = (quoted ?? 0, quoted == null);
      keepCharge = assigning && !stayChanged && unpriced;
      if (keepCharge) {
        final kept = _checkOverride(
          user,
          charge: roomCharge,
          system: system,
          unpriced: true,
          reason: reason,
          changed: false,
        );
        reason = kept.reason;
      } else {
        (roomCharge, reason) = (system, null);
      }
    }
    if (charge != null && !(keepCharge && charge == o.roomCharge)) {
      final override = _checkOverride(
        user,
        charge: charge,
        system: system,
        unpriced: unpriced,
        reason: req['priceOverrideReason'] as String?,
        changed: charge != o.roomCharge || repriced,
      );
      if (override.refused case final refused?) return refused;
      (roomCharge, reason) = (charge, override.reason);
    }
    if (occupies) {
      final hit = _overlap(roomId, from, to, buffer, self: o);
      if (hit != null) return hit;
    }

    final before = _detail(o);
    final (oldRoom, oldIn, oldOut) = (o.roomId, o.checkIn, o.checkOut);
    final (oldCharge, oldNote) = (o.roomCharge, o.note);
    if (phone != null) {
      final id = o.customerId = _attachCustomer(name, _blankToNull(phone));
      o.phone = customers.firstWhere((c) => c.id == id).phone;
    }
    o
      ..roomId = roomId
      ..unassigned = unassigned
      ..checkIn = from
      ..checkOut = to
      ..guestCount = guests
      ..sourceId = sourceId
      ..guestName = name
      ..systemPrice = system
      ..unpriced = unpriced
      ..priceOverrideReason = reason
      ..balance += roomCharge - oldCharge
      ..roomCharge = roomCharge
      ..note = note
      ..version += 1;
    // Trigger booking_order_gohost_touched
    if (occupies || unassigned != before['unassigned']) o.imported = false;
    updateWrites.add((code: code, by: user.username, version: o.version));

    void notify(String type, Map<String, String> detail, {int? amount}) =>
        notifications = [
          ...notifications,
          QaNotification(
            notifications.fold(8000, (m, n) => max(m, n.id)) + 1,
            type,
            occurredAt: wallClock(),
            facilityId: room(roomId).facilityId,
            orderCode: code,
            roomCode: room(roomId).code,
            actor: 'user:${user.username}',
            guestName: name,
            guestPhone: o.phone,
            amount: amount,
            detail: detail,
          ),
        ];
    if (roomId != oldRoom || timesChanged) {
      notify('BOOKING_RESCHEDULED', {
        'oldCheckInAt': qaInstant(oldIn),
        'oldCheckOutAt': qaInstant(oldOut),
        'newCheckInAt': qaInstant(from),
        'newCheckOutAt': qaInstant(to),
        if (roomId != oldRoom) ...{
          'oldRoomCode': room(oldRoom).code,
          'newRoomCode': room(roomId).code,
        },
      });
    }
    if (roomCharge != oldCharge) {
      notify('ORDER_PRICE_CHANGED', {
        'oldRoomCharge': '$oldCharge',
        'newRoomCharge': '$roomCharge',
      }, amount: o._money['orderTotal']);
    }
    if (o._open && _blankToNull(note) != _blankToNull(oldNote)) {
      notify('ORDER_NOTE_UPDATED', const {});
    }
    return _Reply(200, _detail(o));
  }

  /// CustomerService.attachForOrder: một số điện thoại một hồ sơ.
  int _attachCustomer(String name, String? phone) {
    final old = phone == null
        ? null
        : customers
              .where((c) => _digits(c.phone ?? '') == _digits(phone))
              .firstOrNull;
    if (old != null) return old.id;
    final id = customers.fold(7000, (m, c) => max(m, c.id)) + 1;
    customers = [...customers, QaCustomer(id, name, phone: phone)];
    return id;
  }

  // ------------------------------------------------ Huỷ, khách không đến

  _Reply get _staleOrder => _error(
    409,
    'VERSION_CONFLICT',
    'Mục này vừa được người khác sửa. Hãy tải lại trang rồi sửa tiếp.',
  );

  /// OrderWriter.doCancel. Phần hoàn trên 0 đồng chỉ chép tới chỗ từ chối: app
  /// không hoàn tiền.
  _Reply _cancelOrder(QaUser user, int code, QaCall call) {
    _raceClose();
    final body = call.body;
    final (version, reason) = (body['version'], body['reason']);
    final (refund, retained) = (body['refundAmount'], body['retainedAmount']);
    final method = body['refundPaymentMethodId'];
    if (version is! int || version < 0) return _badBody;
    if (reason is! String || reason.trim().isEmpty || reason.length > 500) {
      return _badBody;
    }
    if (refund is! int || refund < 0) return _badBody;
    if (retained is! int || retained < 0) return _badBody;
    if (method != null && (method is! int || method < 1)) return _badBody;
    return _stay(
      user,
      code,
      'cancel',
      permCancel,
      call,
      {
        'version': version,
        'reason': reason,
        'refundAmount': refund,
        'retainedAmount': retained,
        'refundPaymentMethodId': method,
      },
      (b) {
        if (b.status == 'CANCELLED') return null;
        if (b.version != version) return _staleOrder;
        if (b.status != 'NEW') {
          return _invalidStatus(
            b.status == 'IN_STAY'
                ? 'Đơn $code đang lưu trú không huỷ được, chỉ trả phòng.'
                : 'Đơn $code đã ${_closedLabel(b)}, không huỷ được.',
          );
        }
        final collected = b._held;
        if (refund + retained != collected) {
          // Số tiền có cả trong câu lẫn details, không xét money.view
          return _Reply(422, {
            'code': 'REFUND_MISMATCH',
            'message':
                'Số hoàn ($refund) cộng số giữ lại ($retained) phải bằng số '
                'đã thu $collected đồng.',
            'details': {'collected': collected},
          });
        }
        if (refund > 0) {
          if (!user.permissions.contains(permRefund)) {
            return _error(
              403,
              'FORBIDDEN',
              'Bạn không có quyền hoàn tiền. Chọn hoàn 0 đồng hoặc nhờ người '
                  'có quyền.',
            );
          }
          throw UnimplementedError('Máy chủ giả không hoàn tiền.');
        }
        _close(b, 'CANCELLED', reason.trim(), retained);
        _stayed(b, 'cancel', user.username, 'BOOKING_CANCELLED', {
          'checkInAt': qaInstant(b.checkIn),
          'checkOutAt': qaInstant(b.checkOut),
        });
        return null;
      },
    );
  }

  /// OrderWriter.doNoShow: giờ của máy chủ, giữ lại hết, không sinh thông báo.
  _Reply _noShow(QaUser user, int code, QaCall call) {
    _raceClose();
    final version = call.body['version'];
    if (version is! int || version < 0) return _badBody;
    return _stay(user, code, 'no-show', permCancel, call, {'version': version}, (
      b,
    ) {
      if (b.status == 'NO_SHOW') return null;
      if (b.version != version) return _staleOrder;
      if (b.status != 'NEW') {
        return _invalidStatus(
          'Đơn $code '
          '${b.status == 'IN_STAY' ? 'đang lưu trú' : 'đã ${_closedLabel(b)}'}, '
          'chỉ đơn Mới mới báo khách không đến được.',
        );
      }
      if (wallClock().isBefore(b.checkIn)) {
        final at = b.checkIn
            .toUtc()
            .add(const Duration(hours: 7))
            .toIso8601String();
        final day = at.substring(0, 10).split('-').reversed.join('/');
        return _conflict(
          'NO_SHOW_TOO_EARLY',
          'Đơn $code chưa tới giờ nhận phòng ${at.substring(11, 16)} $day, '
              'chưa báo khách không đến được.',
          {'checkInAt': qaInstant(b.checkIn)},
        );
      }
      _close(b, 'NO_SHOW', 'Khách không đến', max(0, b._held));
      _stayed(b, 'no-show', user.username, null, const {});
      return null;
    });
  }

  void _close(QaBooking b, String status, String reason, int retained) => b
    ..status = status
    ..cancelReason = reason
    ..retained = retained
    ..version += 1;

  /// Quyền, khoá, đơn, rồi [action]: trả lỗi khi từ chối, null khi đơn đã ở
  /// trạng thái đích. Kết quả lưu theo khoá là bản đủ, lọc theo quyền lúc trả.
  _Reply _stay(
    QaUser user,
    int code,
    String command,
    String permission,
    QaCall call,
    Map<String, Object?> payload,
    _Reply? Function(QaBooking b) action,
  ) {
    if (!user.permissions.contains(permission)) return _forbidden;
    final reply = _runOnce(
      user,
      call,
      'POST /api/orders/$code/$command',
      payload,
      () {
        final b = bookings.where((b) => b.code == code).firstOrNull;
        if (b == null) {
          return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
        }
        return action(b) ?? _Reply(200, _detail(b));
      },
    );
    return reply.status == 200
        ? _Reply(200, _forCaller(user, (reply.json! as Map).cast()))
        : reply;
  }

  _Reply _conflict(String code, String message, Map<String, Object?> details) =>
      _Reply(409, {'code': code, 'message': message, 'details': details});

  _Reply _invalidStatus(String message) =>
      _error(409, 'INVALID_STATUS_TRANSITION', message);

  static String _closedLabel(QaBooking b) => switch (b.status) {
    'COMPLETED' => 'hoàn thành',
    'NO_SHOW' => 'báo khách không đến',
    _ => 'huỷ',
  };

  void _doCheckIn(QaBooking b, String by) {
    b
      ..status = 'IN_STAY'
      ..actualIn = _seconds(wallClock())
      ..version += 1;
    _stayed(b, 'check-in', by, 'GUEST_CHECKED_IN', {
      'actualCheckInAt': qaInstant(b.actualIn!),
    });
  }

  /// Bản cũ: Dọn trả bắt đầu trễ, khi phòng đã được báo sạch sau giờ trả, thì
  /// về chờ. Bản mới: khách sau đã vào ở, hoặc phòng đã có khách khác từ lần trả
  /// bị hoàn tác, thì không đụng phòng; còn lại thì mở lại Dọn trả đã xong.
  void _doCheckOut(QaBooking b, String by) {
    final now = wallClock();
    b
      ..status = 'COMPLETED'
      ..actualOut = _seconds(now)
      ..version += 1;
    final place = room(b.roomId);
    final row = taskOf(b.code, 'CHECKOUT');
    if (!backend.asksWhenOccupied) {
      final changedAt = place.changedAt;
      if (row?.status == 'IN_PROGRESS' &&
          place.status == 'CLEAN' &&
          changedAt != null &&
          !changedAt.isBefore(b.checkOut)) {
        _writeRow(row!, 'PENDING', by);
      }
      _setRoom(place, 'DIRTY', by);
    } else if (_nextGuest(b) == null && !_reusedSinceUndo(b)) {
      _setRoom(place, 'DIRTY', by);
      if (row?.status == 'DONE') {
        if ((row!.scheduledAt ?? b.checkOut).isBefore(qaDayStart(qaDay(now)))) {
          row.scheduledAt = _seconds(now);
        }
        _writeRow(row, 'PENDING', by);
      }
    }
    _stayed(b, 'check-out', by, 'GUEST_CHECKED_OUT', {
      'actualCheckOutAt': qaInstant(b.actualOut!),
    });
  }

  void _doUndoCheckOut(QaBooking b, String by) {
    b
      ..undoneOut = b.actualOut
      ..status = 'IN_STAY'
      ..actualOut = null
      ..version += 1;
    _stayed(b, 'undo-check-out', by, null, const {});
  }

  /// Ghi lại một lần đổi thật, kèm thông báo [notice] nếu có.
  void _stayed(
    QaBooking b,
    String command,
    String by,
    String? notice,
    Map<String, String> detail,
  ) {
    stayWrites.add((code: b.code, command: command, by: by));
    if (notice == null) return;
    notifications = [
      ...notifications,
      QaNotification(
        notifications.fold(8000, (m, n) => max(m, n.id)) + 1,
        notice,
        occurredAt: wallClock(),
        facilityId: room(b.roomId).facilityId,
        orderCode: b.code,
        roomCode: room(b.roomId).code,
        actor: 'user:$by',
        guestName: b.guestName,
        guestPhone: b.phone,
        detail: detail,
      ),
    ];
  }

  /// StayService.nextGuest: khách sau đang ở cùng phòng, bỏ đơn kẹt.
  QaBooking? _nextGuest(QaBooking o) {
    final stale = wallClock().subtract(_staleStay);
    final here = [
      for (final n in bookings)
        if (n != o &&
            n.roomId == o.roomId &&
            n.status == 'IN_STAY' &&
            !n.unassigned &&
            n.checkIn.isAfter(o.checkIn) &&
            n.checkOut.isAfter(stale))
          n,
    ]..sort((a, b) => b.checkIn.compareTo(a.checkIn));
    return here.firstOrNull;
  }

  /// StayService.roomReusedSinceUndo.
  bool _reusedSinceUndo(QaBooking o) {
    final undone = o.undoneOut;
    return undone != null &&
        bookings.any(
          (n) =>
              n != o &&
              n.roomId == o.roomId &&
              const ['IN_STAY', 'COMPLETED'].contains(n.status) &&
              n.actualIn != null &&
              !n.actualIn!.isBefore(undone),
        );
  }

  /// PaymentController.content, BillFileService.content: không được xem thì trả
  /// 404 như không có ảnh.
  _Reply _bill(QaUser user, String rawId) {
    if (!leakBill && !user.permissions.contains(permPay)) return _forbidden;
    final bill = bills[Uri.decodeComponent(rawId)];
    if (bill == null ||
        !(_everAttached(rawId)
            ? user.permissions.contains(permBooking)
            : bill.uploadedBy == user.id)) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy ảnh bill.');
    }
    return _Reply.image(bill.bytes, _billTypeOf(bill.bytes) ?? 'image/png');
  }

  // ----------------------------------------------------------- Tìm phòng

  /// Đệm dọn mặc định, cả ở đơn đã có lẫn ở khoảng đang tìm.
  static const buffer = Duration(minutes: 30);

  /// Quyền kiểm trước tham số, như RequirePreAuthorizeInterceptor.
  _Reply _availability(QaUser user, QaCall call) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    return _withStay(
      call,
      (stay) => _Reply(200, {
        'checkInAt': qaInstant(stay.from),
        'checkOutAt': qaInstant(stay.to),
        'rooms': [
          for (final (:room, :facilityName, :price) in _freeRooms(user, stay))
            <String, Object?>{
              'roomId': room.id,
              'roomCode': room.code,
              'facilityId': room.facilityId,
              'facilityName': facilityName,
              'roomTypeName': 'Loại mẫu',
              'standardCapacity': room.capacity,
              'housekeepingStatus': room.status,
              // Không có NON_NULL: thiếu giá thì vẫn có trường, bằng null
              'quotedPrice': price,
            },
        ],
      }),
    );
  }

  _Reply _invalidParam(String message) =>
      _error(400, 'VALIDATION_FAILED', message);

  /// Đọc giờ, số khách, cơ sở rồi mới chạy [then]. [first] chạy sau khi đọc
  /// được dạng giờ, trước khi kiểm khoảng giờ.
  _Reply _withStay(
    QaCall call,
    _Reply Function(_Stay stay) then, {
    _Reply? Function()? first,
  }) {
    final facility = call.query['facilityId'] ?? '';
    final guestText = call.query['guestCount'] ?? '';
    final facilityId = int.tryParse(facility);
    final guestCount = int.tryParse(guestText);
    if ((facility.isNotEmpty && facilityId == null) ||
        (guestText.isNotEmpty && guestCount == null)) {
      return _badRequest;
    }
    final times = <DateTime?>[];
    for (final field in const ['checkInAt', 'checkOutAt']) {
      final raw = (call.query[field] ?? '').trim();
      final time = _parseTime(raw);
      if (raw.isNotEmpty && time == null) {
        return _invalidParam(
          '$field không đúng định dạng thời điểm, '
          'ví dụ 2027-03-05T14:00:00+07:00.',
        );
      }
      times.add(time);
    }
    final refused = first?.call();
    if (refused != null) return refused;
    final [from, to] = times;
    if (from == null || to == null) {
      return _invalidParam(
        'Nhập giờ nhận và giờ trả (có múi giờ, '
        'ví dụ 2027-03-05T14:00:00+07:00).',
      );
    }
    if (!to.isAfter(from)) return _invalidParam('Giờ trả phải sau giờ nhận.');
    if (to.difference(from).inDays > 31) {
      return _invalidParam('Khoảng thời gian tối đa 31 ngày.');
    }
    final guests = guestCount ?? 2;
    if (guests < 1 || guests > 50) {
      return _invalidParam('Số người từ 1 đến 50.');
    }
    return then((from: from, to: to, guests: guests, facilityId: facilityId));
  }

  static int? _priceOf(QaRoom r, int guests) {
    final price = r.price;
    if (price == null) return null;
    final extra = guests > r.capacity ? guests - r.capacity : 0;
    return price + extra * QaRoom.extraGuestPrice;
  }

  /// Khách ở lố chưa trả phòng, không kể đơn kẹt.
  static bool _overstays(QaBooking b, DateTime now) =>
      b.status == 'IN_STAY' &&
      !b.unassigned &&
      !b.checkOut.isAfter(now) &&
      b.checkOut.isAfter(now.subtract(_staleStay));

  /// BookingQueryService.availability.
  List<_FreeRoom> _freeRooms(QaUser user, _Stay stay) {
    final now = wallClock();
    // Hai khoảng nửa mở [đầu, cuối) có chồng nhau không
    bool overlaps(DateTime start, DateTime end) =>
        start.isBefore(stay.to.add(buffer)) && stay.from.isBefore(end);
    bool free(QaRoom r) =>
        r.typeActive &&
        !r.salesSuspended &&
        !rooms.any((bed) => bed.parentId == r.id) &&
        !bookings.any(
          (b) =>
              b.roomId == r.id &&
              !b._closed &&
              !b.unassigned &&
              (overlaps(b.checkIn, b.occupiedUntil) ||
                  backend.guardsContacts &&
                      _overstays(b, now) &&
                      overlaps(
                        b.checkIn,
                        now.add(Duration(minutes: b.bufferMinutes)),
                      )),
        ) &&
        !locks.any(
          (l) =>
              l.roomId == r.id && !l.deleted && overlaps(l.startsAt, l.endsAt),
        );
    final money = leakPrice || user.permissions.contains(permMoney);
    final places =
        [
          for (final f in facilities)
            if (f['active'] == true &&
                (stay.facilityId == null || f['id'] == stay.facilityId))
              f,
        ]..sort((a, b) {
          final by = (a['sortOrder']! as int).compareTo(b['sortOrder']! as int);
          return by != 0 ? by : (a['id']! as int).compareTo(b['id']! as int);
        });
    return [
      for (final f in places)
        for (final r in rooms)
          if (r.facilityId == f['id'] && free(r))
            (
              room: r,
              facilityName: f['name']! as String,
              price: money ? _priceOf(r, stay.guests) : null,
            ),
    ];
  }

  // -------------------------------------------------------- Lịch phòng

  /// Cột overlapping của BookingQueryService.calendar.
  bool _overlapping(QaBooking o) {
    bool holdsRoom(QaBooking b) => !b._closed && !b.unassigned;
    return holdsRoom(o) &&
        bookings.any((x) {
          if (x == o || x.roomId != o.roomId || !holdsRoom(x)) return false;
          if (!x.checkIn.isBefore(o.occupiedUntil) ||
              !o.checkIn.isBefore(x.occupiedUntil)) {
            return false;
          }
          final bothStay =
              x.checkIn.isBefore(o.checkOut) && o.checkIn.isBefore(x.checkOut);
          final oldPair =
              x.imported &&
              o.imported &&
              (x.status == 'COMPLETED' ||
                  o.status == 'COMPLETED' ||
                  x.pastCheckout ||
                  o.pastCheckout);
          return bothStay || !oldPair;
        });
  }

  /// OrderController.calendar, BookingQueryService.calendar.
  _Reply _calendar(QaUser user, QaCall call) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    final facility = call.query['facilityId'] ?? '';
    final daysText = call.query['days'] ?? '';
    final facilityId = int.tryParse(facility);
    if ((facility.isNotEmpty && facilityId == null) ||
        (daysText.isNotEmpty && int.tryParse(daysText) == null)) {
      return _badRequest;
    }
    final day = (call.query['from'] ?? '').trim();
    if (day.isEmpty) {
      return _invalidParam('Chọn ngày bắt đầu (from, dạng 2027-03-05).');
    }
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day) ||
        qaDay(qaDayStart(day)) != day) {
      return _invalidParam('Ngày bắt đầu không đúng dạng 2027-03-05.');
    }
    final days = int.tryParse(daysText) ?? 1;
    if (days < 1 || days > 45) {
      return _invalidParam('Số ngày xem từ 1 đến 45.');
    }
    final last = _nextDay(day, days);
    final from = qaDayStart(day);
    final to = qaDayStart(last);
    // Khoảng nửa mở [đầu, cuối) có chồng khoảng xem không
    bool inView(DateTime start, DateTime end) =>
        start.isBefore(to) && from.isBefore(end);

    final places =
        [
          for (final f in facilities)
            if (f['active'] == true &&
                (facilityId == null || f['id'] == facilityId))
              f,
        ]..sort((a, b) {
          final by = (a['sortOrder']! as int).compareTo(b['sortOrder']! as int);
          return by != 0 ? by : (a['id']! as int).compareTo(b['id']! as int);
        });
    final listed = [
      for (final f in places)
        for (final r in rooms)
          if (r.facilityId == f['id'] && !rooms.any((b) => b.parentId == r.id))
            r,
    ];
    // Đơn không xét cơ sở còn dùng hay phòng chứa giường, đúng như máy chủ
    final shown =
        [
          for (final b in bookings)
            if (b.status != 'CANCELLED' &&
                inView(b.checkIn, b.occupiedUntil) &&
                (facilityId == null || room(b.roomId).facilityId == facilityId))
              b,
        ]..sort((a, b) {
          final by = a.roomId.compareTo(b.roomId);
          return by != 0 ? by : a.checkIn.compareTo(b.checkIn);
        });
    final locked =
        [
          for (final (i, l) in locks.indexed)
            if (!l.deleted &&
                inView(l.startsAt, l.endsAt) &&
                listed.any((r) => r.id == l.roomId))
              (id: i + 1, lock: l),
        ]..sort((a, b) {
          final by = a.lock.roomId.compareTo(b.lock.roomId);
          return by != 0 ? by : a.lock.startsAt.compareTo(b.lock.startsAt);
        });
    final money = _seesMoney(user);
    return _Reply(200, {
      'from': '${day}T00:00:00+07:00',
      'to': '${last}T00:00:00+07:00',
      'rooms': [
        for (final r in listed)
          {
            'roomId': r.id,
            'roomCode': r.code,
            'facilityId': r.facilityId,
            'housekeepingStatus': r.status,
            'salesSuspended': r.salesSuspended,
            'roomTypeName': 'Loại mẫu',
          },
      ],
      'orders': [
        for (final b in shown)
          {
            'code': b.code,
            'roomId': b.roomId,
            'facilityId': room(b.roomId).facilityId,
            'status': b.status,
            'guestName': b.guestName,
            'checkInAt': qaInstant(b.checkIn),
            'checkOutAt': qaInstant(b.checkOut),
            // Thiếu quyền: balance vẫn có, bằng null; money thì bỏ hẳn
            'balance': money ? b.balance : null,
            'overlapping': _overlapping(b),
            'bookingSourceId': b.sourceId,
            'bookingSourceName': _sourceName(b.sourceId),
            'guestCount': b.guestCount,
            'createdAt': qaInstant(_recorded),
            if (money) 'money': b._money,
            'pastCheckout': b.status == 'IN_STAY' && b.pastCheckout,
            'unassigned': b.unassigned,
          },
      ],
      'locks': [for (final (:id, lock: l) in locked) _lockJson(id, l)],
    });
  }

  Map<String, Object?> _lockJson(int id, QaLock l) => {
    'id': id,
    'roomId': l.roomId,
    'startsAt': qaInstant(l.startsAt),
    'endsAt': qaInstant(l.endsAt),
    'kind': l.kind,
    'note': l.note,
    'createdBy': l.by,
    'createdAt': qaInstant(l.createdAt ?? _recorded),
  };

  // --------------------------------------------------- Khoá, mở khoá phòng

  /// RoomLockController.create: quyền, dạng thân (400), khoá chống trùng, rồi
  /// luật của RoomLockService.
  _Reply _createLocks(QaUser user, QaCall call) {
    if (!user.permissions.contains(permCreate)) return _forbidden;
    final {
      'roomIds': ids,
      'startsAt': start,
      'endsAt': end,
      'kind': kind,
      'note': note,
    } = {
      for (final k in ['roomIds', 'startsAt', 'endsAt', 'kind', 'note'])
        k: call.body[k],
    };
    final (from, to) = (_bodyTime(start), _bodyTime(end));
    if ((ids != null && (ids is! List || ids.any((i) => i is! int?))) ||
        (start != null && from == null) ||
        (end != null && to == null) ||
        kind is! String? ||
        note is! String?) {
      return _badRequest;
    }
    final roomIds = (ids as List? ?? const []).cast<int?>();
    if (roomIds.isEmpty ||
        roomIds.length > 50 ||
        roomIds.any((i) => i == null || i < 1) ||
        from == null ||
        to == null ||
        !const ['MAINTENANCE', 'GUEST_HOLD', 'OTHER'].contains(kind) ||
        (note != null && note.length > 500)) {
      return _badBody;
    }
    final reply = _runOnce(user, call, 'POST /api/room-locks', {
      'roomIds': roomIds,
      'startsAt': from.toIso8601String(),
      'endsAt': to.toIso8601String(),
      'kind': kind,
      'note': note,
    }, () => _doLock(user, roomIds.cast(), from, to, kind!, note));
    return reply.status == 200 ? _Reply(201, reply.json) : reply;
  }

  _Reply _doLock(
    QaUser user,
    List<int> roomIds,
    DateTime from,
    DateTime to,
    String kind,
    String? note,
  ) {
    if (roomIds.toSet().length < roomIds.length) {
      return _invalid('Danh sách phòng bị lặp hoặc có ô trống.');
    }
    if (!to.isAfter(from)) {
      return _invalid('Giờ kết thúc khoá phải sau giờ bắt đầu.');
    }
    if (to.difference(from) > const Duration(days: 366)) {
      return _invalid('Mỗi lần khoá tối đa 366 ngày.');
    }
    bool overlaps(DateTime start, DateTime end) =>
        start.isBefore(to) && from.isBefore(end);
    String vn(DateTime t) {
      final v = t.toUtc().add(const Duration(hours: 7)).toIso8601String();
      final [y, m, d] = v.substring(0, 10).split('-');
      return '${v.substring(11, 16)} $d/$m/$y';
    }

    // Được tất cả hoặc không phòng nào
    final ordered = [...roomIds]..sort();
    for (final id in ordered) {
      final place = rooms.where((r) => r.id == id).firstOrNull;
      if (place == null) {
        return _error(404, 'NOT_FOUND', 'Không tìm thấy phòng $id.');
      }
      if (rooms.any((bed) => bed.parentId == id)) {
        return _invalid(
          'Phòng ${place.code} là phòng chứa giường, hãy chọn từng giường.',
        );
      }
      // occupancy của đơn đã gồm giờ dọn
      final hits = [
        for (final b in bookings)
          if (b.roomId == id &&
              !b._closed &&
              !b.unassigned &&
              overlaps(b.checkIn, b.occupiedUntil))
            b,
      ]..sort(_byCheckIn);
      if (hits.firstOrNull case final hit?) {
        return _conflict(
          'ROOM_LOCK_ORDER_OVERLAP',
          'Phòng ${place.code} đã có đơn ${hit.code} từ ${vn(hit.checkIn)} '
              'đến ${vn(hit.checkOut)}, không khoá được.',
          {'roomId': id, 'orderCode': hit.code},
        );
      }
      final taken = [
        for (final (i, l) in locks.indexed)
          if (l.roomId == id && !l.deleted && overlaps(l.startsAt, l.endsAt))
            (id: i + 1, at: l.startsAt),
      ]..sort((a, b) => a.at.compareTo(b.at));
      if (taken.firstOrNull case final hit?) {
        return _conflict(
          'ROOM_LOCK_OVERLAP',
          'Phòng ${place.code} đã bị khoá trùng khoảng này.',
          {'roomId': id, 'lockId': hit.id},
        );
      }
    }
    final by = 'user:${user.username}';
    final text = note?.trim() ?? '';
    final items = <Object?>[];
    for (final id in ordered) {
      final lock = QaLock(
        id,
        from,
        to,
        kind: kind,
        note: text.isEmpty ? null : text,
        by: by,
        createdAt: wallClock(),
      );
      locks = [...locks, lock];
      lockWrites.add((id: locks.length, action: 'ROOM_LOCKED', by: by));
      items.add(_lockJson(locks.length, lock));
    }
    return _Reply(200, {'items': items});
  }

  /// RoomLockService.delete: đã gỡ thì trả như thành công, không ghi lần hai.
  _Reply _deleteLock(QaUser user, int id, QaCall call) {
    if (!user.permissions.contains(permCreate)) return _forbidden;
    final reply = _runOnce(
      user,
      call,
      'DELETE /api/room-locks/$id',
      const {},
      () {
        if (id < 1 || id > locks.length) {
          return _error(404, 'NOT_FOUND', 'Không tìm thấy khoá phòng $id.');
        }
        final lock = locks[id - 1];
        if (!lock.deleted) {
          lock.deleted = true;
          final by = 'user:${user.username}';
          lockWrites.add((id: id, action: 'ROOM_UNLOCKED', by: by));
        }
        return _Reply(200, true);
      },
    );
    return reply.status == 200 ? _Reply(204) : reply;
  }

  // ------------------------------------------------- Gợi ý, báo giá, ảnh

  /// GuestMessageService.suggest.
  _Reply _suggestions(QaUser user, QaCall call) {
    if (!user.permissions.contains(permBooking)) return _forbidden;
    if ((int.tryParse(call.query['facilityId'] ?? '') ?? 1) < 1) {
      return _badRequest;
    }
    return _withStay(call, (stay) {
      int unknownLast(int? price) => price ?? 1 << 52;
      final free = _freeRooms(user, stay)
        ..sort((a, b) {
          int dirty(_FreeRoom r) => r.room.status == 'CLEAN' ? 0 : 1;
          int small(_FreeRoom r) => r.room.capacity >= stay.guests ? 0 : 1;
          return [
            dirty(a).compareTo(dirty(b)),
            small(a).compareTo(small(b)),
            unknownLast(a.price).compareTo(unknownLast(b.price)),
            a.room.code.compareTo(b.room.code),
          ].firstWhere((c) => c != 0, orElse: () => 0);
        });
      final items = <Map<String, Object?>>[];
      void add(_FreeRoom r, String reason) => items.add({
        'roomId': r.room.id,
        'roomCode': r.room.code,
        'facilityId': r.room.facilityId,
        'facilityName': r.facilityName,
        'roomTypeName': 'Loại mẫu',
        'standardCapacity': r.room.capacity,
        'housekeepingStatus': r.room.status,
        // NON_NULL: thiếu giá thì bỏ hẳn trường
        'price': ?r.price,
        'reason': reason,
        'photoIds': r.room.photoIds,
      });
      if (free.isNotEmpty) {
        final first = free.first;
        add(first, 'Căn sạch, giá tốt nhất cho khung giờ này');
        final others = free.skip(1);
        final second =
            others
                .where(
                  (r) =>
                      r.room.facilityId != first.room.facilityId ||
                      r.price != first.price,
                )
                .firstOrNull ??
            others.firstOrNull;
        if (second != null) {
          final a = first.price, b = second.price;
          add(
            second,
            second.room.facilityId != first.room.facilityId
                ? 'Lựa chọn ở cơ sở khác: ${second.facilityName}'
                : a != null && b != null && a != b
                ? (b > a ? 'Lựa chọn cao cấp hơn' : 'Lựa chọn tiết kiệm hơn')
                : 'Lựa chọn thứ hai (chỉ còn căn cùng giá, cùng cơ sở)',
          );
        }
      }
      return _Reply(200, {
        'checkInAt': qaInstant(stay.from),
        'checkOutAt': qaInstant(stay.to),
        'items': items,
      });
    });
  }

  /// GuestMessageService.shiftAt, theo giờ máy chủ.
  String get _shift {
    final hour = wallClock().toUtc().add(const Duration(hours: 7)).hour;
    return hour >= 6 && hour < 17
        ? 'MORNING_AFTERNOON'
        : hour >= 17 && hour < 23
        ? 'EVENING'
        : 'NIGHT';
  }

  /// GuestMessageService.accountFor: đúng ca, rồi không gắn ca, rồi ca khác;
  /// cùng mức thì có mã ngân hàng trước, rồi tới thứ tự.
  QaBank? _bankFor(String shift) {
    int rank(QaBank b) =>
        (b.shift == shift
                ? 0
                : b.shift == null
                ? 1
                : 2) *
            2 +
        (b.bin == null ? 1 : 0);
    QaBank? best;
    for (final b in banks.where((b) => b.active)) {
      if (best == null || rank(b) < rank(best)) best = b;
    }
    return best;
  }

  /// PriceCalculator.deposit với tham số mặc định.
  static int _deposit(int price) {
    final half = price ~/ 2;
    if (price > 250000) return half;
    final least = half > 100000 ? half : 100000;
    return least < price ? least : price;
  }

  static String _dong(int value) =>
      '${'$value'.replaceAll(RegExp(r'\B(?=(\d{3})+(?!\d))'), '.')} đ';

  /// GuestMessageService.quote. Không kiểm phòng còn trống hay không.
  _Reply _quoteMessage(QaUser user, QaCall call) {
    if (!user.permissions.containsAll(const {permBooking, permMoney})) {
      return _forbidden;
    }
    final roomText = call.query['roomId'] ?? '';
    final roomId = int.tryParse(roomText);
    final full = (call.query['payFull'] ?? '').toLowerCase();
    if ((roomText.isNotEmpty && roomId == null) ||
        !const ['', 'true', 'false'].contains(full)) {
      return _badRequest;
    }
    return _withStay(
      call,
      first: () => roomId == null || roomId < 1
          ? _invalidParam('Chọn phòng cần tính giá.')
          : null,
      (stay) {
        final room = rooms.where((r) => r.id == roomId).firstOrNull;
        if (room == null) return _noRoom;
        final price = _priceOf(room, stay.guests);
        if (price == null) {
          return _invalid('Loại phòng chưa có bảng giá; cần chốt tay.');
        }
        final deposit = _deposit(price);
        final amount = full == 'true' || deposit <= 0 ? price : deposit;
        final shift = _shift;
        final bank = _bankFor(shift);
        String two(int n) => '$n'.padLeft(2, '0');
        String stamp(DateTime t) {
          final v = t.toUtc().add(const Duration(hours: 7));
          return '${two(v.hour)}:${two(v.minute)} '
              '${two(v.day)}/${two(v.month)}/${v.year}';
        }

        final day = stay.from.toUtc().add(const Duration(hours: 7));
        final note = 'NGON ${room.code} ${two(day.day)}${two(day.month)}';
        if (!RegExp(r'^[A-Z0-9 ]{1,25}$').hasMatch(note)) {
          throw UnimplementedError('QaServer chưa bỏ dấu, cắt nội dung CK.');
        }
        final length = stay.to.difference(stay.from);
        final minutes = length.inMinutes % 60;
        final facility = facilities.singleWhere(
          (f) => f['id'] == room.facilityId,
        );
        final warnings = [...priceWarnings];
        final bin = bank?.bin;
        String? qr;
        final lines = [
          'NGON HOME báo giá',
          'Phòng ${room.code} (Loại mẫu), ${facility['name']}',
          'Nhận ${stamp(stay.from)}, trả ${stamp(stay.to)} '
              '(${length.inHours} giờ${minutes == 0 ? '' : ' $minutes phút'}), '
              '${stay.guests} người',
          'Giá: ${_dong(price)}',
          if (deposit > 0 && deposit < price)
            'Cọc giữ phòng: ${_dong(deposit)}',
        ];
        if (bank == null) {
          warnings.add(
            'Chưa có phương thức chuyển khoản nào đang dùng nên tin chưa có '
            'tài khoản nhận và QR.',
          );
        } else if (bin == null) {
          lines.add('Chuyển khoản: ${bank.accountName}');
          warnings.add(
            'Phương thức ${bank.name} chưa có mã ngân hàng và số tài khoản '
            'nên chưa tạo được QR. Chủ thêm ở Cài đặt, Dịch vụ, nguồn khách, '
            'thanh toán.',
          );
        } else {
          lines
            ..add(
              'Chuyển khoản: Ngân hàng $bin ${bank.accountNumber} '
              '(${bank.accountName})',
            )
            ..add('Số tiền: ${_dong(amount)}, nội dung: $note');
          qr = _vietQr(bin, bank.accountNumber!, amount, note);
        }
        lines.add('Bạn xác nhận giúp em để giữ phòng nhé.');
        return _Reply(200, {
          'roomId': room.id,
          'roomCode': room.code,
          'price': price,
          'deposit': deposit,
          'qrAmount': amount,
          'text': lines.join('\n'),
          if (bank != null)
            'account': {
              'paymentMethodId': bank.id,
              'methodName': bank.name,
              'accountName': bank.accountName,
              'bankBin': ?bin,
              if (bin != null) 'bankName': 'Ngân hàng $bin',
              'accountNumber': ?bank.accountNumber,
              'shift': ?bank.shift,
            },
          'qrPayload': ?qr,
          if (qr != null) 'transferNote': note,
          'currentShift': shift,
          'warnings': warnings,
        });
      },
    );
  }

  /// VietQr.payload.
  static String _vietQr(String bin, String account, int amount, String note) {
    String tlv(String id, String value) =>
        '$id${'${value.length}'.padLeft(2, '0')}$value';
    final beneficiary = tlv('00', bin) + tlv('01', account);
    final merchant =
        tlv('00', 'A000000727') +
        tlv('01', beneficiary) +
        tlv('02', 'QRIBFTTA');
    final body = [
      tlv('00', '01'),
      tlv('01', amount > 0 ? '12' : '11'),
      tlv('38', merchant),
      tlv('53', '704'),
      if (amount > 0) tlv('54', '$amount'),
      tlv('58', 'VN'),
      tlv('62', tlv('08', note)),
      '6304',
    ].join();
    return '$body${qaCrc16(body)}';
  }

  /// RoomProfileController.photo.
  _Reply _photo(QaUser user, String id) {
    if (!user.permissions.any(const {permBooking, permProfile}.contains)) {
      return _forbidden;
    }
    final bytes = photos[Uri.decodeComponent(id)];
    return bytes == null
        ? _error(404, 'NOT_FOUND', 'Không tìm thấy ảnh.')
        : _Reply.image(bytes);
  }

  /// Giờ trong thân JSON: Jackson không đọc được thì 400 BAD_REQUEST, phải kèm
  /// múi giờ.
  static DateTime? _bodyTime(Object? raw) =>
      raw is String && RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(raw)
      ? _parseTime(raw)
      : null;

  /// PricingService.parseTime; không có múi giờ thì hiểu là giờ Việt Nam.
  static DateTime? _parseTime(String raw) {
    final match = RegExp(
      r'^(\d{4}-\d\d-\d\dT\d\d:\d\d(?::\d\d(?:\.\d{1,9})?)?)'
      r'(Z|[+ ]\d\d(?::?\d\d)?|-\d\d:\d\d)?$',
    ).firstMatch(raw);
    if (match == null) return null;
    final zone = (match[2] ?? '+07:00').replaceFirst(' ', '+');
    return DateTime.tryParse('${match[1]}$zone')?.toUtc();
  }

  _Reply _invalid(String message) => _error(422, 'INVALID', message);

  _Reply get _badRequest =>
      _error(400, 'BAD_REQUEST', 'Dữ liệu gửi lên chưa hợp lệ.');

  _Reply get _badBody =>
      _error(400, 'VALIDATION_FAILED', 'Dữ liệu gửi lên chưa hợp lệ.');

  _Reply get _noRoom => _error(404, 'NOT_FOUND', 'Không tìm thấy phòng.');

  /// IdempotencyService.runOnce. [api] và [payload] là đúng chuỗi từng service
  /// truyền vào; so nguyên chuỗi thay cho băm. Lỗi thì giao dịch huỷ, khoá không
  /// được lưu.
  _Reply _runOnce(
    QaUser user,
    QaCall call,
    String api,
    Object payload,
    _Reply Function() action,
  ) {
    final key = call.key;
    if (key == null || !RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(key)) {
      return _error(
        400,
        'IDEMPOTENCY_KEY_INVALID',
        'Thiếu hoặc sai tiêu đề Idempotency-Key (8 đến 128 ký tự chữ, số, '
            'gạch ngang, gạch dưới).',
      );
    }
    final refusal = refuseWriteOnce;
    refuseWriteOnce = null;
    switch (refusal) {
      case QaRefusal.busy:
        return _Reply(
          503,
          {'code': 'BUSY', 'message': 'Hệ thống đang bận, bấm thử lại.'},
          {'retry-after': '1'},
        );
      case QaRefusal.inProgress:
        return _error(
          409,
          'IN_PROGRESS',
          'Yêu cầu này đang được xử lý, vui lòng chờ giây lát.',
        );
      case QaRefusal.internal:
        return _Reply(500, {
          'code': 'INTERNAL_ERROR',
          'message':
              'Hệ thống gặp lỗi. Hãy thử lại; nếu vẫn lỗi, báo kèm mã tra cứu.',
          'traceId': 'vet-mau-2',
        });
      case null:
        break;
    }
    final slot = (key, user.username, api);
    final sent = jsonEncode(payload);
    if (_idempotency[slot] case (final before, final result)) {
      return before == sent
          ? _Reply(200, jsonDecode(result))
          : _error(
              422,
              'IDEMPOTENCY_KEY_REUSED',
              'Khoá chống trùng này đã được dùng cho một yêu cầu có nội dung '
                  'khác.',
            );
    }
    final reply = action();
    if (reply.status == 200) {
      _idempotency[slot] = (sent, jsonEncode(reply.json));
    }
    return reply;
  }

  /// Thứ tự kiểm như máy chủ: thân, quyền, khoá, rồi mới tới phòng.
  _Reply _setStatus(QaUser user, int id, QaCall call) {
    final target = call.body['status'];
    if (target == null) return _badBody;
    if (target is! String || !const ['CLEAN', 'DIRTY'].contains(target)) {
      return _badRequest;
    }
    if (!user.permissions.contains(permClean) ||
        (target == 'DIRTY' && !user.permissions.contains(permDirty))) {
      return _forbidden;
    }
    return _runOnce(
      user,
      call,
      'PUT /api/rooms/$id/housekeeping-status',
      {'status': target},
      () {
        final room = rooms.where((r) => r.id == id).firstOrNull;
        if (room == null) return _noRoom;
        return _Reply(200, {
          'roomId': id,
          'status': target,
          'changed': _setRoom(room, target, user.username),
        });
      },
    );
  }

  /// Trả true khi trạng thái đổi thật. CLEAN lên CLEAN vẫn ghi lại giờ dọn và
  /// đóng việc dọn.
  bool _setRoom(QaRoom room, String status, String by) {
    final changed = room.status != status;
    if (!changed && status == 'DIRTY') return false;
    room
      ..status = status
      ..changedAt = wallClock()
      ..changedBy = by;
    writes.add((roomId: room.id, status: status, by: by));
    if (status == 'CLEAN') _closeTasks(room.id, by);
    return changed;
  }

  // ---------------------------------------------------------------- Đồ ăn

  _Reply _reportFood(QaUser user, int id, QaCall call) {
    final raw = call.body['note'];
    if (raw != null && raw is! String) return _badRequest;
    if (raw is! String || raw.trim().isEmpty || raw.length > 300) {
      return _badBody;
    }
    if (!user.permissions.contains(permClean)) return _forbidden;
    // \s của Java chỉ gồm khoảng trắng ASCII
    final note = raw.trim().replaceAll(RegExp(r'[ \t\n\x0B\f\r]+'), ' ');
    return _runOnce(
      user,
      call,
      'PUT /api/rooms/$id/food-note',
      {'note': note},
      () {
        final room = rooms.where((r) => r.id == id).firstOrNull;
        if (room == null) return _noRoom;
        final changed = room.foodNote != note;
        if (changed) _setFood(room, note, user.username);
        return _Reply(200, {
          'roomId': id,
          'foodNote': note,
          'changed': changed,
        });
      },
    );
  }

  _Reply _clearFood(QaUser user, int id, QaCall call) {
    if (!user.permissions.contains(permClean)) return _forbidden;
    return _runOnce(
      user,
      call,
      'DELETE /api/rooms/$id/food-note',
      const {},
      () {
        final room = rooms.where((r) => r.id == id).firstOrNull;
        if (room == null) return _noRoom;
        final changed = room.foodNote != null;
        if (changed) _setFood(room, null, user.username);
        return _Reply(200, {
          'roomId': id,
          'foodNote': null,
          'changed': changed,
        });
      },
    );
  }

  void _setFood(QaRoom room, String? note, String by) {
    room
      ..foodNote = note
      ..foodReportedAt = note == null ? null : wallClock()
      ..foodReportedBy = note == null ? null : by;
    foodWrites.add((roomId: room.id, note: note, by: by));
  }

  // ------------------------------------------------------------- Việc dọn

  /// Câu TASKS khi không lọc thời gian: mọi việc theo đơn và việc tạo tay.
  List<_TaskView> _allTasks() {
    final views = <_TaskView>[];
    for (final o in bookings.where((o) => !o._closed)) {
      void add(String type, DateTime at, [String? date]) {
        final row = taskOf(o.code, type, date);
        views.add(
          _TaskView(
            type,
            row?.scheduledAt ?? at,
            order: o,
            row: row,
            stayDate: date,
          ),
        );
      }

      add('CHECKOUT', o.checkOut);
      if (o.status == 'NEW' || taskOf(o.code, 'ARRIVAL') != null) {
        add('ARRIVAL', o.checkIn);
      }
      final last = qaDay(o.checkOut);
      for (
        var day = _nextDay(qaDay(o.checkIn));
        day.compareTo(last) < 0;
        day = _nextDay(day)
      ) {
        if (o.status != 'COMPLETED' ||
            taskOf(o.code, 'STAYOVER', day) != null) {
          add('STAYOVER', _stayoverAt(day), day);
        }
      }
    }
    return [
      ...views,
      for (final t in tasks)
        if (t.orderCode == null) _TaskView(t.type, t.scheduledAt!, row: t),
    ];
  }

  static DateTime _stayoverAt(String day) =>
      qaDayStart(day).add(const Duration(hours: 10));

  Map<String, Object?> _taskJson(QaUser user, _TaskView t) {
    final r = room(t.roomId);
    final o = t.order;
    final names =
        user.permissions.contains(permBooking) ||
        user.permissions.contains(permGuestName);
    final stayDate = t.stayDate;
    return {
      'taskId': t.row?.id,
      'orderCode': o?.code,
      'roomId': r.id,
      'roomCode': r.code,
      'facilityId': r.facilityId,
      'roomTypeId': 1,
      'roomTypeName': 'Loại mẫu',
      'type': t.type,
      'taskDate': stayDate ?? qaDay(t.at),
      'scheduledAt': qaInstant(t.at),
      'status': t.status,
      'assigneeId': t.assigneeId,
      'assigneeName': users
          .where((u) => u.id == t.assigneeId)
          .firstOrNull
          ?.displayName,
      'note': t.row?.note,
      'version': t.version,
      'roomStatus': r.status,
      // NON_NULL: trường rỗng bị bỏ hẳn khỏi JSON
      if (o != null) ...{
        if (names) 'guestName': o.guestName,
        'orderStatus': o.status,
        'checkInAt': qaInstant(o.checkIn),
        'checkOutAt': qaInstant(o.checkOut),
        if (stayDate != null)
          'stayDay':
              qaDayStart(stayDate)
                  .difference(qaDayStart(qaDay(o.checkIn)))
                  .inDays +
              1,
      },
    };
  }

  _Reply _taskList(QaUser user, QaCall call) {
    final from = call.query['from'] ?? '';
    final to = call.query['to'] ?? '';
    final date = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    final facility = call.query['facilityId'];
    final facilityId = int.tryParse(facility ?? '');
    if (!date.hasMatch(from) ||
        !date.hasMatch(to) ||
        (facility != null && (facilityId == null || facilityId < 1))) {
      return _badRequest;
    }
    if (call.query.keys.any((k) => k == 'assignee' || k == 'type')) {
      throw UnimplementedError('QaServer chưa lọc theo người làm, loại dọn.');
    }
    if (!user.permissions.contains(permShort)) return _forbidden;
    if (to.compareTo(from) < 0 || to.compareTo(_nextDay(from, 30)) > 0) {
      return _invalid('Khoảng ngày không hợp lệ (tối đa 31 ngày).');
    }
    final start = qaDayStart(from);
    final end = qaDayStart(_nextDay(to));
    final seesAll = user.permissions.contains(permAllTasks);
    final items =
        [
          for (final t in _allTasks())
            if (!t.at.isBefore(start) &&
                t.at.isBefore(end) &&
                (seesAll || t.assigneeId == null || t.assigneeId == user.id) &&
                (facilityId == null || room(t.roomId).facilityId == facilityId))
              t,
        ]..sort((a, b) {
          int order(_TaskView t) => t.order?.code ?? 1 << 40;
          final by = [
            a.at.compareTo(b.at),
            room(a.roomId).code.compareTo(room(b.roomId).code),
            order(a).compareTo(order(b)),
            a.type.compareTo(b.type),
          ];
          return by.firstWhere((c) => c != 0, orElse: () => 0);
        });
    return _Reply(200, {
      'items': [for (final t in items) _taskJson(user, t)],
    });
  }

  /// Đọc thân TaskUpdate; null khi đã trả lỗi qua [fail].
  ({int version, DateTime at, String status, int? assignee, String? note})?
  _taskBody(QaCall call, void Function(_Reply reply) fail) {
    final body = call.body;
    final at = body['scheduledAt'];
    final instant = at is String ? DateTime.tryParse(at) : null;
    final version = body['version'];
    final status = body['status'];
    final assignee = body['assigneeId'];
    final note = body['note'];
    if ((at != null && (instant == null || !instant.isUtc)) ||
        (version != null && version is! int) ||
        (assignee != null && assignee is! int) ||
        (note != null && note is! String) ||
        !const [
          null,
          'PENDING',
          'IN_PROGRESS',
          'DONE',
          'CANCELLED',
        ].contains(status)) {
      fail(_badRequest);
      return null;
    }
    if (version == null ||
        instant == null ||
        status == null ||
        (note is String && note.length > 500)) {
      fail(_badBody);
      return null;
    }
    return (
      version: version as int,
      at: _seconds(instant),
      status: status as String,
      assignee: assignee as int?,
      note: note as String?,
    );
  }

  _Reply _updateOrderTask(QaUser user, int code, QaCall call) {
    final type = call.query['type'] ?? 'CHECKOUT';
    final date = call.query['date'];
    if (!const [
          'CHECKOUT',
          'ARRIVAL',
          'STAYOVER',
          'OTHER',
          'INSPECT',
        ].contains(type) ||
        (date != null && !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date))) {
      return _badRequest;
    }
    return _writeTask(
      user,
      call,
      'PUT /api/orders/$code/cleaning-task?type=$type&date=$date',
      (req) => _saveOrderTask(user, code, type, date, req),
    );
  }

  _Reply _updateTask(QaUser user, int id, QaCall call) =>
      _writeTask(user, call, 'PUT /api/cleaning-tasks/$id', (req) {
        final before = _allTasks().where((t) => t.row?.id == id).firstOrNull;
        if (before == null) {
          return _error(404, 'NOT_FOUND', 'Không tìm thấy việc dọn.');
        }
        final order = before.order;
        if (order != null) {
          return _saveOrderTask(
            user,
            order.code,
            before.type,
            before.stayDate,
            req,
          );
        }
        final refused = _scope(user, before, req.assignee);
        if (refused != null) return refused;
        if (before.version != req.version) return _stale;
        final row = before.row!..scheduledAt = req.at;
        return _applyTask(user, row, req);
      });

  _Reply _writeTask(
    QaUser user,
    QaCall call,
    String api,
    _Reply Function(
      ({int version, DateTime at, String status, int? assignee, String? note})
      req,
    )
    save,
  ) {
    late _Reply failure;
    final req = _taskBody(call, (reply) => failure = reply);
    if (req == null) return failure;
    if (!user.permissions.contains(permClean)) return _forbidden;
    // Thân đã đọc rồi ghi lại nên cách viết giờ, thứ tự ô không ảnh hưởng
    final payload = {
      'version': req.version,
      'scheduledAt': qaInstant(req.at),
      'status': req.status,
      'assigneeId': req.assignee,
      'note': req.note,
    };
    return _runOnce(user, call, api, payload, () => save(req));
  }

  _Reply get _stale => _error(
    409,
    'STALE_VERSION',
    'Việc dọn này vừa được người khác sửa. Tải lại rồi làm tiếp.',
  );

  /// requireScope rồi requireStaff; null là được sửa.
  _Reply? _scope(QaUser user, _TaskView before, int? assignee) {
    if (!user.permissions.contains(permAllTasks)) {
      final message = before.assigneeId != null && before.assigneeId != user.id
          ? 'Việc này đã giao cho người khác.'
          : assignee != null && assignee != user.id
          ? 'Bạn chỉ nhận việc cho chính mình.'
          : null;
      if (message != null) {
        return _error(403, 'CLEANING_TASK_NOT_YOURS', message);
      }
    }
    final staff = users.any(
      (u) => u.id == assignee && u.permissions.contains(permClean),
    );
    return assignee == null || staff
        ? null
        : _invalid('Nhân viên được chọn không nhận việc dọn được.');
  }

  _Reply _saveOrderTask(
    QaUser user,
    int code,
    String type,
    String? date,
    ({int version, DateTime at, String status, int? assignee, String? note})
    req,
  ) {
    if (type == 'OTHER' || type == 'INSPECT') {
      return _invalid('Loại dọn này không đi theo đơn.');
    }
    if (type == 'STAYOVER' && date == null) {
      return _invalid('Thiếu ngày của việc dọn lưu.');
    }
    final taskDate = type == 'STAYOVER' ? date : null;
    final o = bookings.where((b) => b.code == code).firstOrNull;
    if (o == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy đơn $code.');
    }
    if (o._closed) {
      final why = o.status == 'NO_SHOW' ? 'khách không đến' : 'đã huỷ';
      return _error(
        409,
        'CLEANING_TASK_ORDER_CANCELLED',
        'Đơn $code $why, không còn việc dọn.',
      );
    }
    if (taskDate != null &&
        (taskDate.compareTo(qaDay(o.checkIn)) <= 0 ||
            taskDate.compareTo(qaDay(o.checkOut)) >= 0)) {
      return _invalid(
        'Ngày dọn lưu phải nằm giữa ngày nhận và ngày trả phòng.',
      );
    }
    final before = _allTasks()
        .where(
          (t) =>
              t.order?.code == code && t.type == type && t.stayDate == taskDate,
        )
        .firstOrNull;
    if (before == null) {
      return _error(404, 'NOT_FOUND', 'Không tìm thấy việc dọn của đơn $code.');
    }
    final refused = _scope(user, before, req.assignee);
    if (refused != null) return refused;
    if (before.version != req.version) return _stale;
    final usual = switch (type) {
      'CHECKOUT' => o.checkOut,
      'ARRIVAL' => o.checkIn,
      _ => _stayoverAt(taskDate!),
    };
    var row = before.row;
    if (row == null) {
      row = QaTask(
        _nextTaskId(),
        type,
        orderCode: code,
        date: taskDate,
        version: 0,
      );
      tasks.add(row);
    }
    // Đúng giờ của đơn thì lưu trống để việc đi theo đơn
    row.scheduledAt = req.at.isAtSameMomentAs(usual) ? null : req.at;
    return _applyTask(user, row, req);
  }

  int _nextTaskId() =>
      tasks.fold(7000, (max, t) => t.id > max ? t.id : max) + 1;

  /// Thay cả bộ: ô nào không gửi thì thành trống.
  _Reply _applyTask(
    QaUser user,
    QaTask row,
    ({int version, DateTime at, String status, int? assignee, String? note})
    req,
  ) {
    if (req.status == 'DONE' || row.status == 'DONE') {
      throw UnimplementedError('QaServer chưa dựng báo xong từng việc dọn.');
    }
    final note = req.note?.trim() ?? '';
    row
      ..assigneeId = req.assignee
      ..note = note.isEmpty ? null : note;
    _writeRow(row, req.status, user.username);
    return _Reply(
      200,
      _taskJson(user, _allTasks().singleWhere((t) => t.row == row)),
    );
  }

  void _writeRow(QaTask row, String status, String by) {
    row
      ..status = status
      ..version += 1;
    taskWrites.add((
      orderCode: row.orderCode,
      type: row.type,
      status: status,
      version: row.version,
      by: by,
    ));
  }

  /// closeCleaningTask: đóng Dọn trả của mọi đơn đã trả (chỉ đơn trả gần nhất
  /// được tạo dòng mới, không lọc ngày), Dọn nhận hôm nay của đơn chưa nhận
  /// phòng, Phát sinh và Kiểm tra hôm nay. Dọn trả đang làm của đơn chưa trả
  /// phòng thì về chờ.
  void _closeTasks(int roomId, String by) {
    final today = qaDay(wallClock());
    void close(int code, String type) {
      var row = taskOf(code, type);
      if (row == null) {
        row = QaTask(_nextTaskId(), type, orderCode: code, version: 0);
        tasks.add(row);
      }
      if (_isOpen(row)) _writeRow(row, 'DONE', by);
    }

    final here = bookings.where((b) => b.roomId == roomId).toList();
    final out = here.where((b) => b.status == 'COMPLETED').toList()
      ..sort((a, b) => b.actualOut!.compareTo(a.actualOut!));
    if (out.isNotEmpty) close(out.first.code, 'CHECKOUT');
    for (final b in here) {
      final row = taskOf(b.code, 'CHECKOUT');
      if (row == null) continue;
      if (b.status == 'COMPLETED' && _isOpen(row)) {
        _writeRow(row, 'DONE', by);
      } else if (!backend.asksWhenOccupied &&
          (b.status == 'NEW' || b.status == 'IN_STAY') &&
          row.status == 'IN_PROGRESS') {
        _writeRow(row, 'PENDING', by);
      }
    }
    for (final b in here) {
      if (b.status == 'NEW' && qaDay(b.checkIn) == today) {
        close(b.code, 'ARRIVAL');
      }
    }
    for (final t in tasks.toList()) {
      if (t.roomId == roomId &&
          const ['OTHER', 'INSPECT'].contains(t.type) &&
          _isOpen(t) &&
          qaDay(t.scheduledAt!) == today) {
        _writeRow(t, 'DONE', by);
      }
    }
  }

  static bool _isOpen(QaTask t) =>
      t.status == 'PENDING' || t.status == 'IN_PROGRESS';

  // ------------------------------------------------------------- Báo cáo

  /// ReportSupport.range rồi facilityId là @Positive Long. Các API báo cáo chỉ
  /// xét quyền, không giấu trường nào theo quyền.
  _Reply _report(
    QaUser user,
    QaCall call, {
    required bool money,
    required Set<String> also,
    required Map<String, Object?> Function(_ReportRange range) then,
  }) {
    if (!user.permissions.contains(permReport) ||
        (money && !user.permissions.contains(permMoney))) {
      return _forbidden;
    }
    if (!{'from', 'to', 'facilityId', ...also}.containsAll(call.query.keys)) {
      throw UnimplementedError('QaServer chưa dựng: ${call.query.keys}');
    }
    final days = <String>[];
    for (final name in ['from', 'to']) {
      final raw = call.query[name] ?? '';
      if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(raw) ||
          qaDay(qaDayStart(raw)) != raw) {
        return _badRequest;
      }
      days.add(raw);
    }
    final raw = call.query['facilityId'] ?? '';
    final facilityId = int.tryParse(raw);
    if (raw.isNotEmpty && (facilityId == null || facilityId < 1)) {
      return _badRequest;
    }
    final [from, to] = days;
    if (to.compareTo(from) < 0) {
      return _invalidParam('Ngày kết thúc phải từ ngày bắt đầu trở đi.');
    }
    final range = _ReportRange(from, to, facilityId);
    if (range.days > 400) {
      return _invalidParam('Mỗi lần xem tối đa 400 ngày.');
    }
    return _Reply(200, then(range));
  }

  List<QaRoom> _roomsIn(int? facilityId) => [
    for (final f in _sortedFacilities)
      if (facilityId == null || f['id'] == facilityId)
        for (final r in rooms)
          if (r.facilityId == f['id']) r,
  ];

  List<Map<String, Object?>> get _sortedFacilities =>
      [...facilities]..sort((a, b) {
        final by = (a['sortOrder']! as int).compareTo(b['sortOrder']! as int);
        return by != 0 ? by : (a['id']! as int).compareTo(b['id']! as int);
      });

  /// Giây của [giờ nhận, giờ trả) nằm trong [start, end), không tính giờ dọn.
  static int _soldSeconds(QaBooking b, DateTime start, DateTime end) {
    if (b._closed || b.unassigned) return 0;
    final from = b.checkIn.isAfter(start) ? b.checkIn : start;
    final to = b.checkOut.isBefore(end) ? b.checkOut : end;
    return to.isAfter(from) ? to.difference(from).inSeconds : 0;
  }

  /// Phép chia HALF_UP của số không âm; mẫu bằng 0 thì 0.
  static int _halfUp(int a, int b) => b == 0 ? 0 : (2 * a + b) ~/ (2 * b);

  /// Giờ nhân 10, làm tròn từ giây.
  static int _tenthHours(int seconds) => _halfUp(seconds, 360);

  /// Phần trăm nhân 10 của giờ nhân 10 trên số giờ.
  static int _tenthRate(int tenthHours, int available) =>
      _halfUp(tenthHours * 100, available);

  /// ReportOverviewService.period và totals.
  Map<String, Object?> _overviewTotals(_ReportRange r, _Slices? slices) {
    var room = 0, service = 0, count = 0, cancelled = 0, nights = 0, sold = 0;
    for (final b in bookings) {
      final facilityId = this.room(b.roomId).facilityId;
      if (r.facilityId != null && facilityId != r.facilityId) continue;
      var money = 0, counted = 0;
      if (r.contains(qaDay(b.checkIn))) {
        b._closed ? cancelled++ : counted++;
      }
      if (!b._closed) {
        // Số đêm theo ngày lịch, ít nhất một; phần lẻ dồn vào đêm đầu
        final first = qaDay(b.checkIn);
        final n = max(_ReportRange.between(first, qaDay(b.checkOut)), 1);
        for (var k = 0; k < n; k++) {
          if (!r.contains(_nextDay(first, k))) continue;
          nights++;
          final share =
              b.roomCharge ~/ n + (k == 0 ? b.roomCharge.remainder(n) : 0);
          room += share;
          money += share;
        }
        sold += _soldSeconds(b, r.start, r.end);
      }
      for (final l in b.lines) {
        // Kể cả của đơn đã huỷ
        if (l.deleted || !r.contains(l.serviceDate)) continue;
        service += l.quantity * l.unitPrice;
        money += l.quantity * l.unitPrice;
      }
      count += counted;
      slices?.add(facilityId, b.sourceId, money, counted);
    }
    final size = _roomsIn(r.facilityId).length;
    final available = size * r.days * 24;
    return {
      'revenue': room + service,
      'roomRevenue': room,
      'serviceRevenue': service,
      'orderCount': count,
      'cancelledCount': cancelled,
      'cancelRate': _halfUp(cancelled * 1000, count + cancelled) / 10,
      'soldHours': _tenthHours(sold) / 10,
      'availableHours': available,
      'occupancyRate': _tenthRate(_tenthHours(sold), available) / 10,
      'avgPerOrder': _halfUp(room, count),
      'revenuePerRoomDay': _halfUp(room, size * r.days),
      'nightsSold': nights,
      'avgPerNight': _halfUp(room, nights),
    };
  }

  /// ReportOverviewService.overview.
  _Reply _reportOverview(QaUser user, QaCall call) {
    final compare = call.query['compare'] ?? 'PREVIOUS';
    return _report(
      user,
      call,
      money: true,
      also: const {'compare'},
      then: (r) {
        final back = switch (compare) {
          'WEEK' => 7,
          'PREVIOUS' => r.days,
          _ => throw UnimplementedError('QaServer chưa dựng: $compare'),
        };
        final before = _ReportRange(
          _nextDay(r.from, -back),
          _nextDay(r.to, -back),
          r.facilityId,
        );
        final slices = _Slices();
        return {
          'from': r.from,
          'to': r.to,
          'previousFrom': before.from,
          'previousTo': before.to,
          'current': _overviewTotals(r, slices),
          'previous': _overviewTotals(before, null),
          'days': [
            for (var i = 0; i < r.days; i++)
              if (_nextDay(r.from, i) case final day)
                () {
                  final t = _overviewTotals(
                    _ReportRange(day, day, r.facilityId),
                    null,
                  );
                  return {
                    'date': day,
                    'revenue': t['revenue'],
                    'orderCount': t['orderCount'],
                    'occupancyRate': t['occupancyRate'],
                  };
                }(),
          ],
          'bySource': slices.top(slices.bySource, sources),
          'byFacility': slices.top(slices.byFacility, [
            for (final f in _sortedFacilities)
              (f['id']! as int, f['name']! as String),
          ]),
          'byFacilitySource': [
            for (final f in _sortedFacilities)
              for (final (id, _) in sources)
                if (slices.cells[(f['id'], id)] case final money?
                    when money > 0)
                  {'facilityId': f['id'], 'sourceId': id, 'revenue': money},
          ],
        };
      },
    );
  }

  /// ReportService.collections: sổ thu theo ngày nhận tiền.
  _Reply _reportCollections(QaUser user, QaCall call) {
    final group = call.query['groupBy'] ?? 'DAY';
    if (!const {'DAY', 'FACILITY', 'SOURCE', 'METHOD'}.contains(group)) {
      throw UnimplementedError('QaServer chưa dựng: $group');
    }
    return _report(
      user,
      call,
      money: true,
      also: const {'groupBy'},
      then: (r) {
        final groups = <String, List<QaPayment>>{};
        for (final b in bookings) {
          final facilityId = room(b.roomId).facilityId;
          if (r.facilityId != null && facilityId != r.facilityId) continue;
          for (final p in b.payments) {
            final day = qaDay(p.receivedAt ?? _recorded);
            if (!r.contains(day)) continue;
            final key = switch (group) {
              'DAY' => day,
              'FACILITY' => '$facilityId',
              'SOURCE' => '${b.sourceId}',
              _ => '${p.method}',
            };
            (groups[key] ??= []).add(p);
          }
        }
        // Thứ tự và tên của từng nhóm
        final names = switch (group) {
          'DAY' => [
            for (final day in groups.keys.toList()..sort())
              (day, day.split('-').reversed.join('/')),
          ],
          'FACILITY' => [
            for (final f in _sortedFacilities)
              ('${f['id']}', f['name']! as String),
          ],
          'SOURCE' => [for (final (id, name) in sources) ('$id', name)],
          _ => [
            for (final (id, name) in methods) ('$id', name),
            for (final m in payMethods)
              if (!methods.any((o) => o.$1 == m.id)) ('${m.id}', m.name),
          ],
        };
        Map<String, Object?> row(String key, String label, List<QaPayment> l) {
          int sum(String kind) => l
              .where((p) => p.kind == kind)
              .fold(0, (sum, p) => sum + p.amount);
          return {
            'key': key,
            'label': label,
            'received': sum('PAYMENT'),
            'refunded': -sum('REFUND'),
            'reversed': -sum('REVERSAL'),
            'net': l.fold<int>(0, (sum, p) => sum + p.amount),
            'paymentCount': l.where((p) => p.kind == 'PAYMENT').length,
          };
        }

        return {
          'from': r.from,
          'to': r.to,
          'groupBy': group,
          'rows': [
            for (final (key, label) in names)
              if (groups[key] case final list?) row(key, label, list),
          ],
          'total': row('total', 'Tổng', [...groups.values.expand((l) => l)]),
        };
      },
    );
  }

  /// ReportService.occupancy: làm tròn giờ từng phòng rồi mới cộng.
  _Reply _reportOccupancy(QaUser user, QaCall call) => _report(
    user,
    call,
    money: false,
    also: const {},
    then: (r) {
      final period = r.days * 24;
      final list = _roomsIn(r.facilityId);
      final sold = {
        for (final place in list)
          place.id: _tenthHours(
            bookings
                .where((b) => b.roomId == place.id)
                .fold(0, (sum, b) => sum + _soldSeconds(b, r.start, r.end)),
          ),
      };
      String name(int id) =>
          facilities.singleWhere((f) => f['id'] == id)['name']! as String;
      Map<String, Object?> sum(int id, String name, List<QaRoom> places) {
        final hours = places.fold(0, (sum, p) => sum + sold[p.id]!);
        final available = period * places.length;
        return {
          'facilityId': id,
          'facilityName': name,
          'roomCount': places.length,
          'soldHours': hours / 10,
          'availableHours': available,
          'rate': _tenthRate(hours, available) / 10,
        };
      }

      return {
        'from': r.from,
        'to': r.to,
        'periodHours': period,
        'facilities': [
          for (final id in {for (final place in list) place.facilityId})
            sum(id, name(id), [
              for (final place in list)
                if (place.facilityId == id) place,
            ]),
        ],
        'rooms': [
          for (final place in list)
            {
              'roomId': place.id,
              'roomCode': place.code,
              'facilityId': place.facilityId,
              'facilityName': name(place.facilityId),
              'soldHours': sold[place.id]! / 10,
              'availableHours': period,
              'rate': _tenthRate(sold[place.id]!, period) / 10,
              'orderCount': bookings
                  .where(
                    (b) =>
                        b.roomId == place.id &&
                        _soldSeconds(b, r.start, r.end) > 0,
                  )
                  .length,
            },
        ],
        'total': sum(0, 'Tổng', list),
      };
    },
  );

  /// Trần số đơn của ReportLedgerService.debts.
  int debtLimit = 1000;

  /// ReportLedgerService.debts. Trước PR 13 không xét booking.view.
  _Reply _reportDebts(QaUser user, QaCall call) {
    final seesOrders =
        !backend.guardsContacts || user.permissions.contains(permBooking);
    final q = (call.query['q'] ?? '').trim();
    final reply = _debts(user, call, seesOrders: seesOrders, q: q);
    if (reply.status != 200) return reply;
    if (q.length > 50) return _invalidParam('Từ khoá tìm tối đa 50 ký tự.');
    return seesOrders || q.isEmpty
        ? reply
        : _error(
            403,
            'FORBIDDEN',
            'Bạn không có quyền xem đơn nên không tìm theo mã đơn, tên khách '
                'được.',
          );
  }

  _Reply _debts(
    QaUser user,
    QaCall call, {
    required bool seesOrders,
    required String q,
  }) => _report(
    user,
    call,
    money: true,
    also: const {'dateType', 'q'},
    then: (r) {
      bool found(QaBooking b) => RegExp(r'^\d{1,18}$').hasMatch(q)
          ? '${b.code}'.startsWith(q)
          : b.guestName.toLowerCase().contains(q.toLowerCase());
      final byCheckIn = call.query['dateType'] == 'CHECK_IN';
      final owing =
          [
            for (final b in bookings)
              if (!b._closed &&
                  b.balance > 0 &&
                  found(b) &&
                  r.contains(qaDay(byCheckIn ? b.checkIn : b.checkOut)) &&
                  (r.facilityId == null ||
                      room(b.roomId).facilityId == r.facilityId))
                b,
          ]..sort((a, b) {
            final by = a.checkOut.compareTo(b.checkOut);
            return by != 0 ? by : a.code.compareTo(b.code);
          });
      int paid(QaBooking b) => b._money['paid']! - b._money['refunded']!;
      return {
        'rows': [
          for (final b in owing.take(seesOrders ? debtLimit : 0))
            {
              'orderCode': '${b.code}',
              'guestName': b.guestName,
              'facilityName': facilities.singleWhere(
                (f) => f['id'] == room(b.roomId).facilityId,
              )['name'],
              'roomCode': room(b.roomId).code,
              'status': b.status,
              'sourceName': sources.singleWhere((s) => s.$1 == b.sourceId).$2,
              'checkInAt': qaInstant(b.checkIn),
              'checkOutAt': qaInstant(b.checkOut),
              'orderTotal': b._money['orderTotal'],
              'paid': paid(b),
              'balance': b.balance,
            },
        ],
        'totals': {
          'count': owing.length,
          'orderTotal': owing.fold(
            0,
            (sum, b) => sum + b._money['orderTotal']!,
          ),
          'paid': owing.fold(0, (sum, b) => sum + paid(b)),
          'balance': owing.fold(0, (sum, b) => sum + b.balance),
        },
        'truncated': seesOrders && owing.length > debtLimit,
      };
    },
  );
}

/// ReportSupport.Range: hai đầu là ngày Việt Nam, tính cả hai.
class _ReportRange {
  _ReportRange(this.from, this.to, this.facilityId);

  final String from;
  final String to;
  final int? facilityId;

  DateTime get start => qaDayStart(from);
  DateTime get end => qaDayStart(_nextDay(to));
  int get days => between(from, to) + 1;

  bool contains(String day) =>
      day.compareTo(from) >= 0 && day.compareTo(to) <= 0;

  /// Số ngày từ [a] tới [b].
  static int between(String a, String b) =>
      qaDayStart(b).difference(qaDayStart(a)).inDays;
}

/// Doanh thu và số đơn gom theo nguồn, theo cơ sở.
class _Slices {
  final bySource = <int, (int, int)>{};
  final byFacility = <int, (int, int)>{};
  final cells = <(Object?, int), int>{};

  void add(int facilityId, int sourceId, int money, int count) {
    for (final (map, id) in [(bySource, sourceId), (byFacility, facilityId)]) {
      final (m, c) = map[id] ?? (0, 0);
      map[id] = (m + money, c + count);
    }
    cells[(facilityId, sourceId)] =
        (cells[(facilityId, sourceId)] ?? 0) + money;
  }

  /// Chỉ dòng có doanh thu, nhiều nhất trước, bằng nhau thì theo thứ tự cài đặt.
  List<Object?> top(Map<int, (int, int)> map, List<(int, String)> names) {
    final rows = [
      for (final (i, (id, name)) in names.indexed)
        if (map[id] case (final money, final count) when money > 0)
          (i, id, name, money, count),
    ]..sort((a, b) => b.$4 != a.$4 ? b.$4.compareTo(a.$4) : a.$1 - b.$1);
    return [
      for (final (_, id, name, money, count) in rows)
        {'id': id, 'name': name, 'revenue': money, 'orderCount': count},
    ];
  }
}
