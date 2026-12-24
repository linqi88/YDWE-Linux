#include "BlpConv.h"
#include <png.h>
#include <jpeglib.h>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cctype>
#include <filesystem>
#include <fstream>
#include <algorithm>
#include <iostream>
#include <string>
#include <vector>

#ifdef BUILD_LUA_BLPCONV
#include <lua.hpp>
#endif

namespace image { namespace png_io {

struct PngReadState {
    const uint8_t* data;
    size_t size;
    size_t offset;
};

static void png_read_cb(png_structp png_ptr, png_bytep outBytes, png_size_t byteCountToRead) {
    auto* st = (PngReadState*)png_get_io_ptr(png_ptr);
    if (st->offset + byteCountToRead > st->size) {
        png_error(png_ptr, "PNG unexpected EOF");
        return;
    }
    std::memcpy(outBytes, st->data + st->offset, byteCountToRead);
    st->offset += byteCountToRead;
}

static void png_write_cb(png_structp png_ptr, png_bytep data, png_size_t length) {
    auto* out = (buffer*)png_get_io_ptr(png_ptr);
    out->insert(out->end(), data, data + length);
}

static void png_flush_cb(png_structp) {}

bool read(const buffer& input, pixels& output, unsigned int& width, unsigned int& height) {
    if (input.size() < 8 || png_sig_cmp(input.data(), 0, 8) != 0) return false;
    png_structp png_ptr = png_create_read_struct(PNG_LIBPNG_VER_STRING, nullptr, nullptr, nullptr);
    if (!png_ptr) return false;
    png_infop info_ptr = png_create_info_struct(png_ptr);
    if (!info_ptr) { png_destroy_read_struct(&png_ptr, nullptr, nullptr); return false; }
    if (setjmp(png_jmpbuf(png_ptr))) {
        png_destroy_read_struct(&png_ptr, &info_ptr, nullptr);
        return false;
    }
    PngReadState st{ input.data(), input.size(), 0 };
    png_set_read_fn(png_ptr, &st, png_read_cb);
    png_read_info(png_ptr, info_ptr);

    width = png_get_image_width(png_ptr, info_ptr);
    height = png_get_image_height(png_ptr, info_ptr);
    png_byte color_type = png_get_color_type(png_ptr, info_ptr);
    png_byte bit_depth = png_get_bit_depth(png_ptr, info_ptr);

    if (bit_depth == 16) png_set_strip_16(png_ptr);
    if (color_type == PNG_COLOR_TYPE_PALETTE) png_set_palette_to_rgb(png_ptr);
    if (color_type == PNG_COLOR_TYPE_GRAY && bit_depth < 8) png_set_expand_gray_1_2_4_to_8(png_ptr);
    if (png_get_valid(png_ptr, info_ptr, PNG_INFO_tRNS)) png_set_tRNS_to_alpha(png_ptr);
    if (color_type == PNG_COLOR_TYPE_RGB || color_type == PNG_COLOR_TYPE_GRAY || color_type == PNG_COLOR_TYPE_PALETTE)
        png_set_filler(png_ptr, 0xFF, PNG_FILLER_AFTER);
    if (color_type == PNG_COLOR_TYPE_GRAY || color_type == PNG_COLOR_TYPE_GRAY_ALPHA)
        png_set_gray_to_rgb(png_ptr);
    png_set_bgr(png_ptr);
    png_read_update_info(png_ptr, info_ptr);

    output.resize((size_t)width * height);
    std::vector<png_bytep> rows(height);
    for (unsigned int y = 0; y < height; ++y) {
        rows[y] = reinterpret_cast<png_bytep>(&output[(size_t)y * width]);
    }
    png_read_image(png_ptr, rows.data());
    png_destroy_read_struct(&png_ptr, &info_ptr, nullptr);
    return true;
}

bool write(const pixels& input, buffer& output, unsigned int width, unsigned int height) {
    if (width == 0 || height == 0 || input.size() < (size_t)width * height) return false;
    png_structp png_ptr = png_create_write_struct(PNG_LIBPNG_VER_STRING, nullptr, nullptr, nullptr);
    if (!png_ptr) return false;
    png_infop info_ptr = png_create_info_struct(png_ptr);
    if (!info_ptr) { png_destroy_write_struct(&png_ptr, nullptr); return false; }
    if (setjmp(png_jmpbuf(png_ptr))) {
        png_destroy_write_struct(&png_ptr, &info_ptr);
        return false;
    }
    output.clear();
    png_set_write_fn(png_ptr, &output, png_write_cb, png_flush_cb);
    png_set_IHDR(png_ptr, info_ptr, width, height, 8, PNG_COLOR_TYPE_RGB_ALPHA,
                 PNG_INTERLACE_NONE, PNG_COMPRESSION_TYPE_DEFAULT, PNG_FILTER_TYPE_DEFAULT);
    png_set_bgr(png_ptr);
    png_write_info(png_ptr, info_ptr);
    std::vector<png_bytep> rows(height);
    for (unsigned int y = 0; y < height; ++y) {
        rows[y] = const_cast<png_bytep>(reinterpret_cast<const uint8_t*>(&input[(size_t)y * width]));
    }
    png_write_image(png_ptr, rows.data());
    png_write_end(png_ptr, nullptr);
    png_destroy_write_struct(&png_ptr, &info_ptr);
    return true;
}

}} // namespace image::png_io

