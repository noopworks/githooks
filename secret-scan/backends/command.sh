#!/usr/bin/env bash
# Backend: `command` — scanner BẤT KỲ (đã cài sẵn), cấu hình trong scan.conf:
#   command_staged=...   command_dir=... ({path} = thư mục cần quét)   command_findings_exit=1
# Không chuẩn hoá đầu ra: in nguyên văn (cắt 30 dòng). Lệnh chạy qua `bash -c` với môi trường sạch
# và (nếu có) không mạng — nhưng lệnh do BẠN cấu hình trong file commit, nên coi như mã tin cậy.
# Với scanner cần mạng/xác thực, hãy tự chịu trách nhiệm: backend này KHÔNG xác minh binary.

bk_name=command

bk_provision() {
  local cmd; cmd=$(ss_kv_get "$SS_CONF" command_staged)
  [ -n "$cmd" ] || { ss_log "backend 'command': thiếu command_staged trong scan.conf"; return 3; }
  local exe=${cmd%% *}
  command -v "$exe" >/dev/null 2>&1 || { ss_log "backend 'command': không tìm thấy '$exe' trong PATH"; return 3; }
}

bk_canary_expect() { :; }
# Canary chỉ có nghĩa nếu scanner của bạn nhận ra secret giả chuẩn (token dạng GitHub PAT + header Basic). Mặc định BỎ QUA; đặt command_canary=1 để bật.
bk_canary_skip() { [ "$(ss_kv_get "$SS_CONF" command_canary 0)" != 1 ]; }
bk_fingerprint() { { cat "$SS_CONF" "${BASH_SOURCE[0]}"; command -v "$(ss_kv_get "$SS_CONF" command_staged | cut -d' ' -f1)"; } | ss_sha256_stdin; }

bk__exec() {   # bk__exec CMDLINE OUT
  local cmdline=$1 out=$2 rc fx
  fx=$(ss_kv_get "$SS_CONF" command_findings_exit 1)
  : > "$out"
  ss_run bash -c "$cmdline" > "$SS_TMP/cmd.out" 2>&1; rc=$?
  if [ "$rc" -eq 0 ]; then return 0; fi
  if [ "$rc" -eq "$fx" ]; then printf 'command\t(đầu ra scanner ở trên)\t-\n' > "$out"; head -n 30 "$SS_TMP/cmd.out" >&2; return 10; fi
  ss_log "command: lỗi (mã $rc): $(head -c 400 "$SS_TMP/cmd.out" | ss_strip_ansi | tr '\n' ' ')"; return 2
}

bk_scan_staged() {
  local cmd; cmd=$(ss_kv_get "$SS_CONF" command_staged)
  ( cd "$1" && bk__exec "$cmd" "$2" )
}

bk_scan_dir() {
  local cmd; cmd=$(ss_kv_get "$SS_CONF" command_dir)
  [ -n "$cmd" ] || { ss_log "command: thiếu command_dir (cần cho canary)"; return 2; }
  bk__exec "${cmd//\{path\}/$1}" "$2"
}
