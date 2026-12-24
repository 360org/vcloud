# Project Guidelines (FLUTTER)

> File do AIaC tạo. Quy tắc global được kế thừa từ Global CLAUDE.md.

## Quy tắc cục bộ
- Kế thừa Global CLAUDE.md; không lặp hoặc ghi đè các rule global.
- Chỉ sửa cấu hình `.claude/` do AIaC tạo; giữ nguyên file cục bộ có sẵn.
- Tránh bang operator (`!`); kiểm tra `context.mounted` sau `await`.
- Chạy `flutter analyze` trước khi xác nhận.
- 🔒 **Môi trường Test LAN Cố định (SSOT — chi tiết tại `../docs/TEST_DATA.md`)**:
  - **Server Odoo 19**: `http://192.168.1.100:1910` | **Database**: `vuahethong_1212` | **Tài khoản chính**: `tanmnn@360.org.vn` (`UID 3514`, mật khẩu xem `../docs/TEST_DATA.md`).
  - **CẤM dùng** `:1900` hay DB cũ `vcloud_test_v19` (đã xóa `2026-12-17`). Tuyệt đối không để app tự động nhảy sang URL/database khác ngoài môi trường test.
  - **Máy ảo & Build APK chuẩn Windows**: Dùng **MuMuPlayer Android 15** (`127.0.0.1:16384`). Khi build APK và cài test máy ảo, **BẮT BUỘC** chạy script 1-click `F:\BACKUP_LINUX\save\mobile_versions\scripts\build_and_test_mumu.ps1` (hoặc truyền đủ `--dart-define=VCLOUD_ODOO_API_BASE_URL=http://192.168.1.100:1910 --dart-define=VCLOUD_ODOO_DB=vuahethong_1212`).
- 🛑 **Ranh giới quyền hạn Production (`vuahethong.net`)**: Sếp Tân có Web Admin (`Settings -> Technical`, `ir.cron`, `ir.model.access`) & DB Manager (`/web/database/manager`), KHÔNG có SSH / `kubectl` Production. TUYỆT ĐỐI KHÔNG yêu cầu Sếp chạy `ssh`, `kubectl`, `systemctl`, `psql` trên Production. Lỗi hạ tầng/backend K8s -> hướng dẫn lấy log qua F12/Web Admin và soạn Diagnostic Summary để Sếp gửi đội DevOps. (Chi tiết: `docs/QUYEN_HAN_VUAHETHONG.md`).
