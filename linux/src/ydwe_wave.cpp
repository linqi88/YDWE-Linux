#include <iostream>
#include <fstream>
#include <string>
#include <vector>
#include <algorithm>
#include <boost/wave.hpp>
#include <boost/wave/cpplexer/cpp_lex_token.hpp>
#include <boost/wave/cpplexer/cpp_lex_iterator.hpp>

struct ydwe_wave_hooks : public boost::wave::context_policies::default_preprocessing_hooks {
    template <typename ContextT>
    bool locate_include_file(ContextT& ctx, std::string& file_path, bool is_system,
                             char const* current_name, std::string& dir_path, std::string& native_name) {
        std::replace(file_path.begin(), file_path.end(), '\\', '/');
        return boost::wave::context_policies::default_preprocessing_hooks::locate_include_file(
            ctx, file_path, is_system, current_name, dir_path, native_name);
    }
};

int main(int argc, char* argv[]) {
    std::string output_file;
    std::string input_file;
    std::vector<std::string> sysincludes;
    std::vector<std::string> includes;
    std::vector<std::string> defines;
    std::vector<std::string> forceincludes;
    int preserve_comments = 2;
    bool emit_line_directives = false;

    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        auto starts = [&](const char* p) { return arg.rfind(p, 0) == 0; };
        if (starts("--output=")) output_file = arg.substr(9);
        else if (arg == "-o" && i + 1 < argc) output_file = argv[++i];
        else if (arg == "-h" || arg == "--help") {
            std::cout << "Usage: ydwe-wave [options] <input_file>\n";
            return 0;
        }
        else if (starts("--sysinclude=")) sysincludes.push_back(arg.substr(13));
        else if (arg == "-S" && i + 1 < argc) sysincludes.push_back(argv[++i]);
        else if (starts("-S")) sysincludes.push_back(arg.substr(2));
        else if (starts("--include=")) includes.push_back(arg.substr(10));
        else if (arg == "-I" && i + 1 < argc) includes.push_back(argv[++i]);
        else if (starts("-I")) includes.push_back(arg.substr(2));
        else if (starts("--define=")) defines.push_back(arg.substr(9));
        else if (arg == "-D" && i + 1 < argc) defines.push_back(argv[++i]);
        else if (starts("-D")) defines.push_back(arg.substr(2));
        else if (starts("--forceinclude=")) forceincludes.push_back(arg.substr(15));
        else if (starts("--preserve=")) preserve_comments = std::stoi(arg.substr(11));
        else if (starts("--line=")) emit_line_directives = (std::stoi(arg.substr(7)) != 0);
        else if (arg == "--extended" || arg == "--c99" || arg == "--variadics") {}
        else if (!arg.empty() && arg[0] != '-') input_file = arg;
    }

    if (input_file.empty()) {
        std::cerr << "Usage: ydwe-wave [options] <input_file>\n";
        return 1;
    }

    std::ifstream instream(input_file, std::ios::binary);
    if (!instream.is_open()) {
        std::cerr << "Could not open input file: " << input_file << "\n";
        return 1;
    }
    std::string instring((std::istreambuf_iterator<char>(instream)), std::istreambuf_iterator<char>());
    instring += "\n";

    // Prepend forceincludes as #include directives so Wave processes them cleanly in context
    std::string prefix;
    for (auto const& fi : forceincludes) {
        prefix += "#include \"" + fi + "\"\n";
    }
    std::string full_input = prefix + instring;

    typedef boost::wave::cpplexer::lex_token<> token_type;
    typedef boost::wave::cpplexer::lex_iterator<token_type> lex_iterator_type;
    typedef boost::wave::context<std::string::iterator, lex_iterator_type,
        boost::wave::iteration_context_policies::load_file_to_string,
        ydwe_wave_hooks> context_type;

    try {
        context_type ctx(full_input.begin(), full_input.end(), input_file.c_str());
        auto lang = boost::wave::language_support(
            boost::wave::support_c99 |
            boost::wave::support_option_variadics |
            boost::wave::support_option_long_long |
            boost::wave::support_option_include_guard_detection |
            (preserve_comments > 0 ? boost::wave::support_option_preserve_comments : 0) |
            (emit_line_directives ? boost::wave::support_option_emit_line_directives : 0) |
            boost::wave::support_option_single_line
        );
        if (!emit_line_directives) {
            lang = boost::wave::enable_emit_line_directives(lang, false);
        }
        if (preserve_comments > 0) {
            lang = boost::wave::enable_preserve_comments(lang, true);
        }
        ctx.set_language(lang);

        for (auto const& p : sysincludes) ctx.add_sysinclude_path(p.c_str());
        for (auto const& p : includes) {
            ctx.add_include_path(p.c_str());
            ctx.add_sysinclude_path(p.c_str());
        }
        for (auto const& d : defines) ctx.add_macro_definition(d, true);

        std::ofstream outstream;
        std::ostream* out = &std::cout;
        if (!output_file.empty()) {
            outstream.open(output_file, std::ios::binary);
            if (!outstream.is_open()) {
                std::cerr << "Could not open output file: " << output_file << "\n";
                return 1;
            }
            out = &outstream;
        }

        for (auto it = ctx.begin(); it != ctx.end(); ++it) {
            *out << (*it).get_value();
        }
    } catch (boost::wave::cpp_exception const& e) {
        std::cerr << e.file_name() << "(" << e.line_no() << "): " << e.description() << "\n";
        return 2;
    } catch (std::exception const& e) {
        std::cerr << "Wave exception: " << e.what() << "\n";
        return 3;
    }
    return 0;
}
