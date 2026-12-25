#!/bin/bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMP="$REPO_ROOT/Development/Component"
LSRC="$REPO_ROOT/linux/src"
LUA_INC="${LUA_INC:-/usr/include/lua5.4}"

# Create lowercase/mixed-case symlink aliases on case-sensitive Linux filesystems without clobbering case-insensitive NTFS mounts
ensure_case_alias() {
    local target="$1"
    local link_path="$2"
    if [[ ! -e "$link_path" ]]; then
        ln -sf "$target" "$link_path"
    fi
}

echo "============================================================"
echo " Building Complete YDWE for Linux (x86_64 Native + Runtime) "
echo "============================================================"

mkdir -p "$REPO_ROOT/Development/Build/include" \
         "$COMP/bin" \
         "$COMP/compiler/pjass" \
         "$COMP/compiler/wave" \
         "$COMP/compiler/jasshelper" \
         "$COMP/logs" \
         "$COMP/backups" \
         "$COMP/unknownui"

# Step 1: Generate YDWEVersionBuild.h and script/common/gitlog.lua (matching Build/lua/make.lua)
BUILD_NUM="$(date +%y%m%d)"
cat > "$REPO_ROOT/Development/Build/include/YDWEVersionBuild.h" <<EOF
#ifndef YDWE_VERSION_BUILD_H_INCLUDED
#define YDWE_VERSION_BUILD_H_INCLUDED

#define YDWE_VERSION_BUILD ${BUILD_NUM}

#endif // YDWE_VERSION_BUILD_H_INCLUDED
EOF

if [[ ! -f "$COMP/script/common/gitlog.lua" ]]; then
cat > "$COMP/script/common/gitlog.lua" <<EOF
return {
    commit = "linux-x86_64-complete",
    date = "$(date -Iseconds)",
    build = ${BUILD_NUM},
}
EOF
fi

# Step 2: Compile PJass (lep/pjass)
echo "[1/10] Compiling pjass (C + Flex + Bison)..."
make -C "$LSRC/pjass" clean >/dev/null 2>&1 || true
make -C "$LSRC/pjass" pjass >/dev/null
cp -f "$LSRC/pjass/pjass" "$COMP/compiler/pjass/pjass" 
ln -sf pjass "$COMP/compiler/pjass/pjass-latest"
ln -sf pjass "$COMP/compiler/pjass/pjass-classic"

# Step 3: Compile Wave C/JASS Preprocessor (Boost.Wave)
echo "[2/10] Compiling ydwe-wave (C++17 + Boost.Wave)..."
BOOST_SYS_FLAG=""
if ldconfig -p 2>/dev/null | grep -q "libboost_system\.so" || [ -e /usr/lib/x86_64-linux-gnu/libboost_system.so ]; then
    BOOST_SYS_FLAG="-lboost_system"
fi
g++ -O2 -std=c++17 "$LSRC/ydwe_wave.cpp" \
    -lboost_wave -lboost_filesystem -lboost_thread $BOOST_SYS_FLAG -lpthread \
    -o "$COMP/compiler/wave/ydwe-wave"
ln -sf ydwe-wave "$COMP/compiler/wave/Wave"

# Step 4: Compile JassHelper 0.A.9.1 (64-bit FreePascal + libstorm)
echo "[3/10] Compiling clijasshelper (FreePascal 64-bit + StormLib)..."
ensure_case_alias PluginTypes.pas "$LSRC/jasshelper/plugintypes.pas"
ensure_case_alias StringHash.pas "$LSRC/jasshelper/stringhash.pas"
ensure_case_alias vxFilesys.pas "$LSRC/jasshelper/vxfilesys.pas"
ensure_case_alias ZincSymbols.pas "$LSRC/jasshelper/zincsymbols.pas"
for _pair in \
    "fasTATE.pas:fastate.pas" \
    "GOLDParser.pas:goldparser.pas" \
    "GOLDParserCMP.pas:goldparsercmp.pas" \
    "GrammarReader.pas:grammarreader.pas" \
    "LRAction.pas:lraction.pas" \
    "MainForm.pas:mainform.pas" \
    "MemLeakFinder.pas:memleakfinder.pas" \
    "Rule.pas:rule.pas" \
    "SourceFeeder.pas:sourcefeeder.pas" \
    "Symbol.pas:symbol.pas" \
    "Token.pas:token.pas" \
    "Variables.pas:variables.pas"
do
    ensure_case_alias "${_pair%%:*}" "$LSRC/jasshelper/gold/${_pair##*:}"
done
mkdir -p "$LSRC/jasshelper/build"
fpc -O2 -Mdelphi \
    -Fu"$LSRC/jasshelper" \
    -Fu"$LSRC/jasshelper/gold" \
    -Fu"$LSRC/jasshelper/shims" \
    -FU"$LSRC/jasshelper/build" \
    -FE"$COMP/compiler/jasshelper" \
    "$LSRC/jasshelper/clijasshelper.dpr" >/dev/null
