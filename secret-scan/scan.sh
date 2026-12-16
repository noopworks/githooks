#!/usr/bin/env bash
# secret-scan/scan.sh — wrapper quét secret, scanner (backend) CẮM RÚT ĐƯỢC.
#
#   scan.sh [--staged | --dir PATH] [--scanner a,b] [--no-canary]
#   scan.sh --list | --provision | --help
#
# Chọn scanner (ưu tiên giảm dần): --scanner  >  env SECRET_SCAN_BACKENDS  >  scan.conf `backends=`  >  betterleaks
# Backend có sẵn: betterleaks, gitleaks (build từ nguồn đã ghim), command (scanner bất kỳ).
# Thêm backend mới = thêm backends/<tên>.sh theo hợp đồng ghi ở đầu backends/betterleaks.sh.
#
# Bảo đảm: scanner chạy KHÔNG MẠNG (unshare -rn nếu có) với môi trường sạch; binary được kiểm SHA-256
# mỗi lần; canary (secret giả) phải bị phát hiện thì kết quả "sạch" mới được tin; lỗi scanner = chặn
# (fail-closed). Mã thoát: 0 sạch | 1 chặn (phát hiện/lỗi/canary) | 2 dùng sai.
set -u -o pipefail

SS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
SS_CONF="$SS_DIR/scan.conf"
# shellcheck source=lib/common.sh
. "$SS_DIR/lib/common.sh"

SS_TMP=$(mktemp -d "${TMPDIR:-/tmp}/secret-scan.XXXXXX") && chmod 700 "$SS_TMP" || exit 1
trap 'rm -rf "$SS_TMP"' EXIT
# scan.local.conf (gitignored, riêng từng workspace) ghi đè scan.conf: ghép hai file, ss_kv_get lấy dòng CUỐI cùng khoá.
if [ -f "$SS_DIR/scan.local.conf" ]; then
  cat "$SS_CONF" "$SS_DIR/scan.local.conf" > "$SS_TMP/scan.conf" && SS_CONF="$SS_TMP/scan.conf" || exit 1
fi

if [ -t 2 ]; then RED=$'\033[0;31m'; YEL=$'\033[0;33m'; NC=$'\033[0m'; else RED=''; YEL=''; NC=''; fi

usage() { sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }

mode=staged; dirarg=""; scanners=""; canary=1; action=scan
while [ $# -gt 0 ]; do
  case $1 in
    --staged) mode=staged ;;
    --dir) mode=dir; dirarg=${2:?--dir cần đường dẫn}; shift ;;
    --scanner|--scanners) scanners=${2:?--scanner cần tên}; shift ;;
    --no-canary) canary=0 ;;
    --list) action=list ;;
    --provision) action=provision ;;
    -h|--help) usage; exit 0 ;;
    *) ss_log "tuỳ chọn không hợp lệ: $1"; usage >&2; exit 2 ;;
  esac
  shift
done

backends=${scanners:-${SECRET_SCAN_BACKENDS:-$(ss_kv_get "$SS_CONF" backends betterleaks)}}
on_missing=${SECRET_SCAN_ON_MISSING:-$(ss_kv_get "$SS_CONF" on_missing block)}
[ "${SECRET_SCAN_ALLOW_MISSING:-}" = 1 ] && on_missing=warn

