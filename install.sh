#!/usr/bin/env bash
# install.sh — áp hook của repo này cho MỌI repo dưới một workspace, qua includeIf trong cấu hình git toàn cục.
#
#   ./install.sh [--workspace DIR] [--registry PATH] [--unset-local] [--dry-run]
#   ./install.sh --check     [--workspace DIR]
#   ./install.sh --uninstall [--workspace DIR] [--dry-run]
#
# DIR mặc định = thư mục cha của clone này (clone đặt ở <workspace>/.githooks).
# PATH: registry cho hook pre-push, tương đối thì tính từ DIR; '' gỡ; bỏ cờ thì giữ giá trị đã ghi (design 009).
# Cách làm: ghi local/gitconfig (gitignored) đặt core.hooksPath TUYỆT ĐỐI tới clone này, rồi thêm vào ~/.gitconfig:
#   [includeIf "gitdir:<DIR>/"]
#       path = <clone>/local/gitconfig
# Mọi repo có thư mục .git nằm dưới DIR tự nhận hook (clone lại không mất; worktree đặt ngoài DIR vẫn nhận vì
# gitdir của worktree nằm trong repo chính).
# core.hooksPath đặt riêng trong repo (scope local/worktree) THẮNG cấu hình này: --check liệt kê, --unset-local gỡ.
# Mã thoát: 0 OK | 1 có vấn đề (--check) hoặc lỗi | 2 dùng sai.
set -euo pipefail

HOOKS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
INC="$HOOKS/local/gitconfig"
TAB=$'\t'

usage() { sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit "${2:-1}"; }

ws=""; action=install; unset_local=0; dry=0; reg_set=0; reg=""
while [ $# -gt 0 ]; do
  case $1 in
    --workspace) ws=${2:?--workspace cần đường dẫn}; shift ;;
    --registry) [ $# -ge 2 ] || die "--registry cần đường dẫn ('' để gỡ)" 2; reg_set=1; reg=$2; shift ;;
    --check) action=check ;;
    --uninstall) action=uninstall ;;
    --unset-local) unset_local=1 ;;
    --dry-run) dry=1 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'install.sh: tuỳ chọn không hợp lệ: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

[ -n "$ws" ] || ws=$(dirname "$HOOKS")
[ -d "$ws" ] || die "không có thư mục workspace: $ws" 2
ws=$(cd "$ws" && pwd -P)
[ "$ws" != / ] || die "từ chối áp cho cả hệ thống tệp (/)" 2
KEY="includeIf.gitdir:$ws/.path"

run() {   # in lệnh khi --dry-run, ngược lại chạy
  if [ "$dry" = 1 ]; then printf '[dry-run]'; printf ' %q' "$@"; printf '\n'; else "$@"; fi
}

has_include() { git config --global --get-all "$KEY" 2>/dev/null | grep -qxF "$INC"; }

# Liệt kê repo dưới workspace (thư mục .git hoặc file .git của worktree/submodule), tối đa 4 tầng.
list_repos() {
  find "$ws" -maxdepth 4 \( -name node_modules -o -name .git \) -prune -name .git -print 2>/dev/null | while IFS= read -r g; do
    dirname "$g"
  done
}

# In "scope<TAB>giá trị" của core.hooksPath đang có hiệu lực trong repo.
effective() { git -C "$1" config --show-scope --get core.hooksPath 2>/dev/null || true; }

# Kiểm các repo có core.hooksPath riêng; gỡ nếu --unset-local. Trả về số repo còn bị ghi đè.
scan_overrides() {
  local r eff scope val left=0
  while IFS= read -r r; do
    eff=$(effective "$r"); [ -n "$eff" ] || continue
    scope=${eff%%"$TAB"*}; val=${eff#*"$TAB"}
    case $scope in
      local|worktree)
        if [ "$unset_local" = 1 ]; then
          run git -C "$r" config "--$scope" --unset core.hooksPath
          printf '  gỡ core.hooksPath (%s) ở %s (trước: %s)\n' "$scope" "$r" "$val"
        else
          printf '  ⚠ %s: core.hooksPath đặt riêng (%s) = %s → thắng cấu hình workspace; chạy lại với --unset-local\n' "$r" "$scope" "$val"
          left=$((left + 1))
        fi ;;
    esac
  done < <(list_repos)
  return "$left"
}

