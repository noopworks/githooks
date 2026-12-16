#!/usr/bin/env bash
# Backend: Betterleaks (build từ nguồn đã ghim). File này được `source` bởi scan.sh trong subshell.
# Hợp đồng backend (mọi backend phải định nghĩa):
#   bk_provision               đảm bảo có binary đã kiểm chứng; 0 = OK, 3 = không cung cấp được
#   bk_scan_staged REPO OUT    quét nội dung staged; ghi "rule<TAB>file<TAB>line" vào OUT.
#   bk_scan_dir DIR OUT        quét một thư mục.   Mã trả về: 0 sạch | 10 có phát hiện | 2 lỗi scanner
#   bk_canary_expect           in các rule-id mà canary PHẢI kích hoạt (có thể rỗng)
#   bk_fingerprint             in chuỗi đổi khi cấu hình/binary đổi (để cache kết quả canary)
#   bk_advisory_staged REPO OUT   (tuỳ chọn) rule chỉ cảnh báo, không chặn

bk_name=betterleaks
BK_PIN="$SS_DIR/backends/betterleaks.pin"
BK_CFG="$SS_DIR/rules/extra-rules.toml"

bk_provision() {
  BK_BIN=$("$SS_DIR/lib/build-go.sh" "$BK_PIN") || return 3
}

bk_canary_expect() { printf 'github-pat basic-auth-header'; }

bk_fingerprint() {
  { ss_sha256 "$BK_BIN"; cat "$BK_CFG" "${BASH_SOURCE[0]}" "$SS_CONF" 2>/dev/null; } | ss_sha256_stdin
}

# bk__run SUBCMD TARGET OUT [EXTRA FLAGS...]
bk__run() {
  local sub=$1 target=$2 out=$3; shift 3
  local rep="$SS_TMP/bl.json" err="$SS_TMP/bl.err" rc
  local -a cmd
  case $sub in
    staged) cmd=("$BK_BIN" git --staged "$target") ;;
    dir)    cmd=("$BK_BIN" dir "$target") ;;
  esac
  # --exit-code 10: tách "có phát hiện" khỏi mã 1 (lỗi cấu hình/runtime).
  # --ignore-gitleaks-allow: comment `betterleaks:allow` trong nội dung KHÔNG được lách quét; dùng .betterleaksignore.
  cmd+=(--no-banner --no-color --redact --exit-code 10 --ignore-gitleaks-allow --max-target-megabytes 5 --log-level error
        -c "$BK_CFG" -f json -r "$rep" "$@")
  rm -f "$rep" "$err"; : > "$out"
  ss_run "${cmd[@]}" >/dev/null 2>"$err"; rc=$?
  case $rc in
    0)  return 0 ;;
    10) if ss_json_ok "$rep"; then ss_json_to_tsv "$rep" > "$out"; [ -s "$out" ] && return 10; fi
        ss_log "betterleaks: báo có phát hiện nhưng báo cáo không đọc được"; return 2 ;;
    *)  ss_log "betterleaks: lỗi (mã $rc): $(head -c 400 "$err" | ss_strip_ansi | tr '\n' ' ')"; return 2 ;;
  esac
}

bk_blocking_flags() {
  local r; local -a f=()
  for r in $(ss_kv_get "$SS_CONF" betterleaks_advisory_rules generic-password | tr ',' ' '); do f+=(--disable-rule "$r"); done
  printf '%s\n' ${f[@]+"${f[@]}"}
}

bk_scan_staged() {
  local -a extra=()
  while IFS= read -r l; do [ -n "$l" ] && extra+=("$l"); done < <(bk_blocking_flags)
  bk__run staged "$1" "$2" ${extra[@]+"${extra[@]}"}
}

bk_scan_dir() {
  local -a extra=()
  while IFS= read -r l; do [ -n "$l" ] && extra+=("$l"); done < <(bk_blocking_flags)
  bk__run dir "$1" "$2" ${extra[@]+"${extra[@]}"}
}

bk_advisory_staged() {
  local r; local -a extra=()
  for r in $(ss_kv_get "$SS_CONF" betterleaks_advisory_rules generic-password | tr ',' ' '); do extra+=(--isolate-rule "$r"); done
  [ "${#extra[@]}" -gt 0 ] || { : > "$2"; return 0; }
  bk__run staged "$1" "$2" "${extra[@]}"
}
