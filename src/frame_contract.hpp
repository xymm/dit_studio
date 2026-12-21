#pragma once

#include <cstdint>
#include <optional>
#include <string_view>

namespace dit {

struct FrameDescriptor {
    std::uint32_t width{};
    std::uint32_t height{};
    std::uint32_t pixel_format{}; // Backend-defined FourCC; never infer color from this alone.
    std::uint64_t sequence{};
    std::int64_t timestamp_ns{}; // Monotonic capture-domain timestamp, if provided.
};

enum class SignalState { no_device, awaiting_frame, live, lost, error };

struct Rotation {
    // Clockwise quarter turns in [0, 3].
    std::uint8_t quarter_turns{};
};

[[nodiscard]] std::optional<FrameDescriptor> validate_frame(FrameDescriptor frame) noexcept;
[[nodiscard]] constexpr std::uint32_t display_width(FrameDescriptor frame, Rotation rotation) noexcept {
    return rotation.quarter_turns % 2 == 0 ? frame.width : frame.height;
}
[[nodiscard]] constexpr std::uint32_t display_height(FrameDescriptor frame, Rotation rotation) noexcept {
    return rotation.quarter_turns % 2 == 0 ? frame.height : frame.width;
}
[[nodiscard]] std::string_view signal_label(SignalState state) noexcept;

} // namespace dit
