#!/usr/bin/env bash
# secret-scan/lib/build-go.sh <pin-file> — cung cấp binary Go ĐÃ GHIM, build từ nguồn, không cần cài tay.
#
# Cách hoạt động (mọi bước ghi log ra stderr; stdout CHỈ in đường dẫn binary đã kiểm chứng):
#   1. Nếu binary trong cache đã có và SHA-256 khớp giá trị ghim → dùng luôn (~50 ms).
#   2. Ngược lại: clone đúng TAG, từ chối nếu commit khác COMMIT đã ghim (tag bị dời),
#      `go mod download` + `go mod verify` (đối chiếu go.sum / sum.golang.org),
#      build `-trimpath` với toolchain Go ĐÃ GHIM (GOTOOLCHAIN=goX.Y.Z, Go tự tải + kiểm checksum),
#      so SHA-256 với giá trị ghim cho nền tảng này rồi mới cài (thay nguyên tử).
#   3. Nền tảng chưa có hash ghim: dùng TOFU — ghi hash lần build đầu vào file .sha256 cạnh binary.
# Đây là BƯỚC DUY NHẤT cần mạng. Bước quét luôn chạy không mạng.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# shellcheck source=common.sh
. "$HERE/common.sh"

pin=${1:?usage: build-go.sh <pin-file>}
fail() { ss_log "secret-scan/build: $*"; exit 3; }

NAME=$(ss_kv_get "$pin" NAME);       VERSION=$(ss_kv_get "$pin" VERSION)
TAG=$(ss_kv_get "$pin" TAG);         COMMIT=$(ss_kv_get "$pin" COMMIT)
REPO_URL=$(ss_kv_get "$pin" REPO_URL); GO_VERSION=$(ss_kv_get "$pin" GO_VERSION)
MAIN_PKG=$(ss_kv_get "$pin" MAIN_PKG main.go); LDFLAGS_X=$(ss_kv_get "$pin" LDFLAGS_X)
[ -n "$NAME" ] && [ -n "$VERSION" ] && [ -n "$TAG" ] && [ -n "$COMMIT" ] && [ -n "$REPO_URL" ] && [ -n "$GO_VERSION" ] \
  || fail "file ghim '$pin' thiếu trường bắt buộc"
case "$REPO_URL" in https://*) ;; *) fail "REPO_URL phải là https://";; esac

plat=$(ss_platform)
expected=$(ss_kv_get "$pin" "SHA256_$plat")
cache=$(ss_cache_dir) || exit 3
bin="$cache/$NAME-$VERSION-${COMMIT:0:12}-$plat"

verify_bin() {
  local want got
  [ -x "$bin" ] || return 1
  want=$expected
  [ -z "$want" ] && [ -f "$bin.sha256" ] && want=$(tr -d '[:space:]' < "$bin.sha256")
  [ -n "$want" ] || return 1
  got=$(ss_sha256 "$bin")
  [ "$got" = "$want" ]
}

if [ -e "$bin" ]; then
  if verify_bin; then printf '%s\n' "$bin"; exit 0; fi
  fail "binary trong cache ($bin) KHÔNG khớp hash ghim — nghi bị sửa. Xoá file đó để build lại."
fi

command -v git >/dev/null 2>&1 || fail "thiếu git"
command -v go  >/dev/null 2>&1 || fail "thiếu Go (cần để build $NAME từ nguồn, một lần): https://go.dev/dl/"

# Khoá chống build song song (nhiều repo commit cùng lúc).
lock="$cache/.lock-$NAME"
for _ in $(seq 1 300); do
  mkdir "$lock" 2>/dev/null && break
  [ -n "$(find "$lock" -maxdepth 0 -mmin +15 2>/dev/null)" ] && rmdir "$lock" 2>/dev/null
  sleep 1
done
[ -d "$lock" ] || fail "không lấy được khoá build"
wd=$(mktemp -d "$cache/build.XXXXXX")
trap 'rm -rf "$wd"; rmdir "$lock" 2>/dev/null || true' EXIT

# Có thể đối thủ vừa build xong trong lúc ta chờ khoá.
if [ -e "$bin" ] && verify_bin; then printf '%s\n' "$bin"; exit 0; fi

ss_log "secret-scan: lần đầu — build $NAME $VERSION từ nguồn đã ghim (cần mạng, ~30–90 giây, chỉ một lần)…"
git -c advice.detachedHead=false -c core.hooksPath=/dev/null clone --quiet --depth 1 --branch "$TAG" "$REPO_URL" "$wd/src" \
  || fail "không clone được $REPO_URL ($TAG)"
got=$(git -C "$wd/src" rev-parse HEAD)
[ "$got" = "$COMMIT" ] || fail "tag $TAG trỏ tới $got, KHÁC commit đã ghim $COMMIT — DỪNG (nghi tag bị dời hoặc repo bị chiếm)"

cd "$wd/src"
export GOENV=off GOWORK=off CGO_ENABLED=0 GOFLAGS=-mod=readonly GOTOOLCHAIN="go$GO_VERSION"
go version >&2 || fail "không dùng được toolchain go$GO_VERSION (cần Go >= 1.21 để tự chuyển toolchain)"
go mod download || fail "go mod download lỗi (mạng/sum.golang.org?)"
go mod verify >&2 || fail "go mod verify thất bại — module không khớp go.sum"
go build -trimpath -ldflags "-s -w ${LDFLAGS_X:+-X=$LDFLAGS_X}" -o "$wd/out" "$MAIN_PKG" || fail "go build lỗi"

h=$(ss_sha256 "$wd/out")
if [ -n "$expected" ] && [ "$h" != "$expected" ]; then
  fail "SHA-256 build ($h) KHÁC giá trị ghim ($expected) cho $plat. Không cài. (Toolchain/môi trường khác? Kiểm tra trước khi cập nhật hash ghim.)"
fi

install -m 0755 "$wd/out" "$bin.new.$$"
if [ -z "$expected" ]; then printf '%s\n' "$h" > "$bin.sha256.new.$$" && mv -f "$bin.sha256.new.$$" "$bin.sha256"; ss_log "secret-scan: nền tảng $plat chưa có hash ghim — TOFU, ghi $h"; fi
mv -f "$bin.new.$$" "$bin"
ss_log "secret-scan: đã cài $bin (sha256 $h)"
printf '%s\n' "$bin"
