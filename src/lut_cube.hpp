#pragma once

#include <array>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace dit {

struct LutCube {
    std::uint32_t dimension = 0;
    std::array<float, 3> domain_min{0.0f, 0.0f, 0.0f};
    std::array<float, 3> domain_max{1.0f, 1.0f, 1.0f};
    // RGBA float32 values in .cube order (red index varies fastest).
    std::vector<float> rgba;
};

struct LutParseResult {
    std::optional<LutCube> lut;
    std::string error;
};

[[nodiscard]] LutParseResult parse_cube_lut(std::string_view text);

} // namespace dit
