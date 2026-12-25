#!/bin/bash
# ==============================================================================
# YDWE-Linux: One-Click Wine (New WoW64 / i386) + Xvfb + Warcraft III Setup
# ==============================================================================
# Supports TWO Wine execution architectures for 32-bit War3.exe (1.20e–1.27b):
#   A. Wine 9.0+ / 11.x New WoW64 Mode (--install-wow64 or --runner <wow64_wine>)
#      - Runs 32-bit Windows PE binaries inside a pure 64-bit Linux ELF process
#        via wow64cpu.dll user-space segment thunking -> x86_64-unix/*.so.
#      - Zero :i386 Linux packages required; issues 100% 64-bit Linux syscalls,
#        cleanly bypassing cloud/container seccomp filters that block 32-bit
#        IA-32 SYS_socketcall!
#   B. Classic Debian/Ubuntu/Fedora/Arch Multiarch Wine32 (i386-unix/ntdll.so)
#      - Optional --install-deps installs distro i386 Wine, Mesa GL & Xvfb.
#
# Also performs:
#   - Wine prefix initialization & Warcraft III / WorldEdit registry injection:
#     * HKCU\Software\Blizzard Entertainment\Warcraft III -> Allow Local Files = 1
#     * HKCU\Software\Blizzard Entertainment\Warcraft III\Misc -> seenintromovie = 1
#       (prevents first-run Movies\TutorialIn.mpq DirectShow NULL-filter crash)
#     * Simplified Chinese CP936 / LCID 0804 NLS keys + Linux CJK font links
#       (prevents zhCN War3 1.27a OS language modal block on English/C.UTF-8 hosts)
#     * InstallPath / InstallPathX, Windowed OpenGL resolution, headless audio
#     * WorldEdit first-run EULA suppression (Has Been Run = 1)
#   - YDWE-Linux EverConfig.cfg binding (Warcraft3Path, WineRunner, WinePrefix,
#     LaunchRenderingEngine) + live Game.dll PE version & 4-MPQ mount check.
# ==============================================================================
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
YDWE_BIN="$REPO_ROOT/ydwe"

WAR3_PATH="${YDWE_WAR3_PATH:-}"
TARGET_PREFIX="${WINEPREFIX:-$HOME/.wine-ydwe-war3}"
WINE_RUNNER=""
RENDERER="OpenGL"
RES_W=1024
RES_H=768
INSTALL_DEPS=0
INSTALL_WOW64=0
WOW64_VERSION="${YDWE_WOW64_VER:-11.23}"
WOW64_BASE_DIR="${YDWE_WOW64_DIR:-$HOME/.local/share/ydwe-wine}"
WOW64_URL="${YDWE_WOW64_URL:-https://github.com/Kron4ek/Wine-Builds/releases/download/${WOW64_VERSION}/wine-${WOW64_VERSION}-amd64-wow64.tar.xz}"
WOW64_LOCAL_TAR="${YDWE_WOW64_TAR:-}"
DEFAULT_WOW64_SHA256_11_23="9f5cda8a0f5f8ca0e08337fd133952ae49f0eddf9f63a6879ccec47cdfcc294d"
WOW64_SHA256="${YDWE_WOW64_SHA256:-}"
if [[ -z "$WOW64_SHA256" && "$WOW64_VERSION" == "11.23" && -z "${YDWE_WOW64_URL:-}" && -z "${YDWE_WOW64_TAR:-}" ]]; then
    WOW64_SHA256="$DEFAULT_WOW64_SHA256_11_23"
fi
CHECK_ONLY=0
MUTE_AUDIO="auto"

