#include "frame_contract.hpp"

#include <algorithm>

namespace dit {

std::optional<FrameDescriptor> validate_frame(FrameDescriptor frame) noexcept {
    if (frame.width == 0 || frame.height == 0) return std::nullopt;
    return frame;
}

Point2 source_to_display(Point2 source, Rotation rotation) noexcept {
    switch (rotation.quarter_turns % 4) {
    case 1: return {source.y, 1.0 - source.x};
    case 2: return {1.0 - source.x, 1.0 - source.y};
    case 3: return {1.0 - source.y, source.x};
    default: return source;
    }
}

std::optional<Point2> source_anchor_from_aspect_fit(Point2 click, Rect2 viewport,
    std::uint32_t source_width, std::uint32_t source_height, Rotation rotation) noexcept {
    if (source_width == 0 || source_height == 0 || viewport.width <= 0.0 || viewport.height <= 0.0) return std::nullopt;
    const bool quarter_turn = rotation.quarter_turns % 2 != 0;
    const double display_width = quarter_turn ? source_height : source_width;
    const double display_height = quarter_turn ? source_width : source_height;
    const double scale = std::min(viewport.width / display_width, viewport.height / display_height);
    const double width = display_width * scale;
    const double height = display_height * scale;
    const double left = viewport.x + (viewport.width - width) / 2.0;
    const double bottom = viewport.y + (viewport.height - height) / 2.0;
    if (click.x < left || click.x > left + width || click.y < bottom || click.y > bottom + height) return std::nullopt;
    const Point2 display{(click.x - left) / width, (click.y - bottom) / height};
    switch (rotation.quarter_turns % 4) {
    case 1: return Point2{1.0 - display.y, display.x};
    case 2: return Point2{1.0 - display.x, 1.0 - display.y};
    case 3: return Point2{display.y, 1.0 - display.x};
    default: return display;
    }
}

Rect2 centered_zoom_crop(Point2 source_anchor, Rotation rotation) noexcept {
    const Point2 center = source_to_display(source_anchor, rotation);
    constexpr double extent = 0.5;
    const auto clamp_start = [](double value) { return std::clamp(value, 0.0, 0.5); };
    return {clamp_start(center.x - extent / 2.0), clamp_start(center.y - extent / 2.0), extent, extent};
}

std::string_view signal_label(SignalState state) noexcept {
    switch (state) {
    case SignalState::no_device: return "No device";
    case SignalState::awaiting_frame: return "Waiting for frame";
    case SignalState::live: return "Live";
    case SignalState::lost: return "Signal lost";
    case SignalState::error: return "Error";
    }
    return "Unknown";
}

} // namespace dit
