#include "frame_contract.hpp"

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

    require(dit::signal_label(dit::SignalState::no_device) == "No device", "no-device label");
    require(dit::signal_label(dit::SignalState::live) == "Live", "live label");
}
