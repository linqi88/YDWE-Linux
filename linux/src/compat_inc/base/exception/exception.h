#pragma once
#include <exception>
#include <cstdarg>
#include <cstdio>
#include <string>

namespace base {
    class exception : public std::exception {
        std::string msg_;
    public:
        exception(const char* fmt, ...) {
            char buf[1024];
            va_list ap;
            va_start(ap, fmt);
            vsnprintf(buf, sizeof(buf), fmt ? fmt : "", ap);
            va_end(ap);
            msg_ = buf;
        }
        const char* what() const noexcept override { return msg_.c_str(); }
    };
}
