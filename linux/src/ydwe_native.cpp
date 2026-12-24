#include <iconv.h>
#include <cctype>
#include <memory>
#include <lua.hpp>
#include <StormLib.h>
#include <filesystem>
#include <string>
#include <vector>
#include <algorithm>
#include <chrono>
#include <thread>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <unistd.h>
#include <sys/wait.h>

namespace fs = std::filesystem;

extern "C" {
uint32_t SStrHash2(uint8_t *key);
}

static std::string norm_slashes(std::string s) {
    std::replace(s.begin(), s.end(), '\\', '/');
    return s;
}

static std::string to_lower_ascii(std::string s) {
    for (char& c : s) if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    return s;
}

static fs::path resolve_ci(const fs::path& in_p) {
    std::error_code ec;
    if (in_p.empty() || fs::exists(in_p, ec)) return in_p;
    fs::path cur;
    bool first = true;
    for (const auto& part : in_p) {
        std::string ps = part.string();
        if (first) {
            first = false;
            if (ps == "/") { cur = "/"; continue; }
            cur = part;
            continue;
        }
        if (ps.empty() || ps == ".") continue;
        if (ps == "..") { cur = cur.parent_path(); continue; }
        fs::path direct = cur.empty() ? fs::path(part) : (cur / part);
        if (fs::exists(direct, ec)) {
            cur = direct;
            continue;
        }
        fs::path scan_dir = cur.empty() ? fs::path(".") : cur;
        bool matched = false;
        if (fs::is_directory(scan_dir, ec)) {
            std::string target_l = to_lower_ascii(ps);
            for (const auto& entry : fs::directory_iterator(scan_dir, ec)) {
                if (to_lower_ascii(entry.path().filename().string()) == target_l) {
                    cur = cur.empty() ? entry.path().filename() : (cur / entry.path().filename());
                    matched = true;
                    break;
                }
            }
        }
        if (!matched) {
            cur = direct;
        }
    }
    return cur.empty() ? in_p : cur;
}

extern "C" int lua_resolve_ci_path(lua_State* L) {
    const char* s = luaL_checkstring(L, 1);
    fs::path p = resolve_ci(fs::path(norm_slashes(s)));
    std::string out = p.string();
    lua_pushlstring(L, out.data(), out.size());
    return 1;
}

// ==================== bee.filesystem ====================
struct LuaPath {
    fs::path p;
};

static const char* PATH_MT = "bee::filesystem::path";

static fs::path to_fspath(lua_State* L, int idx) {
    if (lua_isuserdata(L, idx)) {
        void* p = luaL_testudata(L, idx, PATH_MT);
        if (!p) p = luaL_testudata(L, idx, "bee::filesystem");
        if (p) return ((LuaPath*)p)->p;
    }
    const char* s = luaL_checkstring(L, idx);
    return fs::path(norm_slashes(s));
}

static int push_fspath(lua_State* L, const fs::path& p) {
    void* mem = lua_newuserdata(L, sizeof(LuaPath));
    new (mem) LuaPath{ fs::path(norm_slashes(p.string())) };
    luaL_getmetatable(L, PATH_MT);
    lua_setmetatable(L, -2);
    return 1;
}

static int path_gc(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    lp->~LuaPath();
    return 0;
}

static int path_string(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    std::string s = lp->p.string();
    lua_pushlstring(L, s.data(), s.size());
    return 1;
}

static int path_div(lua_State* L) {
    fs::path a = to_fspath(L, 1);
    fs::path b = to_fspath(L, 2);
    return push_fspath(L, a / b);
}

static int path_eq(lua_State* L) {
    fs::path a = to_fspath(L, 1);
    fs::path b = to_fspath(L, 2);
    lua_pushboolean(L, a == b);
    return 1;
}

static int path_parent(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    return push_fspath(L, lp->p.parent_path());
}

static int path_filename(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    return push_fspath(L, lp->p.filename());
}

static int path_stem(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    return push_fspath(L, lp->p.stem());
}

static int path_extension(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    return push_fspath(L, lp->p.extension());
}

static int path_replace_extension(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    fs::path ext = lua_isnoneornil(L, 2) ? fs::path() : to_fspath(L, 2);
    lp->p.replace_extension(ext);
    lua_pushvalue(L, 1);
    return 1;
}


static int path_is_absolute(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    lua_pushboolean(L, lp->p.is_absolute());
    return 1;
}
static int path_is_relative(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    lua_pushboolean(L, lp->p.is_relative());
    return 1;
}
static int path_empty(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    lua_pushboolean(L, lp->p.empty());
    return 1;
}

static int path_remove_filename(lua_State* L) {
    auto* lp = (LuaPath*)luaL_checkudata(L, 1, PATH_MT);
    lp->p.remove_filename();
    lua_pushvalue(L, 1);
    return 1;
}

