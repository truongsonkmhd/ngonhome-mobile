# NGON HOME Mobile

App Flutter (Android, iOS) của NGON HOME, chuyển dần từng luồng từ web quản lý homestay.

## Trạng thái

Chưa có mã Flutter. Kho mới có bộ điều phối chuyển web sang Flutter cho Claude Code.

## Bộ điều phối

- 9 subagent `wm-*` trong `.claude/agents/`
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
