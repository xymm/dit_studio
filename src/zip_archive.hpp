#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace dit {

struct ZipEntry {
    std::string name;
    std::vector<uint8_t> data;
};

bool write_zip(const std::string &path, const std::vector<ZipEntry> &entries, std::string &error);
bool read_zip(const std::string &path, std::vector<ZipEntry> &entries, std::string &error,
    size_t max_total_bytes = 256u * 1024u * 1024u, size_t max_entries = 1024u);
bool read_zip_entry(const std::string &path, const std::string &name, std::vector<uint8_t> &data,
    std::string &error);

} // namespace dit