static int dir_iter_next(lua_State* L) {
    auto* vec = (std::vector<fs::path>*)lua_touserdata(L, lua_upvalueindex(1));
    int idx = (int)lua_tointeger(L, lua_upvalueindex(2));
    if (idx >= (int)vec->size()) return 0;
    lua_pushinteger(L, idx + 1);
    lua_replace(L, lua_upvalueindex(2));
    return push_fspath(L, (*vec)[idx]);
}

static int dir_vec_gc(lua_State* L) {
    auto* vec = (std::vector<fs::path>*)lua_touserdata(L, 1);
    vec->~vector();
    return 0;
}

static int make_dir_iter(lua_State* L, const fs::path& dir) {
    void* mem = lua_newuserdata(L, sizeof(std::vector<fs::path>));
    auto* vec = new (mem) std::vector<fs::path>();
    if (luaL_newmetatable(L, "bee::dir_vec")) {
        lua_pushcfunction(L, dir_vec_gc);
        lua_setfield(L, -2, "__gc");
    }
    lua_setmetatable(L, -2);
    std::error_code ec;
    for (auto const& entry : fs::directory_iterator(dir, ec)) {
        vec->push_back(entry.path());
    }
    std::sort(vec->begin(), vec->end());
    lua_pushinteger(L, 0);
    lua_pushcclosure(L, dir_iter_next, 2);
    return 1;
}

static int path_list_directory(lua_State* L) {
    return make_dir_iter(L, to_fspath(L, 1));
}

static int fs_pairs(lua_State* L) {
    return make_dir_iter(L, to_fspath(L, 1));
}

static int fs_path_ctor(lua_State* L) {
    if (lua_isnoneornil(L, 1)) return push_fspath(L, fs::path());
    return push_fspath(L, to_fspath(L, 1));
}

static int fs_exists(lua_State* L) {
    std::error_code ec;
    lua_pushboolean(L, fs::exists(resolve_ci(to_fspath(L, 1)), ec));
    return 1;
}

static int fs_is_directory(lua_State* L) {
    std::error_code ec;
    lua_pushboolean(L, fs::is_directory(resolve_ci(to_fspath(L, 1)), ec));
    return 1;
}

static int fs_create_directories(lua_State* L) {
    std::error_code ec;
    fs::path p = to_fspath(L, 1);
    if (p.empty()) { lua_pushboolean(L, 1); return 1; }
    bool ok = fs::create_directories(p, ec) || fs::is_directory(p, ec);
    lua_pushboolean(L, ok);
    return 1;
}

static int fs_copy_file(lua_State* L) {
    fs::path src = resolve_ci(to_fspath(L, 1));
    fs::path dst = to_fspath(L, 2);
    bool overwrite = lua_toboolean(L, 3) || (lua_isinteger(L, 3) && lua_tointeger(L, 3) != 0);
    std::error_code ec;
    if (!dst.parent_path().empty()) fs::create_directories(dst.parent_path(), ec);
    auto opt = overwrite ? fs::copy_options::overwrite_existing : fs::copy_options::none;
    bool ok = fs::copy_file(src, dst, opt, ec);
    if (!ok) return luaL_error(L, "copy_file failed: %s -> %s (%s)", src.c_str(), dst.c_str(), ec.message().c_str());
    lua_pushboolean(L, 1);
    return 1;
}

static int fs_remove(lua_State* L) {
    std::error_code ec;
    lua_pushboolean(L, fs::remove(to_fspath(L, 1), ec));
    return 1;
}

static int fs_remove_all(lua_State* L) {
    std::error_code ec;
    auto n = fs::remove_all(to_fspath(L, 1), ec);
    lua_pushinteger(L, (lua_Integer)n);
    return 1;
}

static int fs_current_path(lua_State* L) {
    std::error_code ec;
    if (!lua_isnoneornil(L, 1)) {
        fs::current_path(to_fspath(L, 1), ec);
    }
    return push_fspath(L, fs::current_path(ec));
}


static int fs_relative(lua_State* L) {
    std::error_code ec;
    fs::path p = to_fspath(L, 1);
    fs::path base = lua_isnoneornil(L, 2) ? fs::current_path(ec) : to_fspath(L, 2);
    return push_fspath(L, fs::relative(p, base, ec));
}

static int fs_absolute(lua_State* L) {
    std::error_code ec;
    fs::path p = to_fspath(L, 1);
    if (!lua_isnoneornil(L, 2)) {
        fs::path base = to_fspath(L, 2);
        return push_fspath(L, fs::weakly_canonical(fs::absolute(base / p, ec), ec));
    }
    return push_fspath(L, fs::absolute(p, ec));
}

static int fs_dll_path(lua_State* L) {
    const char* env = std::getenv("YDWE_ROOT");
    if (env && *env) return push_fspath(L, fs::path(env) / "bin" / "ydwe_native.so");
    std::error_code ec;
    return push_fspath(L, fs::read_symlink("/proc/self/exe", ec));
}

static int path_permissions(lua_State* L) {
    std::error_code ec;
    auto st = fs::status(to_fspath(L, 1), ec);
    if (ec) { lua_pushinteger(L, 0644); return 1; }
    lua_pushinteger(L, (lua_Integer)st.permissions());
    return 1;
}

