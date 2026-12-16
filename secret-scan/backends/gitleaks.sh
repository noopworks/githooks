#!/usr/bin/env bash
# Backend: Gitleaks (build từ nguồn đã ghim). Cùng hợp đồng với betterleaks.sh.
# Dùng chung rules/extra-rules.toml (cú pháp [extend] useDefault + [[rules]] tương thích).
# Gitleaks không có --disable-rule nên không có chế độ "chỉ cảnh báo" theo rule.

bk_name=gitleaks
BK_PIN="$SS_DIR/backends/gitleaks.pin"
BK_CFG="$SS_DIR/rules/extra-rules.toml"

bk_provision() {
  BK_BIN=$("$SS_DIR/lib/build-go.sh" "$BK_PIN") || return 3
}

bk_canary_expect() { printf 'github-pat basic-auth-header'; }

bk_fingerprint() {
  { ss_sha256 "$BK_BIN"; cat "$BK_CFG" "${BASH_SOURCE[0]}" "$SS_CONF" 2>/dev/null; } | ss_sha256_stdin
}

bk__run() {
  local sub=$1 target=$2 out=$3; shift 3
  local rep="$SS_TMP/gl.json" err="$SS_TMP/gl.err" rc
  local -a cmd
  case $sub in
    staged) cmd=("$BK_BIN" git --staged "$target") ;;
    dir)    cmd=("$BK_BIN" dir "$target") ;;
  esac
  cmd+=(--no-banner --no-color --redact --exit-code 10 --ignore-gitleaks-allow --max-target-megabytes 5 --log-level error
        -c "$BK_CFG" -f json -r "$rep" "$@")
  rm -f "$rep" "$err"; : > "$out"
  ss_run "${cmd[@]}" >/dev/null 2>"$err"; rc=$?
  case $rc in
    0)  return 0 ;;
    10) if ss_json_ok "$rep"; then ss_json_to_tsv "$rep" > "$out"; [ -s "$out" ] && return 10; fi
        ss_log "gitleaks: báo có phát hiện nhưng báo cáo không đọc được"; return 2 ;;
    *)  ss_log "gitleaks: lỗi (mã $rc): $(head -c 400 "$err" | ss_strip_ansi | tr '\n' ' ')"; return 2 ;;
  esac
}

bk_scan_staged() { bk__run staged "$1" "$2"; }
bk_scan_dir()    { bk__run dir "$1" "$2"; }
