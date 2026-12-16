# Changelog

Theo [Semantic Versioning](https://semver.org/). Đổi tên biến môi trường, file cấu hình hay cách áp là thay đổi major.

## 1.0.0 — chưa phát hành

Bản đầu, chuyển từ thư mục hook dùng chung của workspace Noopworks (`pre-commit` 1.3, `commit-msg` 1.1).

- `install.sh`: áp cho mọi repo dưới một workspace bằng `includeIf "gitdir:<workspace>/"` + `core.hooksPath` tuyệt đối;
  `--check`, `--unset-local`, `--uninstall`, `--dry-run`.
- `action.yml`: composite action cho CI, chạy `secret-scan/scan.sh --dir` với đúng ref của action.
- Cấu hình riêng workspace qua file gitignored: `overlays.local.conf`, `secret-scan/scan.local.conf`,
  `secret-denylist.local`.
- **Đổi so với bản trong workspace:** biến môi trường bật/tắt lớp ngoài đổi tiền tố thành `GITHOOKS_<NAME>`
  (vd. `GITHOOKS_SECRETSCAN=0`); tiền tố cũ không còn được đọc.
- `tests/run.sh`: kiểm end-to-end trong cấu hình git tạm; CI chạy trên Linux và macOS (`/bin/bash` 3.2).