static int path_add_permissions(lua_State* L) {
    std::error_code ec;
    fs::permissions(to_fspath(L, 1), (fs::perms)luaL_checkinteger(L, 2), fs::perm_options::add, ec);
    lua_pushboolean(L, !ec);
    return 1;
}

static int fs_exe_path(lua_State* L) {
    const char* env = std::getenv("YDWE_EXE_PATH");
    if (env && *env) return push_fspath(L, fs::path(env));
    std::error_code ec;
    return push_fspath(L, fs::read_symlink("/proc/self/exe", ec));
}

static int fs_ydwe_path(lua_State* L) {
    const char* env = std::getenv("YDWE_ROOT");
    if (env && *env) return push_fspath(L, fs::path(env));
    return push_fspath(L, fs::current_path());
}

static int fs_last_write_time(lua_State* L) {
    std::error_code ec;
    auto ftime = fs::last_write_time(to_fspath(L, 1), ec);
    if (ec) { lua_pushinteger(L, 0); return 1; }
    auto secs = std::chrono::duration_cast<std::chrono::seconds>(ftime.time_since_epoch()).count();
    lua_pushinteger(L, (lua_Integer)secs);
    return 1;
}

// ==================== Native StormLib (libstorm9) ====================
struct MpqHandle { HANDLE h; std::shared_ptr<bool> alive; std::string final_path; std::string temp_mpq_path; std::vector<char> prefix512; bool is_created; };
struct MpqRFile  { HANDLE h; std::shared_ptr<bool> alive; };
struct MpqWFile  { HANDLE h; std::shared_ptr<bool> alive; };

static int rfile_size(lua_State* L) {
    auto* rf = (MpqRFile*)luaL_checkudata(L, 1, "storm::rfile");
    if (!rf->h) { lua_pushinteger(L, 0); return 1; }
    DWORD hi = 0;
    DWORD lo = SFileGetFileSize(rf->h, &hi);
    if (lo == SFILE_INVALID_SIZE) { lua_pushinteger(L, 0); return 1; }
    uint64_t sz = ((uint64_t)hi << 32) | lo;
    lua_pushinteger(L, (lua_Integer)sz);
    return 1;
}

static int rfile_read(lua_State* L) {
    auto* rf = (MpqRFile*)luaL_checkudata(L, 1, "storm::rfile");
    if (!rf->h) { lua_pushnil(L); return 1; }
    DWORD hi = 0;
    DWORD total = SFileGetFileSize(rf->h, &hi);
    size_t n = lua_isnoneornil(L, 2) ? (size_t)total : (size_t)luaL_checkinteger(L, 2);
    std::vector<char> buf(n > 0 ? n : 1);
    DWORD read_bytes = 0;
    if (n > 0 && !SFileReadFile(rf->h, buf.data(), (DWORD)n, &read_bytes, nullptr)) {
        if (GetLastError() != ERROR_HANDLE_EOF) { lua_pushnil(L); return 1; }
    }
    lua_pushlstring(L, buf.data(), read_bytes);
    return 1;
}

static int rfile_close(lua_State* L) {
    auto* rf = (MpqRFile*)luaL_checkudata(L, 1, "storm::rfile");
    if (rf->h && rf->alive && *rf->alive) { SFileCloseFile(rf->h); }
    rf->h = nullptr;
    return 0;
}
static int rfile_gc(lua_State* L) {
    auto* rf = (MpqRFile*)luaL_checkudata(L, 1, "storm::rfile");
    if (rf->h && rf->alive && *rf->alive) { SFileCloseFile(rf->h); }
    rf->h = nullptr;
    rf->~MpqRFile();
    return 0;
}

static int wfile_write(lua_State* L) {
    auto* wf = (MpqWFile*)luaL_checkudata(L, 1, "storm::wfile");
    if (!wf->h) { lua_pushboolean(L, 0); return 1; }
    size_t len = 0;
    const char* data = luaL_checklstring(L, 2, &len);
    bool ok = SFileWriteFile(wf->h, data, (DWORD)len, MPQ_COMPRESSION_ZLIB);
    lua_pushboolean(L, ok);
    return 1;
}

static int wfile_close(lua_State* L) {
    auto* wf = (MpqWFile*)luaL_checkudata(L, 1, "storm::wfile");
    if (wf->h && wf->alive && *wf->alive) { SFileFinishFile(wf->h); }
    wf->h = nullptr;
    return 0;
}
static int wfile_gc(lua_State* L) {
    auto* wf = (MpqWFile*)luaL_checkudata(L, 1, "storm::wfile");
    if (wf->h && wf->alive && *wf->alive) { SFileFinishFile(wf->h); }
    wf->h = nullptr;
    wf->~MpqWFile();
    return 0;
}

