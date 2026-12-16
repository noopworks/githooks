#!/usr/bin/env bash
# secret-scan/lib/common.sh — hàm dùng chung (được `source`, không chạy trực tiếp).

ss_log() { printf '%s\n' "$*" >&2; }

# linux_amd64 | linux_arm64 | darwin_arm64 ...
ss_platform() {
  local os arch
  os=$(uname -s | tr '[:upper:]' '[:lower:]')
  arch=$(uname -m)
  case "$arch" in x86_64|amd64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; esac
  printf '%s_%s' "$os" "$arch"
}

ss_sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

ss_sha256_stdin() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1
  else shasum -a 256 | cut -d' ' -f1; fi
}

# ss_kv_get FILE KEY [DEFAULT] — đọc dòng KEY=VALUE (không `source` file, không chạy mã).
ss_kv_get() {
  local file=$1 key=$2 def=${3:-} line val
  if [ -f "$file" ]; then
    line=$(grep -E "^[[:space:]]*${key}[[:space:]]*=" "$file" 2>/dev/null | tail -n1) || line=""
    if [ -n "$line" ]; then   # khoá có mặt: giá trị RỖNG là giá trị hợp lệ (không rơi về mặc định)
      val=$(printf '%s' "$line" \
            | sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]+$//; s/^"(.*)"$/\1/; s/^'"'"'(.*)'"'"'$/\1/' | tr -d '\r')
      printf '%s' "$val"; return 0
    fi
  fi
  printf '%s' "$def"
}

# Bỏ mã màu ANSI khỏi đoạn log lỗi của scanner.
ss_strip_ansi() { sed 's/\x1b\[[0-9;]*m//g'; }

# Thư mục cache riêng của người dùng (0700, đúng chủ sở hữu, không ai khác ghi được).
ss_cache_dir() {
  local d="${SECRET_SCAN_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/noopworks/secret-scan}" perm
  mkdir -p "$d" && chmod 700 "$d" 2>/dev/null
  if [ ! -O "$d" ]; then ss_log "secret-scan: cache '$d' không thuộc người dùng hiện tại — từ chối dùng"; return 1; fi
  perm=$(ls -ld "$d" | cut -c1-10)
  if [ "${perm:5:1}" = w ] || [ "${perm:8:1}" = w ]; then ss_log "secret-scan: cache '$d' cho nhóm/người khác ghi — từ chối dùng"; return 1; fi
  mkdir -p "$d/home" && chmod 700 "$d/home" 2>/dev/null
  printf '%s' "$d"
}

# Không có mạng nếu có thể: `unshare -rn` (Linux, user namespace). Kết quả cache trong SS_NETNS.
ss_netns_ok() {
  if [ -z "${SS_NETNS:-}" ]; then
    if command -v unshare >/dev/null 2>&1 && unshare -rn true >/dev/null 2>&1; then SS_NETNS=1; else SS_NETNS=0; fi
  fi
  [ "$SS_NETNS" = 1 ]
}

# ss_run CMD ARGS... — chạy scanner với môi trường SẠCH (không BETTERLEAKS_*/GITLEAKS_*/proxy...),
# chỉ giữ PATH và các biến GIT_* mà git cần trong lúc commit (index tạm khi `git commit -a`/`--only`),
# HOME riêng trong cache, KHÔNG MẠNG nếu hệ điều hành cho phép, có timeout.
ss_run() {
  local -a envv=("PATH=$PATH" "HOME=${SS_CACHE:-/nonexistent}/home" "LC_ALL=C" "TMPDIR=${TMPDIR:-/tmp}") pre=()
  local v
  for v in GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_PREFIX GIT_COMMON_DIR; do
    [ -n "${!v:-}" ] && envv+=("$v=${!v}")
  done
  if ss_netns_ok; then pre=(unshare -rn); fi
  if command -v timeout >/dev/null 2>&1; then pre+=(timeout "${SECRET_SCAN_TIMEOUT:-120}"); fi
  # bash 3.2 (macOS /bin/bash) + `set -u`: "${pre[@]}" rỗng bị coi là unbound → dùng ${arr[@]+...}
  env -i "${envv[@]}" ${pre[@]+"${pre[@]}"} "$@"
}

# ss_json_ok FILE — báo cáo JSON hợp lệ (mảng) và không rỗng.
ss_json_ok() {
  [ -s "$1" ] && [ "$(head -c1 "$1")" = "[" ] && tail -c 64 "$1" | grep -q '\]'
}

# ss_json_to_tsv FILE — báo cáo JSON kiểu gitleaks/betterleaks → "rule<TAB>file<TAB>line" (không in giá trị secret).
ss_json_to_tsv() {
  awk '
    /^ *"RuleID":/    { match($0, /: *"[^"]*"/); r = substr($0, RSTART + 3, RLENGTH - 4) }
    /^ *"StartLine":/ { s = $2; gsub(/[^0-9]/, "", s) }
    /^ *"File":/      { match($0, /: *"[^"]*"/); f = substr($0, RSTART + 3, RLENGTH - 4); print r "\t" f "\t" s }
  ' "$1"
}

# Tạo file canary (secret GIẢ, ghép lúc chạy để KHÔNG khớp regex tĩnh khi commit chính script này).
ss_write_canary() {
  local dir=$1 a b pw
  a='ghp_u8jzPde0IgxLd6'; b='GncfBAepfJBd0Kh8oOOL8d'
  pw='canaryuser:Zk3pQ9vLx2WmR7'
  {
    printf 'canary_a = "%s%s"\n' "$a" "$b"
    printf 'curl_h = "Authorization: Basic %s"\n' "$(printf '%s' "$pw" | base64 | tr -d '\n')"
  } > "$dir/canary.txt"
}