static void flip_rows_vertical(image::pixels& pix, unsigned int w, unsigned int h) {
    if (w == 0 || h <= 1 || pix.size() < (size_t)w * h) return;
    for (unsigned int y = 0; y < h / 2; ++y) {
        auto* row_top = &pix[(size_t)y * w];
        auto* row_bot = &pix[(size_t)(h - 1 - y) * w];
        for (unsigned int x = 0; x < w; ++x) {
            std::swap(row_top[x], row_bot[x]);
        }
    }
}

static std::string lower_ext(const std::string& p) {
    auto pos = p.find_last_of('.');
    if (pos == std::string::npos) return "";
    std::string e = p.substr(pos + 1);
    for (char& c : e) c = (char)std::tolower((unsigned char)c);
    return e;
}

static bool probe_jpeg_dims(const image::buffer& input, unsigned int& w, unsigned int& h) {
    jpeg_decompress_struct cinfo{};
    jpeg_error_mgr jerr{};
    cinfo.err = jpeg_std_error(&jerr);
    jpeg_create_decompress(&cinfo);
    jpeg_mem_src(&cinfo, input.data(), input.size());
    if (jpeg_read_header(&cinfo, TRUE) != JPEG_HEADER_OK) {
        jpeg_destroy_decompress(&cinfo);
        return false;
    }
    w = cinfo.image_width;
    h = cinfo.image_height;
    jpeg_destroy_decompress(&cinfo);
    return w > 0 && h > 0;
}