static int mpq_close(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    if (ar->h && ar->alive && *ar->alive) {
        *ar->alive = false;
        if (!ar->is_created) {
            SFileCompactArchive(ar->h, nullptr, false);
        } else {
            SFileFlushArchive(ar->h);
        }
        SFileCloseArchive(ar->h);
        if (ar->is_created && !ar->temp_mpq_path.empty()) {
            FILE* fin = std::fopen(ar->temp_mpq_path.c_str(), "rb");
            if (fin) {
                std::fseek(fin, 0, SEEK_END);
                long sz = std::ftell(fin);
                std::fseek(fin, 0, SEEK_SET);
                std::vector<char> mpq_bytes(sz > 0 ? sz : 0);
                if (sz > 0) std::fread(mpq_bytes.data(), 1, sz, fin);
                std::fclose(fin);
                FILE* fout = std::fopen(ar->final_path.c_str(), "wb");
                if (fout) {
                    if (!ar->prefix512.empty()) {
                        std::fwrite(ar->prefix512.data(), 1, ar->prefix512.size(), fout);
                    }
                    if (!mpq_bytes.empty()) {
                        std::fwrite(mpq_bytes.data(), 1, mpq_bytes.size(), fout);
                    }
                    std::fclose(fout);
                }
            }
            std::error_code ec;
            fs::remove(ar->temp_mpq_path, ec);
        }
    }
    ar->h = nullptr;
    return 0;
}
static int mpq_gc(lua_State* L) {
    mpq_close(L);
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    ar->~MpqHandle();
    return 0;
}

static int mpq_has_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    lua_pushboolean(L, ar->h && SFileHasFile(ar->h, name));
    return 1;
}

static int mpq_remove_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    lua_pushboolean(L, ar->h && SFileRemoveFile(ar->h, name, 0));
    return 1;
}

static int mpq_add_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    fs::path p = to_fspath(L, 3);
    bool ok = ar->h && SFileAddFileEx(ar->h, p.c_str(), name,
        MPQ_FILE_COMPRESS | MPQ_FILE_REPLACEEXISTING, MPQ_COMPRESSION_ZLIB, MPQ_COMPRESSION_ZLIB);
    lua_pushboolean(L, ok);
    return 1;
}

static int mpq_extract(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    fs::path p = to_fspath(L, 3);
    std::error_code ec;
    if (!p.parent_path().empty()) fs::create_directories(p.parent_path(), ec);
    bool ok = ar->h && SFileExtractFile(ar->h, name, p.c_str(), SFILE_OPEN_FROM_MPQ);
    lua_pushboolean(L, ok);
    return 1;
}

static int mpq_open_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    HANDLE fh = nullptr;
    if (!ar->h || !SFileOpenFileEx(ar->h, name, SFILE_OPEN_FROM_MPQ, &fh)) {
        lua_pushnil(L);
        return 1;
    }
    void* mem = lua_newuserdata(L, sizeof(MpqRFile));
    new (mem) MpqRFile{ fh, ar->alive };
    luaL_getmetatable(L, "storm::rfile");
    lua_setmetatable(L, -2);
    return 1;
}

static int mpq_create_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    DWORD sz = (DWORD)luaL_checkinteger(L, 3);
    ULONGLONG ft = lua_isnoneornil(L, 4) ? 0ULL : (ULONGLONG)lua_tointeger(L, 4);
    HANDLE fh = nullptr;
    if (!ar->h || !SFileCreateFile(ar->h, name, ft, sz, SFileGetLocale(),
        (sz > 0 ? MPQ_FILE_COMPRESS : 0) | MPQ_FILE_REPLACEEXISTING, &fh)) {
        lua_pushnil(L);
        return 1;
    }
    void* mem = lua_newuserdata(L, sizeof(MpqWFile));
    new (mem) MpqWFile{ fh, ar->alive };
    luaL_getmetatable(L, "storm::wfile");
    lua_setmetatable(L, -2);
    return 1;
}

static int mpq_load_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    HANDLE fh = nullptr;
    if (!ar->h || !SFileOpenFileEx(ar->h, name, SFILE_OPEN_FROM_MPQ, &fh)) {
        lua_pushnil(L);
        return 1;
    }
    DWORD hi = 0;
    DWORD sz = SFileGetFileSize(fh, &hi);
    if (sz == SFILE_INVALID_SIZE) { SFileCloseFile(fh); lua_pushnil(L); return 1; }
    std::vector<char> buf(sz > 0 ? sz : 1);
    DWORD rd = 0;
    if (sz > 0 && !SFileReadFile(fh, buf.data(), sz, &rd, nullptr) && GetLastError() != ERROR_HANDLE_EOF) {
        SFileCloseFile(fh);
        lua_pushnil(L);
        return 1;
    }
    SFileCloseFile(fh);
    lua_pushlstring(L, buf.data(), rd);
    return 1;
}

