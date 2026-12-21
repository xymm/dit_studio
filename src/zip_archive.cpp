#include "zip_archive.hpp"

#include <zlib.h>

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <unordered_map>
#include <unordered_set>

namespace dit {
namespace {

constexpr uint32_t kLocalHeaderSignature = 0x04034b50u;
constexpr uint32_t kCentralHeaderSignature = 0x02014b50u;
constexpr uint32_t kEndCentralSignature = 0x06054b50u;
constexpr uint16_t kUtf8Flag = 0x0800u;
constexpr uint16_t kVersionNeeded = 20u;

void append_u16(std::vector<uint8_t> &out, uint16_t value) {
    out.push_back(static_cast<uint8_t>(value & 0xffu));
    out.push_back(static_cast<uint8_t>((value >> 8) & 0xffu));
}

void append_u32(std::vector<uint8_t> &out, uint32_t value) {
    out.push_back(static_cast<uint8_t>(value & 0xffu));
    out.push_back(static_cast<uint8_t>((value >> 8) & 0xffu));
    out.push_back(static_cast<uint8_t>((value >> 16) & 0xffu));
    out.push_back(static_cast<uint8_t>((value >> 24) & 0xffu));
}

uint16_t read_u16(const std::vector<uint8_t> &data, size_t offset) {
    return static_cast<uint16_t>(data[offset]) |
        static_cast<uint16_t>(static_cast<uint16_t>(data[offset + 1]) << 8);
}

uint32_t read_u32(const std::vector<uint8_t> &data, size_t offset) {
    return static_cast<uint32_t>(data[offset]) |
        (static_cast<uint32_t>(data[offset + 1]) << 8) |
        (static_cast<uint32_t>(data[offset + 2]) << 16) |
        (static_cast<uint32_t>(data[offset + 3]) << 24);
}

bool read_file(const std::string &path, std::vector<uint8_t> &data, size_t max_bytes, std::string &error) {
    std::ifstream file(path, std::ios::binary | std::ios::ate);
    if (!file) {
        error = "не удалось открыть файл";
        return false;
    }
    const std::streamoff size = file.tellg();
    if (size < 0 || static_cast<uint64_t>(size) > max_bytes) {
        error = "файл повреждён или превышает допустимый размер";
        return false;
    }
    file.seekg(0, std::ios::beg);
    data.resize(static_cast<size_t>(size));
    if (size > 0 && !file.read(reinterpret_cast<char *>(data.data()), size)) {
        error = "не удалось прочитать файл";
        return false;
    }
    return true;
}

bool deflate_raw(const std::vector<uint8_t> &input, std::vector<uint8_t> &output) {
    z_stream stream{};
    if (deflateInit2(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY) != Z_OK)
        return false;
    output.resize(deflateBound(&stream, static_cast<uLong>(input.size())));
    stream.next_in = const_cast<Bytef *>(reinterpret_cast<const Bytef *>(input.data()));
    stream.avail_in = static_cast<uInt>(input.size());
    stream.next_out = reinterpret_cast<Bytef *>(output.data());
    stream.avail_out = static_cast<uInt>(output.size());
    const int result = deflate(&stream, Z_FINISH);
    const size_t written = stream.total_out;
    deflateEnd(&stream);
    if (result != Z_STREAM_END) return false;
    output.resize(written);
    return true;
}

bool inflate_raw(const std::vector<uint8_t> &input, size_t expected_size, std::vector<uint8_t> &output) {
    if (expected_size > std::numeric_limits<uInt>::max()) return false;
    z_stream stream{};
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return false;
    output.resize(expected_size);
    stream.next_in = const_cast<Bytef *>(reinterpret_cast<const Bytef *>(input.data()));
    stream.avail_in = static_cast<uInt>(input.size());
    stream.next_out = reinterpret_cast<Bytef *>(output.data());
    stream.avail_out = static_cast<uInt>(output.size());
    int result = inflate(&stream, Z_FINISH);
    const size_t written = stream.total_out;
    const size_t remaining = stream.avail_in;
    inflateEnd(&stream);
    if (expected_size == 0 && result == Z_BUF_ERROR) return true;
    return result == Z_STREAM_END && written == expected_size && remaining == 0;
}

std::string hex_string(uint32_t value) {
    char buffer[16];
    std::snprintf(buffer, sizeof(buffer), "%08x", value);
    return buffer;
}

struct CentralEntry {
    std::string name;
    uint16_t flags = 0;
    uint16_t method = 0;
    uint32_t crc = 0;
    uint32_t compressed_size = 0;
    uint32_t uncompressed_size = 0;
    uint32_t local_offset = 0;
};

bool parse_central(const std::vector<uint8_t> &file, std::vector<CentralEntry> &entries, std::string &error) {
    if (file.size() < 22) {
        error = "архив слишком мал";
        return false;
    }
    const size_t search_begin = file.size() > 65557 ? file.size() - 65557 : 0;
    size_t eocd = std::string::npos;
    for (size_t pos = file.size() - 22 + 1; pos-- > search_begin;) {
        if (read_u32(file, pos) == kEndCentralSignature) {
            eocd = pos;
            break;
        }
    }
    if (eocd == std::string::npos) {
        error = "не найден конец центрального каталога";
        return false;
    }
    if (eocd + 22 > file.size()) {
        error = "повреждён конец центрального каталога";
        return false;
    }
    const uint16_t disk = read_u16(file, eocd + 4);
    const uint16_t central_disk = read_u16(file, eocd + 6);
    const uint16_t disk_entries = read_u16(file, eocd + 8);
    const uint16_t total_entries = read_u16(file, eocd + 10);
    const uint32_t central_size = read_u32(file, eocd + 12);
    const uint32_t central_offset = read_u32(file, eocd + 16);
    if (disk != 0 || central_disk != 0 || disk_entries != total_entries) {
        error = "многотомные архивы не поддерживаются";
        return false;
    }
    if (static_cast<uint64_t>(central_offset) + central_size > file.size() || central_offset > eocd) {
        error = "центральный каталог выходит за пределы файла";
        return false;
    }
    size_t offset = central_offset;
    entries.clear();
    entries.reserve(total_entries);
    std::unordered_set<std::string> names;
    for (uint32_t i = 0; i < total_entries; ++i) {
        if (offset + 46 > static_cast<size_t>(central_offset) + central_size ||
            offset + 46 > file.size() || read_u32(file, offset) != kCentralHeaderSignature) {
            error = "повреждена запись центрального каталога";
            return false;
        }
        CentralEntry entry;
        entry.flags = read_u16(file, offset + 8);
        entry.method = read_u16(file, offset + 10);
        entry.crc = read_u32(file, offset + 16);
        entry.compressed_size = read_u32(file, offset + 20);
        entry.uncompressed_size = read_u32(file, offset + 24);
        const uint16_t name_len = read_u16(file, offset + 28);
        const uint16_t extra_len = read_u16(file, offset + 30);
        const uint16_t comment_len = read_u16(file, offset + 32);
        entry.local_offset = read_u32(file, offset + 42);
        const size_t variable = static_cast<size_t>(name_len) + extra_len + comment_len;
        if (offset + 46 + variable > static_cast<size_t>(central_offset) + central_size ||
            offset + 46 + variable > file.size()) {
            error = "повреждено имя записи архива";
            return false;
        }
        entry.name.assign(reinterpret_cast<const char *>(file.data() + offset + 46), name_len);
        if (entry.name.empty() || !names.insert(entry.name).second) {
            error = "пустое или повторяющееся имя в архиве";
            return false;
        }
        if ((entry.flags & 0x0001u) != 0) {
            error = "зашифрованные записи не поддерживаются";
            return false;
        }
        entries.push_back(std::move(entry));
        offset += 46 + variable;
    }
    return true;
}

bool extract_entry(const std::vector<uint8_t> &file, const CentralEntry &entry, std::vector<uint8_t> &data, std::string &error) {
    if (static_cast<uint64_t>(entry.local_offset) + 30 > file.size() ||
        read_u32(file, entry.local_offset) != kLocalHeaderSignature) {
        error = "повреждён локальный заголовок";
        return false;
    }
    const uint16_t name_len = read_u16(file, entry.local_offset + 26);
    const uint16_t extra_len = read_u16(file, entry.local_offset + 28);
    const uint64_t data_offset = static_cast<uint64_t>(entry.local_offset) + 30 + name_len + extra_len;
    if (data_offset + entry.compressed_size > file.size()) {
        error = "данные записи выходят за пределы файла";
        return false;
    }
    const uint8_t *compressed = file.data() + data_offset;
    if (entry.method == 0) {
        if (entry.compressed_size != entry.uncompressed_size) {
            error = "размер записи не совпадает";
            return false;
        }
        data.assign(compressed, compressed + entry.compressed_size);
    } else if (entry.method == 8) {
        std::vector<uint8_t> compressed_data(compressed, compressed + entry.compressed_size);
        if (!inflate_raw(compressed_data, entry.uncompressed_size, data)) {
            error = "не удалось распаковать запись";
            return false;
        }
    } else {
        error = "метод сжатия ZIP не поддерживается";
        return false;
    }
    const uLong crc = crc32(0L, Z_NULL, 0);
    const uLong actual = crc32(crc, data.data(), static_cast<uInt>(data.size()));
    if (actual != entry.crc) {
        error = "контрольная сумма записи не совпадает";
        return false;
    }
    return true;
}

} // namespace

bool write_zip(const std::string &path, const std::vector<ZipEntry> &entries, std::string &error) {
    if (entries.size() > 1024) {
        error = "слишком много файлов в архиве";
        return false;
    }
    std::vector<uint8_t> out;
    struct WrittenEntry {
        uint32_t offset;
        uint32_t crc;
        uint32_t compressed_size;
        uint32_t uncompressed_size;
        uint16_t method;
        const ZipEntry *entry;
    };
    std::vector<WrittenEntry> written;
    written.reserve(entries.size());
    uint64_t total_uncompressed = 0;
    for (const ZipEntry &entry : entries) {
        if (entry.name.empty() || entry.name.size() > 65535 || entry.data.size() > std::numeric_limits<uint32_t>::max()) {
            error = "некорректная запись архива";
            return false;
        }
        total_uncompressed += entry.data.size();
        if (total_uncompressed > 512ull * 1024ull * 1024ull) {
            error = "пресет слишком большой";
            return false;
        }
        const uLong crc_base = crc32(0L, Z_NULL, 0);
        const uint32_t crc = static_cast<uint32_t>(crc32(crc_base, entry.data.data(), static_cast<uInt>(entry.data.size())));
        std::vector<uint8_t> compressed;
        uint16_t method = 0;
        if (!entry.data.empty() && deflate_raw(entry.data, compressed) && compressed.size() < entry.data.size()) {
            method = 8;
        } else {
            compressed = entry.data;
            method = 0;
        }
        const uint32_t offset = static_cast<uint32_t>(out.size());
        append_u32(out, kLocalHeaderSignature);
        append_u16(out, kVersionNeeded);
        append_u16(out, kUtf8Flag);
        append_u16(out, method);
        append_u16(out, 0);
        append_u16(out, 0);
        append_u32(out, crc);
        append_u32(out, static_cast<uint32_t>(compressed.size()));
        append_u32(out, static_cast<uint32_t>(entry.data.size()));
        append_u16(out, static_cast<uint16_t>(entry.name.size()));
        append_u16(out, 0);
        out.insert(out.end(), entry.name.begin(), entry.name.end());
        out.insert(out.end(), compressed.begin(), compressed.end());
        written.push_back({offset, crc, static_cast<uint32_t>(compressed.size()),
            static_cast<uint32_t>(entry.data.size()), method, &entry});
    }
    const uint32_t central_offset = static_cast<uint32_t>(out.size());
    for (const WrittenEntry &item : written) {
        append_u32(out, kCentralHeaderSignature);
        append_u16(out, kVersionNeeded);
        append_u16(out, kVersionNeeded);
        append_u16(out, kUtf8Flag);
        append_u16(out, item.method);
        append_u16(out, 0);
        append_u16(out, 0);
        append_u32(out, item.crc);
        append_u32(out, item.compressed_size);
        append_u32(out, item.uncompressed_size);
        append_u16(out, static_cast<uint16_t>(item.entry->name.size()));
        append_u16(out, 0);
        append_u16(out, 0);
        append_u16(out, 0);
        append_u16(out, 0);
        append_u32(out, 0);
        append_u32(out, item.offset);
        out.insert(out.end(), item.entry->name.begin(), item.entry->name.end());
    }
    const uint32_t central_size = static_cast<uint32_t>(out.size() - central_offset);
    append_u32(out, kEndCentralSignature);
    append_u16(out, 0);
    append_u16(out, 0);
    append_u16(out, static_cast<uint16_t>(written.size()));
    append_u16(out, static_cast<uint16_t>(written.size()));
    append_u32(out, central_size);
    append_u32(out, central_offset);
    append_u16(out, 0);
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    if (!file) {
        error = "не удалось создать файл";
        return false;
    }
    file.write(reinterpret_cast<const char *>(out.data()), static_cast<std::streamsize>(out.size()));
    if (!file) {
        error = "не удалось записать файл";
        return false;
    }
    return true;
}

bool read_zip_entry(const std::string &path, const std::string &name, std::vector<uint8_t> &data, std::string &error) {
    std::vector<uint8_t> file;
    if (!read_file(path, file, 512ull * 1024ull * 1024ull, error)) return false;
    std::vector<CentralEntry> entries;
    if (!parse_central(file, entries, error)) return false;
    for (const CentralEntry &entry : entries) {
        if (entry.name == name) {
            if (entry.uncompressed_size > 256ull * 1024ull * 1024ull) {
                error = "запись слишком большая";
                return false;
            }
            return extract_entry(file, entry, data, error);
        }
    }
    error = "в архиве нет файла " + name;
    return false;
}

bool read_zip(const std::string &path, std::vector<ZipEntry> &entries, std::string &error,
    size_t max_total_bytes, size_t max_entries) {
    std::vector<uint8_t> file;
    if (!read_file(path, file, 512ull * 1024ull * 1024ull, error)) return false;
    std::vector<CentralEntry> central;
    if (!parse_central(file, central, error)) return false;
    if (central.size() > max_entries) {
        error = "слишком много файлов в архиве";
        return false;
    }
    size_t total = 0;
    entries.clear();
    entries.reserve(central.size());
    for (const CentralEntry &entry : central) {
        if (entry.uncompressed_size > max_total_bytes || total + entry.uncompressed_size > max_total_bytes) {
            error = "распакованный размер архива превышает лимит";
            return false;
        }
        total += entry.uncompressed_size;
        ZipEntry out;
        out.name = entry.name;
        if (!extract_entry(file, entry, out.data, error)) return false;
        entries.push_back(std::move(out));
    }
    return true;
}

} // namespace dit
