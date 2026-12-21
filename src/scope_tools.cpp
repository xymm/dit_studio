#include "scope_tools.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <limits>

namespace dit {
namespace {
constexpr float chroma_scale = 0.95f;
using Pixels = std::vector<std::uint8_t>;

void put(Pixels& image, int x, int y, std::uint8_t r, std::uint8_t g, std::uint8_t b) {
    constexpr int size = static_cast<int>(vectorscope_size);
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    const auto offset = (static_cast<std::size_t>(y) * vectorscope_size + static_cast<std::uint32_t>(x)) * 4;
    image[offset] = r; image[offset + 1] = g; image[offset + 2] = b; image[offset + 3] = 255;
}

void put_max(Pixels& image, int x, int y, std::uint8_t r, std::uint8_t g, std::uint8_t b) {
    constexpr int size = static_cast<int>(vectorscope_size);
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    const auto offset = (static_cast<std::size_t>(y) * vectorscope_size + static_cast<std::uint32_t>(x)) * 4;
    image[offset] = std::max(image[offset], r);
    image[offset + 1] = std::max(image[offset + 1], g);
    image[offset + 2] = std::max(image[offset + 2], b);
    image[offset + 3] = 255;
}

void line(Pixels& image, int x0, int y0, int x1, int y1, std::uint8_t r, std::uint8_t g, std::uint8_t b) {
    int dx = std::abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
    int dy = -std::abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
    int error = dx + dy;
    for (;;) {
        put_max(image, x0, y0, r, g, b);
        if (x0 == x1 && y0 == y1) break;
        const int doubled = 2 * error;
        if (doubled >= dy) { error += dy; x0 += sx; }
        if (doubled <= dx) { error += dx; y0 += sy; }
    }
}

std::array<int, 2> gamut_point(float r, float g, float b, float zoom = 1.0f) {
    constexpr float kr = 0.2126f, kb = 0.0722f;
    const float y = kr * r + (1.0f - kr - kb) * g + kb * b;
    const float u = (b - y) / (2.0f * (1.0f - kb));
    const float v = (r - y) / (2.0f * (1.0f - kr));
    const float max_coord = static_cast<float>(vectorscope_size - 1);
    return {
        static_cast<int>(std::lround((0.5f + u * chroma_scale * zoom) * max_coord)),
        static_cast<int>(std::lround((0.5f - v * chroma_scale * zoom) * max_coord))
    };
}

std::uint8_t scaled_overlay(float base, float brightness) {
    return static_cast<std::uint8_t>(
        std::clamp(std::lround(base * brightness / 0.18f), 0l, 255l));
}

std::array<float, 2> skin_vector(float hue) {
    const float h = std::clamp(hue, 0.0f, 60.0f) / 60.0f;
    constexpr float s = 0.5f, value = 0.85f;
    const int sector = static_cast<int>(std::floor(h));
    const float f = h - std::floor(h);
    const float p = value * (1.0f - s), q = value * (1.0f - s * f), t = value * (1.0f - s * (1.0f - f));
    float r{}, g{}, b{};
    switch (sector) {
    case 0: r = value; g = t; b = p; break;
    case 1: r = q; g = value; b = p; break;
    case 2: r = p; g = value; b = t; break;
    case 3: r = p; g = q; b = value; break;
    case 4: r = t; g = p; b = value; break;
    default: r = value; g = p; b = q; break;
    }
    const float y = 0.2126f * r + 0.7152f * g + 0.0722f * b;
    return {(b - y) / 1.8556f, (r - y) / 1.5748f};
}
} // namespace

std::vector<std::uint8_t> build_vectorscope(std::span<const std::uint8_t> bgra,
    std::uint32_t width, std::uint32_t height, std::uint32_t row_bytes, float skin_hue_degrees,
    float data_brightness, float grid_brightness, float zoom) {
    if (width == 0 || height == 0 || row_bytes < width * 4 ||
        static_cast<std::uint64_t>(row_bytes) * height > bgra.size()) return {};
    data_brightness = std::clamp(data_brightness, 0.0f, 6.0f);
    grid_brightness = std::clamp(grid_brightness, 0.0f, 2.0f);
    zoom = zoom >= 1.5f ? 2.0f : 1.0f;

    constexpr std::size_t pixel_count = static_cast<std::size_t>(vectorscope_size) * vectorscope_size;
    std::vector<std::uint32_t> counts(pixel_count, 0);
    const float max_coord = static_cast<float>(vectorscope_size - 1);
    for (std::uint32_t y = 0; y < height; ++y) {
        const auto* row = bgra.data() + static_cast<std::size_t>(y) * row_bytes;
        for (std::uint32_t x = 0; x < width; ++x) {
            const auto* pixel = row + static_cast<std::size_t>(x) * 4;
            if (pixel[3] == 0) continue;
            const float b = pixel[0] / 255.0f, g = pixel[1] / 255.0f, r = pixel[2] / 255.0f;
            constexpr float kr = 0.2126f, kb = 0.0722f;
            const float luma = kr * r + (1.0f - kr - kb) * g + kb * b;
            const float u = (b - luma) / (2.0f * (1.0f - kb));
            const float v = (r - luma) / (2.0f * (1.0f - kr));
            const float fx = (0.5f + u * chroma_scale * zoom) * max_coord;
            const float fy = (0.5f - v * chroma_scale * zoom) * max_coord;
            const int x0 = static_cast<int>(std::floor(fx - 0.5f));
            const int y0 = static_cast<int>(std::floor(fy - 0.5f));
            for (int dy = 0; dy < 2; ++dy) {
                const int py = y0 + dy;
                if (py < 0 || py >= static_cast<int>(vectorscope_size)) continue;
                for (int dx = 0; dx < 2; ++dx) {
                    const int px = x0 + dx;
                    if (px < 0 || px >= static_cast<int>(vectorscope_size)) continue;
                    auto& count = counts[static_cast<std::size_t>(py) * vectorscope_size + static_cast<std::size_t>(px)];
                    if (count != std::numeric_limits<std::uint32_t>::max()) ++count;
                }
            }
        }
    }

    Pixels image(pixel_count * 4, 0);
    for (std::size_t i = 3; i < image.size(); i += 4) image[i] = 255;
    for (std::uint32_t y = 0; y < vectorscope_size; ++y) {
        for (std::uint32_t x = 0; x < vectorscope_size; ++x) {
            const auto count = counts[static_cast<std::size_t>(y) * vectorscope_size + x];
            if (!count) continue;
            const float u = ((x + 0.5f) / max_coord - 0.5f) / (chroma_scale * zoom);
            const float v = (0.5f - (y + 0.5f) / max_coord) / (chroma_scale * zoom);
            const auto byte = [](float c) { return static_cast<std::uint8_t>(std::clamp(c, 0.0f, 1.0f) * 255.0f + 0.5f); };
            const float r = 0.5f + 1.5748f * v, g = 0.5f - 0.1873f * u - 0.4681f * v, b = 0.5f + 1.8556f * u;
            const std::uint32_t intensity = std::min<std::uint32_t>(255, static_cast<std::uint32_t>((30 + count * 24) * data_brightness));
            put(image, static_cast<int>(x), static_cast<int>(y),
                static_cast<std::uint8_t>(byte(r) * intensity / 255),
                static_cast<std::uint8_t>(byte(g) * intensity / 255),
                static_cast<std::uint8_t>(byte(b) * intensity / 255));
        }
    }

    const auto grid = scaled_overlay(45.0f, grid_brightness);
    const int center = static_cast<int>(std::lround(max_coord * 0.5f));
    for (int i = 0; i < static_cast<int>(vectorscope_size); ++i) {
        put_max(image, center, i, grid, grid, grid);
        put_max(image, i, center, grid, grid, grid);
    }
    const std::array<std::array<float, 3>, 6> colors{{{{1,0,0}},{{1,1,0}},{{0,1,0}},{{0,1,1}},{{0,0,1}},{{1,0,1}}}};
    std::array<std::array<int, 2>, 6> points{};
    for (std::size_t i = 0; i < colors.size(); ++i) points[i] = gamut_point(colors[i][0], colors[i][1], colors[i][2], zoom);
    const auto overlay = scaled_overlay(55.0f, grid_brightness);
    for (std::size_t i = 0; i < points.size(); ++i) line(image, points[i][0], points[i][1], points[(i + 1) % points.size()][0], points[(i + 1) % points.size()][1], overlay, overlay, overlay);
    constexpr int target_radius = 6;
    const std::array<std::array<std::uint8_t, 3>, 6> marker{{{{255,55,55}},{{255,225,55}},{{55,255,55}},{{55,235,255}},{{75,110,255}},{{255,55,255}}}};
    for (std::size_t i = 0; i < points.size(); ++i)
        for (int dy = -target_radius; dy <= target_radius; ++dy)
            for (int dx = -target_radius; dx <= target_radius; ++dx)
                put(image, points[i][0] + dx, points[i][1] + dy,
                    scaled_overlay(marker[i][0], grid_brightness),
                    scaled_overlay(marker[i][1], grid_brightness),
                    scaled_overlay(marker[i][2], grid_brightness));

    const auto skin = skin_vector(skin_hue_degrees);
    const float angle = std::atan2(skin[1], skin[0]);
    float radius = 0.0f;
    for (const auto& point : points) radius = std::max(radius, static_cast<float>(std::hypot(point[0] - center, point[1] - center)));
    const int end_x = static_cast<int>(center + std::cos(angle) * radius);
    const int end_y = static_cast<int>(center - std::sin(angle) * radius);
    line(image, center, center, end_x, end_y, overlay, overlay, overlay);
    return image;
}

std::vector<std::uint8_t> build_rgb_parade(std::span<const std::uint8_t> bgra,
    std::uint32_t width, std::uint32_t height, std::uint32_t row_bytes, float gamma,
    float data_brightness, float grid_brightness) {
    if (width == 0 || height == 0 || row_bytes < static_cast<std::uint64_t>(width) * 4 ||
        static_cast<std::uint64_t>(row_bytes) * height > bgra.size()) return {};
    gamma = std::clamp(gamma, 0.5f, 6.0f);
    data_brightness = std::clamp(data_brightness, 0.0f, 6.0f);
    grid_brightness = std::clamp(grid_brightness, 0.0f, 2.0f);
    constexpr std::size_t plane = static_cast<std::size_t>(parade_panel_width) * parade_height;
    std::vector<std::uint32_t> counts(plane * 3, 0);
    for (std::uint32_t y = 0; y < height; ++y) {
        const auto* row = bgra.data() + static_cast<std::size_t>(y) * row_bytes;
        for (std::uint32_t x = 0; x < width; ++x) {
            const auto* pixel = row + static_cast<std::size_t>(x) * 4;
            if (pixel[3] == 0) continue;
            const std::uint32_t column = std::min(parade_panel_width - 1,
                static_cast<std::uint32_t>(static_cast<std::uint64_t>(x) * parade_panel_width / width));
            const std::array<std::uint8_t, 3> values{pixel[2], pixel[1], pixel[0]};
            for (std::size_t channel = 0; channel < values.size(); ++channel) {
                const std::uint32_t row_y = (parade_height - 1) -
                    static_cast<std::uint32_t>(values[channel]) * (parade_height - 1) / 255;
                ++counts[channel * plane + static_cast<std::size_t>(row_y) * parade_panel_width + column];
            }
        }
    }

    std::vector<std::uint8_t> image(static_cast<std::size_t>(parade_width) * parade_height * 4, 0);
    for (std::size_t i = 3; i < image.size(); i += 4) image[i] = 255;
    constexpr std::array<std::array<float, 3>, 3> channel_colors{{{{1.00f, 0.22f, 0.22f}},
        {{0.22f, 1.00f, 0.22f}}, {{0.28f, 0.46f, 1.00f}}}};
    for (std::uint32_t channel = 0; channel < 3; ++channel) {
        for (std::uint32_t y = 0; y < parade_height; ++y) {
            for (std::uint32_t x = 0; x < parade_panel_width; ++x) {
                const auto count = counts[static_cast<std::size_t>(channel) * plane +
                    static_cast<std::size_t>(y) * parade_panel_width + x];
                if (!count) continue;
                const float density = std::min(1.0f, static_cast<float>(count) / height * 10.0f);
                const auto intensity = static_cast<std::uint32_t>(std::min(255.0f,
                    std::pow(density, 1.0f / gamma) * 255.0f * data_brightness + 0.5f));
                const auto offset = (static_cast<std::size_t>(y) * parade_width +
                    static_cast<std::size_t>(channel) * parade_panel_width + x) * 4;
                for (std::size_t component = 0; component < 3; ++component)
                    image[offset + component] = static_cast<std::uint8_t>(intensity * channel_colors[channel][component]);
            }
        }
    }
    const auto put_max = [&image](int x, int y, std::uint8_t r, std::uint8_t g, std::uint8_t b) {
        if (x < 0 || y < 0 || x >= static_cast<int>(parade_width) || y >= static_cast<int>(parade_height)) return;
        const auto offset = (static_cast<std::size_t>(y) * parade_width + static_cast<std::uint32_t>(x)) * 4;
        image[offset] = std::max(image[offset], r);
        image[offset + 1] = std::max(image[offset + 1], g);
        image[offset + 2] = std::max(image[offset + 2], b);
        image[offset + 3] = 255;
    };
    const auto grid = scaled_overlay(45.0f, grid_brightness);
    for (int level = 0; level <= 4; ++level) {
        const int y = level * static_cast<int>(parade_height - 1) / 4;
        for (std::uint32_t x = 0; x < parade_width; ++x) put_max(static_cast<int>(x), y, grid, grid, grid);
    }
    for (std::uint32_t channel = 0; channel <= 3; ++channel) {
        const int x = static_cast<int>(channel * parade_panel_width);
        for (std::uint32_t y = 0; y < parade_height; ++y) put_max(x, static_cast<int>(y), grid, grid, grid);
    }
    return image;
}

} // namespace dit