static int mpq_save_file(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    const char* name = luaL_checkstring(L, 2);
    size_t len = 0;
    const char* data = luaL_checklstring(L, 3, &len);
    ULONGLONG ft = lua_isnoneornil(L, 4) ? 0ULL : (ULONGLONG)lua_tointeger(L, 4);
    HANDLE fh = nullptr;
    if (!ar->h || !SFileCreateFile(ar->h, name, ft, (DWORD)len, SFileGetLocale(),
        (len > 0 ? MPQ_FILE_COMPRESS : 0) | MPQ_FILE_REPLACEEXISTING, &fh)) {
        lua_pushboolean(L, 0);
        return 1;
    }
    bool ok = true;
    if (len > 0) ok = SFileWriteFile(fh, data, (DWORD)len, MPQ_COMPRESSION_ZLIB);
    SFileFinishFile(fh);
    lua_pushboolean(L, ok);
    return 1;
}


static int mpq_list_files(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    lua_newtable(L);
    if (!ar->h) return 1;
    SFILE_FIND_DATA fd{};
    HANDLE hf = SFileFindFirstFile(ar->h, "*", &fd, nullptr);
    int idx = 1;
    if (hf) {
        do {
            std::string fn = fd.cFileName;
            if (fn == "(listfile)" || fn == "(attributes)" || fn == "(signature)") continue;
            lua_pushlstring(L, fn.data(), fn.size());
            lua_rawseti(L, -2, idx++);
        } while (SFileFindNextFile(hf, &fd));
        SFileFindClose(hf);
    }
    return 1;
}

static int mpq_number_of_files(lua_State* L) {
    auto* ar = (MpqHandle*)luaL_checkudata(L, 1, "storm::archive");
    DWORD num = 0;
    if (!ar->h || !SFileGetFileInfo(ar->h, SFileMpqNumberOfFiles, &num, sizeof(num), nullptr)) {
        lua_pushinteger(L, 0);
        return 1;
    }
    lua_pushinteger(L, (lua_Integer)num);
    return 1;
}

static bool mpq_has_large_sector(const fs::path& p, std::vector<char>& prefix512) {
    FILE* f = std::fopen(p.c_str(), "rb");
    if (!f) return false;
    unsigned char buf[1024];
    std::memset(buf, 0, sizeof(buf));
    size_t n = std::fread(buf, 1, sizeof(buf), f);
    std::fclose(f);
    size_t mpq_off = 0;
    if (n >= 544 && std::memcmp(buf, "HM3W", 4) == 0 && std::memcmp(buf + 512, "MPQ\x1a", 4) == 0) {
        prefix512.assign((const char*)buf, (const char*)buf + 512);
        mpq_off = 512;
    } else if (n >= 32 && std::memcmp(buf, "MPQ\x1a", 4) == 0) {
        mpq_off = 0;
    } else {
        return false;
    }
    uint16_t block_size_pow = (uint16_t)(buf[mpq_off + 14] | (buf[mpq_off + 15] << 8));
    return block_size_pow >= 6;
}

static int storm_open(lua_State* L) {
    fs::path p = resolve_ci(to_fspath(L, 1));
    bool readonly = lua_toboolean(L, 2);
    std::vector<char> prefix;
    if (!readonly && mpq_has_large_sector(p, prefix)) {
        // StormLib 9.22 segfaults on in-place writes to wBlockSize>=6 (64KB sector) archives; migrate cleanly
        HANDLE h_old = nullptr;
        if (!SFileOpenArchive(p.c_str(), 0, STREAM_FLAG_READ_ONLY, &h_old)) {
            lua_pushnil(L);
            return 1;
        }
        struct EntryData { std::string name; std::vector<char> bytes; };
        std::vector<EntryData> items;
        SFILE_FIND_DATA fd{};
        HANDLE h_find = SFileFindFirstFile(h_old, "*", &fd, nullptr);
        if (h_find) {
            do {
                std::string fn = fd.cFileName;
                if (fn == "(listfile)" || fn == "(attributes)" || fn == "(signature)") continue;
                HANDLE fh = nullptr;
                if (SFileOpenFileEx(h_old, fn.c_str(), SFILE_OPEN_FROM_MPQ, &fh)) {
                    DWORD hi = 0, sz = SFileGetFileSize(fh, &hi);
                    if (sz != SFILE_INVALID_SIZE) {
                        std::vector<char> b(sz);
                        DWORD rd = 0;
                        if (sz == 0 || SFileReadFile(fh, b.data(), sz, &rd, nullptr) || GetLastError() == ERROR_HANDLE_EOF) {
                            b.resize(rd);
                            items.push_back({ fn, std::move(b) });
                        }
                    }
                    SFileCloseFile(fh);
                }
            } while (SFileFindNextFile(h_find, &fd));
            SFileFindClose(h_find);
        }
        SFileCloseArchive(h_old);

        DWORD max_files = lua_isnoneornil(L, 3) ? (DWORD)(items.size() + 128) : (DWORD)luaL_checkinteger(L, 3);
        if (max_files < 64) max_files = 64;
        std::string tmp_path = p.string() + ".mpqtmp";
        std::error_code ec;
        fs::remove(tmp_path, ec);
        HANDLE h_new = nullptr;
        if (!SFileCreateArchive(tmp_path.c_str(), MPQ_CREATE_ARCHIVE_V1 | MPQ_CREATE_LISTFILE | MPQ_CREATE_ATTRIBUTES, max_files, &h_new)) {
            lua_pushnil(L);
            return 1;
        }
        for (const auto& it : items) {
            HANDLE wh = nullptr;
            DWORD fl = (it.bytes.empty() ? 0 : MPQ_FILE_COMPRESS) | MPQ_FILE_REPLACEEXISTING;
            if (SFileCreateFile(h_new, it.name.c_str(), 0, (DWORD)it.bytes.size(), SFileGetLocale(), fl, &wh)) {
                if (!it.bytes.empty()) SFileWriteFile(wh, it.bytes.data(), (DWORD)it.bytes.size(), MPQ_COMPRESSION_ZLIB);
                SFileFinishFile(wh);
            }
        }
        void* mem = lua_newuserdata(L, sizeof(MpqHandle));
        new (mem) MpqHandle{ h_new, std::make_shared<bool>(true), p.string(), tmp_path, std::move(prefix), true };
        luaL_getmetatable(L, "storm::archive");
        lua_setmetatable(L, -2);
        return 1;
    }

    DWORD flags = readonly ? STREAM_FLAG_READ_ONLY : 0;
    HANDLE h = nullptr;
    if (!SFileOpenArchive(p.c_str(), 0, flags, &h)) {
        lua_pushnil(L);
        return 1;
    }
    if (!lua_isnoneornil(L, 3) && !readonly) {
        SFileSetMaxFileCount(h, (DWORD)luaL_checkinteger(L, 3));
    }
    void* mem = lua_newuserdata(L, sizeof(MpqHandle));
    new (mem) MpqHandle{ h, std::make_shared<bool>(true), "", "", {}, false };
    luaL_getmetatable(L, "storm::archive");
    lua_setmetatable(L, -2);
    return 1;
}