extern "C" bool ydwe_blpconv_convert(const char* in_path, const char* out_path, int quality, unsigned int* out_w, unsigned int* out_h) {
    quality = std::clamp(quality, 1, 100);
    std::ifstream fin(in_path, std::ios::binary);
    if (!fin) return false;
    image::buffer in_buf((std::istreambuf_iterator<char>(fin)), std::istreambuf_iterator<char>());
    fin.close();
    if (in_buf.empty()) return false;

    std::string iext = lower_ext(in_path);
    std::string oext = lower_ext(out_path);
    image::pixels pix;
    unsigned int w = 0, h = 0;
    bool ok = false;

    if (iext == "blp" || (in_buf.size() >= 4 && std::memcmp(in_buf.data(), "BLP1", 4) == 0)) {
        ok = image::blp::read(in_buf, pix, &w, &h);
    } else if (iext == "png" || (in_buf.size() >= 8 && png_sig_cmp(in_buf.data(), 0, 8) == 0)) {
        ok = image::png_io::read(in_buf, pix, w, h);
    } else if (iext == "bmp" || (in_buf.size() >= 2 && in_buf[0] == 'B' && in_buf[1] == 'M')) {
        ok = image::bmp::read(in_buf, pix, w, h);
    } else if (iext == "jpg" || iext == "jpeg") {
        if (probe_jpeg_dims(in_buf, w, h)) {
            ok = image::jpeg::read(in_buf, pix, w, h);
        }
    }
    if (!ok || w == 0 || h == 0) return false;

    image::buffer out_buf;
    if (oext == "blp") {
        ok = image::blp::write(pix, out_buf, (int)w, (int)h, quality);
    } else if (oext == "png") {
        ok = image::png_io::write(pix, out_buf, w, h);
    } else if (oext == "bmp") {
        ok = image::bmp::write(pix, out_buf, w, h, 32);
    } else if (oext == "jpg" || oext == "jpeg") {
        ok = image::jpeg::write(pix, out_buf, (int)w, (int)h, quality);
    } else {
        return false;
    }
    if (!ok || out_buf.empty()) return false;

    std::error_code ec;
    auto pp = std::filesystem::path(out_path).parent_path();
    if (!pp.empty()) std::filesystem::create_directories(pp, ec);
    std::ofstream fout(out_path, std::ios::binary);
    if (!fout) return false;
    fout.write(reinterpret_cast<const char*>(out_buf.data()), (std::streamsize)out_buf.size());
    if (out_w) *out_w = w;
    if (out_h) *out_h = h;
    return (bool)fout;
}

#ifdef BUILD_BLPCONV_CLI
int main(int argc, char** argv) {
    if (argc >= 2 && (std::strcmp(argv[1], "-h") == 0 || std::strcmp(argv[1], "--help") == 0)) {
        std::cout << "Usage: blpconv <input.blp|png|bmp|jpg> <output.png|blp|bmp|jpg> [--quality 85]\n";
        return 0;
    }
    if (argc < 3) {
        std::cerr << "Usage: blpconv <input.blp|png|bmp|jpg> <output.png|blp|bmp|jpg> [--quality 85]\n";
        return 1;
    }
    std::string in_p = argv[1];
    std::string out_p = argv[2];
    int quality = 85;
    for (int i = 3; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--quality" && i + 1 < argc) {
            quality = std::atoi(argv[++i]);
        } else if (a.rfind("--quality=", 0) == 0) {
            quality = std::atoi(a.c_str() + 10);
        }
    }
    unsigned int w = 0, h = 0;
    if (!ydwe_blpconv_convert(in_p.c_str(), out_p.c_str(), quality, &w, &h)) {
        std::cerr << "[blpconv] Conversion failed: " << in_p << " -> " << out_p << "\n";
        return 1;
    }
    std::cout << "[blpconv] Converted " << in_p << " -> " << out_p << " (" << w << "x" << h << ")\n";
    return 0;
}
#endif

#ifdef BUILD_LUA_BLPCONV
static int l_blpconv_convert(lua_State* L) {
    const char* in_p = luaL_checkstring(L, 1);
    const char* out_p = luaL_checkstring(L, 2);
    int quality = (int)luaL_optinteger(L, 3, 85);
    unsigned int w = 0, h = 0;
    bool ok = ydwe_blpconv_convert(in_p, out_p, quality, &w, &h);
    lua_pushboolean(L, ok);
    if (ok) {
        lua_pushinteger(L, w);
        lua_pushinteger(L, h);
        return 3;
    }
    return 1;
}

extern "C" int luaopen_blpconv(lua_State* L) {
    luaL_Reg reg[] = {
        { "convert", l_blpconv_convert },
        { nullptr, nullptr }
    };
    luaL_newlib(L, reg);
    return 1;
}
#endif
