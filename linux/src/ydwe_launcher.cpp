#include <filesystem>
#include <iostream>
#include <string>
#include <vector>
#include <cstdlib>
#include <cstring>
#include <unistd.h>

namespace fs = std::filesystem;

static fs::path self_exe_dir() {
    std::error_code ec;
    fs::path p = fs::read_symlink("/proc/self/exe", ec);
    if (ec || p.empty()) return fs::current_path(ec);
    return p.parent_path();
}

static void prepend_env(const char* key, const std::string& prefix, char sep = ':') {
    const char* cur = std::getenv(key);
    std::string val = prefix;
    if (cur && *cur) {
        val.push_back(sep);
        val.append(cur);
    }
    setenv(key, val.c_str(), 1);
}

int main(int argc, char** argv) {
    std::error_code ec;
    fs::path exe_dir = self_exe_dir();
    fs::path orig_cwd = fs::current_path(ec);

#if LAUNCHER_MODE == 1
    // Root ./ydwe -> delegates to Development/Component/ydwe
    fs::path comp_dir = fs::weakly_canonical(exe_dir / "Development" / "Component", ec);
#elif LAUNCHER_MODE == 2
    // Development/Component/ydwe
    fs::path comp_dir = fs::weakly_canonical(exe_dir, ec);
#elif LAUNCHER_MODE == 3 || LAUNCHER_MODE == 4 || LAUNCHER_MODE == 5
    // Development/Component/bin/{ydweconfig, w2l}
    fs::path comp_dir = fs::weakly_canonical(exe_dir.parent_path(), ec);
#endif

    fs::path bin_dir = comp_dir / "bin";
    setenv("YDWE_ROOT", comp_dir.c_str(), 1);
    setenv("LUA_PATH", (bin_dir.string() + "/?.lua;;").c_str(), 1);
    setenv("LUA_CPATH", (bin_dir.string() + "/?.so;;").c_str(), 1);
    prepend_env("LD_LIBRARY_PATH", bin_dir.string(), ':');

#if LAUNCHER_MODE == 4
    // w2l standalone binary
    fs::path w2l_dir = comp_dir / "plugin" / "w3x2lni";
    fs::path script_dir = w2l_dir / "script";
    if (argc >= 2 && std::strcmp(argv[1], "test") == 0) {
        if (chdir(script_dir.c_str()) != 0) {
            std::perror("chdir");
            return 1;
        }
        std::string init_expr =
            "package.path=[[" + bin_dir.string() + "/?.lua;" +
            script_dir.string() + "/?.lua;" +
            script_dir.string() + "/?/init.lua;" +
            (w2l_dir / "test").string() + "/?.lua;]]..package.path; require('linux_preload'); require('utility'); local c=require('share.config'); c.slk.remove_unuse_object=true; c.slk.optimize_jass=true; c.slk.mdx_squf=true; c.slk.remove_we_only=true";
        std::string test_entry = (w2l_dir / "test" / "unit_test.lua").string();
        std::vector<char*> args = {
            const_cast<char*>("lua5.4"),
            const_cast<char*>("-e"),
            const_cast<char*>(init_expr.c_str()),
            const_cast<char*>(test_entry.c_str()),
            nullptr
        };
        execvp("lua5.4", args.data());
        std::perror("execvp lua5.4");
        return 1;
    }

    // Resolve relative file/dir arguments against orig_cwd before chdir into w3x2lni/script
    std::string subcmd = (argc >= 2) ? argv[1] : "";
    bool is_path_subcmd = (subcmd == "lni" || subcmd == "obj" || subcmd == "slk" ||
                           subcmd == "mpq" || subcmd == "pack" || subcmd == "unpack");
    std::vector<std::string> resolved_args;
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        if (i >= 2 && is_path_subcmd && !a.empty() && a[0] != '-' && a[0] != '/') {
            fs::path cand = orig_cwd / a;
            std::string canon = fs::weakly_canonical(cand, ec).string();
            a = canon.empty() ? cand.lexically_normal().string() : canon;
        }
        resolved_args.push_back(a);
    }

    if (chdir(script_dir.c_str()) != 0) {
        std::perror("chdir");
        return 1;
    }
    std::string init_expr =
        "package.path=[[" + bin_dir.string() + "/?.lua;" +
        script_dir.string() + "/?.lua;" +
        script_dir.string() + "/?/init.lua;]]..package.path; require('linux_preload')";
    std::string backend_entry = (script_dir / "backend" / "init.lua").string();

    std::vector<char*> exec_args;
    exec_args.push_back(const_cast<char*>("lua5.4"));
    exec_args.push_back(const_cast<char*>("-e"));
    exec_args.push_back(const_cast<char*>(init_expr.c_str()));
    exec_args.push_back(const_cast<char*>(backend_entry.c_str()));
    for (auto& s : resolved_args) exec_args.push_back(const_cast<char*>(s.c_str()));
    exec_args.push_back(nullptr);
    execvp("lua5.4", exec_args.data());
    std::perror("execvp lua5.4");
    return 1;

