#include "embedded_luts.hpp"
#include "frame_contract.hpp"
#include "lut_cube.hpp"
#include "scope_tools.hpp"
#include "zip_archive.hpp"
#include "dit_version.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string_view>

namespace {
void require(bool condition, std::string_view message) {
    if (!condition) {
        std::cerr << "FAIL: " << message << '\n';
        std::exit(EXIT_FAILURE);
    }
}
}

int main() {
    const dit::FrameDescriptor frame{1920, 1080, 0x32315659, 7, 42};
    require(dit::validate_frame(frame).has_value(), "valid frame is accepted");
    require(!dit::validate_frame({0, 1080, 0, 0, 0}), "zero width is rejected");
    require(!dit::validate_frame({1920, 0, 0, 0, 0}), "zero height is rejected");

    require(dit::display_width(frame, {0}) == 1920, "0-degree width");
    require(dit::display_height(frame, {0}) == 1080, "0-degree height");
    require(dit::display_width(frame, {1}) == 1080, "90-degree width");
    require(dit::display_height(frame, {1}) == 1920, "90-degree height");
    require(dit::display_width(frame, {2}) == 1920, "180-degree width");
    require(dit::display_height(frame, {3}) == 1920, "270-degree height");
    require(dit::display_width(frame, {5}) == 1080, "rotation normalizes quarter turns");

    const dit::Rect2 wide_view{0, 0, 400, 400};
    const auto center_click = dit::source_anchor_from_aspect_fit({200, 200}, wide_view, 1920, 1080, {0});
    require(center_click.has_value(), "aspect-fit image accepts center click");
    require(std::abs(center_click->x - 0.5) < 1e-9 && std::abs(center_click->y - 0.5) < 1e-9, "center maps to normalized source center");
    require(!dit::source_anchor_from_aspect_fit({200, 20}, wide_view, 1920, 1080, {0}), "letterbox click is ignored");
    const dit::Point2 off_center{0.2, 0.7};
    for (std::uint8_t turn = 0; turn < 4; ++turn) {
        const dit::Rotation rotation{turn};
        const auto display = dit::source_to_display(off_center, rotation);
        const bool quarter_turn = turn % 2 != 0;
        const double display_width = quarter_turn ? 1080.0 : 1920.0;
        const double display_height = quarter_turn ? 1920.0 : 1080.0;
        const double scale = std::min(400.0 / display_width, 400.0 / display_height);
        const dit::Point2 click{(400.0 - display_width * scale) / 2.0 + display.x * display_width * scale,
            (400.0 - display_height * scale) / 2.0 + display.y * display_height * scale};
        const auto mapped = dit::source_anchor_from_aspect_fit(click, wide_view, 1920, 1080, rotation);
        require(mapped.has_value() && std::abs(mapped->x - off_center.x) < 1e-9 && std::abs(mapped->y - off_center.y) < 1e-9,
            "aspect-fit click round-trips through each rotation");
    }
    const auto crop = dit::centered_zoom_crop({0.0, 1.0}, {0});
    require(std::abs(crop.x) < 1e-9 && std::abs(crop.y - 0.5) < 1e-9 && crop.width == 0.5 && crop.height == 0.5, "2x crop at edge clamps inside frame");
    const auto rotated_crop = dit::centered_zoom_crop({0.0, 1.0}, {1});
    require(std::abs(rotated_crop.x - 0.5) < 1e-9 && std::abs(rotated_crop.y - 0.5) < 1e-9, "zoom anchor is transformed through rotation");

    const std::array<std::uint8_t, 16> bars{{
        128, 128, 128, 255, // neutral
        0, 0, 255, 255,     // red
        0, 255, 0, 255,     // green
        255, 0, 0, 255      // blue
    }};
    const auto scope = dit::build_vectorscope(bars, 4, 1, 16);
    require(scope.size() == dit::vectorscope_size * dit::vectorscope_size * 4, "vectorscope output dimensions");
    const float red_y = 0.2126f;
    const float red_u = (0.0f - red_y) / (2.0f * (1.0f - 0.0722f));
    const float red_v = (1.0f - red_y) / (2.0f * (1.0f - 0.2126f));
    const int red_x = static_cast<int>(std::lround((0.5f + red_u * 0.95f) * (dit::vectorscope_size - 1)));
    const int red_row = static_cast<int>(std::lround((0.5f - red_v * 0.95f) * (dit::vectorscope_size - 1)));
    const std::size_t red_offset = (static_cast<std::size_t>(red_row) * dit::vectorscope_size + red_x) * 4;
    require(scope[red_offset] > scope[red_offset + 1], "red vector lands on the expected Rec.709 side");
    const auto scope_pixel = [&scope](int x, int y) {
        return scope[(static_cast<std::size_t>(y) * dit::vectorscope_size + static_cast<std::size_t>(x)) * 4];
    };
    require((red_row + 1 < static_cast<int>(dit::vectorscope_size) && scope_pixel(red_x, red_row + 1) > 0) ||
        (red_x + 1 < static_cast<int>(dit::vectorscope_size) && scope_pixel(red_x + 1, red_row) > 0),
        "vectorscope draws each trace point as a 2x2 block");
    const auto zoomed_scope = dit::build_vectorscope(bars, 4, 1, 16, 19.0f, 2.0f, 0.43f, 2.0f);
    require(zoomed_scope.size() == scope.size() && zoomed_scope != scope, "vectorscope 2x zoom changes plotted trace");
    const std::array<std::uint8_t, 4> half_red{{64, 64, 128, 255}};
    const auto zoomed_half_red = dit::build_vectorscope(half_red, 1, 1, 4, 19.0f, 2.0f, 0.43f, 2.0f);
    const float half_r = 128.0f / 255.0f, half_g = 64.0f / 255.0f, half_b = 64.0f / 255.0f;
    const float half_y = 0.2126f * half_r + 0.7152f * half_g + 0.0722f * half_b;
    const float half_u = (half_b - half_y) / (2.0f * (1.0f - 0.0722f));
    const float half_v = (half_r - half_y) / (2.0f * (1.0f - 0.2126f));
    const int scaled_x = static_cast<int>(std::lround((0.5f + half_u * 0.95f * 2.0f) * (dit::vectorscope_size - 1)));
    const int scaled_y = static_cast<int>(std::lround((0.5f - half_v * 0.95f * 2.0f) * (dit::vectorscope_size - 1)));
    const std::size_t scaled_offset = (static_cast<std::size_t>(scaled_y) * dit::vectorscope_size + scaled_x) * 4;
    require(zoomed_half_red[scaled_offset] > zoomed_half_red[scaled_offset + 1],
        "vectorscope 2x zoom scales trace coordinates around neutral");
    const auto dark_scope = dit::build_vectorscope(bars, 4, 1, 16, 19.0f, 0.0f, 0.0f);
    require(dark_scope != scope, "vectorscope data and grid brightness alter display");
    require(dit::build_vectorscope({}, 4, 1, 16).empty(), "invalid scope input is rejected");
    const auto parade = dit::build_rgb_parade(bars, 4, 1, 16);
    require(parade.size() == dit::parade_width * dit::parade_height * 4, "RGB parade output dimensions");
    const std::uint32_t mid_row = dit::parade_height - 1 - 128 * (dit::parade_height - 1) / 255;
    const std::size_t gray_trace = (static_cast<std::size_t>(mid_row) * dit::parade_width) * 4;
    require(parade[gray_trace] > 200, "neutral pixel appears at the expected parade level");
    const auto dim_parade = dit::build_rgb_parade(bars, 4, 1, 16, 2.2f, 0.0f, 0.0f);
    require(dim_parade[gray_trace] == 0 && parade[gray_trace] > 200, "parade data brightness can suppress trace data");
    const auto no_grid = dit::build_rgb_parade(bars, 4, 1, 16, 2.2f, 1.0f, 0.0f);
    const std::size_t grid_pixel = (static_cast<std::size_t>(0) * dit::parade_width + 1) * 4;
    require(no_grid[grid_pixel] == 0 && parade[grid_pixel] > 0, "parade grid brightness controls graticule");
    require(dit::build_rgb_parade({}, 4, 1, 16).empty(), "invalid parade input is rejected");

    const auto parsed_lut = dit::parse_cube_lut("TITLE test\nLUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        "0 0 0\n1 0 0\n0 1 0\n1 1 0\n0 0 1\n1 0 1\n0 1 1\n1 1 1\n");
    require(parsed_lut.lut.has_value() && parsed_lut.lut->dimension == 2, "valid 3D .cube LUT parses");
    require(parsed_lut.lut->rgba.size() == 32 && parsed_lut.lut->rgba[4] == 1.0f,
        "3D LUT converts RGB entries to RGBA float data");
    require(!dit::parse_cube_lut("LUT_3D_SIZE 3\n0 0 0\n").lut,
        "incomplete 3D LUT is rejected");
    require(!dit::parse_cube_lut("LUT_1D_SIZE 2\n").lut, "1D LUT is rejected");
    require(!dit::parse_cube_lut("LUT_3D_SIZE 66\n").lut, "oversized 3D LUT is rejected");
    require(dit::embedded_lut_count() >= 2, "LUTs/ are embedded at build time");
    for (std::size_t i = 0; i < dit::embedded_lut_count(); ++i) {
        const dit::EmbeddedLut &embedded = dit::embedded_luts()[i];
        require(embedded.name && embedded.fileName && !embedded.text.empty(), "embedded LUT has metadata");
        require(dit::parse_cube_lut(std::string(embedded.text)).lut.has_value(), "embedded LUT parses");
    }

    const std::filesystem::path zip_path = std::filesystem::temp_directory_path() / "dit_studio_test_preset.zip";
    std::string zip_error;
    const std::vector<dit::ZipEntry> zip_input{{"preset.json", {'{', '}', '\n'}},
        {"assets/data.bin", {0, 1, 2, 3, 250, 251, 252}} };
    require(dit::write_zip(zip_path.string(), zip_input, zip_error), "ZIP archive writes");
    std::vector<dit::ZipEntry> zip_output;
    require(dit::read_zip(zip_path.string(), zip_output, zip_error), "ZIP archive reads back");
    require(zip_output.size() == 2 && zip_output[0].name == "preset.json" &&
        zip_output[1].name == "assets/data.bin" && zip_output[1].data == zip_input[1].data, "ZIP round-trip preserves entries");
    std::vector<std::uint8_t> single;
    require(dit::read_zip_entry(zip_path.string(), "preset.json", single, zip_error) &&
        single == zip_input[0].data, "single ZIP entry can be read by name");
    {
        std::ofstream corrupt(zip_path, std::ios::binary | std::ios::trunc);
        corrupt << "not a zip";
    }
    require(!dit::read_zip(zip_path.string(), zip_output, zip_error), "corrupt ZIP is rejected");
    std::error_code ignored;
    std::filesystem::remove(zip_path, ignored);

    {
        const std::string_view version(dit::app_version());
        const std::string_view build(dit::app_build_number());
        const std::string_view display(dit::app_version_display());
        require(version.find('.') != std::string_view::npos, "manual version is non-empty SemVer");
        require(!build.empty() && std::all_of(build.begin(), build.end(), [](char c) { return c >= '0' && c <= '9'; }),
            "build number is digits");
        require(display.find(version) != std::string_view::npos && display.find(build) != std::string_view::npos,
            "display version contains version and build number");
    }

    require(dit::signal_label(dit::SignalState::no_device) == "No device", "no-device label");
    require(dit::signal_label(dit::SignalState::live) == "Live", "live label");
}
