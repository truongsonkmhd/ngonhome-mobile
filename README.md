# NGON HOME Mobile

App Flutter (Android, iOS) của NGON HOME, chuyển dần từng luồng từ web quản lý homestay.

## Trạng thái

Đã có luồng F001: Đăng nhập và Lịch out. Mới kiểm bằng test tự động, chưa chạy trên thiết bị (xem `docs/flutter-migration/F001.md`).

## Chạy app

Dùng Flutter **3.47.9** (Dart 3.13.7). Bản 3.50.4 bị Smart App Control của Windows 11 chặn `dart.exe` trên máy NGON HOME ngày 23/12/2026.

```
flutter pub get
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8080
```

Phải truyền `API_BASE_URL`, thiếu thì app chỉ hiện màn báo lỗi cấu hình. `10.0.2.2` là máy đang phát triển nhìn từ máy ảo Android. Bản phát hành chỉ nhận địa chỉ https.

Mã ứng dụng `vn.ngonhome.ngonhome_mobile` là mã tạm cho lúc phát triển, cần chốt trước khi phát hành.

## Bộ điều phối

- 10 subagent `wm-*` (có `wm-pm` tự phân việc) trong `.claude/agents/`
- Skill `/flutter-migrate` trong `.claude/skills/flutter-migrate/`

Mã web nằm ở kho `tam_sang_automation`, đặt cạnh kho này trên máy (`../tam_sang_automation`). Skill chỉ đọc kho web, không ghi vào đó.

```
/flutter-migrate audit
/flutter-migrate plan
/flutter-migrate build F001
/flutter-migrate verify F001
```

Sau mỗi lượt build hoặc verify đạt kiểm, phiên chính commit trên nhánh `feat/<ID>-...` và push. Không push thẳng `main`.

## Lưu ý

Kho này công khai. Không đưa mật khẩu, khoá API, khoá ký hay dữ liệu khách thật vào kho.