print_help() {
    cat <<'EOF'
Usage:
  ./scripts/setup-wine-war3.sh [options] [/path/to/Warcraft III]

Options:
  --war3-path <dir>       Path to Warcraft III 1.20–1.27 directory (containing War3.exe & *.mpq)
  --wineprefix <dir>      Wine prefix directory to initialize/configure (default: ~/.wine-ydwe-war3)
  --runner <cmd|path>     Wine executable command or path stored in EverConfig.cfg (default: auto/wine)
  --install-wow64         Download & use portable Wine 11.23 New WoW64 (pure 64-bit Linux syscalls;
                          zero :i386 packages needed; bypasses container 32-bit socketcall seccomp)
  --wow64-dir <dir>       Install parent directory for --install-wow64 (default: ~/.local/share/ydwe-wine)
  --renderer <mode>       Rendering engine: "OpenGL" (default, best for Linux/Xvfb) or "Direct3D 8"
  --resolution <WxH>      Windowed resolution written to War3 registry (default: 1024x768)
  --mute                  Disable War3 audio/MIDI in registry (recommended on headless/Xvfb servers)
  --unmute                Keep War3 audio/MIDI enabled in registry
  --install-deps          Install distro packages (Wine/Mesa OpenGL+EGL/Xvfb; skips :i386 when --install-wow64)
  --check-only            Audit Wine / WoW64 / OpenGL / Xvfb environment without modifying config
  -h, --help              Show this help message

Examples:
  # Standard desktop/server Linux (distro multiarch Wine):
  ./scripts/setup-wine-war3.sh --install-deps --war3-path "$HOME/Games/Warcraft III Frozen Throne"

  # Cloud container / pure 64-bit Linux without i386 or with 32-bit socket seccomp restrictions:
  ./scripts/setup-wine-war3.sh --install-wow64 --install-deps --war3-path "$HOME/Games/Warcraft III Frozen Throne"
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --war3-path)
            WAR3_PATH="${2:-}"
            shift 2
            ;;
        --wineprefix)
            TARGET_PREFIX="${2:-}"
            shift 2
            ;;
        --runner)
            WINE_RUNNER="${2:-}"
            shift 2
            ;;
        --install-wow64)
            INSTALL_WOW64=1
            shift
            ;;
        --wow64-dir)
            WOW64_BASE_DIR="${2:-}"
            shift 2
            ;;
        --renderer)
            case "${2:-}" in
                opengl|OpenGL|OPENGL)
                    RENDERER="OpenGL"
                    ;;
                d3d|D3D|d3d8|D3D8|direct3d|Direct3D|"Direct3D 8"|"direct3d 8")
                    RENDERER="Direct3D 8"
                    ;;
                *)
                    echo "[ERROR] Invalid --renderer '${2:-}' (expected 'OpenGL' or 'Direct3D 8')" >&2
                    exit 1
                    ;;
            esac
            shift 2
            ;;
        --resolution)
            if [[ "${2:-}" =~ ^([0-9]+)x([0-9]+)$ ]]; then
                RES_W="${BASH_REMATCH[1]}"
                RES_H="${BASH_REMATCH[2]}"
            else
                echo "[ERROR] Invalid --resolution '${2:-}' (expected WxH, e.g. 1024x768)" >&2
                exit 1
            fi
            shift 2
            ;;
        --mute|--headless-audio)
            MUTE_AUDIO="1"
            shift
            ;;
        --unmute)
            MUTE_AUDIO="0"
            shift
            ;;
        --install-deps)
            INSTALL_DEPS=1
            shift
            ;;
        --check-only)
            CHECK_ONLY=1
            shift
            ;;
        -h|--help)
            print_help
            exit 0
            ;;
        -*)
            echo "[ERROR] Unknown option: $1" >&2
            print_help >&2
            exit 1
            ;;
        *)
            if [[ -z "$WAR3_PATH" ]]; then
                WAR3_PATH="$1"
            else
                echo "[ERROR] Unexpected positional argument: $1" >&2
                exit 1
            fi
            shift
            ;;
    esac
done

find_ci_entry() {
    local dir="$1"
    local name="$2"
    if [[ -e "$dir/$name" ]]; then
        printf '%s\n' "$dir/$name"
        return 0
    fi
    find "$dir" -maxdepth 1 -iname "$name" -print -quit 2>/dev/null || true
}

