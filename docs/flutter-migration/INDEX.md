# Chuyển web NGON HOME sang app Flutter

| Mục | Giá trị |
|---|---|
| Web (chỉ đọc) | `../tam_sang_automation/web` |
| Backend (chỉ đọc) | `../tam_sang_automation/api`, hợp đồng `../tam_sang_automation/docs/api/openapi.yaml` |
| App | gốc kho này |
| Nền tảng | Android, iOS |
| Flutter | 3.47.9 (Dart 3.13.7) |
| Baseline | khung rỗng, commit `7997c6e`; format, analyze, test đạt ngày 23/12/2026 |

## Danh mục

| ID | Luồng | Người dùng | Nguồn web | Trạng thái | Bằng chứng | Bước kế tiếp |
|---|---|---|---|---|---|---|
| [F001](F001.md) | Đăng nhập, Lịch out | Nhóm dọn, lễ tân, chủ | `pages/LoginPage.tsx`, `pages/ChangePasswordPage.tsx`, `pages/ops/CheckoutSchedulePage.tsx` | implemented | 219 test tự động đạt với máy chủ giả; bản debug Android build được; chưa chạy trên thiết bị | `/flutter-migrate verify F001` khi có thiết bị và backend có PR 11 |
| [F002](F002.md) | Dọn phòng: bảng phòng, báo sạch/bẩn | Nhóm dọn | `pages/ops/CleaningPage.tsx`, `room-board.tsx` | implemented (F002a) | 387 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | `/flutter-migrate verify F002` khi có thiết bị |
| [F002b](F002b.md) | Đang dọn, đồ ăn khách để lại | Nhóm dọn | `room-board.tsx`, `cleaning-work.tsx`, `cleaning-calendar.ts` | implemented | 522 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Triển khai máy chủ có bản sửa báo sạch trước khi phát hành app; chủ trả lời Q2 đến Q6; `/flutter-migrate verify F002b` khi có thiết bị |
| [F003](F003.md) | Tìm phòng trống theo ngày giờ, chỉ xem | Lễ tân, chủ | `pages/ops/dashboard/RoomSearchDialog.tsx`, `pages/sales/RoomSearchPage.tsx` | implemented | 613 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời S1 đến S4; `/flutter-migrate verify F003` khi có thiết bị |
| [F004](F004.md) | Báo giá và gợi ý 2 căn từ kết quả tìm phòng, chỉ sao chép | Lễ tân, chủ | `pages/room-profile/QuoteDialog.tsx`, `SuggestionsPanel.tsx` | implemented | 677 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời B1 đến B4; `/flutter-migrate verify F004` khi có thiết bị |
| [F005](F005.md) | Tổng quan, Cảnh báo, mục Thêm; chỉ xem | Lễ tân, chủ | `pages/ops/DashboardPage.tsx`, `AlertsPanel.tsx`, `notifications/NotificationsPage.tsx` | implemented | 762 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời T-Q1 đến T-Q5; `/flutter-migrate verify F005` khi có thiết bị |
| [F006](F006.md) | Đặt phòng, chi tiết đơn, Đơn quá giờ; chỉ xem | Lễ tân, chủ | `pages/sales/OrdersPage.tsx`, `OrderDetailDialog.tsx`, `pages/stay/OverduePage.tsx` | implemented | 877 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời D-Q1 đến D-Q5; xem lại các chỗ máy chủ trả thừa ở F006; `/flutter-migrate verify F006` khi có thiết bị |
| [F007](F007.md) | Lịch phòng một ngày; chỉ xem | Lễ tân, chủ, quản lý nhóm dọn | `pages/sales/RoomMapPage.tsx`, `room-map.ts` | implemented | 948 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời L-Q1 đến L-Q3; `/flutter-migrate verify F007` khi có thiết bị |
| [F008](F008.md) | Khách hàng, khách lưu trú; chỉ xem | Lễ tân, chủ | `pages/sales/CustomersPage.tsx`, `GuestsPage.tsx`, `pages/reports/CustomerStaysDialog.tsx` | implemented | 1043 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời K-Q1 đến K-Q4, nhất là K-Q1 (máy chủ trả thừa danh bạ); `/flutter-migrate verify F008` khi có thiết bị |
| [F009](F009.md) | Báo cáo: tổng quan, doanh thu, công suất, công nợ; chỉ xem | Chủ, thu ngân | `pages/reports/*` | implemented | 1127 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời R-Q1 đến R-Q5; so số thật với web cùng kỳ; `/flutter-migrate verify F009` khi có thiết bị |
| [F010](F010.md) | Thông báo trong app: danh sách, đánh dấu đã đọc | Mọi người có loại thông báo để xem | `pages/ops/notifications/*` | implemented | 1253 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa chạy trên thiết bị | Chủ trả lời TB-Q1 đến TB-Q5; máy chủ bỏ câu còn nợ với người thiếu `money.view`; `/flutter-migrate verify F010` khi có thiết bị |
| [F012](F012.md) | Nhận phòng, trả phòng, hoàn tác trả phòng | Lễ tân, thu ngân, chủ | `pages/stay/StayActions.tsx` | implemented | 1519 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android, chưa thử backend thật, chưa chạy trên thiết bị | Chủ trả lời N-Q1 đến N-Q5, N-Q7, N-Q8; máy chủ bỏ số tiền trong câu từ chối với người thiếu `money.view`; `/flutter-migrate verify F012` khi có thiết bị và backend |
| [F013](F013.md) | Khoá phòng, mở khoá phòng | Lễ tân, thu ngân, chủ | `pages/sales/RoomLockDialog.tsx`, `CalendarPage.tsx` | implemented | 1622 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android, chưa thử backend thật, chưa chạy trên thiết bị | Chủ trả lời P-Q1 đến P-Q6, đang làm tạm theo mặc định; `/flutter-migrate verify F013` khi có thiết bị và backend |
| [F014](F014.md) | Tạo, sửa, huỷ đơn | Lễ tân, thu ngân, chủ | `pages/sales/OrderFormDialog.tsx`, `OrderDetailDialog.tsx` | implemented | 1936 test tự động đạt (cả app) với máy chủ giả; build được bản debug và release Android; chưa thử backend thật, chưa chạy trên thiết bị | Chủ trả lời H-Q1 đến H-Q10, đang làm tạm theo mặc định; `/flutter-migrate verify F014` khi có thiết bị và backend |
| [F015](F015.md) | Dịch vụ phát sinh, thu tiền, ảnh bill, thêm giờ | Lễ tân, thu ngân, chủ | `pages/stay/PaymentsSection.tsx`, `lib/stay-api.ts` | F015a implemented; F015b implemented, nút tắt; c, d planned | F015a: test với máy chủ giả, build Android được. F015b: test với máy chủ giả, build Android được. Cả hai chưa thử máy chủ thật và điện thoại | Viết F015c theo hồ sơ (`image_picker` đã duyệt 25/12/2026), thử trên máy thật rồi bật Thu tiền |

