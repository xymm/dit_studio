#include "lut_cube.hpp"

#include <cmath>
#include <sstream>
#include <string>

namespace dit {
namespace {

bool parse_triplet(std::istringstream& stream, std::array<float, 3>& values) {
    for (float& value : values) {
        double parsed = 0.0;
        if (!(stream >> parsed) || !std::isfinite(parsed)) return false;
        value = static_cast<float>(parsed);
    }
    std::string extra;
    return !(stream >> extra);
}

std::string trim(std::string value) {
    const auto first = value.find_first_not_of(" \t\r\n");
    if (first == std::string::npos) return {};
    const auto last = value.find_last_not_of(" \t\r\n");
    return value.substr(first, last - first + 1);
}

} // namespace

LutParseResult parse_cube_lut(std::string_view text) {
    LutCube lut;
    bool has_dimension = false;
    std::vector<std::array<float, 3>> values;
    std::istringstream input{std::string(text)};
    std::string line;
    std::size_t line_number = 0;
    while (std::getline(input, line)) {
        ++line_number;
        const auto comment = line.find('#');
        if (comment != std::string::npos) line.resize(comment);
        line = trim(std::move(line));
        if (line.empty()) continue;
        std::istringstream row(line);
        std::string token;
        row >> token;
        if (token == "TITLE") continue;
        if (token == "LUT_1D_SIZE") return {std::nullopt, "1D LUT is not supported"};
        if (token == "LUT_3D_SIZE") {
            std::uint32_t dimension = 0;
            std::string extra;
            if (!(row >> dimension) || (row >> extra) || dimension < 2 || dimension > 65)
                return {std::nullopt, "LUT_3D_SIZE must be between 2 and 65"};
            if (has_dimension) return {std::nullopt, "duplicate LUT_3D_SIZE"};
            lut.dimension = dimension;
            has_dimension = true;
            continue;
        }
        if (token == "DOMAIN_MIN" || token == "DOMAIN_MAX") {
            std::array<float, 3> triplet{};
            if (!parse_triplet(row, triplet))
                return {std::nullopt, "invalid " + token + " at line " + std::to_string(line_number)};
            if (token == "DOMAIN_MIN") lut.domain_min = triplet;
            else lut.domain_max = triplet;
            continue;
        }

        row.clear();
        row.str(line);
        std::array<float, 3> triplet{};
        if (!parse_triplet(row, triplet))
            return {std::nullopt, "unsupported directive or invalid RGB row at line " + std::to_string(line_number)};
        values.push_back(triplet);
    }

    if (!has_dimension) return {std::nullopt, "missing LUT_3D_SIZE"};
    for (std::size_t channel = 0; channel < 3; ++channel) {
        if (!(lut.domain_max[channel] > lut.domain_min[channel]))
            return {std::nullopt, "DOMAIN_MAX must exceed DOMAIN_MIN"};
    }
    const std::size_t expected = static_cast<std::size_t>(lut.dimension) * lut.dimension * lut.dimension;
    if (values.size() != expected)
        return {std::nullopt, "expected " + std::to_string(expected) + " RGB rows, got " + std::to_string(values.size())};
    lut.rgba.reserve(expected * 4);
    for (const auto& value : values) {
        lut.rgba.insert(lut.rgba.end(), value.begin(), value.end());
        lut.rgba.push_back(1.0f);
    }
    return {std::move(lut), {}};
}

} // namespace dit
