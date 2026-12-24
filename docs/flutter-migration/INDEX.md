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
| F003 | Tìm phòng trống theo ngày giờ | Lễ tân, chủ | `pages/ops/dashboard/RoomSearchDialog.tsx` | chưa lập kế hoạch | Chưa có | Sau F001 |

Chưa đưa lên sớm: lưới lịch phòng (rộng, cử chỉ phức tạp); đặt phòng, thu tiền, ảnh bill (rủi ro tiền); quản trị; xuất báo cáo.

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

## Giới hạn hiện tại

- `/api/auth/app/*` nằm ở PR 11 của kho `tam_sang_automation`. Khi PR chưa gộp và chưa lên máy chủ, app chỉ đăng nhập được với API giả lập trong kiểm thử.
- Máy NGON HOME có Android SDK 36 từ 23/12/2026, build được bản debug và release (release còn ký bằng khoá debug); chưa chạy trên thiết bị. Bản iOS cần máy Mac.
- Backend mới có Web Push, chưa có kênh đẩy cho app. Cần xử lý trước luồng Thông báo.