## Lộ trình đề xuất

F004 đến F010, F012, F013 và F014 đã làm, xem Danh mục.

Đề xuất của PM ngày 24/12/2026, chủ chưa chốt. Thứ tự: việc chỉ xem trước, lệnh ghi không đụng tiền sau, ghi tiền sau cùng. Mỗi dòng còn phải lập hồ sơ riêng. "Backend thêm: không" nghĩa là API cần dùng đã có ở bản `c3e4ac6`.

**Đợt 1: chỉ xem**. Đã làm hết.

**Đợt 2: ghi, không đụng tiền**

| ID | Luồng | Nguồn web | Quyền máy chủ | Rủi ro | Backend thêm |
|---|---|---|---|---|---|
| F011 | Đẩy thông báo ra màn khoá | Chưa có trên web cho app; web dùng Web Push | Như F010 | Chữ trên màn khoá lộ tên khách, tiền; máy đổi người dùng vẫn nhận của người cũ | **Có**: kênh FCM/APNs, đăng ký và huỷ thiết bị theo phiên, huỷ khi đăng xuất. App cần thêm thư viện, chủ cần tài khoản Firebase và Apple |
| [F012](F012.md) | Nhận phòng, trả phòng, hoàn tác | `pages/stay/StayActions.tsx` | `stay.check_in`, `stay.check_out`, `stay.undo_check_out` | Trả phòng đổi trạng thái phòng và việc dọn; đơn còn tiền thì máy chủ chặn. Chống gửi hai lần như F002 | Không bắt buộc; đã làm, ba chỗ nên sửa ghi ở hồ sơ |
| [F013](F013.md) | Khoá, mở khoá phòng | `pages/sales/RoomLockDialog.tsx`, `CalendarPage.tsx` | `booking.create` | Khoá nhầm là mất bán phòng | Không bắt buộc; đã làm, hai chỗ nên sửa ghi ở hồ sơ |

**Đợt 3: đặt phòng và tiền, làm sau cùng**

