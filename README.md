# githooks

Git hook dùng chung của Noopworks và action CI chạy cùng bộ quét.

Shared git hooks for Noopworks workspaces (secret scanning, commit-message check) plus a CI action that runs the same scanner.
Docs are in Vietnamese.

| Thành phần | Gác |
|---|---|
| `pre-commit` | (1) regex secret phổ biến (AWS, GCP, GitHub, Slack, private key, connection string) và tên file nhạy cảm (`.env`, `*.pem`, `id_rsa`…); (2) đường dẫn home lộ username và token trong denylist cục bộ; (3) scanner ngoài `secret-scan/` (betterleaks mặc định, build từ nguồn đã ghim, quét không mạng, canary, fail-closed) |
| `commit-msg` | dòng đầu theo Conventional Commits `type(scope): summary`; commitlint tuỳ chọn |
| `action.yml` | cổng CI: chạy `secret-scan/scan.sh --dir` trên working tree, cùng scanner và rule với hook |
| `install.sh` | áp hook cho mọi repo dưới một workspace bằng `includeIf` |

## Cài cho một workspace

Mỗi workspace (thư mục chứa các repo làm việc) giữ **một** clone, ghim theo tag:

```bash
cd <workspace>
git clone https://github.com/noopworks/githooks.git .githooks
git -C .githooks switch --detach v1.0.0     # tag đang dùng; ghi tag vào registry của workspace nếu có
.githooks/install.sh                          # workspace mặc định = thư mục cha của clone
.githooks/install.sh --check                  # mã thoát 0 = đã áp, không repo nào ghi đè
```

`install.sh` ghi `local/gitconfig` (gitignored) đặt `core.hooksPath` tuyệt đối tới clone, rồi thêm vào cấu hình git
toàn cục:

```ini
[includeIf "gitdir:<workspace>/"]
    path = <workspace>/.githooks/local/gitconfig
```

- Mọi repo có `.git` nằm dưới workspace tự nhận hook, clone lại không mất. Worktree đặt ngoài workspace vẫn nhận vì gitdir
  của worktree nằm trong repo chính.
- `core.hooksPath` đặt riêng trong repo (scope `local` hoặc `worktree`) **thắng** cấu hình này. `--check` liệt kê các repo
  đó (quét 4 tầng); `install.sh --unset-local` gỡ. Chưa gỡ thì repo đó không chạy hook này.
- Hệ thống tệp không phân biệt hoa thường (macOS): đường dẫn workspace phải viết đúng như git thấy.
- Gỡ: `install.sh --uninstall`. Xem trước mọi lệnh: `--dry-run`.
- Yêu cầu: git ≥ 2.32, bash ≥ 3.2. `secret-scan` cần `go` ≥ 1.21 và mạng ở **lần build đầu** (xem
  [`secret-scan/README.md`](secret-scan/README.md)).

## Cấu hình riêng của workspace

Cấu hình của tổ chức không nằm trong repo này. Đặt file **gitignored** cạnh hook trong clone của workspace:

| File | Dùng cho | Mẫu |
|---|---|---|
| `secret-denylist.local` | tên tổ chức, khách hàng, domain nội bộ không được lọt vào repo (mỗi dòng một ERE, `grep -iE`) | `secret-denylist.local.example` |
| `overlays.local.conf` | bật/tắt lớp ngoài: `secretscan=on\|off`, `commitlint=on\|off` | `overlays.conf` |
| `secret-scan/scan.local.conf` | chọn scanner, `on_missing`, rule chỉ cảnh báo | `secret-scan/scan.conf` |

Thứ tự ưu tiên: biến môi trường (`GITHOOKS_<NAME>`, `SECRET_SCAN_*`) > file `.local` > file mặc định của repo.

## Cổng CI

Hook cục bộ bỏ qua được (`--no-verify`) và không chạy ở máy chưa cài, nên CI mới là cổng chặn merge:

```yaml
jobs:
  scan:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@<sha> # v7.x
        with:
          persist-credentials: false
      - uses: noopworks/githooks@<sha> # v1.0.0
```

Script đi cùng đúng ref của action nên không lệch phiên bản. Action cài Go vào job (`actions/setup-go`) và cache scanner ở
`~/.cache/noopworks/secret-scan`; binary trong cache vẫn bị kiểm SHA-256 mỗi lần. Tuỳ chọn: `path` (mặc định `.`),
`scanners`, `go-version`. False-positive đã xác minh: ghi vào `.betterleaksignore` của repo được quét.

## Bỏ qua khi bắt buộc

`git commit --no-verify` bỏ qua cả hai hook. Chỉ dùng khi đã xác minh là false-positive; CI vẫn quét lại.

## Phát triển

- **Không sửa và không đổi nhánh trong clone đã cài** (`<workspace>/.githooks`): `core.hooksPath` của mọi repo trong
  workspace trỏ vào working tree của clone đó, nên `git switch` hay một hook sửa dở có hiệu lực ngay cho tất cả, và hook
  hỏng có thể chặn commit ở mọi repo. Clone đã cài chỉ đứng detached ở tag đang dùng.
- Phát triển trong worktree của chính clone đó, đặt ngoài workspace:

  ```bash
  git -C .githooks fetch origin main
  git -C .githooks worktree add --no-track -b <nhánh> <thư mục cha>/.worktrees/githooks-<nhánh> origin/main
  ```

  Commit trong worktree vẫn chạy hook của tag đã cài (gitdir của worktree nằm trong clone đã cài), nên bản đang sửa không
  ảnh hưởng repo nào. Kiểm bản mới bằng `tests/run.sh` trong worktree và CI của PR (CI gọi `uses: ./`, tức quét bằng chính
  bản trong PR).
- Phát hành: merge → tag → mỗi workspace đổi SHA của action trong workflow và ref đã ghim, rồi
  `git -C .githooks switch --detach <tag>`. Gỡ worktree bằng `git -C .githooks worktree remove <path>`.
- Kiểm end-to-end (cấu hình git tạm, không đụng `~/.gitconfig`): `bash tests/run.sh`. CI chạy trên Linux và macOS
  (`/bin/bash` 3.2).
- File hook phải giữ mode `100755` (`git ls-files -s`).
- Đổi hành vi ⇒ ghi `CHANGELOG.md`, tăng tag theo semver; đổi tên biến, file cấu hình hay cách áp là thay đổi major.
- Nâng phiên bản scanner: [`secret-scan/README.md`](secret-scan/README.md) §Nâng phiên bản scanner.

## Giới hạn

- Regex của `pre-commit` chỉ phủ vài lớp mẫu; độ phủ thật nhờ `secret-scan`.
- `commit-msg` chỉ kiểm dòng đầu; body/footer cần commitlint.
- Hook chạy ở máy, không phải cổng phía server; dùng action CI và bảo vệ nhánh trên host git.

## License

[Apache-2.0](LICENSE).
