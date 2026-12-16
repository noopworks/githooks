# secret-scan — wrapper quét secret, scanner cắm rút được

`pre-commit` luôn chạy lớp regex bash (zero-dep). Sau đó, nếu `secretscan=on` (trong `../overlays.local.conf` hoặc `../overlays.conf`), nó gọi `secret-scan/scan.sh --staged`. Wrapper này **không gắn chặt với một công cụ nào**: mỗi scanner là một *backend* (`backends/<tên>.sh`).

## Chọn scanner

Ưu tiên giảm dần:

| Cách | Ví dụ |
|---|---|
| Tuỳ chọn dòng lệnh | `secret-scan/scan.sh --staged --scanner gitleaks` |
| Biến môi trường (một lần) | `SECRET_SCAN_BACKENDS=gitleaks git commit …` |
| File `scan.local.conf` (riêng workspace, gitignored) | cùng cú pháp `scan.conf`; khoá ở đây thắng |
| File `scan.conf` (mặc định của repo) | `backends=betterleaks` / `gitleaks` / `betterleaks,gitleaks` / `command` |
| Mặc định | `betterleaks` |

Danh sách phân tách bằng dấu phẩy chạy lần lượt; **bất kỳ** backend nào báo phát hiện đều chặn commit. `scan.sh --list` liệt kê backend. `scan.sh --dir PATH` quét một thư mục (không cần git).

| Backend | Nguồn binary | Ghi chú |
|---|---|---|
| `betterleaks` | build từ nguồn đã ghim (v1.10.1) | mặc định; `generic-password` chỉ cảnh báo, không chặn |
| `gitleaks` | build từ nguồn đã ghim (v8.30.1) | dùng chung `rules/extra-rules.toml` |
| `command` | do bạn cài sẵn | scanner bất kỳ, khai báo `command_staged`/`command_dir` trong `scan.conf` |

## Không cần cài tay

Lần chạy đầu, `lib/build-go.sh` build binary từ nguồn đã ghim vào `~/.cache/noopworks/secret-scan/` (dùng chung mọi repo; không commit binary). Cần `git` và `go` ≥ 1.21 (Go tự tải đúng toolchain `go1.27.4` và kiểm checksum). Các bước: clone đúng tag, **từ chối nếu commit khác commit ghim**, `go mod verify`, `go build -trimpath`, so SHA-256 với hash ghim, rồi cài nguyên tử. Mỗi lần quét sau chỉ kiểm lại SHA-256 (~50 ms). Đây là bước **duy nhất cần mạng**.

## Bảo đảm an toàn

- **Quét không mạng:** scanner chạy trong `unshare -rn` (nếu có) với môi trường sạch (`env -i`, chỉ giữ `PATH` và `GIT_*`; bỏ `BETTERLEAKS_*`/`GITLEAKS_*`/proxy). Validation luôn tắt.
- **Fail-closed:** lỗi scanner, thiếu scanner, binary sai hash, hay canary hỏng đều **chặn** commit. Riêng khi *không cung cấp được scanner* có thể đặt `on_missing=warn` (hoặc `SECRET_SCAN_ON_MISSING=warn` một lần); lớp regex vẫn chạy.
- **Canary:** trước khi tin kết quả "sạch", wrapper quét một file secret **giả** (ghép lúc chạy) và yêu cầu scanner phát hiện, kể cả rule bổ sung. Điều này bắt lỗi *fail-open im lặng* (đã đo: cấu hình rule rỗng làm betterleaks báo "sạch", mã 0). Kết quả cache theo hash binary + cấu hình.
- **`betterleaks:allow` / `gitleaks:allow` trong nội dung bị bỏ qua** (`--ignore-gitleaks-allow`): muốn bỏ qua phải ghi fingerprint vào file ignore (xem dưới) và được review.

## Rule bổ sung và cảnh báo không chặn

- `rules/extra-rules.toml`: cộng thêm rule `basic-auth-header` (header `Authorization: Basic …` ngoài curl) lên rule mặc định (`[extend] useDefault = true`). Dùng chung cho betterleaks và gitleaks. **Không bỏ dòng `useDefault`.**
- `betterleaks_advisory_rules=generic-password` (trong `scan.conf`): rule này ồn trên tài liệu/văn bản nên chỉ **cảnh báo**. Đặt rỗng để chặn tất cả.

## Bỏ qua false-positive (baseline)

Khi hook chặn, nó in sẵn dòng `file:rule:line`. Nếu đã xác minh là false-positive, thêm dòng đó vào `.betterleaksignore` (betterleaks) hoặc `.gitleaksignore` (gitleaks) ở gốc repo rồi commit file đó. Đã kiểm: cả hai công cụ hiểu định dạng này. Coi file ignore như code: cần được review, vì thêm dòng là cách tắt phát hiện.

## Thêm backend mới

Tạo `backends/<tên>.sh` (tên `[a-z0-9_-]`), định nghĩa: `bk_provision`, `bk_scan_staged REPO OUT`, `bk_scan_dir DIR OUT` (mã trả về 0 sạch / 10 có phát hiện / 2 lỗi; `OUT` là TSV `rule<TAB>file<TAB>line`), `bk_canary_expect`, `bk_fingerprint`; tuỳ chọn `bk_advisory_staged`, `bk_canary_skip`. Dùng `ss_run` để chạy scanner không mạng, `ss_json_to_tsv` nếu scanner xuất JSON kiểu gitleaks. Xem `backends/betterleaks.sh`.

## Nâng phiên bản scanner

1. Sửa `backends/<tên>.pin`: `VERSION`, `TAG`, `COMMIT` (lấy bằng `gh api repos/<org>/<repo>/commits/<tag> --jq .sha`), `LDFLAGS_X`; **xoá** dòng `SHA256_*`.
2. Xem diff upstream giữa hai tag (rule, `go.mod`, mã mạng) trước khi tin.
3. `scan.sh --scanner <tên> --provision` ở hai `SECRET_SCAN_CACHE` khác nhau; hai hash phải trùng (build tái lập được).
4. Điền `SHA256_<nền tảng>` vào file ghim, chạy lại bộ kiểm tra (canary, secret thật, Basic auth).

## Sự cố thường gặp

| Triệu chứng | Nguyên nhân / xử lý |
|---|---|
| "tag … trỏ tới … KHÁC commit đã ghim" | Tag bị dời hoặc repo bị chiếm. **Dừng**, không đổi commit ghim khi chưa điều tra |
| "SHA-256 build KHÁC giá trị ghim" | Toolchain/môi trường khác; kiểm `go version`, không ghi đè hash khi chưa hiểu nguyên nhân |
| "CANARY THẤT BẠI" | Cấu hình rule hỏng hoặc scanner không phát hiện; không tin kết quả "sạch" |
| "không cung cấp được scanner" | Chưa có mạng ở lần build đầu, thiếu `go`/`git`. Chạy `scan.sh --provision` khi có mạng |
| Lần đầu chậm | Build một lần (4–90 giây tuỳ cache module); các lần sau ~0,3 giây |

## Giới hạn đã biết

- Hash ghim hiện chỉ có cho `linux_amd64`; nền tảng khác dùng TOFU (ghi hash lần build đầu).
- Hook phía client bỏ qua được bằng `--no-verify`, và không chạy ở máy chưa `install.sh`; cần bước quét trong CI làm cổng thật (action ở gốc repo, xem `../README.md`).
- Chưa có benchmark độc lập thuyết phục về recall của các scanner; coi đây là một lớp phòng thủ, không phải bảo đảm.
- Quét staged chỉ thấy nội dung diff đã `git add`.
