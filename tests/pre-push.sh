# tests/pre-push.sh — mục 6 của tests/run.sh: hook pre-push (design 009, ma trận test §f).
# Được source từ tests/run.sh: dùng chung $ROOT (bản sao của repo), $T, cấu hình git tạm, ok/bad.
# Remote là repo bare trong $T. Ca về URL gọi thẳng hook vì git không gọi hook khi URL không kết nối được.
# Không push bằng --no-verify ở đâu cả: remote được dựng sẵn bằng `git clone --bare`.
# shellcheck disable=SC2015  # ok/bad luôn trả 0 nên `A && ok || bad` an toàn

echo "6. pre-push"

HOOK="$ROOT/pre-push"
W="$T/ws6"
R="$T/remotes6"
mkdir -p "$W" "$R"
Z40=0000000000000000000000000000000000000000
Z64=$Z40$(printf '%024d' 0)
n6=0

# --- hỗ trợ ---------------------------------------------------------------------------------------------------------

# Repo gốc của workspace (chứa registry), origin = $R/ws.git.
git init -q "$W"
git -C "$W" commit -q --allow-empty -m "chore: gốc"
git clone -q --bare "$W" "$R/ws.git"
git -C "$W" remote add origin "$R/ws.git"
printf '/services/\n/registry-*.yaml\n' > "$W/.gitignore"
git -C "$W" add .gitignore && git -C "$W" commit -q -m "chore: ignore"

# write_registry <nội dung entry repos (đã thụt)> — ghi và commit $W/meta/registry.yaml.
write_registry() {
  mkdir -p "$W/meta"
  {
    printf '# registry thử — có comment như registry thật\n'
    printf 'schema_version: 1\n\n'
    printf 'workspace:\n  id: ws\n  type: organization\n  url: %s   # repo gốc\n\n' "$R/ws.git"
    printf 'repos:\n'
    printf '%s\n' "$1"
  } > "$W/meta/registry.yaml"
  git -C "$W" add meta/registry.yaml
  git -C "$W" commit -q -m "chore: registry" >/dev/null 2>&1 || true
}

# mkrepo6 <tên> → in đường dẫn repo dưới $W/services, origin = $R/<tên>.git đã có main, develop, v0.1.0.
mkrepo6() {
  local name=$1 d="$W/services/$1"
  git init -q "$d"
  git -C "$d" commit -q --allow-empty -m "chore: A"
  git -C "$d" tag v0.1.0
  git -C "$d" branch develop
  git -C "$d" branch integ
  git -C "$d" branch master
  git -C "$d" branch release/1.0
  git -C "$d" branch releases/1.0
  git -C "$d" branch main-x
  git -C "$d" branch hotfix/1
  git -C "$d" branch feat/x
  git clone -q --bare "$d" "$R/$name.git"
  git -C "$d" remote add origin "$R/$name.git"
  git -C "$d" fetch -q origin
  git -C "$d" commit -q --allow-empty -m "chore: B"
  printf '%s\n' "$d"
}

# newrepo → đặt REPO, BARE (không gọi trong $(…) để giữ biến đếm ở shell hiện tại).
newrepo() { n6=$((n6 + 1)); REPO=$(mkrepo6 "s$n6"); BARE="$R/s$n6.git"; }

remote_sha() { git -C "$1" rev-parse -q --verify "$2" 2>/dev/null || echo none; }

# expect_block <mã> <mô tả> <repo> <bare> <ref cần không đổi> -- <lệnh…>
expect_block() {
  local code=$1 desc=$2 repo=$3 bare=$4 ref=$5; shift 6
  local before after out rc
  before=$(remote_sha "$bare" "$ref")
  out=$(cd "$repo" && "$@" 2>&1); rc=$?
  after=$(remote_sha "$bare" "$ref")
  if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "pre-push: $code " && [ "$before" = "$after" ]; then
    ok "$desc"
  else
    bad "$desc (rc=$rc, $ref: $before → $after)" "$out"
  fi
}

# expect_allow <mô tả> <repo> -- <lệnh…>
expect_allow() {
  local desc=$1 repo=$2; shift 3
  local out rc
  out=$(cd "$repo" && "$@" 2>&1); rc=$?
  if [ "$rc" -eq 0 ]; then ok "$desc"; else bad "$desc (rc=$rc)" "$out"; fi
}