if [ "$action" = list ]; then
  printf 'Backend đang chọn: %s\n' "$backends"
  for f in "$SS_DIR"/backends/*.sh; do printf '  - %s\n' "$(basename "$f" .sh)"; done
  exit 0
fi

SS_CACHE=$(ss_cache_dir) || { ss_log "${RED}secret-scan: không dùng được thư mục cache${NC}"; [ "$on_missing" = warn ] && exit 0; exit 1; }
export SS_DIR SS_CONF SS_CACHE SS_TMP

repo=""
if [ "$mode" = staged ] && [ "$action" = scan ]; then
  repo=$(git rev-parse --show-toplevel 2>/dev/null) || { ss_log "secret-scan: không ở trong git repo"; exit 2; }
fi

canary_ok() {   # canary_ok BACKEND — secret giả PHẢI bị phát hiện (và các rule bổ sung phải nạp được)
  local b=$1 fp marker d rc r
  fp=$(bk_fingerprint 2>/dev/null) || fp=none
  marker="$SS_CACHE/canary-$b-${fp:0:24}"
  [ -f "$marker" ] && return 0
  d="$SS_TMP/canary-$b"; mkdir -p "$d"; ss_write_canary "$d"
  bk_scan_dir "$d" "$SS_TMP/$b.canary.tsv"; rc=$?
  if [ "$rc" -ne 10 ]; then
    ss_log "${RED}❌ secret-scan[$b]: CANARY THẤT BẠI (mã $rc) — scanner không phát hiện secret giả; cấu hình có thể đang fail-open. Không tin kết quả quét.${NC}"
    return 1
  fi
  for r in $(bk_canary_expect); do
    cut -f1 "$SS_TMP/$b.canary.tsv" | grep -qx "$r" || { ss_log "${RED}❌ secret-scan[$b]: CANARY thiếu rule '$r' — rule bổ sung không được nạp.${NC}"; return 1; }
  done
  : > "$marker"
}

run_backend() {   # chạy trong subshell: mỗi backend được `source` riêng nên không nhiễu nhau
  local b=$1 out="$SS_TMP/$1.tsv" rc
  # shellcheck source=/dev/null
  . "$SS_DIR/backends/$b.sh"
  bk_provision || return 3
  [ "$action" = provision ] && return 0
  if [ "$canary" = 1 ]; then
    if declare -F bk_canary_skip >/dev/null && bk_canary_skip; then ss_log "secret-scan[$b]: bỏ qua canary (backend không bắt buộc)"
    else canary_ok "$b" || return 4; fi
  fi
  case $mode in
    staged) bk_scan_staged "$repo" "$out"; rc=$? ;;
    dir)    bk_scan_dir "$dirarg" "$out"; rc=$? ;;
  esac
  if [ "$mode" = staged ] && declare -F bk_advisory_staged >/dev/null; then
    bk_advisory_staged "$repo" "$SS_TMP/$b.adv.tsv"; [ $? -eq 2 ] && ss_log "secret-scan[$b]: lượt cảnh báo (không chặn) bị lỗi"
  fi
  return "$rc"
}

print_list() {   # print_list TSV — "file:line — rule", tối đa 20 dòng
  awk -F'\t' '{ if ($3 == "-") printf "  %s — %s\n", $2, $1; else printf "  %s:%s — %s\n", $2, $3, $1 }' "$1" | head -n 20
  local n; n=$(wc -l < "$1")
  [ "$n" -gt 20 ] && printf '  … và %d phát hiện nữa\n' "$((n - 20))"
}

print_ignore_hint() {
  printf '%bNếu đã XÁC MINH là false-positive, thêm dòng sau vào .betterleaksignore (betterleaks) hoặc .gitleaksignore (gitleaks) rồi commit file đó:%b\n' "$YEL" "$NC"
  awk -F'\t' '$3 != "-" { printf "    %s:%s:%s\n", $2, $1, $3 }' "$1" | head -n 5
  printf '%bKhẩn cấp: git commit --no-verify (xem secret-scan/README.md).%b\n' "$YEL" "$NC"
}

status=0
for b in ${backends//,/ }; do
  case $b in *[!a-z0-9_-]*|'') ss_log "${RED}secret-scan: tên backend không hợp lệ: '$b'${NC}"; status=1; continue ;; esac
  [ -f "$SS_DIR/backends/$b.sh" ] || { ss_log "${RED}secret-scan: không có backend '$b' (xem --list)${NC}"; status=1; continue; }

  ( run_backend "$b" ); rc=$?
  case $rc in
    0)  ;;
    10) printf '%b❌ secret-scan[%s]: %d phát hiện khả nghi (giá trị đã được che):%b\n' "$RED" "$b" "$(wc -l < "$SS_TMP/$b.tsv")" "$NC" >&2
        print_list "$SS_TMP/$b.tsv" >&2
        print_ignore_hint "$SS_TMP/$b.tsv" >&2
        status=1 ;;
    3)  if [ "$on_missing" = warn ]; then
          printf '%b⚠ secret-scan[%s]: không cung cấp được scanner — BỎ QUA lớp này (on_missing=warn). Lớp regex của hook vẫn chạy.%b\n' "$YEL" "$b" "$NC" >&2
        else
          printf '%b❌ secret-scan[%s]: không cung cấp được scanner (lỗi ở trên).%b\n' "$RED" "$b" "$NC" >&2
          printf '   Khắc phục: có mạng rồi chạy lại, hoặc `%s --provision`.\n   Tạm bỏ qua một lần: SECRET_SCAN_ON_MISSING=warn git commit …\n' "$SS_DIR/scan.sh" >&2
          status=1
        fi ;;
    4)  status=1 ;;
    *)  printf '%b❌ secret-scan[%s]: scanner lỗi (mã %d) — chặn (fail-closed).%b\n' "$RED" "$b" "$rc" "$NC" >&2; status=1 ;;
  esac
  if [ -s "$SS_TMP/$b.adv.tsv" ]; then
    printf '%b⚠ secret-scan[%s]: %d cảnh báo KHÔNG chặn (rule ồn, cần người xem):%b\n' "$YEL" "$b" "$(wc -l < "$SS_TMP/$b.adv.tsv")" "$NC" >&2
    print_list "$SS_TMP/$b.adv.tsv" >&2
  fi
done

exit "$status"
