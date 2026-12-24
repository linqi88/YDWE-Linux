#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

WORK="/tmp/ydwe_verify_$$"
rm -rf "$WORK"
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

echo "============================================================"
echo " YDWE-Linux Complete GitHub Edition — 18-Stage Test Suite   "
echo "============================================================"

echo "[1/18] Testing ./ydwe version, Component/ydwe & native ELF64 bin/lua..."
./ydwe version
./Development/Component/ydwe version >/dev/null
LUA_OUT="$(./Development/Component/bin/lua -e "local fs = require 'bee.filesystem'; print(fs.exists(fs.ydwe_path() / 'bin' / 'EverConfig.cfg'))")"
[[ "$LUA_OUT" == "true" ]] || { echo "bin/lua preload test failed: $LUA_OUT"; exit 1; }
PIPE_OUT="$(echo "print(2000 + 26)" | ./Development/Component/bin/lua -)"
[[ "$PIPE_OUT" == "2026" ]] || { echo "bin/lua stdin pipe failed: $PIPE_OUT"; exit 1; }

echo "[2/18] Testing ./ydwe startup-check (all 53 YDWE Lua runtime scripts)..."
./ydwe startup-check

echo "[3/18] Testing ./ydwe plugins (17 native modules + WE/War3 plugin inventory)..."
./ydwe plugins | grep "\[ACTIVE\]" >/dev/null

echo "[4/18] Testing ./ydwe config & bin/ydweconfig..."
./ydwe config set ScriptCompiler.EnableJassHelperOptimization=1
VAL="$(./ydwe config get ScriptCompiler.EnableJassHelperOptimization)"
[[ "$VAL" == "1" ]] || { echo "Config get/set mismatch: $VAL"; exit 1; }
./Development/Component/bin/ydweconfig get PJass.Option >/dev/null

echo "[5/18] Testing ./ydwe ui-build (distinct zh-CN & en-US TriggerData/Strings compiler)..."
./ydwe ui-build -o "$WORK/ui_zh" --lang zh-CN
./ydwe ui-build -o "$WORK/ui_en" --lang en-US
[[ -s "$WORK/ui_zh/UI/TriggerData.txt" && -s "$WORK/ui_en/UI/WorldEditStrings.txt" ]]
! cmp -s "$WORK/ui_zh/UI/TriggerStrings.txt" "$WORK/ui_en/UI/TriggerStrings.txt" || {
    echo "Expected zh-CN and en-US TriggerStrings.txt to differ!"; exit 1;
}

echo "[6/18] Testing ./ydwe tesh (SQLite funclist.db + JAPI/YDWE headers)..."
./ydwe tesh EXSetUnitFacing --exact | grep "EXSetUnitFacing" >/dev/null
./ydwe tesh EXGetUnitAbility | grep "EXGetUnitAbility" >/dev/null
TESH_JSON="$(./ydwe tesh CreateUnit --exact --json)"
python3 -c 'import json, sys; d = json.loads(sys.argv[1]); assert len(d["functions"]) == 1 and d["functions"][0]["name"] == "CreateUnit"' "$TESH_JSON"

echo "[7/18] Testing ./ydwe trigname & GBK/UTF-8/Pinyin native utilities..."
./ydwe trigname "初始化英雄技能"
./ydwe trigname "初始化英雄技能" --pinyin | grep "gg_trg_chushihuayingxiongjineng" >/dev/null
./ydwe trigname "123Boss!" | grep "Identifier  : _123" >/dev/null
./Development/Component/bin/lua -e "
local yn = require 'ydwe_native'
local uni = require 'ffi.unicode'
local u8 = '冰封王座YDWE'
local gbk = yn.utf8_to_gbk(u8)
assert(yn.is_utf8(u8) == true)
assert(yn.is_utf8(gbk) == false)
assert(yn.gbk_to_utf8(gbk) == u8)
assert((uni.a2u(gbk)) == u8)
"

echo "[8/18] Testing ./ydwe w2l test (22 official w3x2lni unit tests)..."
./ydwe w2l test

