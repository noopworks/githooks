# Changelog

Theo [Semantic Versioning](https://semver.org/). Đổi tên biến môi trường, file cấu hình hay cách áp là thay đổi major.

## 1.1.1 — 2026-12-19

- `lib/registry.sh`: giá trị không nằm trong nháy mà chứa `: ` (YAML không hợp lệ) giờ là `PP-POLICY-ERROR`; trước đó parser
  đọc dễ dãi theo dấu `: ` đầu tiên, lệch với nguyên tắc "ngoài tập con thì chặn" của design 009.

## 1.1.0 — 2026-12-19

- **Hook mới `pre-push`** (design 009): chặn push tới đích không phải `origin`, `origin` lệch registry, cập nhật/xoá nhánh được
  bảo vệ, dời/xoá tag. **Hành vi mới: bật sẵn**, không có công tắc tắt; không muốn thì ghim `v1.0.x`.
- `install.sh`: luôn ghi `githooks.workspace`; `--registry <path>` ghi `githooks.registry`; `--check` kiểm registry đọc được và
  bit thực thi của `pre-push`.
- `lib/registry.sh`: đọc tập con YAML của registry bằng awk (không phụ thuộc yq/python).
- `tests/run.sh` chạy trên bản sao của repo, không ghi `local/gitconfig` của clone đang cài; thêm mục 6 (pre-push).
- README §Phát triển: không sửa hay đổi nhánh trong clone đã cài; phát triển trong worktree của clone đó; các bước phát hành.

## 1.0.0 — 2026-12-17

Bản đầu, chuyển từ thư mục hook dùng chung của workspace Noopworks (`pre-commit` 1.3, `commit-msg` 1.1).

- `install.sh`: áp cho mọi repo dưới một workspace bằng `includeIf "gitdir:<workspace>/"` + `core.hooksPath` tuyệt đối;
  `--check`, `--unset-local`, `--uninstall`, `--dry-run`.
- `action.yml`: composite action cho CI, chạy `secret-scan/scan.sh --dir` với đúng ref của action.
- Cấu hình riêng workspace qua file gitignored: `overlays.local.conf`, `secret-scan/scan.local.conf`,
  `secret-denylist.local`.
- **Đổi so với bản trong workspace:** biến môi trường bật/tắt lớp ngoài đổi tiền tố thành `GITHOOKS_<NAME>`
  (vd. `GITHOOKS_SECRETSCAN=0`); tiền tố cũ không còn được đọc.
- `tests/run.sh`: kiểm end-to-end trong cấu hình git tạm; CI chạy trên Linux và macOS (`/bin/bash` 3.2).
