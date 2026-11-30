#!/usr/bin/env bash
# ============================================================================
# run-install-check.sh — lib/install_check.sh 与 customize.sh 的本地回归测试
# ----------------------------------------------------------------------------
# 本机测试的基础设施（都不依赖真机）：
#   · LHDC_ETC_ROOTS / LHDC_HAL_DIRS 覆盖成临时目录里的假 vendor 树
#   · 在 PATH 前插入 getprop / ui_print / abort 三个 shell 脚本垫片，
#     模拟 root 管理器提供的同名函数
#
# 用法: bash tests/run-install-check.sh
# ============================================================================
set -uo pipefail

HERE=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd -- "$HERE/.." && pwd)
FIX="$HERE/fixtures"

PASS=0
FAIL=0
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/lhdc-test.XXXXXX")
trap 'rm -rf "$TMPROOT"' EXIT

ok()   { PASS=$((PASS + 1)); printf '  \033[32m[OK]\033[0m %s\n' "$1"; }
bad()  { FAIL=$((FAIL + 1)); printf '  \033[31m[XX]\033[0m %s\n' "$1"; [ $# -gt 1 ] && printf '       %s\n' "$2"; }

# ---------------------------------------------------------------- 假设备环境
# 搭一个假的 vendor 树：
#   $1 = 场景目录
#   $2 = 策略 XML 来源文件（空串 = 不建策略文件）
#   $3 = 1 建 HAL 文件 / 0 不建
make_env() {
    local d=$1 policy=$2 withhal=$3
    mkdir -p "$d/vendor/etc/audio/sku_test" "$d/vendor/lib64/hw" "$d/bin" "$d/props"
    if [ -n "$policy" ]; then
        cp "$policy" "$d/vendor/etc/audio/sku_test/audio_policy_configuration.xml"
    fi
    [ "$withhal" = 1 ] && : > "$d/vendor/lib64/hw/audio.bluetooth.default.so"

    # getprop 垫片：从 $d/props 里按 key=value 查
    cat > "$d/bin/getprop" <<'SH'
#!/bin/sh
f="${LHDC_TEST_PROPS:?}"
[ -f "$f" ] || exit 0
v=$(grep -m1 "^$1=" "$f" 2>/dev/null | cut -d= -f2-)
[ -n "$v" ] && printf '%s\n' "$v"
exit 0
SH
    # root 管理器提供的 ui_print / abort
    cat > "$d/bin/ui_print" <<'SH'
#!/bin/sh
printf '%s\n' "$*"
SH
    cat > "$d/bin/abort" <<'SH'
#!/bin/sh
printf 'ABORT: %s\n' "$*" >&2
exit 42
SH
    chmod 755 "$d/bin/getprop" "$d/bin/ui_print" "$d/bin/abort"
}

# setprop 一份属性表
set_props() {
    local d=$1 sdk=$2
    cat > "$d/props/p" <<EOF
ro.build.version.sdk=$sdk
ro.product.device=testdev
ro.product.model=Test Device
ro.vendor.build.fingerprint=vendor/testdev/testdev:17/TQ1A/eng:user/release-keys
ro.bluetooth.a2dp_offload.supported=true
persist.bluetooth.a2dp_offload.disabled=false
ro.boot.product.vendor.sku=test
ro.board.platform=testplat
ro.hardware=testplat
ro.soc.model=testplat
EOF
}

# ---------------------------------------------------------------- 单测：检查函数
# 用法: run_check <场景目录> [额外 KEY=VAL ...]；输出检查输出，返回 lc_install_check 的码
run_check() {
    local d=$1; shift
    (
        export MODDIR="$REPO"
        export LHDC_TEST_PROPS="$d/props/p"
        export PATH="$d/bin:$PATH"
        export LHDC_ETC_ROOTS="$d/vendor/etc/audio"
        export LHDC_ETC_TOPDIRS="$d/vendor/etc/audio $d/vendor/etc"
        export LHDC_HAL_DIRS="$d/vendor/lib64/hw"
        export DRY_RUN=1
        for kv in "$@"; do export "$kv"; done
        # shellcheck disable=SC1091
        . "$REPO/lib/common.sh"
        # shellcheck disable=SC1091
        . "$REPO/lib/install_check.sh"
        lc_install_check
    )
}

# ---------------------------------------------------------------- 集成：customize.sh
# 把仓库复制成模块目录（customize.sh 会 chmod 它），然后跑真正的安装脚本
run_customize() {
    local d=$1; shift
    local mod="$d/module"
    mkdir -p "$mod"
    (cd "$REPO" && git ls-files -z | tar --null -T - -cf - 2>/dev/null) | (cd "$mod" && tar xf - 2>/dev/null)
    # 补上新增但尚未提交的文件
    cp "$REPO/lib/install_check.sh" "$mod/lib/" 2>/dev/null
    cp "$REPO/customize.sh" "$mod/" 2>/dev/null
    (
        export MODPATH="$mod"
        export LHDC_TEST_PROPS="$d/props/p"
        export PATH="$d/bin:$PATH"
        export LHDC_ETC_ROOTS="$d/vendor/etc/audio"
        export LHDC_ETC_TOPDIRS="$d/vendor/etc/audio $d/vendor/etc"
        export LHDC_HAL_DIRS="$d/vendor/lib64/hw"
        for kv in "$@"; do export "$kv"; done
        sh "$mod/customize.sh"
    )
}

echo "=== install_check 回归测试 ==="

# ---- 1. 完全符合 ----
D=$TMPROOT/c1; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 37
out=$(run_check "$D"); rc=$?
if [ "$rc" = 0 ] && grep -q '符合适用范围' <<<"$out"; then
    ok "SDK=37 + HAL + 可打补丁 → 通过"
else bad "SDK=37 + HAL + 可打补丁 → 应通过" "rc=$rc"; fi

# ---- 2. SDK 太低 ----
D=$TMPROOT/c2; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 36
out=$(run_check "$D"); rc=$?
if [ "$rc" = 1 ] && grep -q '不符合适用范围' <<<"$out" && grep -q 'SDK=36' <<<"$out"; then
    ok "SDK=36 → 拒绝并指明版本不满足"
else bad "SDK=36 → 应拒绝并指明版本" "rc=$rc"; fi

# ---- 3. 缺 HAL ----
D=$TMPROOT/c3; make_env "$D" "$FIX/policy_stock_7.0.xml" 0; set_props "$D" 37
out=$(run_check "$D"); rc=$?
if [ "$rc" = 1 ] && grep -q 'audio.bluetooth.default.so' <<<"$out"; then
    ok "缺 audio.bluetooth.default.so → 拒绝并点名缺的文件"
else bad "缺 HAL → 应拒绝并点名" "rc=$rc"; fi

# ---- 4. 无候选策略文件 ----
D=$TMPROOT/c4; make_env "$D" "" 1; set_props "$D" 37
out=$(run_check "$D"); rc=$?
if [ "$rc" = 1 ] && grep -q '找不到 audio_policy_configuration.xml\|找不到候选' <<<"$out"; then
    ok "无候选策略文件 → 拒绝"
else bad "无候选策略文件 → 应拒绝" "rc=$rc"; fi

# ---- 5. 策略文件里没有 A2DP 端口（补丁器试运行失败）----
D=$TMPROOT/c5; make_env "$D" "" 1; set_props "$D" 37
cat > "$D/vendor/etc/audio/sku_test/audio_policy_configuration.xml" <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<audioPolicyConfiguration version="7.0">
    <modules>
        <module name="primary" halVersion="3.0">
            <devicePorts>
                <devicePort tagName="Speaker" type="AUDIO_DEVICE_OUT_SPEAKER" role="sink"/>
            </devicePorts>
            <routes/>
        </module>
    </modules>
</audioPolicyConfiguration>
XML
out=$(run_check "$D"); rc=$?
if [ "$rc" = 1 ] && grep -q '补丁器' <<<"$out"; then
    ok "无 A2DP 端口 → 补丁器试运行失败，拒绝"
else bad "无 A2DP 端口 → 应拒绝" "rc=$rc"; fi

# ---- 6. version=1.0（逗号风格）+ 已是目标形态 ----
D=$TMPROOT/c6; make_env "$D" "$FIX/policy_stock_1.0.xml" 1; set_props "$D" 37
out=$(run_check "$D"); rc=$?
if [ "$rc" = 0 ] && grep -q 'samplingRates=\[,\]' <<<"$out"; then
    ok "version=1.0 → 判为逗号风格（(version=1.0)）"
else bad "version=1.0 → 应判逗号风格" "rc=$rc"; fi

D=$TMPROOT/c6b; make_env "$D" "$FIX/policy_already_target.xml" 1; set_props "$D" 37
out=$(run_check "$D"); rc=$?
if [ "$rc" = 0 ] && grep -q '已是目标形态' <<<"$out"; then
    ok "已是目标形态（退出码 2）→ 视为通过"
else bad "已是目标形态 → 应视为通过" "rc=$rc"; fi

# ---- 7. FORCE=1 覆盖硬性要求 ----
D=$TMPROOT/c7; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 36
out=$(run_check "$D" FORCE=1); rc=$?
if [ "$rc" = 0 ] && grep -q 'FORCE=1' <<<"$out"; then
    ok "SDK=36 + FORCE=1 → 强制放行并说明"
else bad "FORCE=1 → 应强制放行" "rc=$rc"; fi

# ---- 8. 检查阶段必须只读（不建 state/）----
D=$TMPROOT/c8; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 36
out=$(run_check "$D"); rc=$?
if [ ! -d "$REPO/state" ]; then
    ok "检查失败后未创建 state/（DRY_RUN 生效）"
else bad "检查阶段写盘了" "$REPO/state 被创建"; rm -rf "$REPO/state"; fi

echo
echo "=== customize.sh 端到端 ==="

# ---- 9. 不符合 → abort，rc != 0，且不建 state ----
D=$TMPROOT/c9; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 36
out=$(run_customize "$D" 2>&1); rc=$?
if [ "$rc" != 0 ] && grep -q 'ABORT' <<<"$out" && [ ! -d "$D/module/state" ]; then
    ok "SDK=36 → 安装被 abort（rc=$rc），未创建 state/"
else bad "SDK=36 → 安装应失败且不留 state/" "rc=$rc"; fi

# ---- 10. 符合 → 安装完成 ----
D=$TMPROOT/c10; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 37
out=$(run_customize "$D" 2>&1); rc=$?
if [ "$rc" = 0 ] && grep -q '安装完成' <<<"$out"; then
    ok "SDK=37 → 安装继续并输出完成提示"
else bad "SDK=37 → 应安装成功" "rc=$rc"; fi

# ---- 11. 安装后脚本权限正确 ----
D=$TMPROOT/c11; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 37
out=$(run_customize "$D" 2>&1); rc=$?
if [ -x "$D/module/post-fs-data.sh" ] && [ -x "$D/module/service.sh" ] \
   && [ ! -x "$D/module/lib/common.sh" ]; then
    ok "权限：根脚本 755 / 库文件 644"
else bad "权限不正确" "post-fs-data.sh=$(stat -c %a "$D/module/post-fs-data.sh" 2>/dev/null) common.sh=$(stat -c %a "$D/module/lib/common.sh" 2>/dev/null)"; fi

# ---- 12. 安装期会清掉残留 state ----
D=$TMPROOT/c12; make_env "$D" "$FIX/policy_stock_7.0.xml" 1; set_props "$D" 37
mkdir -p "$D/module/state"; : > "$D/module/state/run.log"
out=$(run_customize "$D" 2>&1); rc=$?
if [ "$rc" = 0 ] && [ ! -d "$D/module/state" ]; then
    ok "安装成功时清掉残留 state/"
else bad "应清掉残留 state/" "rc=$rc"; fi

echo
echo "=== patch_policy.awk 补丁器回归测试 ==="

# ---- 13. 多 profile A2DP 端口 + 相对路径 xi:include + 自闭合标签展开 ----
P13=$TMPROOT/p13.xml
awk -f "$REPO/lib/patch_policy.awk" "$FIX/policy_multi_profile_include.xml" > "$P13" 2>/dev/null
rc=$?
prof_cnt=$(grep -c 'samplingRates="44100 48000 88200 96000"' "$P13" 2>/dev/null || true)
bt_cnt=$(grep -c '<module name="bluetooth"' "$P13" 2>/dev/null || true)
if [ "$rc" = 0 ] \
   && [ "$prof_cnt" = 3 ] \
   && [ "$bt_cnt" = 1 ] \
   && ! grep -q 'samplingRates=""' "$P13" \
   && ! grep -q '<xi:include' "$P13" \
   && ! grep -qE '<(mixPorts|devicePorts|routes)[ \t]*/>' "$P13" \
   && grep -q 'AUDIO_FORMAT_LHDC' "$P13" \
   && grep -q 'name="a2dp output"' "$P13" \
   && grep -q 'sink="BT A2DP Out" sources="a2dp output"' "$P13"; then
    ok "多 profile + 相对路径 xi:include + 自闭合标签 → 采样率与段落全部正确生成"
else
    bad "多 profile + 相对路径 xi:include + 自闭合标签 → 输出不符合预期" "rc=$rc prof_cnt=$prof_cnt bt_cnt=$bt_cnt"
fi

# ---- 14. 再次处理上述生成结果应返回退出码 2（幂等）----
awk -f "$REPO/lib/patch_policy.awk" "$P13" >/dev/null 2>&1
rc2=$?
if [ "$rc2" = 2 ]; then
    ok "多 profile + xi:include 补丁结果再次处理 → 退出码 2（幂等）"
else
    bad "补丁结果再次处理应返回 2" "rc=$rc2"
fi

# ---- 15. 本文件内已有含自闭合标签的 bluetooth module → 原地展开不重复 ----
P15_IN=$TMPROOT/p15_in.xml
P15_OUT=$TMPROOT/p15_out.xml
sed 's|<xi:include href="bluetooth_audio_policy_configuration.xml"/>|<module name="bluetooth" halVersion="2.0">\n            <mixPorts/>\n            <devicePorts/>\n            <routes/>\n        </module>|' \
    "$FIX/policy_multi_profile_include.xml" > "$P15_IN"
awk -f "$REPO/lib/patch_policy.awk" "$P15_IN" > "$P15_OUT" 2>/dev/null
rc15=$?
awk -f "$REPO/lib/patch_policy.awk" "$P15_OUT" >/dev/null 2>&1
rc15_idem=$?
if [ "$rc15" = 0 ] && [ "$rc15_idem" = 2 ] \
   && ! grep -q 'samplingRates=""' "$P15_OUT" \
   && ! grep -qE '<(mixPorts|devicePorts|routes)[ \t]*/>' "$P15_OUT" \
   && [ "$(grep -c '<routes>' "$P15_OUT")" = 2 ]; then
    ok "内联 bluetooth module 含自闭合段落 → 原地展开且再次处理幂等（rc=2）"
else
    bad "内联 bluetooth module 自闭合段落处理异常" "rc15=$rc15 rc15_idem=$rc15_idem"
fi

# ---- 16. 原厂半残 LHDC 策略（已有 bluetooth module 与 LHDC，但缺采样率/路由）不被 lc_is_stock 误杀 ----
P16_HALF=$TMPROOT/p16_half.xml
# 构造 >2000 字节的原厂半残配置：含 bluetooth module、a2dp output 和 AUDIO_FORMAT_LHDC，但 A2DP 端口仍在 primary 下
{
    sed 's|format="AUDIO_FORMAT_SBC"|format="AUDIO_FORMAT_SBC" encodedFormats="AUDIO_FORMAT_SBC AUDIO_FORMAT_LHDC"|' "$FIX/policy_stock_7.0.xml" \
        | sed 's|</modules>|        <module name="bluetooth" halVersion="2.0"><mixPorts><mixPort name="a2dp output" role="source"/></mixPorts><devicePorts/><routes/></module>\n    </modules>|'
    printf '<!-- padding %-900s -->\n' "x"
} > "$P16_HALF"
P16_DONE=$TMPROOT/p16_done.xml
awk -f "$REPO/lib/patch_policy.awk" "$P16_HALF" > "$P16_DONE" 2>/dev/null
if (MODDIR="$REPO"; . "$REPO/lib/common.sh"; lc_is_stock "$P16_HALF" && ! lc_is_stock "$P16_DONE" && lc_is_patched "$P16_DONE"); then
    ok "原厂半残 LHDC 策略被 lc_is_stock 正确接纳，补丁完成后被识别为已补丁"
else
    bad "lc_is_stock 对原厂半残 LHDC 策略的判定异常"
fi

echo
printf '结果: %d 通过 / %d 失败\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