static int storm_create(lua_State* L) {
    fs::path p = to_fspath(L, 1);
    DWORD filecount = lua_isnoneornil(L, 2) ? 1024 : (DWORD)luaL_checkinteger(L, 2);
    if (filecount < 32) filecount = 32;
    bool encrypt = lua_toboolean(L, 3);
    std::error_code ec;
    if (!p.parent_path().empty()) fs::create_directories(p.parent_path(), ec);

    std::vector<char> prefix;
    if (fs::exists(p, ec)) {
        FILE* f = std::fopen(p.c_str(), "rb");
        if (f) {
            char hdr[512];
            std::memset(hdr, 0, sizeof(hdr));
            size_t n = std::fread(hdr, 1, sizeof(hdr), f);
            std::fclose(f);
            if (n >= 4 && std::memcmp(hdr, "HM3W", 4) == 0) {
                prefix.assign(hdr, hdr + 512);
            }
        }
    }

    std::string tmp_path = p.string() + ".mpqtmp";
    fs::remove(tmp_path, ec);

    DWORD create_flags = MPQ_CREATE_ARCHIVE_V1;
    if (!encrypt) {
        create_flags |= MPQ_CREATE_LISTFILE | MPQ_CREATE_ATTRIBUTES;
    }
    HANDLE h = nullptr;
    if (!SFileCreateArchive(tmp_path.c_str(), create_flags, filecount, &h)) {
        lua_pushnil(L);
        return 1;
    }
    void* mem = lua_newuserdata(L, sizeof(MpqHandle));
    new (mem) MpqHandle{ h, std::make_shared<bool>(true), p.string(), tmp_path, std::move(prefix), true };
    luaL_getmetatable(L, "storm::archive");
    lua_setmetatable(L, -2);
    return 1;
}

static int storm_string_hash(lua_State* L) {
    const char* s = luaL_checkstring(L, 1);
    std::string copy(s);
    uint32_t h = SStrHash2((uint8_t*)copy.data());
    lua_pushinteger(L, (lua_Integer)h);
    return 1;
}


// ==================== Encoding, Pinyin & Trigger Name Conversion ====================
namespace base {
    bool is_utf8(const char *source, size_t length);
    std::string chinese2pinyin(const std::string& chinese);
}

static std::string iconv_convert(const char* from_enc, const char* to_enc, const std::string& input) {
    if (input.empty()) return "";
    iconv_t cd = iconv_open(to_enc, from_enc);
    if (cd == (iconv_t)-1) return input;
    std::string out(input.size() * 4 + 16, '\0');
    char* in_ptr = const_cast<char*>(input.data());
    size_t in_left = input.size();
    char* out_ptr = out.data();
    size_t out_left = out.size();
    size_t res = iconv(cd, &in_ptr, &in_left, &out_ptr, &out_left);
    iconv_close(cd);
    if (res == (size_t)-1) return input;
    out.resize(out.size() - out_left);
    return out;
}