cp -f "$LSRC/jasshelper/jasshelper.cgt" "$COMP/compiler/jasshelper/jasshelper.cgt"
cp -f "$LSRC/jasshelper/zinc.cgt" "$COMP/compiler/jasshelper/zinc.cgt"
ln -sf clijasshelper "$COMP/compiler/jasshelper/jasshelper"

# Step 5: Compile Lua 5.4 C/C++ Parsing Modules (lpeglabel, lml, lni, w3xparser)
echo "[4/10] Compiling Lua 5.4 native modules (lpeglabel, lml, lni, w3xparser)..."
gcc -O2 -fPIC -shared -I"$LUA_INC" \
    "$LSRC/submodules/lpeglabel/lplcap.c" \
    "$LSRC/submodules/lpeglabel/lplcode.c" \
    "$LSRC/submodules/lpeglabel/lplprint.c" \
    "$LSRC/submodules/lpeglabel/lpltree.c" \
    "$LSRC/submodules/lpeglabel/lplvm.c" \
    -o "$COMP/bin/lpeglabel.so"

g++ -O2 -std=c++17 -fPIC -shared -D"__declspec(x)=" -I"$LUA_INC" -I"$LSRC/submodules/lml/src" \
    "$LSRC/submodules/lml/src/LmlParse.cpp" \
    "$LSRC/submodules/lml/src/main.cpp" \
    -o "$COMP/bin/lml.so"

g++ -O2 -std=c++17 -fPIC -shared -D"__declspec(x)=" -I"$LUA_INC" \
    "$LSRC/submodules/lni/src/main.cpp" \
    -o "$COMP/bin/lni.so"

g++ -O2 -std=c++17 -Wno-multichar -fPIC -shared -D"__declspec(x)=" -include cstring -Dsprintf_s=sprintf -I"$LUA_INC" -I"$LSRC/submodules/w3xparser/src" \
    "$LSRC/submodules/w3xparser/src/real.cpp" \
    "$LSRC/submodules/w3xparser/src/main.cpp" \
    -lm -o "$COMP/bin/w3xparser.so"

# Step 6: Compile ydwe_native.so (bee.filesystem + StormLib MPQ + SStrHash2)
echo "[5/10] Compiling ydwe_native.so (C++17 + StormLib)..."
gcc -O2 -fPIC -c "$LSRC/pjass/sstrhash.c" -o /tmp/ydwe_sstrhash_pic.o
g++ -O2 -std=c++17 -fPIC -shared -D"__declspec(x)=" -DYDWE_BASE_INLINE \
    -I"$LUA_INC" -I"$REPO_ROOT/Development/Core/ydbase" \
    "$LSRC/ydwe_native.cpp" \
    "$REPO_ROOT/Development/Core/ydbase/base/util/pinyin.cpp" \
    "$REPO_ROOT/Development/Core/ydbase/base/util/is_utf8.cpp" \
    /tmp/ydwe_sstrhash_pic.o \
    -lstorm \
    -o "$COMP/bin/ydwe_native.so"
rm -f /tmp/ydwe_sstrhash_pic.o

# Step 7: Compile maphash.so (from Development/Plugin/Lua/maphash)
echo "[6/10] Compiling maphash.so (CRC32 + ROLC + SHA1 + StormLib)..."
g++ -O2 -std=c++17 -fPIC -shared -include cstddef \
    -I"$REPO_ROOT/Development/Plugin/Lua/maphash" -I"$LUA_INC" \
    "$LSRC/maphash_linux.cpp" \
    "$REPO_ROOT/Development/Plugin/Lua/maphash/sha1.cpp" \
    -lstorm \
    -o "$COMP/bin/maphash.so"

# Step 8: Compile BlpConv (from Development/Core/BlpConv + libjpeg + libpng)
echo "[7/10] Compiling BlpConv (libblpconv.so + blpconv CLI + blpconv.so Lua)..."
ensure_case_alias windows.h "$LSRC/compat_inc/Windows.h"
g++ -O2 -std=c++17 -Wno-multichar -fPIC -shared \
    -include "$LSRC/compat_inc/windows.h" \
    -I"$LSRC/compat_inc" -I"$REPO_ROOT/Development/Core/BlpConv" \
    "$REPO_ROOT/Development/Core/BlpConv/Blp.cpp" \
    "$REPO_ROOT/Development/Core/BlpConv/Bmp.cpp" \
    "$REPO_ROOT/Development/Core/BlpConv/Jpeg.cpp" \
    "$LSRC/blpconv_linux.cpp" \
    -ljpeg -lpng -lz \
    -o "$COMP/bin/libblpconv.so"