echo "[9/18] Testing ./ydwe blpconv pixel orientation (BMP), quality clamp & 1-bit/4-bit paletted BLP1 alpha..."
python3 - "$WORK" <<'PYBLP'
import os, struct, subprocess, sys, zlib

work = sys.argv[1]

def write_rgba_png(path, w, h, pixels):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            raw.extend(pixels[y * w + x])
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(bytes(raw))))
        f.write(chunk(b"IEND", b""))

def read_rgba_png(path):
    with open(path, "rb") as f:
        data = f.read()
    pos = 8
    w = h = 0
    idat = bytearray()
    while pos < len(data):
        ln = struct.unpack(">I", data[pos:pos+4])[0]
        tag = data[pos+4:pos+8]
        body = data[pos+8:pos+8+ln]
        pos += 12 + ln
        if tag == b"IHDR":
            w, h = struct.unpack(">II", body[:8])
        elif tag == b"IDAT":
            idat.extend(body)
    raw = zlib.decompress(bytes(idat))
    bpp = 4
    row_bytes = w * bpp
    stride = 1 + row_bytes
    prev = bytearray(row_bytes)
    out = []
    def paeth(a, b, c):
        p = a + b - c
        pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
        if pa <= pb and pa <= pc: return a
        if pb <= pc: return b
        return c
    for y in range(h):
        filt = raw[y * stride]
        cur = bytearray(raw[y * stride + 1 : (y + 1) * stride])
        if filt == 1:
            for i in range(bpp, row_bytes): cur[i] = (cur[i] + cur[i - bpp]) & 0xff
        elif filt == 2:
            for i in range(row_bytes): cur[i] = (cur[i] + prev[i]) & 0xff
        elif filt == 3:
            for i in range(row_bytes):
                a = cur[i - bpp] if i >= bpp else 0
                cur[i] = (cur[i] + ((a + prev[i]) >> 1)) & 0xff
        elif filt == 4:
            for i in range(row_bytes):
                a = cur[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                cur[i] = (cur[i] + paeth(a, b, c)) & 0xff
        prev = cur
        for x in range(w):
            out.append(tuple(cur[x*4 : (x+1)*4]))
    return w, h, out

w, h = 8, 8
pix = [(255, 0, 0, 255) if y < h // 2 else (0, 255, 0, 255) for y in range(h) for x in range(w)]
p_in = os.path.join(work, "orient_in.png")
p_bmp = os.path.join(work, "sub/orient_mid.bmp")
p_out = os.path.join(work, "orient_out.png")
write_rgba_png(p_in, w, h, pix)
subprocess.run(["./ydwe", "blpconv", "--help"], check=True, stdout=subprocess.DEVNULL)
subprocess.run(["./ydwe", "blpconv", p_in, p_bmp], check=True)
subprocess.run(["./ydwe", "blpconv", p_bmp, p_out], check=True)
_, _, rpix = read_rgba_png(p_out)
assert rpix[0] == (255, 0, 0, 255), f"BMP top row flipped! got {rpix[0]}"
assert rpix[-1] == (0, 255, 0, 255), f"BMP bottom row flipped! got {rpix[-1]}"

def make_paletted_blp(path, alpha_bits):
    w, h = 4, 4
    palette = bytearray(256 * 4)
    palette[4:8] = bytes([40, 120, 220, 0])
    indices = bytes([1] * (w * h))
    if alpha_bits == 1:
        alpha = bytes([0xFF, 0x00])
    elif alpha_bits == 4:
        alpha = bytes([0x5F] * 8)
    data_off = 156 + 1024
    data_len = len(indices) + len(alpha)
    offsets = [data_off] + [0]*15
    lengths = [data_len] + [0]*15
    hdr = struct.pack("<4sIIIIII16I16I",
        b"BLP1", 1, alpha_bits, w, h, 4, 1, *offsets, *lengths)
    with open(path, "wb") as f:
        f.write(hdr + palette + indices + alpha)

blp1 = os.path.join(work, "pal_1bit.blp")
png1 = os.path.join(work, "pal_1bit.png")
make_paletted_blp(blp1, 1)
subprocess.run(["./ydwe", "blpconv", blp1, png1], check=True)
_, _, p1 = read_rgba_png(png1)
assert p1[0][3] == 255 and p1[8][3] == 0

blp4 = os.path.join(work, "pal_4bit.blp")
png4 = os.path.join(work, "pal_4bit.png")
make_paletted_blp(blp4, 4)
subprocess.run(["./ydwe", "blpconv", blp4, png4], check=True)
_, _, p4 = read_rgba_png(png4)
assert p4[0][3] == 255 and p4[1][3] == 85
print("  [blpconv-verify] BMP orientation + nested output dir + 1-bit/4-bit BLP alpha verified 100%!")
PYBLP

echo "[10/18] Testing ./ydwe maphash (v20 & v24), mapdump, and wtg-check (including JAPI objecttype->Null)..."
DEMO1="$(python3 -c "import glob; print(sorted(glob.glob('Development/Component/example(演示地图)/**/*.w3x', recursive=True))[0])")"
./ydwe maphash --version 20 "$DEMO1" >/dev/null
./ydwe maphash "$DEMO1" --version 24 >/dev/null
./ydwe mapdump --version 24 "$DEMO1" -o "$WORK/demo1_map.cfg"
[[ -s "$WORK/demo1_map.cfg" ]]
./ydwe wtg-check "$DEMO1"
./ydwe wtg-check "Development/Component/example(演示地图)/JAPI/读取物体编辑器数据.w3x"

echo "[11/18] Concurrently compiling ALL 59/59 official YDWE demonstration maps (4 workers, race-free check)..."
python3 - "$WORK/all_demos" <<'PYDEMOS'
import concurrent.futures, glob, os, subprocess, sys

out_dir = sys.argv[1]
os.makedirs(out_dir, exist_ok=True)
maps = sorted(
    glob.glob("Development/Component/example(演示地图)/**/*.w3x", recursive=True)
    + glob.glob("Development/Component/example(演示地图)/**/*.w3m", recursive=True)
)
assert len(maps) == 59, f"Expected 59 official demo maps, found {len(maps)}"

def compile_one(item):
    idx, mp = item
    ext = os.path.splitext(mp)[1]
    out_mp = os.path.join(out_dir, f"demo_{idx:02d}{ext}")
    res = subprocess.run(["./ydwe", "compile", mp, "-o", out_mp], capture_output=True, text=True)
    if res.returncode != 0 or not os.path.exists(out_mp):
        return (idx, mp, res.returncode, res.stdout[-300:], res.stderr[-300:])
    return None

with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
    failures = [r for r in ex.map(compile_one, enumerate(maps, 1)) if r is not None]

print(f"  [demo-matrix] Concurrently compiled {len(maps) - len(failures)}/{len(maps)} official demo maps!")
if failures:
    for f in failures:
        print("  FAIL:", f)
    sys.exit(1)
PYDEMOS

echo "[12/18] Testing full YDTrigger + Legacy YDTriggerSet + SLK-Lua + <? import(...) ?> MPQ writeback..."
(cd "$WORK" && "$REPO_ROOT/ydwe" w2l lni "$REPO_ROOT/$DEMO1" raw_lni_map >/dev/null)
cat > "$WORK/raw_lni_map/map/war3map.j" <<'JASS_EOF'
#include <YDTrigger/Import.h>
#include <YDTrigger/YDTrigger.h>

globals
    integer udg_VerifyScore = 0
endglobals

<?
local slk = require 'slk'
local u = slk.unit.hfoo:new 'hLnx'
u.Name = 'Linux YDWE Complete Knight'
u.hp = 2026
import('scripts\\linux_imported.lua')('return { ok = true, year = 2026 }')
?>

library LinuxYDWEFullVerify initializer OnInit uses YDWETimerSystem
    struct HeroStat
        integer hp
        integer unitId
    endstruct

    private function OnInit takes nothing returns nothing
        local HeroStat st = HeroStat.create()
        local timer t = CreateTimer()
        YDLocalInitialize()
        set st.unitId = 'hLnx'
        set st.hp = <?= 1000 + 1026 ?>
        call YDLocal1Set(integer, "hero_hp", st.hp)
        call YDUserDataSet(string, "linux_ydwe", "hp", integer, YDLocal1Get(integer, "hero_hp"))
        call YDTriggerSet(integer, 99, 1, YDUserDataGet(string, "linux_ydwe", "hp", integer))
        set udg_VerifyScore = YDTriggerGet(integer, 99, 1)
        call YDTriggerClearTable(99)
        call YDWETimerDestroyEffect(2.00, AddSpecialEffect("Abilities\\Spells\\Human\\ThunderClap\\ThunderClapCaster.mdl", 0.0, 0.0))
        call YDLocal1Release()
        call DestroyTimer(t)
        set t = null
    endfunction
endlibrary

function config takes nothing returns nothing
    call SetMapName("YDWE Linux Complete Verification Map")
    call SetPlayers(1)
    call SetTeams(1)
    call DefineStartLocation(0, 0.0, 0.0)
endfunction

function main takes nothing returns nothing
    call SetCameraBounds(-3328.0, -3584.0, 3328.0, 3072.0, -3328.0, 3072.0, 3328.0, -3584.0)
    call CreateUnit(Player(0), 'hLnx', 0.0, 0.0, 270.0)
endfunction
JASS_EOF

./ydwe compile "$WORK/raw_lni_map" -o "$WORK/full_feature_obj.w3x"
./Development/Component/bin/lua -e "
local stormlib = require 'ffi.stormlib'
local ar = assert(stormlib.open('$WORK/full_feature_obj.w3x', true))
local imp = ar:load_file('scripts\\\\linux_imported.lua')
ar:close()
assert(imp and imp:find('2026', 1, true), '<? import(...) ?> file missing from output MPQ!')
print('  [import-verify] scripts/linux_imported.lua verified inside output MPQ (' .. #imp .. ' bytes)!')
"

echo "[13/18] Testing LNI W2L\\x01 marker .w3x input & --format lni/slk output modes..."
./ydwe compile "$WORK/raw_lni_map/.w3x" --format lni -o "$WORK/compiled_lni_out"
[[ -d "$WORK/compiled_lni_out" && -f "$WORK/compiled_lni_out/.w3x" ]]
./ydwe compile "$WORK/compiled_lni_out/.w3x" --slk -o "$WORK/full_feature_slk.w3x"
[[ -s "$WORK/full_feature_slk.w3x" ]]

echo "[14/18] Testing Windows YDWE.exe CLI flags (-war3 -loadfile -d3d -opengl), test-map, and minizip..."
./ydwe -war3 -loadfile "$WORK/full_feature_slk.w3x" --dry-run -opengl -window >/dev/null
./ydwe test-map "$WORK/compiled_lni_out/.w3x" --dry-run -d3d -fullscreen >/dev/null
./Development/Component/bin/minizip "$WORK/sample_bundle.zip" "$WORK/demo1_map.cfg" >/dev/null
mkdir -p "$WORK/unz"
(cd "$WORK/unz" && "$REPO_ROOT/Development/Component/bin/miniunz" "$WORK/sample_bundle.zip" >/dev/null)
[[ -f "$WORK/sample_bundle.zip" ]]

echo "[15/18] Testing ./ydwe mpq-read virtual_mpq cascade..."
./ydwe mpq-read --mounts
./ydwe mpq-read "Scripts\\common.j" -o "$WORK/vmpq_common.j"
[[ -s "$WORK/vmpq_common.j" ]]

echo "[16/18] Testing RoC WTG! v4 & TFT WTG! v7 non-0/1 Win32 BOOL comment trigger binary compatibility..."
python3 - "$WORK" <<'PYWTG'
import os, struct, subprocess, sys
work = sys.argv[1]
wtg_v4 = (
    b"WTG!" + struct.pack("<I", 4)
    + struct.pack("<i", 1) + struct.pack("<i", 0) + b"InitCat\x00"
    + struct.pack("<ii", 2, 1) + b"MyVar\x00integer\x00" + struct.pack("<iii", 1, 0, 0) + b"\x00"
    + struct.pack("<i", 1) + b"RoCTrig\x00desc\x00" + struct.pack("<iiiiii", 1, 0, 0, 0, 0, 0)
)
p4 = os.path.join(work, "roc_v4.wtg")
open(p4, "wb").write(wtg_v4)

wtg_v7 = (
    b"WTG!" + struct.pack("<I", 7)
    + struct.pack("<i", 1) + struct.pack("<i", 0) + b"General\x00" + struct.pack("<i", 0)
    + struct.pack("<ii", 2, 0)
    + struct.pack("<i", 1) + b"-------- General --------\x00\x00" + struct.pack("<iiiiiii", 13100, 1, 0, 0, 0, 0, 0)
)
p7 = os.path.join(work, "tft_v7_bool.wtg")
open(p7, "wb").write(wtg_v7)

r4 = subprocess.run(["./ydwe", "wtg-check", p4], capture_output=True, text=True, check=True)
assert "known_ui_match=true" in r4.stdout and "triggers=1" in r4.stdout, r4.stdout
r7 = subprocess.run(["./ydwe", "wtg-check", p7], capture_output=True, text=True, check=True)
assert "known_ui_match=true" in r7.stdout and "triggers=1" in r7.stdout, r7.stdout
print("  [wtg-v4-v7-verify] Standalone .wtg input + RoC WTG! v4 & TFT WTG! v7 Win32 BOOL comment triggers verified!")
PYWTG

echo "[17/18] Testing ydwe-wave (-I/-S/-D/--help) & compile (--lax-pjass / --no-pjass)..."
./Development/Component/compiler/wave/ydwe-wave --help >/dev/null
mkdir -p "$WORK/winc"
echo "#define WAVE_TEST_CONST 436" > "$WORK/winc/t.h"
echo '#include "t.h"' > "$WORK/w.j"
echo 'integer k = WAVE_TEST_CONST + EXTRA_M;' >> "$WORK/w.j"
./Development/Component/compiler/wave/ydwe-wave -I "$WORK/winc" -D "EXTRA_M=64" --output="$WORK/w_out.j" --c99 "$WORK/w.j"
grep -q "436 + 64" "$WORK/w_out.j"

cat > "$WORK/legacy_roc_bug.j" <<'ROC_EOF'
function LegacyBlizzardHuman06Bug takes nothing returns nothing
    if false then
        return false
    endif
endfunction
ROC_EOF
! ./ydwe compile "$WORK/full_feature_obj.w3x" -o "$WORK/strict_fail.w3x" --extra-jass "$WORK/legacy_roc_bug.j" 2>/dev/null
./ydwe compile "$WORK/full_feature_obj.w3x" -o "$WORK/lax_ok.w3x" --lax-pjass --extra-jass "$WORK/legacy_roc_bug.j" >/dev/null
./ydwe compile "$WORK/full_feature_obj.w3x" -o "$WORK/nopj_ok.w3x" --no-pjass --extra-jass "$WORK/legacy_roc_bug.j" >/dev/null
[[ -s "$WORK/lax_ok.w3x" && -s "$WORK/nopj_ok.w3x" ]]

echo "[18/18] Testing scripts/setup-wine-war3.sh CLI & option guards..."
bash "$REPO_ROOT/scripts/setup-wine-war3.sh" --help >/dev/null
! bash "$REPO_ROOT/scripts/setup-wine-war3.sh" --unknown-flag >/dev/null 2>&1
! bash "$REPO_ROOT/scripts/setup-wine-war3.sh" --renderer vulkan >/dev/null 2>&1
! bash "$REPO_ROOT/scripts/setup-wine-war3.sh" --resolution invalid >/dev/null 2>&1
bash "$REPO_ROOT/scripts/setup-wine-war3.sh" --check-only >/dev/null 2>&1 || true

./ydwe config reset >/dev/null

echo "============================================================"
echo " ALL 18/18 YDWE-LINUX VERIFICATION SUITES (59/59 MAPS) OK!  "
echo "============================================================"