| ID | Luồng | Nguồn web | Quyền máy chủ | Rủi ro | Backend thêm |
|---|---|---|---|---|---|
| [F014](F014.md) | Tạo đơn, sửa đơn, gia hạn, huỷ | `pages/sales/OrderFormDialog.tsx`, `OrdersPage.tsx` | `booking.create`, `booking.update`, `booking.cancel` | Trùng đơn, chốt sai giá; mất mạng giữa chừng phải gửi lại cùng khoá | Không bắt buộc; đã làm, các chỗ nên sửa ghi ở hồ sơ |
| [F015](F015.md) | Dịch vụ phát sinh, thu tiền, ảnh bill | `StayController` (`service-lines`), `PaymentController` | `booking_service.manage`, `payment.create` | Cao nhất: thu trùng, bill dùng lại, ảnh bill nằm lại trên máy. Cần quyền camera hoặc thư viện ảnh | Không bắt buộc; các chỗ nên sửa ghi ở hồ sơ |

**Không nên lên app**

| Phần | Lý do |
|---|---|
| Lịch tổng dạng lưới, Lịch tháng | Rộng, kéo thả; F007 thay phần cần xem nhanh |
| Người dùng, phân quyền, khoá API | Hiếm dùng, sai là lộ cả hệ thống; làm trên máy tính |
| Bảng giá, ngày đặc biệt, cơ sở và phòng, nguồn, dịch vụ, phương thức thanh toán, tài khoản nhận tiền | Sửa một lần ảnh hưởng mọi đơn, cần nhìn cả bảng |
| Hoàn tiền, đảo phiếu thu | Ngoại lệ về tiền, cần đối chiếu nhiều màn |
| Nhật ký hoạt động, chi phí, báo cáo tháng, xuất file | Tra cứu dài, hợp màn lớn |
| Các mục web còn "Đang xây" | Web chưa có thì chưa có gì để chuyển |

**Cần xong trước khi phát hành bất kỳ đợt nào**: `/api/auth/app/*` lên máy chủ, khoá ký bản release, chạy trên thiết bị thật.

## Quyết định kiến trúc

| # | Quyết định | Lý do |
|---|---|---|
| K1 | Phiên dùng nhóm `/api/auth/app/*`, refresh token trong thân | Web giữ refresh token trong cookie HttpOnly, app không có. Chủ đồng ý 23/12/2026 |
| K2 | Refresh token trong kho bảo mật của máy; access token chỉ trong bộ nhớ | Mất máy hoặc sao lưu không lộ phiên |
| K3 | Chia theo tính năng: `lib/core`, `lib/features/<tên>/{data,ui}` | Mỗi luồng một thư mục, ít đụng nhau |
| K4 | Trạng thái dùng `ChangeNotifier` có sẵn của Flutter | Đủ cho F001; chưa cần thêm thư viện |
| K5 | Mọi giờ hiển thị theo giờ Việt Nam (+07:00), không theo múi giờ của máy | Máy chủ và web làm vậy |
| K6 | Model coi trường tuỳ chọn là "có thể thiếu hẳn", không chỉ `null` | Máy chủ bỏ hẳn trường khi rỗng (`NON_NULL`) dù hợp đồng ghi nullable |
| K7 | Không lưu dữ liệu nghiệp vụ trên máy | Có tên khách, tiền; web cũng không lưu |
| K8 | `go_router` bản 17, chưa lên 18 | Bản 18 chuyển sang gói `material_ui`, không nhận ra `MaterialApp` có sẵn của Flutter |
| K9 | Màn sau đăng nhập nằm trong `ShellRoute`, trang không hiệu ứng | Phiên kết thúc là gỡ ngay mọi màn, menu có dữ liệu người trước. Thẻ theo quyền ở `lib/app/app_tabs.dart`; thêm màn thì thêm vào đó và `lib/app/router.dart` |
| K10 | Màn chỉ đọc dùng `AutoRefreshController` và `AutoRefreshBinding` trong `lib/core` | Một chỗ duy nhất cho tải lại, bỏ kết quả muộn, lỗi, 403, vòng đời app |

## Giới hạn hiện tại

- `/api/auth/app/*` nằm ở PR 11 của kho `tam_sang_automation`. Khi PR chưa gộp và chưa lên máy chủ, app chỉ đăng nhập được với API giả lập trong kiểm thử.
- Máy NGON HOME có Android SDK 36 từ 23/12/2026, build được bản debug và release (release còn ký bằng khoá debug); chưa chạy trên thiết bị. Bản iOS cần máy Mac.
- Backend mới có Web Push, chưa có kênh đẩy cho app. Cần xử lý trước F011.