#elif LAUNCHER_MODE == 5
    // bin/lua native executable (matching Windows bin/lua.exe)
    bool raw_mode = false;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "-E") == 0) { raw_mode = true; break; }
    }
    std::vector<char*> exec_args;
    exec_args.push_back(const_cast<char*>("lua5.4"));
    std::string preload_expr = "require('linux_preload')";
    if (!raw_mode) {
        exec_args.push_back(const_cast<char*>("-e"));
        exec_args.push_back(const_cast<char*>(preload_expr.c_str()));
        if (argc == 1) {
            exec_args.push_back(const_cast<char*>(isatty(0) ? "-i" : "-"));
        }
    }
    for (int i = 1; i < argc; ++i) exec_args.push_back(argv[i]);
    exec_args.push_back(nullptr);
    execvp("lua5.4", exec_args.data());
    std::perror("execvp lua5.4");
    return 1;

#elif LAUNCHER_MODE == 3
    // ydweconfig binary -> invokes ydwe_cli.lua config ...
    std::string cli_lua = (bin_dir / "ydwe_cli.lua").string();
    std::vector<char*> exec_args;
    exec_args.push_back(const_cast<char*>("lua5.4"));
    exec_args.push_back(const_cast<char*>(cli_lua.c_str()));
    exec_args.push_back(const_cast<char*>("config"));
    for (int i = 1; i < argc; ++i) exec_args.push_back(argv[i]);
    exec_args.push_back(nullptr);
    execvp("lua5.4", exec_args.data());
    std::perror("execvp lua5.4");
    return 1;

#else
    // ydwe unified launcher
    if (argc >= 2 && std::strcmp(argv[1], "w2l") == 0) {
        std::string w2l_bin = (bin_dir / "w2l").string();
        std::vector<char*> exec_args;
        exec_args.push_back(const_cast<char*>(w2l_bin.c_str()));
        for (int i = 2; i < argc; ++i) exec_args.push_back(argv[i]);
        exec_args.push_back(nullptr);
        execv(w2l_bin.c_str(), exec_args.data());
        std::perror("execv w2l");
        return 1;
    }
    if (argc >= 2 && std::strcmp(argv[1], "blpconv") == 0) {
        std::string blp_bin = (bin_dir / "blpconv").string();
        std::vector<char*> exec_args;
        exec_args.push_back(const_cast<char*>(blp_bin.c_str()));
        for (int i = 2; i < argc; ++i) exec_args.push_back(argv[i]);
        exec_args.push_back(nullptr);
        execv(blp_bin.c_str(), exec_args.data());
        std::perror("execv blpconv");
        return 1;
    }
    std::string cli_lua = (bin_dir / "ydwe_cli.lua").string();
    std::vector<char*> exec_args;
    exec_args.push_back(const_cast<char*>("lua5.4"));
    exec_args.push_back(const_cast<char*>(cli_lua.c_str()));
    for (int i = 1; i < argc; ++i) exec_args.push_back(argv[i]);
    exec_args.push_back(nullptr);
    execvp("lua5.4", exec_args.data());
    std::perror("execvp lua5.4");
    return 1;
#endif
}