# hook_direct <repo> <remote> <url> <dòng stdin> → in output, trả mã thoát của hook
hook_direct() {
  local repo=$1 name=$2 url=$3 line=$4
  if [ ! -x "$HOOK" ]; then echo "không có $HOOK"; return 127; fi
  (cd "$repo" && printf '%s\n' "$line" | "$HOOK" "$name" "$url" 2>&1)
}

# expect_direct_block <mã> <mô tả> <repo> <remote> <url> <dòng stdin>
expect_direct_block() {
  local code=$1 desc=$2 out rc
  out=$(hook_direct "$3" "$4" "$5" "$6"); rc=$?
  if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "pre-push: $code "; then ok "$desc"; else bad "$desc (rc=$rc)" "$out"; fi
}

# expect_direct_allow <mô tả> <repo> <remote> <url> <dòng stdin>
expect_direct_allow() {
  local desc=$1 out rc
  out=$(hook_direct "$2" "$3" "$4" "$5"); rc=$?
  if [ "$rc" -eq 0 ]; then ok "$desc"; else bad "$desc (rc=$rc)" "$out"; fi
}

newref() { printf 'refs/heads/feat/new %s refs/heads/feat/new %s' "$(git -C "$1" rev-parse HEAD)" "$Z40"; }

install6() { "$ROOT/install.sh" --workspace "$W" "$@" >/dev/null 2>&1; }
INC6="$ROOT/local/gitconfig"

# --- 6a. không có registry: luật mặc định -------------------------------------------------------------------------
install6 --registry ''
newrepo; r=$REPO; b=$BARE

expect_allow "INV-09 push nhánh tính năng mới" "$r" -- git push -q origin HEAD:refs/heads/feat/a
expect_block PP-PROTECTED-UPDATE "INV-05 chặn cập nhật main" "$r" "$b" main -- git push -q origin HEAD:main
expect_block PP-PROTECTED-UPDATE "INV-05 chặn force-push main" "$r" "$b" main -- git push -q -f origin HEAD:main
expect_block PP-PROTECTED-UPDATE "INV-04 chặn master" "$r" "$b" master -- git push -q origin HEAD:master
expect_block PP-PROTECTED-UPDATE "INV-04 chặn release/1.0" "$r" "$b" release/1.0 -- git push -q origin HEAD:release/1.0
expect_allow "INV-04 cho releases/1.0 (ngoài glob)" "$r" -- git push -q origin HEAD:releases/1.0
expect_allow "INV-04 cho main-x (ngoài glob)" "$r" -- git push -q origin HEAD:main-x
expect_allow "INV-04 không registry: develop không được bảo vệ" "$r" -- git push -q origin HEAD:develop
expect_block PP-PROTECTED-DELETE "INV-06 chặn xoá main" "$r" "$b" main -- git push -q origin :main
expect_allow "INV-09 cho xoá nhánh tính năng" "$r" -- git push -q origin --delete feat/x
[ "$(remote_sha "$b" feat/x)" = none ] && ok "INV-09 remote mất feat/x" || bad "INV-09 remote còn feat/x"
expect_allow "INV-08 cho tạo tag mới" "$r" -- sh -c 'git tag v0.2.0 && git push -q origin v0.2.0'
expect_block PP-TAG-REWRITE "INV-08 chặn dời tag" "$r" "$b" v0.1.0 -- git push -q -f origin HEAD:refs/tags/v0.1.0
expect_block PP-TAG-REWRITE "INV-08 chặn xoá tag" "$r" "$b" v0.1.0 -- git push -q origin :refs/tags/v0.1.0
expect_allow "INV-08 cho --tags khi chỉ có tag mới" "$r" -- sh -c 'git tag v0.3.0 && git push -q origin --tags'
expect_block PP-PROTECTED-UPDATE "INV-13 một ref bị chặn thì huỷ cả lần push" "$r" "$b" main -- git push -q origin HEAD:main HEAD:refs/heads/feat/y
[ "$(remote_sha "$b" feat/y)" = none ] && ok "INV-13 ref hợp lệ cùng lần push không lên remote" || bad "INV-13 feat/y đã lên remote"

git -C "$r" config githooks.protectedBranch 'hotfix/*'
expect_block PP-PROTECTED-UPDATE "INV-04 githooks.protectedBranch" "$r" "$b" hotfix/1 -- git push -q origin HEAD:hotfix/1
git -C "$r" config --unset githooks.protectedBranch

