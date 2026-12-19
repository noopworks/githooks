# shellcheck shell=bash
# lib/registry.sh — đọc registry của workspace cho hook pre-push và install.sh --check (design 009).
# Được source (bash ≥ 3.2). Không eval, không source nội dung registry: registry là dữ liệu.
#
#   rg_load <đường dẫn tuyệt đối>   → 0 và đặt RG_FLAT; ≠ 0 và đặt RG_ERR
#   rg_get <khóa>                   → in giá trị (khóa phẳng, vd workspace.url, repos.0.branch)
#   norm_url <url> <thư mục gốc>    → in dạng so sánh được (host/path, hoặc file:<đường dẫn tuyệt đối>)
#
# Tập con YAML được đọc: mapping/sequence dạng block thụt bằng dấu cách; scalar thường hoặc trong nháy; flow mapping một
# tầng {a: b}; comment # ngoài nháy. Anchor/alias, block scalar, tab ở phần thụt, scalar nhiều dòng, document thứ hai
# ⇒ lỗi (người gọi coi là PP-POLICY-ERROR).

RG_FLAT=""
RG_ERR=""

# shellcheck disable=SC2016  # chương trình awk, không phải biểu thức shell
# awk: YAML tập con → dòng "khóa<TAB>giá trị". Lỗi ⇒ in "!ERR<TAB><lý do>" và thoát 3. Tương thích mawk và BSD awk.
_rg_awk='
function trim(s) { sub(/^[ ]+/, "", s); sub(/[ ]+$/, "", s); return s }
function unq(s,   c) {
  s = trim(s); c = substr(s, 1, 1)
  if ((c == "\"" || c == "\047") && length(s) >= 2 && substr(s, length(s), 1) == c) return substr(s, 2, length(s) - 2)
  return s
}
function fail(msg) { printf "!ERR\t%s (dòng %d)\n", msg, NR; bad = 1; exit 3 }
function strip_comment(s,   i, c, q, out) {
  q = ""; out = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (q != "") { if (c == q) q = ""; out = out c; continue }
    if (c == "\"" || c == "\047") { q = c; out = out c; continue }
    if (c == "#" && (i == 1 || substr(s, i - 1, 1) == " ")) break
    out = out c
  }
  return out
}
function path(   i, p) { p = ""; for (i = 1; i <= sp; i++) p = p (p == "" ? "" : ".") nm[i]; return p }
function emit(k, v,   p) { p = path(); print (p == "" ? "" : p ".") k "\t" v }
function value(k, v,   c, body, n, i, parts, kv, j, kk, vv) {
  v = trim(v); c = substr(v, 1, 1)
  if (c == "&" || c == "*") fail("anchor/alias không được hỗ trợ")
  if (c == "|" || c == ">") fail("block scalar không được hỗ trợ")
  if (c == "{") {
    if (substr(v, length(v), 1) != "}") fail("flow mapping không đóng")
    body = substr(v, 2, length(v) - 2)
    if (index(body, "{") || index(body, "}")) fail("flow mapping lồng nhau không được hỗ trợ")
    n = split(body, parts, ",")
    for (i = 1; i <= n; i++) {
      kv = trim(parts[i]); if (kv == "") continue
      j = index(kv, ":"); if (j == 0) fail("flow mapping thiếu dấu :")
      kk = unq(substr(kv, 1, j - 1)); vv = unq(substr(kv, j + 1))
      if (vv == "~") vv = "null"
      emit(k "." kk, vv)
    }
    return
  }
  if (c != "\"" && c != "\047" && index(v, ": ")) fail("giá trị không nháy chứa \": \" (YAML không hợp lệ, đặt giá trị trong nháy)")
  v = unq(v); if (v == "~") v = "null"
  emit(k, v)
}
function mapping(ind, s,   j, k, v) {
  if (substr(s, length(s), 1) == ":") { k = substr(s, 1, length(s) - 1); v = "" }
  else { j = index(s, ": "); if (j == 0) fail("dòng ngoài tập con (scalar nhiều dòng?)"); k = substr(s, 1, j - 1); v = substr(s, j + 2) }
  k = unq(k)
  while (sp > 0 && ind_[sp] >= ind) sp--
  if (trim(v) == "") { sp++; ind_[sp] = ind; nm[sp] = k; kind[sp] = "key"; return }
  value(k, v)
}
BEGIN { sp = 0; docs = 0; bad = 0 }
{
  line = $0
  sub(/\r$/, "", line)
  match(line, /^[ \t]*/)
  if (index(substr(line, 1, RLENGTH), "\t")) fail("tab ở phần thụt đầu dòng")
  line = strip_comment(line); sub(/[ ]+$/, "", line)
  if (line ~ /^[ ]*$/) next
  if (line == "---") { docs++; if (docs > 1 || seen) fail("nhiều document"); next }
  if (line == "...") next
  seen = 1
  match(line, /^ */); ind = RLENGTH; s = substr(line, ind + 1)
  if (s == "-" || substr(s, 1, 2) == "- ") {
    while (sp > 0 && ind_[sp] > ind) sp--
    if (sp > 0 && ind_[sp] == ind && kind[sp] == "item") sp--
    p = path(); if (p in cnt) cnt[p]++; else cnt[p] = 0
    sp++; ind_[sp] = ind; nm[sp] = cnt[p]; kind[sp] = "item"
    rest = trim(substr(s, 2))
    if (rest == "") next
    if (rest ~ /^[^ "\047{][^:]*:( |$)/ || rest ~ /^["\047][^"\047]*["\047]:( |$)/) { mapping(ind + 2, rest); next }
    sp--; value(cnt[p], rest); sp++
    next
  }
  mapping(ind, s)
}
'

