#include <lua.hpp>
#include <StormLib.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <cerrno>
#include <cstring>
#include "crc32.h"
#include "sha1.h"
#include "rolc.h"

namespace fs = std::filesystem;

struct LuaPath { fs::path p; };

static fs::path get_path(lua_State* L, int idx) {
    if (lua_isuserdata(L, idx)) {
        void* p = luaL_testudata(L, idx, "bee::filesystem::path");
        if (!p) p = luaL_testudata(L, idx, "bee::filesystem");
        if (p) return ((LuaPath*)p)->p;
    }
    return fs::path(luaL_checkstring(L, idx));
}

static bool readall_file(const fs::path& path, std::string& buf) {
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    buf.assign(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
    return true;
}

static bool readall_mpq(HANDLE handle, const char* filename, std::string& buf) {
    HANDLE file = nullptr;
    if (!SFileOpenFileEx(handle, filename, 0, &file)) return false;
    DWORD hi = 0;
    DWORD lo = SFileGetFileSize(file, &hi);
    if (lo == SFILE_INVALID_SIZE || hi != 0 || lo == 0) {
        SFileCloseFile(file);
        return false;
    }
    buf.resize(lo);
    DWORD rd = 0;
    if (!SFileReadFile(file, buf.data(), lo, &rd, nullptr) && GetLastError() != ERROR_HANDLE_EOF) {
        SFileCloseFile(file);
        return false;
    }
    SFileCloseFile(file);
    return true;
}

static int l_maphash(lua_State* L) {
    fs::path path = get_path(L, 1);
    fs::path jass = get_path(L, 2);

    std::string raw_map;
    if (!readall_file(path, raw_map)) {
        return luaL_error(L, "%s: %s", path.string().c_str(), std::strerror(ENOENT));
    }
    lua_pushinteger(L, (lua_Integer)raw_map.size());
    lua_pushinteger(L, (lua_Integer)hash::crc32((const unsigned char*)raw_map.data(), raw_map.size()));

    HANDLE map = nullptr;
    if (!SFileOpenArchive(path.c_str(), 0, STREAM_FLAG_READ_ONLY | MPQ_OPEN_FORCE_MPQ_V1, &map)) {
        return luaL_error(L, "SFileOpenArchive failed: %s", path.string().c_str());
    }

    hash::rolc rolc;
    hash::sha1 sha1;
    std::string buf;

    if (readall_mpq(map, "common.j", buf) || readall_mpq(map, "scripts\\common.j", buf) || readall_file(jass / "common.j", buf)) {
        rolc.update((const unsigned char*)buf.data(), buf.size());
        sha1.update((const unsigned char*)buf.data(), buf.size());
    }
    if (readall_mpq(map, "blizzard.j", buf) || readall_mpq(map, "scripts\\blizzard.j", buf) || readall_file(jass / "blizzard.j", buf)) {
        rolc.update((const unsigned char*)buf.data(), buf.size());
        sha1.update((const unsigned char*)buf.data(), buf.size());
    }
    rolc.update(0x03F1379E);
    sha1.update((const unsigned char*)"\x9E\x37\xF1\x03", 4);

    if (readall_mpq(map, "war3map.j", buf) || readall_mpq(map, "scripts\\war3map.j", buf)) {
        rolc.update((const unsigned char*)buf.data(), buf.size());
        sha1.update((const unsigned char*)buf.data(), buf.size());
    }

    for (const char* filename : {
        "war3map.w3e", "war3map.wpm", "war3map.doo", "war3map.w3u",
        "war3map.w3b", "war3map.w3d", "war3map.w3a", "war3map.w3q",
    }) {
        if (readall_mpq(map, filename, buf)) {
            rolc.update((const unsigned char*)buf.data(), buf.size());
            sha1.update((const unsigned char*)buf.data(), buf.size());
        }
    }

    SFileCloseArchive(map);

    uint32_t sha1_result[5] = {0};
    sha1.final((unsigned char*)sha1_result);

    lua_pushinteger(L, (lua_Integer)rolc.final());
    for (int i = 0; i < 5; ++i) {
        lua_pushinteger(L, (lua_Integer)sha1_result[i]);
    }
    return 8;
}

extern "C" int luaopen_maphash(lua_State* L) {
    lua_pushcfunction(L, l_maphash);
    return 1;
}