expect_block PP-PROTECTED-UPDATE "NFR-02 GITHOOKS_PREPUSH=0 không tắt được" "$r" "$b" main -- env GITHOOKS_PREPUSH=0 git push -q origin HEAD:main
out=$(cd "$r" && git push -q origin HEAD:main 2>&1)
printf '%s\n' "$out" | grep -qE '^pre-push: PP-PROTECTED-UPDATE refs/heads/main — .+\. .+' \
  && ok "NFR-03 định dạng thông báo" || bad "NFR-03 định dạng thông báo" "$out"

# Tạo main ở remote trống (bootstrap).
r0="$W/services/empty"; git init -q "$r0"; git -C "$r0" commit -q --allow-empty -m "chore: A"
git init -q --bare "$R/empty.git"; git -C "$r0" remote add origin "$R/empty.git"
expect_allow "INV-07 cho tạo main ở remote trống" "$r0" -- git push -q origin HEAD:main
[ "$(remote_sha "$R/empty.git" main)" != none ] && ok "INV-07 remote có main" || bad "INV-07 remote không có main"

# Xoá hàng loạt bằng --prune (local không có master). Không dùng --mirror: git không đưa các xoá của --mirror vào stdin
# của pre-push (giới hạn đã ghi ở README §Giới hạn; owner duyệt đổi ca này 2026-12-19, design 009 0.1.2).
newrepo; rmir=$REPO; bm=$BARE
git -C "$rmir" branch -D master >/dev/null
expect_block PP-PROTECTED-DELETE "INV-06 chặn xoá master qua --prune" "$rmir" "$bm" master -- git push -q --prune origin 'refs/heads/*:refs/heads/*'

# Đích khác origin.
newrepo; ru=$REPO; bu=$BARE
git init -q --bare "$R/up.git"; git -C "$ru" remote add upstream "$R/up.git"
expect_block PP-TARGET-NOT-ORIGIN "INV-01 chặn push vào remote khác" "$ru" "$R/up.git" feat/x -- git push -q upstream HEAD:refs/heads/feat/x
expect_block PP-TARGET-NOT-ORIGIN "INV-01 chặn tag vào remote khác" "$ru" "$R/up.git" v0.1.0 -- git push -q upstream v0.1.0
expect_block PP-TARGET-NOT-ORIGIN "INV-01 chặn qua remote.pushDefault" "$ru" "$R/up.git" feat/pd -- sh -c 'git switch -q -c feat/pd && git -c remote.pushDefault=upstream push -q'
expect_allow "INV-01 cho push bằng URL đúng origin" "$ru" -- git push -q "$bu" HEAD:refs/heads/feat/byurl
expect_block PP-TARGET-NOT-ORIGIN "INV-01 chặn push bằng URL khác" "$ru" "$R/up.git" feat/byurl -- git push -q "$R/up.git" HEAD:refs/heads/feat/byurl
git init -q --bare "$R/up2.git"
git -C "$ru" remote add up2 "xx:/o/r"
git -C "$ru" config "url.$R/up2.git.pushInsteadOf" "xx:/o/r"
expect_block PP-TARGET-NOT-ORIGIN "INV-01 chặn đích đổi qua pushInsteadOf" "$ru" "$R/up2.git" feat/x -- git push -q up2 HEAD:refs/heads/feat/x
newrepo; rp=$REPO
git -C "$rp" config remote.origin.pushurl "$R/up.git"
expect_allow "INV-01 pushurl của origin, không registry: cho" "$rp" -- git push -q origin HEAD:refs/heads/feat/pu
git -C "$r0" remote remove origin
expect_direct_block PP-TARGET-NOT-ORIGIN "INV-01 repo không có origin" "$r0" x "$R/up.git" "$(newref "$r0")"

# Chuẩn hoá URL (INV-10) và credential (NFR-04): gọi thẳng hook.
newrepo; rn=$REPO
git -C "$rn" remote set-url origin "https://h.example/o/r"
ui="user:$(printf "p%s" w)"   # userinfo giả, ghép lúc chạy để bộ quét secret không coi là credential thật
for u in "https://$ui@H.EXAMPLE/O/r.git/" "git@h.example:o/r" "ssh://git@h.example:22/o/r.git"; do
  expect_direct_allow "INV-10 $u ≡ origin" "$rn" origin "$u" "$(newref "$rn")"