g++ -O2 -std=c++17 -Wno-multichar -DBUILD_BLPCONV_CLI \
    -include "$LSRC/compat_inc/windows.h" \
    -I"$LSRC/compat_inc" -I"$REPO_ROOT/Development/Core/BlpConv" \
    "$REPO_ROOT/Development/Core/BlpConv/Blp.cpp" \
    "$REPO_ROOT/Development/Core/BlpConv/Bmp.cpp" \
    "$REPO_ROOT/Development/Core/BlpConv/Jpeg.cpp" \
    "$LSRC/blpconv_linux.cpp" \
    -ljpeg -lpng -lz \
    -o "$COMP/bin/blpconv"

g++ -O2 -std=c++17 -Wno-multichar -fPIC -shared -DBUILD_LUA_BLPCONV \
    -include "$LSRC/compat_inc/windows.h" \
    -I"$LSRC/compat_inc" -I"$REPO_ROOT/Development/Core/BlpConv" -I"$LUA_INC" \
    "$REPO_ROOT/Development/Core/BlpConv/Blp.cpp" \
    "$REPO_ROOT/Development/Core/BlpConv/Bmp.cpp" \
    "$REPO_ROOT/Development/Core/BlpConv/Jpeg.cpp" \
    "$LSRC/blpconv_linux.cpp" \
    -ljpeg -lpng -lz \
    -o "$COMP/bin/blpconv.so"

# Step 9: Compile SlkLib (from Development/Core/SlkLib) & minizip (from OpenSource/minizip)
echo "[8/10] Compiling libslklib.so (from Development/Core/SlkLib)..."
SLK_CPPS=$(find "$REPO_ROOT/Development/Core/SlkLib/slk" -name "*.cpp")
g++ -O2 -std=c++17 -Wno-multichar -fPIC -shared -DSLKLIB_INLINE -DYDWE_BASE_INLINE \
    -include "$LSRC/compat_inc/windows.h" \
    -I"$LSRC/compat_inc" \
    -I"$REPO_ROOT/Development/Core/SlkLib" \
    -I"$REPO_ROOT/Development/Core/ydbase" \
    $SLK_CPPS \
    -o "$COMP/bin/libslklib.so"

echo "[9/10] Compiling minizip (libminizip.so + minizip + miniunz)..."
gcc -O2 -fPIC -shared -DNOCRYPT -DUSE_FILE32API -include sys/stat.h \
    -I"$REPO_ROOT/OpenSource/minizip/src" \
    "$REPO_ROOT/OpenSource/minizip/src/ioapi.c" \
    "$REPO_ROOT/OpenSource/minizip/src/mztools.c" \
    "$REPO_ROOT/OpenSource/minizip/src/unzip.c" \
    "$REPO_ROOT/OpenSource/minizip/src/zip.c" \
    -lz -o "$COMP/bin/libminizip.so"

gcc -O2 -DNOCRYPT -DUSE_FILE32API -include sys/stat.h \
    -I"$REPO_ROOT/OpenSource/minizip/src" \
    "$REPO_ROOT/OpenSource/minizip/src/minizip.c" \
    "$REPO_ROOT/OpenSource/minizip/src/ioapi.c" \
    "$REPO_ROOT/OpenSource/minizip/src/zip.c" \
    -lz -o "$COMP/bin/minizip"

gcc -O2 -DNOCRYPT -DUSE_FILE32API -include sys/stat.h \
    -I"$REPO_ROOT/OpenSource/minizip/src" \
    "$REPO_ROOT/OpenSource/minizip/src/miniunz.c" \
    "$REPO_ROOT/OpenSource/minizip/src/ioapi.c" \
    "$REPO_ROOT/OpenSource/minizip/src/unzip.c" \
    -lz -o "$COMP/bin/miniunz"

echo "============================================================"

echo "[10/10] Compiling native ELF64 launchers (ydwe, Component/ydwe, bin/ydweconfig, bin/w2l, bin/lua)..."
g++ -O2 -std=c++17 -DLAUNCHER_MODE=1 "$LSRC/ydwe_launcher.cpp" -o "$REPO_ROOT/ydwe"
g++ -O2 -std=c++17 -DLAUNCHER_MODE=2 "$LSRC/ydwe_launcher.cpp" -o "$COMP/ydwe"
g++ -O2 -std=c++17 -DLAUNCHER_MODE=3 "$LSRC/ydwe_launcher.cpp" -o "$COMP/bin/ydweconfig"
ensure_case_alias ydweconfig "$COMP/bin/YDWEConfig"
g++ -O2 -std=c++17 -DLAUNCHER_MODE=4 "$LSRC/ydwe_launcher.cpp" -o "$COMP/bin/w2l"
g++ -O2 -std=c++17 -DLAUNCHER_MODE=5 "$LSRC/ydwe_launcher.cpp" -o "$COMP/bin/lua"
[[ -f "$COMP/bin/EverConfig.cfg" ]] || "$REPO_ROOT/ydwe" config reset >/dev/null 2>&1 || : > "$COMP/bin/EverConfig.cfg"
echo " Build Complete! All 10 Native Linux Component Groups Ready. "
echo "============================================================"
