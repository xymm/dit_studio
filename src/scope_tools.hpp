#pragma once

#include <cstdint>
#include <span>
#include <vector>

namespace dit {

inline constexpr std::uint32_t vectorscope_size = 512;
inline constexpr std::uint32_t parade_panel_width = 256;
inline constexpr std::uint32_t parade_height = 432;
inline constexpr std::uint32_t parade_width = parade_panel_width * 3;

// BGRA8 input, matching the Core Image scope readback. Produces an RGBA8
// vectorscope using the OBS reference's Rec.709 U/V mapping and overlays.
[[nodiscard]] std::vector<std::uint8_t> build_vectorscope(
    std::span<const std::uint8_t> bgra, std::uint32_t width, std::uint32_t height,
    std::uint32_t row_bytes, float skin_hue_degrees = 19.0f,
    float data_brightness = 2.0f, float grid_brightness = 0.43f, float zoom = 1.0f);

// Three-channel RGB parade matching the OBS reference's fixed SDR defaults.
[[nodiscard]] std::vector<std::uint8_t> build_rgb_parade(
    std::span<const std::uint8_t> bgra, std::uint32_t width, std::uint32_t height,
    std::uint32_t row_bytes, float gamma = 3.0f,
    float data_brightness = 2.0f, float grid_brightness = 0.59f);

} // namespace dit