resolve_runner_bin() {
    local cand="$1"
    if [[ "$cand" == */* ]]; then
        if [[ -x "$cand" ]]; then
            local d
            d="$(cd "$(dirname "$cand")" && pwd)"
            printf '%s/%s\n' "$d" "$(basename "$cand")"
            return 0
        fi
    elif command -v "$cand" >/dev/null 2>&1; then
        command -v "$cand"
        return 0
    fi
    printf '\n'
}

find_wineserver_for_runner() {
    local rbin="$1"
    if [[ -n "$rbin" && "$rbin" == */* ]]; then
        local sib
        sib="$(dirname "$rbin")/wineserver"
        if [[ -x "$sib" ]]; then
            printf '%s\n' "$sib"
            return 0
        fi
    fi
    if command -v wineserver >/dev/null 2>&1; then
        command -v wineserver
    elif [[ -x /usr/lib/wine/wineserver64 ]]; then
        printf '/usr/lib/wine/wineserver64\n'
    elif [[ -x /usr/lib/wine/wineserver ]]; then
        printf '/usr/lib/wine/wineserver\n'
    else
        printf '\n'
    fi
}

is_new_wow64_runner() {
    local rbin="$1"
    if [[ -z "$rbin" || ! -x "$rbin" ]]; then
        return 1
    fi
    local root_dir
    root_dir="$(cd "$(dirname "$rbin")/.." && pwd)"
    if [[ -f "$root_dir/lib/wine/i386-windows/ntdll.dll" \
       && -f "$root_dir/lib/wine/x86_64-unix/ntdll.so" \
       && ( -f "$root_dir/lib/wine/x86_64-windows/wow64cpu.dll" || ! -d "$root_dir/lib/wine/i386-unix" ) ]]; then
        return 0
    fi
    for libdir in "$root_dir/lib/x86_64-linux-gnu/wine" /usr/lib/x86_64-linux-gnu/wine /usr/lib64/wine; do
        if [[ "$rbin" == /usr/* && -f "$libdir/i386-windows/ntdll.dll" && -f "$libdir/x86_64-windows/wow64cpu.dll" && -f "$libdir/x86_64-unix/ntdll.so" && ! -d "$libdir/i386-unix" ]]; then
            return 0
        fi
    done
    return 1
}

install_portable_wow64() {
    local dest_dir="$WOW64_BASE_DIR/wine-${WOW64_VERSION}-amd64-wow64"
    if [[ -x "$dest_dir/bin/wine" ]]; then
        echo "[wow64] Portable Wine ${WOW64_VERSION} New WoW64 already installed at: $dest_dir"
        WINE_RUNNER="$dest_dir/bin/wine"
        return 0
    fi
    mkdir -p "$WOW64_BASE_DIR"
    local archive_path="$WOW64_LOCAL_TAR"
    local cleanup_tar=0
    if [[ -z "$archive_path" || ! -f "$archive_path" ]]; then
        archive_path="$WOW64_BASE_DIR/wine-${WOW64_VERSION}-amd64-wow64.tar.xz"
        if [[ ! -f "$archive_path" ]]; then
            echo "[wow64] Downloading portable Wine ${WOW64_VERSION} New WoW64 (amd64-wow64, pure 64-bit syscalls)..."
            echo "        Source: $WOW64_URL"
            curl -fL --retry 3 ${CURL_USER_AGENT:+-A "$CURL_USER_AGENT"} \
                -o "$archive_path.part" "$WOW64_URL"
            mv "$archive_path.part" "$archive_path"
            cleanup_tar=1
        fi
    fi
    if [[ -n "$WOW64_SHA256" ]]; then
        local actual_sha
        actual_sha="$(sha256sum "$archive_path" | awk '{print $1}')"
        if [[ "${actual_sha,,}" != "${WOW64_SHA256,,}" ]]; then
            [[ "$cleanup_tar" -eq 1 ]] && rm -f "$archive_path"
            echo "[ERROR] Wine WoW64 archive SHA-256 mismatch: expected $WOW64_SHA256, got $actual_sha" >&2
            exit 1
        fi
        echo "[wow64] Verified Wine WoW64 archive SHA-256: $actual_sha"
    fi
    echo "[wow64] Extracting $(basename "$archive_path") -> $WOW64_BASE_DIR ..."
    tar -xJf "$archive_path" --touch -C "$WOW64_BASE_DIR"
    if [[ "$cleanup_tar" -eq 1 ]]; then
        rm -f "$archive_path"
    fi
    if [[ ! -x "$dest_dir/bin/wine" ]]; then
        echo "[ERROR] Extracted archive did not produce $dest_dir/bin/wine" >&2
        exit 1
    fi
    WINE_RUNNER="$dest_dir/bin/wine"
    echo "[wow64] Installed Wine New WoW64 runner: $WINE_RUNNER"
}

install_distro_deps() {
    local sudo_cmd=""
    if [[ "$(id -u)" -ne 0 ]]; then
        sudo_cmd="sudo"
    fi
    if command -v apt-get >/dev/null 2>&1; then
        if [[ "$INSTALL_WOW64" -eq 1 ]]; then
            echo "[deps] Detected Debian/Ubuntu (apt-get). Installing 64-bit Mesa OpenGL/EGL + Xvfb (New WoW64 needs zero :i386 packages)..."
            $sudo_cmd apt-get update -qq
            DEBIAN_FRONTEND=noninteractive $sudo_cmd apt-get install -y \
                libgl1-mesa-dri libglx-mesa0 libegl1 libegl-mesa0 libgbm1 \
                libx11-6 libxext6 libxrender1 libxcursor1 libxrandr2 libxi6 libfreetype6 \
                xvfb xauth x11-apps xz-utils curl lua5.4 libstorm9
        else
            echo "[deps] Detected Debian/Ubuntu (apt-get). Enabling i386 & installing Wine32 + Mesa OpenGL/EGL + Xvfb..."
            $sudo_cmd dpkg --add-architecture i386
            $sudo_cmd apt-get update -qq
            DEBIAN_FRONTEND=noninteractive $sudo_cmd apt-get install -y \
                wine wine64 wine32:i386 libgl1-mesa-dri libgl1-mesa-dri:i386 libglx-mesa0:i386 libegl1 libegl-mesa0 \
                xvfb xauth x11-apps lua5.4 libstorm9
        fi
    elif command -v dnf >/dev/null 2>&1; then
        if [[ "$INSTALL_WOW64" -eq 1 ]]; then
            $sudo_cmd dnf install -y mesa-dri-drivers mesa-libGL mesa-libEGL xorg-x11-server-Xvfb xz curl lua
        else
            $sudo_cmd dnf install -y wine wine-core.i686 mesa-dri-drivers.i686 mesa-libGL.i686 mesa-libEGL xorg-x11-server-Xvfb lua
        fi
    elif command -v pacman >/dev/null 2>&1; then
        if [[ "$INSTALL_WOW64" -eq 1 ]]; then
            $sudo_cmd pacman -Sy --noconfirm mesa libglvnd xorg-server-xvfb xz curl lua
        else
            $sudo_cmd pacman -Sy --noconfirm wine lib32-mesa lib32-libglvnd xorg-server-xvfb lua
        fi
    else
        echo "[ERROR] Unsupported package manager for automatic --install-deps." >&2
        exit 1
    fi
}

echo "========================================================================"
echo " YDWE-Linux — Wine (New WoW64 / i386) + Xvfb + Warcraft III 1.27 Setup "
echo "========================================================================"

if [[ "$INSTALL_DEPS" -eq 1 ]]; then
    install_distro_deps
fi

if [[ "$INSTALL_WOW64" -eq 1 ]]; then
    install_portable_wow64
fi

if [[ -z "$WINE_RUNNER" ]]; then
    DEFAULT_WOW64_BIN="$WOW64_BASE_DIR/wine-${WOW64_VERSION}-amd64-wow64/bin/wine"
    if [[ -x "$DEFAULT_WOW64_BIN" ]]; then
        WINE_RUNNER="$DEFAULT_WOW64_BIN"
    else
        WINE_RUNNER="wine"
    fi
fi

RUNNER_BIN="$(resolve_runner_bin "$WINE_RUNNER")"
NEW_WOW64_MODE=0
if [[ -n "$RUNNER_BIN" ]] && is_new_wow64_runner "$RUNNER_BIN"; then
    NEW_WOW64_MODE=1
    WINE_RUNNER="$RUNNER_BIN"
fi

echo "[1/4] Auditing Wine architecture, OpenGL/EGL & Xvfb runtime dependencies..."
MISSING=0

if [[ -n "$RUNNER_BIN" ]]; then
    echo "  [OK] Wine Runner : $("$RUNNER_BIN" --version 2>/dev/null || echo 'installed') ($RUNNER_BIN)"
else
    echo "  [MISSING] Wine executable '$WINE_RUNNER' not found"
    MISSING=$((MISSING + 1))
fi

if [[ "$NEW_WOW64_MODE" -eq 1 ]]; then
    echo "  [OK] Architecture: Wine New WoW64 (64-bit ELF + wow64cpu.dll PE32 thunking; zero :i386 packages needed)"
    HAS_GL64=0
    for cand in /usr/lib/x86_64-linux-gnu/libGL.so.1 /usr/lib64/libGL.so.1 /lib/x86_64-linux-gnu/libGL.so.1; do
        if [[ -e "$cand" ]]; then
            HAS_GL64=1
            echo "  [OK] 64-bit Mesa/GLVND OpenGL library: $cand"
            break
        fi
    done
    if [[ "$HAS_GL64" -eq 0 ]]; then
        echo "  [WARN] 64-bit libGL.so.1 not detected in standard paths (install libgl1-mesa-dri for -opengl)"
    fi

    HAS_EGL64=0
    for cand in /usr/lib/x86_64-linux-gnu/libEGL.so.1 /usr/lib64/libEGL.so.1 /lib/x86_64-linux-gnu/libEGL.so.1; do
        if [[ -e "$cand" ]]; then
            HAS_EGL64=1
            echo "  [OK] 64-bit Mesa/GLVND EGL library   : $cand"
            break
        fi
    done
    if [[ "$HAS_EGL64" -eq 0 ]]; then
        echo "  [WARN] 64-bit libEGL.so.1 not detected (install libegl1 / libegl-mesa0 for Wine 9+/11+ OpenGL WGL)"
    fi
else
    HAS_I386_LOADER=0
    if [[ -e /lib/ld-linux.so.2 || -e /lib32/ld-linux.so.2 || -e /lib/i386-linux-gnu/ld-linux.so.2 ]]; then
        HAS_I386_LOADER=1
        echo "  [OK] 32-bit i386 glibc runtime loader present"
    else
        echo "  [MISSING] 32-bit i386 libc runtime (ld-linux.so.2)"
        MISSING=$((MISSING + 1))
    fi

    HAS_WINE32_NTDLL=0
    RUNNER_ROOT=""
    if [[ -n "$RUNNER_BIN" ]]; then
        RUNNER_ROOT="$(cd "$(dirname "$RUNNER_BIN")/.." && pwd)"
    fi
    for cand in \
        ${RUNNER_ROOT:+"$RUNNER_ROOT/lib/wine/i386-unix/ntdll.so"} \
        ${RUNNER_ROOT:+"$RUNNER_ROOT/lib/i386-linux-gnu/wine/i386-unix/ntdll.so"} \
        /usr/lib/i386-linux-gnu/wine/i386-unix/ntdll.so \
        /usr/lib32/wine/i386-unix/ntdll.so \
        /usr/lib/wine/i386-unix/ntdll.so; do
        if [[ -n "$cand" && -f "$cand" ]]; then
            HAS_WINE32_NTDLL=1
            echo "  [OK] 32-bit Wine i386-unix module: $cand"
            break
        fi
    done
    if [[ "$HAS_WINE32_NTDLL" -eq 0 ]]; then
        echo "  [MISSING] 32-bit Wine module (i386-unix/ntdll.so) required by legacy multiarch Wine"
        MISSING=$((MISSING + 1))
    fi

    HAS_GL32=0
    for cand in /usr/lib/i386-linux-gnu/libGL.so.1 /usr/lib32/libGL.so.1 /lib/i386-linux-gnu/libGL.so.1; do
        if [[ -e "$cand" ]]; then
            HAS_GL32=1
            echo "  [OK] 32-bit Mesa/GLVND OpenGL library: $cand"
            break
        fi
    done
    if [[ "$HAS_GL32" -eq 0 ]]; then
        echo "  [WARN] 32-bit libGL.so.1 not detected in standard paths (install libgl1-mesa-dri:i386 for -opengl)"
    fi
fi

if command -v xvfb-run >/dev/null 2>&1 && command -v Xvfb >/dev/null 2>&1; then
    echo "  [OK] Headless virtual X11 server: $(command -v Xvfb) + xvfb-run"
else
    echo "  [WARN] Xvfb / xvfb-run not installed (needed only on headless Linux servers without a desktop DISPLAY)"
fi

if [[ "$MISSING" -gt 0 ]]; then
    echo ""
    echo "[ERROR] Missing $MISSING required Wine dependency item(s)." >&2
    echo "        Option 1 (Zero :i386 packages, works in containers): re-run with --install-wow64" >&2
    echo "        Option 2 (Distro multiarch packages): re-run with --install-deps" >&2
    exit 1
fi

# Live 32-bit PE / socket syscall probe
WINESERVER_BIN="$(find_wineserver_for_runner "$RUNNER_BIN")"
PROBE_TMP="$(mktemp)"
PROBE_EXE="cmd.exe"
if [[ "$NEW_WOW64_MODE" -eq 1 && -f "$TARGET_PREFIX/drive_c/windows/syswow64/cmd.exe" ]]; then
    PROBE_EXE="$TARGET_PREFIX/drive_c/windows/syswow64/cmd.exe"
fi
WINEPREFIX="$TARGET_PREFIX" WINEDEBUG=-all WINEDLLOVERRIDES="mscoree,mshtml=" WINESERVER="${WINESERVER_BIN:-}" \
    timeout -k 2s 15s "$RUNNER_BIN" "$PROBE_EXE" /c "echo PE32_EXEC_OK" >"$PROBE_TMP" 2>&1 </dev/null || true
if [[ -n "$WINESERVER_BIN" ]]; then
    WINEPREFIX="$TARGET_PREFIX" "$WINESERVER_BIN" -k >/dev/null 2>&1 || true
fi
PROBE_OUT="$(cat "$PROBE_TMP")"
rm -f "$PROBE_TMP"

IA32_SECCOMP_BLOCKED=0
if [[ "$PROBE_OUT" == *"socket : Operation not permitted"* ]]; then
    IA32_SECCOMP_BLOCKED=1
    echo "  [WARN] Container seccomp blocked legacy 32-bit IA-32 SYS_socketcall ('socket : Operation not permitted')."
    echo "         Tip: Re-run with '--install-wow64' to auto-install Wine ${WOW64_VERSION} New WoW64 (100% 64-bit syscalls) and bypass this restriction!"
elif [[ "$PROBE_OUT" == *"PE32_EXEC_OK"* ]]; then
    if [[ "$NEW_WOW64_MODE" -eq 1 ]]; then
        echo "  [OK] Wine New WoW64 32-bit PE execution verified via pure 64-bit Linux syscalls"
    else
        echo "  [OK] 32-bit Windows PE & kernel IA-32 socket execution verified"
    fi
fi

if [[ "$CHECK_ONLY" -eq 1 ]]; then
    echo ""
    echo "[check-only] Environment audit complete."
    exit 0
fi

if [[ -z "$WAR3_PATH" ]]; then
    if [[ -x "$YDWE_BIN" ]]; then
        EXISTING_W3="$("$YDWE_BIN" config get Linux.Warcraft3Path 2>/dev/null || true)"
        if [[ -n "$EXISTING_W3" && -d "$EXISTING_W3" ]]; then
            WAR3_PATH="$EXISTING_W3"
        fi
    fi
fi

if [[ -z "$WAR3_PATH" ]]; then
    echo "[ERROR] Please provide your Warcraft III directory via --war3-path <dir> (or set YDWE_WAR3_PATH)." >&2
    exit 1
fi

if [[ ! -d "$WAR3_PATH" ]]; then
    echo "[ERROR] Warcraft III directory does not exist: $WAR3_PATH" >&2
    exit 1
fi
WAR3_ABS="$(cd "$WAR3_PATH" && pwd)"

echo ""
echo "[2/4] Validating Warcraft III client directory: $WAR3_ABS"
WAR3_EXE="$(find_ci_entry "$WAR3_ABS" "War3.exe")"
GAME_DLL="$(find_ci_entry "$WAR3_ABS" "Game.dll")"
WAR3_MPQ="$(find_ci_entry "$WAR3_ABS" "war3.mpq")"
PATCH_MPQ="$(find_ci_entry "$WAR3_ABS" "War3Patch.mpq")"

if [[ -z "$WAR3_EXE" || -z "$GAME_DLL" || -z "$WAR3_MPQ" ]]; then
    echo "[ERROR] Invalid Warcraft III directory (missing War3.exe, Game.dll, or war3.mpq): $WAR3_ABS" >&2
    exit 1
fi
echo "  [OK] Executable : $(basename "$WAR3_EXE")"
echo "  [OK] Engine DLL : $(basename "$GAME_DLL")"
echo "  [OK] Base MPQ   : $(basename "$WAR3_MPQ")${PATCH_MPQ:+ + $(basename "$PATCH_MPQ")}"

echo ""
echo "[3/4] Initializing Wine prefix & injecting Warcraft III / WorldEdit registry keys..."
mkdir -p "$TARGET_PREFIX"
TARGET_PREFIX_ABS="$(cd "$TARGET_PREFIX" && pwd)"

REG_WINE_BIN="$RUNNER_BIN"
if [[ "$IA32_SECCOMP_BLOCKED" -eq 1 ]]; then
    if command -v wine64 >/dev/null 2>&1; then
        REG_WINE_BIN="$(command -v wine64)"
    elif [[ -x /usr/lib/wine/wine64 ]]; then
        REG_WINE_BIN="/usr/lib/wine/wine64"
    fi
fi

export WINEPREFIX="$TARGET_PREFIX_ABS"
export WINEDEBUG="-all"
export WINEDLLOVERRIDES="mscoree,mshtml="
DEFAULT_HOST_LOCALE="C.UTF-8"
locale -a 2>/dev/null | grep -qi '^zh_CN\.utf-*8$' && DEFAULT_HOST_LOCALE="zh_CN.UTF-8"
WINE_LOCALE="${YDWE_WINE_LANG:-$DEFAULT_HOST_LOCALE}"
run_wine_reg() {
    LANG="$WINE_LOCALE" LC_ALL="$WINE_LOCALE" "$REG_WINE_BIN" reg "$@" 2>/dev/null
}
if [[ -n "$WINESERVER_BIN" ]]; then
    export WINESERVER="$WINESERVER_BIN"
fi

WIN_WAR3_PATH="Z:${WAR3_ABS//\//\\}"

if [[ "$MUTE_AUDIO" == "auto" ]]; then
    if [[ -z "${DISPLAY:-}" && ! -e /dev/snd/pcmC0D0p ]]; then
        MUTE_AUDIO="1"
    else
        MUTE_AUDIO="0"
    fi
fi

# Core Warcraft III registry configuration
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III" /v "Allow Local Files" /t REG_DWORD /d 1 /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III" /v "InstallPath" /t REG_SZ /d "$WIN_WAR3_PATH" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III" /v "InstallPathX" /t REG_SZ /d "$WIN_WAR3_PATH" /f >/dev/null 2>&1 </dev/null

# Skip first-run Movies\TutorialIn.mpq DirectShow video filter crash under Wine
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Misc" /v "seenintromovie" /t REG_DWORD /d 1 /f >/dev/null 2>&1 </dev/null

# Video & Audio defaults
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Video" /v "reswidth" /t REG_DWORD /d "$RES_W" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Video" /v "resheight" /t REG_DWORD /d "$RES_H" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Video" /v "windowwidth" /t REG_DWORD /d "$RES_W" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Video" /v "windowheight" /t REG_DWORD /d "$RES_H" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Video" /v "cinematicbpp" /t REG_DWORD /d 32 /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Sound" /v "nomidi" /t REG_DWORD /d "$MUTE_AUDIO" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\Warcraft III\\Sound" /v "nosound" /t REG_DWORD /d "$MUTE_AUDIO" /f >/dev/null 2>&1 </dev/null

# Simplified Chinese (CP936 / LCID 0804) NLS defaults so zhCN War3 1.27a launches cleanly on English/C.UTF-8 Linux hosts
run_wine_reg add "HKLM\\System\\CurrentControlSet\\Control\\Nls\\CodePage" /v "ACP" /t REG_SZ /d "936" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKLM\\System\\CurrentControlSet\\Control\\Nls\\CodePage" /v "OEMCP" /t REG_SZ /d "936" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKLM\\System\\CurrentControlSet\\Control\\Nls\\CodePage" /v "MACCP" /t REG_SZ /d "10008" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKLM\\System\\CurrentControlSet\\Control\\Nls\\Language" /v "InstallLanguage" /t REG_SZ /d "0804" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKLM\\System\\CurrentControlSet\\Control\\Nls\\Language" /v "Default" /t REG_SZ /d "0804" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Control Panel\\International" /v "Locale" /t REG_SZ /d "00000804" /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Control Panel\\International" /v "LocaleName" /t REG_SZ /d "zh-CN" /f >/dev/null 2>&1 </dev/null

# WorldEdit EULA & UI defaults (matching script/ydwe/ydwe_on_startup.lua)
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\WorldEdit" /v "Has Been Run" /t REG_DWORD /d 1 /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\WorldEdit" /v "Visible UI Elements" /t REG_DWORD /d 43 /f >/dev/null 2>&1 </dev/null
run_wine_reg add "HKCU\\Software\\Blizzard Entertainment\\WorldEdit" /v "New Map On Startup" /t REG_DWORD /d 0 /f >/dev/null 2>&1 </dev/null

# Link installed system CJK fonts into Wine Fonts directory so Chinese UI/dialogs render cleanly
WINE_FONTS_DIR="$TARGET_PREFIX_ABS/drive_c/windows/Fonts"
mkdir -p "$WINE_FONTS_DIR"
if [[ -d /usr/share/fonts ]]; then
    while IFS= read -r font_file; do
        [[ -z "$font_file" ]] && continue
        base_fn="$(basename "$font_file")"
        if [[ ! -e "$WINE_FONTS_DIR/$base_fn" ]]; then
            ln -s "$font_file" "$WINE_FONTS_DIR/$base_fn" 2>/dev/null || true
        fi
    done < <(find /usr/share/fonts -type f \( -iname "*CJK*" -o -iname "*wqy*" -o -iname "*DroidSansFallback*" \) 2>/dev/null | head -n 6)
fi

QUERY_TMP="$(mktemp)"
run_wine_reg query "HKCU\\Software\\Blizzard Entertainment\\Warcraft III" /v "Allow Local Files" >"$QUERY_TMP" 2>&1 </dev/null || true
if [[ -n "$WINESERVER_BIN" ]]; then
    "$WINESERVER_BIN" -k >/dev/null 2>&1 || true
fi
QUERY_ALF="$(cat "$QUERY_TMP")"
rm -f "$QUERY_TMP"

if [[ "$QUERY_ALF" != *"0x1"* ]]; then
    echo "[ERROR] Failed to verify 'Allow Local Files = 0x1' in Wine registry:" >&2
    echo "$QUERY_ALF" >&2
    exit 1
fi
echo "  [OK] WinePrefix        : $TARGET_PREFIX_ABS"
echo "  [OK] WineRunner        : $WINE_RUNNER"
echo "  [OK] Allow Local Files : 0x1 (enabled for JASS Preload IO & local MPQ overrides)"
echo "  [OK] Intro Movie Guard : seenintromovie = 0x1 (bypasses DirectShow TutorialIn.mpq crash)"
echo "  [OK] Chinese Locale    : CP936 / LCID 0804 + CJK font links configured"
echo "  [OK] InstallPath       : $WIN_WAR3_PATH"
echo "  [OK] Video & Audio     : ${RES_W}x${RES_H} (${RENDERER}, nosound=${MUTE_AUDIO})"
echo "  [OK] WorldEdit EULA    : Suppressed (Has Been Run = 1)"

echo ""
echo "[4/4] Binding Warcraft3Path & Wine configuration into YDWE-Linux..."
if [[ ! -x "$YDWE_BIN" ]]; then
    echo "  [INFO] Native './ydwe' binary not built yet; running 'make build'..."
    make -C "$REPO_ROOT" build
fi

"$YDWE_BIN" config set "Linux.Warcraft3Path=$WAR3_ABS"
"$YDWE_BIN" config set "Linux.WineRunner=$WINE_RUNNER"
"$YDWE_BIN" config set "Linux.WinePrefix=$TARGET_PREFIX_ABS"
"$YDWE_BIN" config set "MapTest.LaunchRenderingEngine=$RENDERER"
"$YDWE_BIN" config set "MapTest.LaunchWindowed=1"

echo ""
"$YDWE_BIN" mpq-read --mounts
echo "========================================================================"
echo " Setup Complete! Test any map via: ./ydwe test-map <path/to/map.w3x>    "
echo "========================================================================"