static std::string ydtrigger_convert_string_alnum(const std::string& src, unsigned int limit = 256) {
    static const unsigned char ConvertToAlnum[] =
        "0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
    int n = (int)src.size() - 1;
    while (n >= 0 && src[n] == ' ') --n;
    std::string dst;
    unsigned int addup = 0;
    for (int i = 0; i <= n && dst.size() + 2 < limit; ++i) {
        unsigned char c = (unsigned char)src[i];
        if (std::isalnum(c) || c == '_') {
            dst.push_back((char)c);
            continue;
        }
        if (c == ' ') {
            dst.push_back('_');
            continue;
        }
        addup = addup * 256u + c;
        while (dst.size() + 2 < limit && addup > 62u) {
            dst.push_back((char)ConvertToAlnum[addup % 62u]);
            addup /= 62u;
        }
    }
    if (addup != 0) dst.push_back((char)ConvertToAlnum[addup % 62u]);
    return dst;
}

static int l_is_utf8(lua_State* L) {
    size_t len = 0;
    const char* s = luaL_checklstring(L, 1, &len);
    lua_pushboolean(L, base::is_utf8(s, len));
    return 1;
}

static int l_utf8_to_gbk(lua_State* L) {
    size_t len = 0;
    const char* s = luaL_checklstring(L, 1, &len);
    std::string res = iconv_convert("UTF-8", "GBK//IGNORE", std::string(s, len));
    lua_pushlstring(L, res.data(), res.size());
    return 1;
}

static int l_gbk_to_utf8(lua_State* L) {
    size_t len = 0;
    const char* s = luaL_checklstring(L, 1, &len);
    std::string res = iconv_convert("GBK", "UTF-8//IGNORE", std::string(s, len));
    lua_pushlstring(L, res.data(), res.size());
    return 1;
}

static int l_chinese2pinyin(lua_State* L) {
    size_t len = 0;
    const char* s = luaL_checklstring(L, 1, &len);
    std::string in(s, len);
    std::string gbk = base::is_utf8(s, len) ? iconv_convert("UTF-8", "GBK//IGNORE", in) : in;
    std::string py = base::chinese2pinyin(gbk);
    lua_pushlstring(L, py.data(), py.size());
    return 1;
}

static int l_convert_trigger_name(lua_State* L) {
    size_t len = 0;
    const char* s = luaL_checklstring(L, 1, &len);
    bool use_pinyin = lua_toboolean(L, 2);
    std::string in(s, len);
    std::string gbk = base::is_utf8(s, len) ? iconv_convert("UTF-8", "GBK//IGNORE", in) : in;
    std::string base_str = use_pinyin ? base::chinese2pinyin(gbk) : in;
    std::string ident = ydtrigger_convert_string_alnum(base_str);
    lua_pushlstring(L, ident.data(), ident.size());
    return 1;
}

static int native_sleep(lua_State* L) {
    int ms = (int)luaL_optinteger(L, 1, 0);
    if (ms > 0) std::this_thread::sleep_for(std::chrono::milliseconds(ms));
    return 0;
}

