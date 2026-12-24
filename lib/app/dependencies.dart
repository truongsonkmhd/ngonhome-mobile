import 'package:http/http.dart' as http;

import '../core/api/api_client.dart';
import '../core/session/session_controller.dart';
import '../core/session/token_store.dart';
import '../features/auth/data/auth_repository.dart';
import '../features/checkout_schedule/data/checkout_schedule_repository.dart';
import '../features/checkout_schedule/ui/checkout_schedule_filter.dart';
import '../features/guests/data/guest_repository.dart';
import '../features/guests/ui/guest_controllers.dart';
import '../features/housekeeping/data/housekeeping_repository.dart';
import '../features/housekeeping/ui/room_board_filter.dart';
import '../features/notifications/data/notification_repository.dart';
import '../features/notifications/ui/notifications_controller.dart';
import '../features/orders/data/booking_repository.dart';
import '../features/orders/data/order_repository.dart';
import '../features/orders/ui/orders_controller.dart';
import '../features/overview/data/overview_repository.dart';
import '../features/overview/ui/live_controller.dart';
import '../features/reports/data/report_repository.dart';
import '../features/reports/ui/reports_controller.dart';
import '../features/room_calendar/data/room_calendar_repository.dart';
import '../features/room_calendar/ui/room_calendar_controller.dart';
import '../features/room_search/data/room_search_repository.dart';
import '../features/room_search/ui/room_search_form.dart';
import '../features/services/data/service_repository.dart';

/// Các đối tượng dùng chung, tạo một lần lúc mở app. Test truyền
/// [httpClient] và [tokenStore] giả.
class AppDependencies {
  AppDependencies({
    required Uri apiBaseUrl,
    http.Client? httpClient,
    TokenStore tokenStore = const SecureTokenStore(),
  }) : _http = httpClient ?? http.Client() {
    final api = ApiClient(baseUrl: apiBaseUrl, httpClient: _http);
    session = SessionController(
      auth: HttpAuthRepository(api),
      tokenStore: tokenStore,
    );
    api.attachSession(session);
    checkoutSchedules = HttpCheckoutScheduleRepository(api);
    housekeeping = HttpHousekeepingRepository(api);
    roomSearch = HttpRoomSearchRepository(api);
    overview = HttpOverviewRepository(api);
    orders = HttpOrderRepository(api);
    bookings = HttpBookingRepository(api);
    services = HttpServiceRepository(api);
    guests = HttpGuestRepository(api);
    roomCalendar = HttpRoomCalendarRepository(api);
    reports = HttpReportRepository(api);
    notifications = HttpNotificationRepository(api);
    session.addListener(_onSessionChanged);
  }

  final http.Client _http;
  late final SessionController session;
  late final CheckoutScheduleRepository checkoutSchedules;
  late final HousekeepingRepository housekeeping;
  late final RoomSearchRepository roomSearch;
  late final OverviewRepository overview;
  late final OrderRepository orders;
  late final BookingRepository bookings;
  late final ServiceRepository services;
  late final GuestRepository guests;
  late final RoomCalendarRepository roomCalendar;
  late final ReportRepository reports;
  late final NotificationRepository notifications;
  final checkoutFilterMemory = CheckoutScheduleFilterMemory();
  final roomBoardFilterMemory = RoomBoardFilterMemory();
  final roomSearchMemory = RoomSearchMemory();
  final overviewFacilityMemory = OverviewFacilityMemory();
  final orderFilterMemory = OrderFilterMemory();
  final guestFilterMemory = GuestFilterMemory();
  final roomCalendarMemory = RoomCalendarMemory();
  final reportFilterMemory = ReportFilterMemory();
  final notificationFilterMemory = NotificationFilterMemory();

  /// Tự đăng xuất thì quên bộ lọc. Hết phiên thì giữ, để cùng người đó đăng
  /// nhập lại vẫn còn lựa chọn cũ.
  void _onSessionChanged() {
    if (session.status == SessionStatus.signedOut &&
        session.endReason == SessionEndReason.loggedOut) {
      checkoutFilterMemory.clear();
      roomBoardFilterMemory.clear();
      roomSearchMemory.clear();
      overviewFacilityMemory.clear();
      orderFilterMemory.clear();
      guestFilterMemory.clear();
      roomCalendarMemory.clear();
      reportFilterMemory.clear();
      notificationFilterMemory.clear();
    }
  }

  void dispose() {
    session.dispose();
    _http.close();
  }
}