# rg_parse_text: stdin YAML → RG_FLAT / RG_ERR
rg_parse_text() {
  local out rc
  out=$(awk "$_rg_awk"); rc=$?
  if [ "$rc" -ne 0 ]; then
    RG_ERR=$(printf '%s\n' "$out" | sed -n 's/^!ERR	//p' | head -1)
    [ -n "$RG_ERR" ] || RG_ERR="không đọc được registry (awk rc=$rc)"
    return 1
  fi
  RG_FLAT=$out
  local sv; sv=$(rg_get schema_version)
  if [ "$sv" != 1 ]; then RG_ERR="schema_version '${sv:-<thiếu>}' không được hỗ trợ (cần 1)"; return 1; fi
  return 0
}

# rg_load <path>: ưu tiên bản đã commit (HEAD) nếu file nằm trong một repo git; không thì đọc file.
rg_load() {
  local f=$1 dir base top real rel
  RG_FLAT=""; RG_ERR=""
  dir=$(dirname "$f"); base=$(basename "$f")
  if [ -d "$dir" ]; then
    real="$(cd "$dir" && pwd -P)/$base"
    top=$( (unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR
            cd "$dir" && git rev-parse --show-toplevel 2>/dev/null) ) || top=""
    if [ -n "$top" ]; then
      top=$(cd "$top" && pwd -P); rel=${real#"$top"/}
      if (unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR
          git -C "$top" cat-file -e "HEAD:$rel" 2>/dev/null); then
        (unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_PREFIX GIT_COMMON_DIR
         git -C "$top" show "HEAD:$rel") > "${TMPDIR:-/tmp}/.githooks-rg.$$" 2>/dev/null || {
          RG_ERR="không đọc được HEAD:$rel"; rm -f "${TMPDIR:-/tmp}/.githooks-rg.$$"; return 1; }
        rg_parse_text < "${TMPDIR:-/tmp}/.githooks-rg.$$"; local rc=$?
        rm -f "${TMPDIR:-/tmp}/.githooks-rg.$$"
        return "$rc"
      fi
    fi
  fi
  if [ ! -r "$f" ] || [ -d "$f" ]; then RG_ERR="không đọc được registry: $f"; return 1; fi
  rg_parse_text < "$f"
}

rg_get() { printf '%s\n' "$RG_FLAT" | RG_K="$1" awk -F'\t' '$1 == ENVIRON["RG_K"] { print $2; exit }'; }

# rg_keys <regex ERE trên khóa> → in các khóa khớp
rg_keys() { printf '%s\n' "$RG_FLAT" | RG_RE="$1" awk -F'\t' '$1 ~ ENVIRON["RG_RE"] { print $1 }'; }

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# redact_url: bỏ userinfo khỏi URL trước khi in.
redact_url() { printf '%s' "$1" | sed -E 's#^([A-Za-z][A-Za-z0-9+.-]*://)[^/@]*@#\1#'; }

# norm_url <url> <thư mục gốc cho đường dẫn tương đối>
norm_url() {
  local u=$1 base=$2 rest host p port alias a
  case $u in
    file://*) u=${u#file://} ;;
  esac
  if printf '%s' "$u" | grep -Eq '^[A-Za-z][A-Za-z0-9+.-]*://'; then
    rest=${u#*://}
    host=${rest%%/*}; p=${rest#"$host"}
    host=${host##*@}
    case $host in
      *:*) port=${host##*:}; host=${host%:*}
           case $port in 22|80|443|9418|'') ;; *) host="$host:$port" ;; esac ;;
    esac
  elif printf '%s' "$u" | grep -Eq '^([^/@:]+@)?[^/:]+:'; then
    rest=$u
    case $rest in *@*) rest=${rest#*@} ;; esac
    host=${rest%%:*}; p=${rest#*:}
  else
    case $u in /*) p=$u ;; *) p="$base/$u" ;; esac
    if [ -d "$p" ]; then p=$(cd "$p" && pwd -P)
    elif [ -d "$(dirname "$p")" ]; then p="$(cd "$(dirname "$p")" && pwd -P)/$(basename "$p")"; fi
    p=${p%/}
    printf 'file:%s' "$p"; return 0
  fi
  host=$(lower "$host")
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    alias=$(lower "${a%%=*}")
    [ "$alias" = "$host" ] && host=$(lower "${a#*=}")
  done <<EOF
$(git config --get-all githooks.hostAlias 2>/dev/null)
EOF
  p=$(lower "$p")
  p=${p#/}; p=${p%/}; p=${p%.git}; p=${p%/}
  printf '%s/%s' "$host" "$p"
}