extern "C" int luaopen_ydwe_native(lua_State* L) {
    // Path metatable
    if (luaL_newmetatable(L, PATH_MT)) {
        lua_pushcfunction(L, path_gc); lua_setfield(L, -2, "__gc");
        lua_pushcfunction(L, path_div); lua_setfield(L, -2, "__div");
        lua_pushcfunction(L, path_eq); lua_setfield(L, -2, "__eq");
        lua_pushcfunction(L, path_string); lua_setfield(L, -2, "__tostring");
        lua_newtable(L);
        lua_pushcfunction(L, path_string); lua_setfield(L, -2, "string");
        lua_pushcfunction(L, path_parent); lua_setfield(L, -2, "parent_path");
        lua_pushcfunction(L, path_filename); lua_setfield(L, -2, "filename");
        lua_pushcfunction(L, path_stem); lua_setfield(L, -2, "stem");
        lua_pushcfunction(L, path_extension); lua_setfield(L, -2, "extension");
        lua_pushcfunction(L, path_replace_extension); lua_setfield(L, -2, "replace_extension");
        lua_pushcfunction(L, path_remove_filename); lua_setfield(L, -2, "remove_filename");
        lua_pushcfunction(L, path_is_absolute); lua_setfield(L, -2, "is_absolute");
        lua_pushcfunction(L, path_is_relative); lua_setfield(L, -2, "is_relative");
        lua_pushcfunction(L, path_empty); lua_setfield(L, -2, "empty");
        lua_pushcfunction(L, path_list_directory); lua_setfield(L, -2, "list_directory");
        lua_pushcfunction(L, path_permissions); lua_setfield(L, -2, "permissions");
        lua_pushcfunction(L, path_add_permissions); lua_setfield(L, -2, "add_permissions");
        lua_setfield(L, -2, "__index");
    }
    lua_pop(L, 1);

    // Storm metatables
    if (luaL_newmetatable(L, "storm::rfile")) {
        lua_pushcfunction(L, rfile_gc); lua_setfield(L, -2, "__gc");
        lua_newtable(L);
        lua_pushcfunction(L, rfile_read); lua_setfield(L, -2, "read");
        lua_pushcfunction(L, rfile_size); lua_setfield(L, -2, "size");
        lua_pushcfunction(L, rfile_close); lua_setfield(L, -2, "close");
        lua_setfield(L, -2, "__index");
    }
    lua_pop(L, 1);

    if (luaL_newmetatable(L, "storm::wfile")) {
        lua_pushcfunction(L, wfile_gc); lua_setfield(L, -2, "__gc");
        lua_newtable(L);
        lua_pushcfunction(L, wfile_write); lua_setfield(L, -2, "write");
        lua_pushcfunction(L, wfile_close); lua_setfield(L, -2, "close");
        lua_setfield(L, -2, "__index");
    }
    lua_pop(L, 1);

    if (luaL_newmetatable(L, "storm::archive")) {
        lua_pushcfunction(L, mpq_gc); lua_setfield(L, -2, "__gc");
        lua_newtable(L);
        lua_pushcfunction(L, mpq_close); lua_setfield(L, -2, "close");
        lua_pushcfunction(L, mpq_has_file); lua_setfield(L, -2, "has_file");
        lua_pushcfunction(L, mpq_remove_file); lua_setfield(L, -2, "remove_file");
        lua_pushcfunction(L, mpq_add_file); lua_setfield(L, -2, "add_file");
        lua_pushcfunction(L, mpq_extract); lua_setfield(L, -2, "extract");
        lua_pushcfunction(L, mpq_open_file); lua_setfield(L, -2, "open_file");
        lua_pushcfunction(L, mpq_create_file); lua_setfield(L, -2, "create_file");
        lua_pushcfunction(L, mpq_load_file); lua_setfield(L, -2, "load_file");
        lua_pushcfunction(L, mpq_save_file); lua_setfield(L, -2, "save_file");
        lua_pushcfunction(L, mpq_number_of_files); lua_setfield(L, -2, "number_of_files");
        lua_pushcfunction(L, mpq_list_files); lua_setfield(L, -2, "list_files");
        lua_setfield(L, -2, "__index");
    }
    lua_pop(L, 1);

    lua_newtable(L);

    // filesystem subtable
    lua_newtable(L);
    lua_pushcfunction(L, fs_path_ctor); lua_setfield(L, -2, "path");
    lua_pushcfunction(L, fs_exists); lua_setfield(L, -2, "exists");
    lua_pushcfunction(L, fs_is_directory); lua_setfield(L, -2, "is_directory");
    lua_pushcfunction(L, fs_create_directories); lua_setfield(L, -2, "create_directories");
    lua_pushcfunction(L, fs_copy_file); lua_setfield(L, -2, "copy_file");
    lua_pushcfunction(L, fs_remove); lua_setfield(L, -2, "remove");
    lua_pushcfunction(L, fs_remove_all); lua_setfield(L, -2, "remove_all");
    lua_pushcfunction(L, fs_current_path); lua_setfield(L, -2, "current_path");
    lua_pushcfunction(L, fs_absolute); lua_setfield(L, -2, "absolute");
    lua_pushcfunction(L, fs_relative); lua_setfield(L, -2, "relative");
    lua_pushcfunction(L, fs_exe_path); lua_setfield(L, -2, "exe_path");
    lua_pushcfunction(L, fs_dll_path); lua_setfield(L, -2, "dll_path");
    lua_pushcfunction(L, fs_ydwe_path); lua_setfield(L, -2, "ydwe_path");
    lua_pushcfunction(L, fs_ydwe_path); lua_setfield(L, -2, "ydwe_devpath");
    lua_pushcfunction(L, fs_last_write_time); lua_setfield(L, -2, "last_write_time");
    lua_pushcfunction(L, fs_pairs); lua_setfield(L, -2, "pairs");
    lua_newtable(L);
    lua_pushinteger(L, 1); lua_setfield(L, -2, "overwrite_existing");
    lua_setfield(L, -2, "copy_options");
    lua_setfield(L, -2, "filesystem");

    // stormlib subtable
    lua_newtable(L);
    lua_pushcfunction(L, storm_open); lua_setfield(L, -2, "open");
    lua_pushcfunction(L, storm_create); lua_setfield(L, -2, "create");
    lua_setfield(L, -2, "stormlib");

    // storm subtable
    lua_newtable(L);
    lua_pushcfunction(L, storm_string_hash); lua_setfield(L, -2, "string_hash");
    lua_setfield(L, -2, "storm");

    lua_pushcfunction(L, native_sleep); lua_setfield(L, -2, "sleep");
    lua_pushcfunction(L, lua_resolve_ci_path); lua_setfield(L, -2, "resolve_ci");
    lua_pushcfunction(L, l_is_utf8); lua_setfield(L, -2, "is_utf8");
    lua_pushcfunction(L, l_utf8_to_gbk); lua_setfield(L, -2, "utf8_to_gbk");
    lua_pushcfunction(L, l_gbk_to_utf8); lua_setfield(L, -2, "gbk_to_utf8");
    lua_pushcfunction(L, l_chinese2pinyin); lua_setfield(L, -2, "pinyin");
    lua_pushcfunction(L, l_convert_trigger_name); lua_setfield(L, -2, "convert_trigger_name");

    return 1;
}