done
git -C "$rn" config githooks.hostAlias "h-work=h.example"
expect_direct_allow "INV-10 host alias SSH qua githooks.hostAlias" "$rn" origin "git@h-work:o/r" "$(newref "$rn")"
mkdir -p "$W/services/b.git"
git -C "$rn" remote set-url origin "$W/services/b.git"
expect_direct_allow "INV-10 đường dẫn tương đối ../b.git ≡ đường dẫn tuyệt đối" "$rn" origin "../b.git" "$(newref "$rn")"
tok=$(printf 'Tk%s%s' "$RANDOM" "$RANDOM")
out=$(hook_direct "$rn" x "https://u$(printf ":")$tok@h.example/o/r" "$(newref "$rn")"); rc=$?
if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q 'pre-push: PP-TARGET-NOT-ORIGIN ' && ! printf '%s\n' "$out" | grep -q "$tok"; then
  ok "NFR-04 không in credential"
else
  bad "NFR-04 không in credential (rc=$rc)" "$out"
fi
expect_direct_block PP-PROTECTED-DELETE "INV-12 oid SHA-256 toàn 0 là xoá" "$rn" origin "$W/services/b.git" \
  "(delete) $Z64 refs/heads/main $(git -C "$rn" rev-parse HEAD)"

# --- 6b. có registry ------------------------------------------------------------------------------------------------
n6=$((n6 + 1)); ne=$n6; re=$(mkrepo6 "s$ne"); be="$R/s$ne.git"
n6=$((n6 + 1)); nm=$n6; rmm=$(mkrepo6 "s$nm")
n6=$((n6 + 1)); nn=$n6; rnul=$(mkrepo6 "s$nn")
n6=$((n6 + 1)); np=$n6; rpl=$(mkrepo6 "s$np")
n6=$((n6 + 1)); nq=$n6; rpu=$(mkrepo6 "s$nq")
ENTRIES="  - name: s$ne
    url: $be
    path: services/s$ne   # entry chính
    branch: develop
    uses: {b: integ}
  - name: s$nm
    url: $R/khac.git
    path: services/s$nm
    branch: main
  - name: s$nn
    url: null
    path: services/s$nn
  - name: s$np
    url: '$R/s$np.git'
    path: services/s$np
    remotes:
      up: {url: \"$R/s$np.git\", push: false}
  - name: s$nq
    url: $R/s$nq.git
    path: services/s$nq"
write_registry "$ENTRIES"
install6 --registry meta/registry.yaml

[ "$(git config -f "$INC6" --get githooks.registry)" = "$W/meta/registry.yaml" ] \
  && ok "install --registry ghi đường dẫn tuyệt đối" || bad "install --registry: '$(git config -f "$INC6" --get githooks.registry)'"
[ "$(git config -f "$INC6" --get githooks.workspace)" = "$W" ] \
  && ok "install ghi githooks.workspace" || bad "install không ghi githooks.workspace"
install6
[ "$(git config -f "$INC6" --get githooks.registry)" = "$W/meta/registry.yaml" ] \
  && ok "install chạy lại không cờ giữ githooks.registry" || bad "install chạy lại làm mất githooks.registry"

expect_block PP-PROTECTED-UPDATE "INV-04 nhánh đích của entry (develop)" "$re" "$be" develop -- git push -q origin HEAD:develop
expect_block PP-PROTECTED-UPDATE "INV-04 nhánh trong uses (integ)" "$re" "$be" integ -- git push -q origin HEAD:integ
expect_allow "INV-04 nhánh tính năng vẫn cho khi có registry" "$re" -- git push -q origin HEAD:refs/heads/feat/r
expect_block PP-ORIGIN-MISMATCH "INV-03 origin lệch registry" "$rmm" "$R/s$nm.git" feat/x -- git push -q origin HEAD:refs/heads/feat/x
expect_direct_block PP-ORIGIN-MISMATCH "INV-03 entry url: null" "$rnul" origin "$R/s$nn.git" "$(newref "$rnul")"
expect_direct_block PP-REMOTE-PULL-ONLY "INV-02 pull-only theo URL" "$rpl" origin "$R/s$np.git" "$(newref "$rpl")"
git -C "$rpu" config remote.origin.pushurl "$R/up.git"
expect_block PP-ORIGIN-MISMATCH "INV-01/03 pushurl của origin lệch registry" "$rpu" "$R/up.git" feat/pu2 -- git push -q origin HEAD:refs/heads/feat/pu2

wt="$T/outside-wt6"
git -C "$re" worktree add -q --detach "$wt"
git -C "$wt" commit -q --allow-empty -m "chore: từ worktree"
expect_block PP-PROTECTED-UPDATE "INV-11 worktree ngoài workspace khớp đúng entry" "$wt" "$be" develop -- git push -q origin HEAD:develop

git -C "$W" remote set-url origin "$R/up.git"
expect_block PP-ORIGIN-MISMATCH "INV-11 gốc workspace khớp workspace.url" "$W" "$R/up.git" feat/root -- git push -q origin HEAD:refs/heads/feat/root
git -C "$W" remote set-url origin "$R/ws.git"

# Bản đã commit thắng working tree sửa dở.
printf 'x: &a 1\n' >> "$W/meta/registry.yaml"
expect_allow "NFR-01 đọc registry bản đã commit, bỏ qua sửa dở" "$re" -- git push -q origin HEAD:refs/heads/feat/wt
git -C "$W" checkout -q -- meta/registry.yaml

# Cấu hình hỏng → PP-POLICY-ERROR.
policy_case() {   # <mô tả> <nội dung registry>
  printf '%s' "$2" > "$W/registry-bad.yaml"
  git -C "$re" config githooks.registry "$W/registry-bad.yaml"
  expect_block PP-POLICY-ERROR "ERR-PP-POLICY-ERROR $1" "$re" "$be" feat/x -- git push -q origin HEAD:refs/heads/feat/x
  git -C "$re" config --unset githooks.registry
}
git -C "$re" config githooks.registry "$W/khong-co.yaml"
expect_block PP-POLICY-ERROR "ERR-PP-POLICY-ERROR registry không tồn tại" "$re" "$be" feat/x -- git push -q origin HEAD:refs/heads/feat/x
git -C "$re" config --unset githooks.registry
policy_case "schema_version 2" "$(printf 'schema_version: 2\nrepos: []\n')"
policy_case "có anchor" "$(printf 'schema_version: 1\nworkspace:\n  url: &u %s\nrepos: []\n' "$R/ws.git")"
policy_case "thụt bằng tab" "$(printf 'schema_version: 1\nworkspace:\n\turl: %s\n' "$R/ws.git")"
policy_case "giá trị không nháy chứa ': '" "$(printf 'schema_version: 1\nworkspace:\n  url: %s\ncategories:\n  org: a (b: c)\n' "$R/ws.git")"
printf 'schema_version: 1\nworkspace:\n  url: %s\ncategories:\n  org: "a (b: c)"\n' "$R/ws.git" > "$W/registry-bad.yaml"
git -C "$re" config githooks.registry "$W/registry-bad.yaml"
expect_allow "giá trị trong nháy chứa ': ' vẫn hợp lệ" "$re" -- git push -q origin HEAD:refs/heads/feat/quoted
git -C "$re" config --unset githooks.registry
saved_ws=$(git config -f "$INC6" --get githooks.workspace)
git config -f "$INC6" --unset githooks.workspace
expect_block PP-POLICY-ERROR "ERR-PP-POLICY-ERROR thiếu githooks.workspace" "$re" "$be" feat/x -- git push -q origin HEAD:refs/heads/feat/x
git config -f "$INC6" githooks.workspace "$saved_ws"

# install.sh --check và --registry ''.
git config -f "$INC6" githooks.registry "$W/khong-co.yaml"
out=$("$ROOT/install.sh" --check --workspace "$W" 2>&1) && bad "--check không báo registry không đọc được" "$out" || ok "--check báo registry không đọc được"
git config -f "$INC6" githooks.registry "$W/meta/registry.yaml"
install6 --registry ''
[ -z "$(git config -f "$INC6" --get githooks.registry)" ] && ok "install --registry '' xoá githooks.registry" || bad "--registry '' không xoá"
chmod -x "$HOOK" 2>/dev/null
out=$("$ROOT/install.sh" --check --workspace "$W" 2>&1); rc=$?
[ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q 'pre-push' && ok "check_exec gồm pre-push" || bad "check_exec không báo pre-push (rc=$rc)" "$out"
chmod +x "$HOOK" 2>/dev/null

"$ROOT/install.sh" --uninstall --workspace "$W" >/dev/null 2>&1
