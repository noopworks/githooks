# githooks

Git hook dùng chung của Noopworks và action CI chạy cùng bộ quét.

Shared git hooks for Noopworks workspaces (secret scanning, commit-message check, push guard) plus a CI action that runs the same scanner.
Docs are in Vietnamese.

| Thành phần | Gác |
|---|---|
| `pre-commit` | (1) regex secret phổ biến (AWS, GCP, GitHub, Slack, private key, connection string) và tên file nhạy cảm (`.env`, `*.pem`, `id_rsa`…); (2) đường dẫn home lộ username và token trong denylist cục bộ; (3) scanner ngoài `secret-scan/` (betterleaks mặc định, build từ nguồn đã ghim, quét không mạng, canary, fail-closed) |
| `commit-msg` | dòng đầu theo Conventional Commits `type(scope): summary`; commitlint tuỳ chọn |
| `pre-push` | push tới đích không phải `origin`, `origin` lệch registry, cập nhật/xoá nhánh được bảo vệ, dời/xoá tag (§Hook pre-push) |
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

## Hook pre-push

Chống **nhầm**, không chống cố ý: chạy ở máy, không gọi mạng, không có công tắc tắt qua biến môi trường.

| Mã | Chặn khi |
|---|---|
| `PP-POLICY-ERROR` | đã cấu hình registry mà không đọc được, sai `schema_version`, có cú pháp ngoài tập con, hoặc thiếu `githooks.workspace` |
| `PP-ORIGIN-MISMATCH` | URL push của `origin` khác `url` của entry trong registry, hoặc entry `url: null` |
| `PP-REMOTE-PULL-ONLY` | đích trùng URL của remote khai `push: false` |
| `PP-TARGET-NOT-ORIGIN` | đích (URL git thật sự đẩy tới, đã áp `pushurl`/`insteadOf`) khác URL push của `origin` |
| `PP-PROTECTED-DELETE` / `PP-PROTECTED-UPDATE` | xoá / cập nhật nhánh được bảo vệ đã có ở remote (kể cả force) |
| `PP-TAG-REWRITE` | dời hay xoá tag đã có ở remote |

Vẫn cho: nhánh khác (kể cả force, xoá), tạo nhánh được bảo vệ chưa có ở remote (bootstrap repo trống), tạo tag mới, ref
ngoài `refs/heads/` và `refs/tags/`.

Nhánh được bảo vệ: `main`, `master`, `release/*`, cộng `branch` và giá trị `uses` của entry trong registry, cộng
`git config --add githooks.protectedBranch '<glob>'`.

**Registry (tuỳ chọn):** `install.sh --registry <path>` (tương đối thì tính từ workspace; `''` để gỡ). Hook đọc **bản đã commit**
nếu file nằm trong repo git, nên bản đang sửa dở không có hiệu lực. Trường được đọc (`schema_version: 1`): `workspace.url`;
`projects[]`, `repos[]`: `path`, `url`, `branch`, `uses`, `remotes.<tên>.{url,push}`. Repo khớp entry theo `path` (so với gốc
workspace, tính từ worktree chính) rồi theo URL của `origin`. Tập con YAML: block mapping/sequence thụt bằng dấu cách, scalar
thường hoặc trong nháy, flow mapping một tầng `{a: b}`, comment `#`; anchor, block scalar, tab thụt đầu dòng hay nhiều
document ⇒ `PP-POLICY-ERROR`.

**Host alias SSH** (vd `git@github.com-work:o/r`): `git config --add githooks.hostAlias github.com-work=github.com`.

Không muốn hook này: ghim `v1.0.x`.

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

`git commit --no-verify` bỏ qua `pre-commit` và `commit-msg`; `git push --no-verify` bỏ qua `pre-push`. Chỉ người dùng, và chỉ khi
đã xác minh; CI vẫn quét lại.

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
- `pre-push` không thấy nhánh bị xoá bởi `git push --mirror` (git không đưa các xoá đó vào stdin của hook; `--prune` thì có).
  Bypass cố ý (`--no-verify`, `-c core.hooksPath=`, API của host) nằm ngoài phạm vi.

## License

[Apache-2.0](LICENSE).
