#!/usr/bin/env bash
# tests/run.sh — kiểm end-to-end: install.sh áp hook qua includeIf, hook chặn đúng, gỡ được.
# Chạy trong cấu hình git TẠM (GIT_CONFIG_GLOBAL), không đụng ~/.gitconfig hay clone này.
# Trên macOS, hook được ép chạy bằng /bin/bash 3.2 (PATH tạm) để bắt lỗi tương thích.
# Cần git ≥ 2.32; lần đầu cần go + mạng để build scanner (sau đó dùng cache ~/.cache/noopworks/secret-scan).
set -u

SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
T=$(mktemp -d "${TMPDIR:-/tmp}/githooks-test.XXXXXX")
T=$(cd "$T" && pwd -P)
trap 'rm -rf "$T"' EXIT

# Chạy trên BẢN SAO của repo: install.sh ghi local/gitconfig cạnh chính nó, nên chạy thẳng trên clone đã cài sẽ ghi đè
# cấu hình đang dùng của cả workspace (design 009 NFR-05).
fp_local() { if [ -f "$SRC/local/gitconfig" ]; then cksum < "$SRC/local/gitconfig"; else echo none; fi; }
SRC_LOCAL_BEFORE=$(fp_local)
mkdir -p "$T/githooks"
(cd "$SRC" && tar cf - --exclude ./.git --exclude ./local .) | (cd "$T/githooks" && tar xf -)
ROOT="$T/githooks"

# Giữ cache scanner thật dù đổi cấu hình git.
export SECRET_SCAN_CACHE="${SECRET_SCAN_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/noopworks/secret-scan}"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1
unset GITHOOKS_SECRETSCAN GITHOOKS_COMMITLINT SECRET_SCAN_BACKENDS SECRET_SCAN_ON_MISSING 2>/dev/null || true
: > "$GIT_CONFIG_GLOBAL"
git config --global user.name test
git config --global user.email test@example.invalid
git config --global init.defaultBranch main
git config --global commit.gpgsign false

if [ "$(uname -s)" = Darwin ]; then
  mkdir -p "$T/bin" && ln -s /bin/bash "$T/bin/bash" && export PATH="$T/bin:$PATH"
fi
printf 'bash của hook: %s\n' "$(bash --version | head -1)"

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '  ✓ %s\n' "$1"; return 0; }
# shellcheck disable=SC2015  # ok/bad luôn trả 0 nên `A && ok || bad` an toàn
bad() { fail=$((fail + 1)); printf '  ✗ %s\n' "$1"; if [ -n "${2:-}" ]; then printf '%s\n' "$2" | sed 's/^/      /' | head -n 30; fi; return 0; }

WS="$T/ws"; mkdir -p "$WS"
mkrepo() { git init -q "$WS/$1"; }

echo "1. install.sh"
out=$("$ROOT/install.sh" --workspace "$WS" 2>&1) && ok "install chạy được" || bad "install lỗi" "$out"
out2=$("$ROOT/install.sh" --workspace "$WS" 2>&1) || true
[ "$(git config --global --get-all "includeIf.gitdir:$WS/.path" | wc -l | tr -d ' ')" = 1 ] \
  && ok "chạy lại không thêm includeIf trùng" || bad "includeIf bị trùng" "$out2"
mkrepo r1
[ "$(git -C "$WS/r1" config core.hooksPath)" = "$ROOT" ] && ok "repo mới dưới workspace nhận core.hooksPath" \
  || bad "repo mới không nhận hooksPath: '$(git -C "$WS/r1" config core.hooksPath)'"
mkdir -p "$T/outside" && git init -q "$T/outside/r"
[ -z "$(git -C "$T/outside/r" config core.hooksPath)" ] && ok "repo ngoài workspace không bị áp" || bad "repo ngoài workspace bị áp"

echo "2. commit-msg"
cd "$WS/r1" || exit 1
echo hello > a.txt && git add a.txt
out=$(git commit -q -m "update stuff" 2>&1) && bad "message sai định dạng vẫn commit được" "$out" || ok "chặn message sai định dạng"
out=$(git commit -q -m "docs: thêm a" 2>&1) && ok "commit hợp lệ qua (gồm secret-scan sạch)" || bad "commit hợp lệ bị chặn" "$out"

echo "3. pre-commit"
printf 'token = "ghp_%s"\n' "R7kQ2mXv9LpA4sDfG8hJ1nBw5cZt3YuE6xVo" > leak.txt && git add leak.txt
out=$(git commit -q -m "docs: thêm leak" 2>&1) && bad "token GitHub giả vẫn commit được" "$out" || ok "chặn token GitHub giả"
git reset -q leak.txt && rm -f leak.txt
user=$(printf 'zq%s' 'xreal')   # tên người dùng giả, không nằm trong allowlist
printf 'path = /home/%s/project\n' "$user" > p.txt && git add p.txt
out=$(git commit -q -m "docs: thêm path" 2>&1) && bad "home path lộ username vẫn commit được" "$out" || ok "chặn home path lộ username"
git reset -q p.txt && rm -f p.txt
printf 'curl -H "Authorization: Basic %s"\n' "$(printf 'svc:Zk3pQ9vLx2WmR7' | base64 | tr -d '\n')" > b.txt && git add b.txt
out=$(GITHOOKS_SECRETSCAN=1 git commit -q -m "docs: thêm b" 2>&1) && bad "header Basic auth vẫn commit được" "$out" || ok "chặn header Basic auth (scanner + rule bổ sung)"
git reset -q b.txt && rm -f b.txt
touch .env && git add .env
out=$(git commit -q -m "chore: thêm env" 2>&1) && bad ".env vẫn commit được" "$out" || ok "chặn file .env"
git reset -q .env && rm -f .env

echo "4. ghi đè core.hooksPath riêng của repo"
mkrepo r2 && git -C "$WS/r2" config core.hooksPath /nonexistent
out=$("$ROOT/install.sh" --check --workspace "$WS" 2>&1) && bad "--check không báo repo ghi đè" "$out" || ok "--check báo repo ghi đè"
"$ROOT/install.sh" --workspace "$WS" --unset-local >/dev/null 2>&1
[ "$(git -C "$WS/r2" config core.hooksPath)" = "$ROOT" ] && ok "--unset-local gỡ giá trị riêng" || bad "--unset-local không gỡ"
out=$("$ROOT/install.sh" --check --workspace "$WS" 2>&1) && ok "--check sạch sau khi gỡ" || bad "--check vẫn báo lỗi" "$out"

echo "5. uninstall"
"$ROOT/install.sh" --uninstall --workspace "$WS" >/dev/null 2>&1
[ -z "$(git -C "$WS/r1" config core.hooksPath)" ] && ok "uninstall gỡ includeIf" || bad "uninstall không gỡ"

# shellcheck source=tests/pre-push.sh
. "$SRC/tests/pre-push.sh"

echo "7. bộ test không chạm cấu hình thật"
[ "$(fp_local)" = "$SRC_LOCAL_BEFORE" ] && ok "NFR-05 local/gitconfig của repo nguồn không đổi" \
  || bad "NFR-05 local/gitconfig của repo nguồn bị ghi"

printf '\n%d đạt, %d lỗi\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