check_exec() {
  local f bad=0
  for f in "$HOOKS/pre-commit" "$HOOKS/commit-msg" "$HOOKS/pre-push" "$HOOKS/secret-scan/scan.sh" "$HOOKS/secret-scan/lib/build-go.sh"; do
    [ -x "$f" ] || { printf '  ⚠ %s không có quyền thực thi (core.filemode=false?) — git sẽ bỏ qua hook\n' "$f"; bad=1; }
  done
  return "$bad"
}

# Registry của pre-push (nếu đã cấu hình) phải đọc được đúng như hook đọc.
check_registry() {
  local r; r=$(git config -f "$INC" --get githooks.registry 2>/dev/null || true)
  [ -n "$r" ] || return 0
  # shellcheck source=lib/registry.sh
  . "$HOOKS/lib/registry.sh"
  if rg_load "$r"; then printf '✓ registry %s\n' "$r"; return 0; fi
  printf '✗ registry %s: %s (pre-push sẽ chặn mọi push với PP-POLICY-ERROR)\n' "$r" "$RG_ERR"; return 1
}

case $action in
  install)
    command -v git >/dev/null 2>&1 || die "thiếu git"
    printf 'githooks: áp %s cho mọi repo dưới %s/\n' "$HOOKS" "$ws"
    run mkdir -p "$HOOKS/local"
    run git config -f "$INC" core.hooksPath "$HOOKS"
    run git config -f "$INC" githooks.workspace "$ws"
    if [ "$reg_set" = 1 ]; then
      if [ -z "$reg" ]; then
        [ "$dry" = 1 ] || git config -f "$INC" --unset githooks.registry 2>/dev/null || true
        printf '  gỡ githooks.registry\n'
      else
        case $reg in /*) ;; *) reg="$ws/$reg" ;; esac
        run git config -f "$INC" githooks.registry "$reg"
        printf '  githooks.registry = %s\n' "$reg"
      fi
    fi
    if has_include; then
      printf '  includeIf đã có trong cấu hình git toàn cục — bỏ qua\n'
    else
      run git config --global --add "$KEY" "$INC"
      printf '  thêm [includeIf "gitdir:%s/"] path = %s\n' "$ws" "$INC"
    fi
    check_exec || true
    left=0; scan_overrides || left=$?
    if [ "$dry" = 0 ] && git -C "$ws" rev-parse --git-dir >/dev/null 2>&1; then
      eff=$(effective "$ws")
      if [ "${eff#*"$TAB"}" = "$HOOKS" ]; then printf '  ✓ %s dùng hook này\n' "$ws"
      else printf '  ⚠ %s đang dùng core.hooksPath = %s\n' "$ws" "${eff:-<trống>}"; fi
    fi
    [ "$left" -eq 0 ] || printf 'Còn %d repo ghi đè core.hooksPath (xem ⚠ ở trên).\n' "$left"
    ;;
  check)
    problems=0
    if has_include && [ -f "$INC" ] && [ "$(git config -f "$INC" --get core.hooksPath)" = "$HOOKS" ]; then
      printf '✓ includeIf gitdir:%s/ → %s\n' "$ws" "$INC"
    else
      printf '✗ chưa áp cho %s/ (chạy ./install.sh)\n' "$ws"; problems=1
    fi
    check_exec || problems=1
    check_registry || problems=1
    scan_overrides || problems=1
    exit "$problems"
    ;;
  uninstall)
    if has_include; then
      run git config --global --fixed-value --unset-all "$KEY" "$INC"
      printf 'githooks: gỡ includeIf gitdir:%s/\n' "$ws"
    else
      printf 'githooks: không có includeIf cho %s/ — không làm gì\n' "$ws"
    fi
    ;;
esac
