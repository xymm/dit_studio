#include "frame_contract.hpp"
#include "scope_tools.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdlib>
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
    require(dit::build_vectorscope({}, 4, 1, 16).empty(), "invalid scope input is rejected");
    const auto parade = dit::build_rgb_parade(bars, 4, 1, 16);
    require(parade.size() == dit::parade_width * dit::parade_height * 4, "RGB parade output dimensions");
    const std::uint32_t mid_row = dit::parade_height - 1 - 128 * (dit::parade_height - 1) / 255;
    const std::size_t gray_trace = (static_cast<std::size_t>(mid_row) * dit::parade_width) * 4;
    require(parade[gray_trace] > 200, "neutral pixel appears at the expected parade level");
    require(dit::build_rgb_parade({}, 4, 1, 16).empty(), "invalid parade input is rejected");

    require(dit::signal_label(dit::SignalState::no_device) == "No device", "no-device label");
    require(dit::signal_label(dit::SignalState::live) == "Live", "live label");
}
