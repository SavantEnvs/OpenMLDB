// Fuzz target: OpenMLDB's binlog / snapshot record reader (src/log/log_reader.h), the code that
// replays binlog files on tablet recovery and reads snapshot files (and parse_log / data_exporter).
// The input is written to a scratch file and read the way src/tools/parse_log.cc does: NewSeqFile
// over the FILE*, Reader::ReadRecord until it stops, each record parsed as an api::LogEntry.
// Input byte 0, bit 0 selects the compressed (snapshot) block format, as parse_log does from the
// file name; the rest is the file. Checksums are off, the default of --binlog_enable_crc.
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <string>

#include "log/log_reader.h"
#include "log/sequential_file.h"
#include "log/status.h"
#include "proto/tablet.pb.h"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 1) return -1;
    const bool compressed = data[0] & 1;
    const char* tmpdir = getenv("TMPDIR");
    std::string path = std::string(tmpdir && *tmpdir ? tmpdir : "/tmp") + "/fuzz_binlog_XXXXXX";
    int fd = mkstemp(&path[0]);
    if (fd < 0) abort();
    size_t off = 1;
    while (off < size) {
        ssize_t n = write(fd, data + off, size - off);
        if (n <= 0) abort();
        off += static_cast<size_t>(n);
    }
    close(fd);
    FILE* f = fopen(path.c_str(), "rb");
    if (f == nullptr) abort();
    {
        // The SequentialFile owns (and fcloses) the FILE*.
        openmldb::log::SequentialFile* sf = openmldb::log::NewSeqFile(path, f);
        openmldb::log::Reader reader(sf, nullptr, false, 0, compressed);
        std::string scratch;
        while (true) {
            openmldb::base::Slice record;
            openmldb::log::Status st = reader.ReadRecord(&record, &scratch);
            if (!st.ok()) break;
            openmldb::api::LogEntry entry;
            if (entry.ParseFromArray(record.data(), static_cast<int>(record.size()))) {
                (void)entry.ByteSizeLong();
            }
        }
        delete sf;
    }
    unlink(path.c_str());
    return 0;
}
