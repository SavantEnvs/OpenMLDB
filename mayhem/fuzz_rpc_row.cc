// Fuzz target: openmldb::codec::DecodeRpcRow (src/codec/sql_rpc_row_codec.h), which tablets and
// the SQL client use to split the brpc attachment of a Query / SubQuery / CallProcedure request
// (or response) into a multi-slice hybridse row. slice_num and size come from protobuf fields of the
// same untrusted request (row_slices / row_size); here input byte 0 is slice_num, bytes 1..4 are
// size (little endian) and the rest is the attachment, decoded at offset 0 as tablet_impl.cc does.
// Each decoded slice is then read end to end.
#include <stdint.h>
#include <string.h>

#include "butil/iobuf.h"
#include "codec/row.h"
#include "codec/sql_rpc_row_codec.h"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 5) return -1;
    size_t slice_num = data[0];
    uint32_t row_size;
    memcpy(&row_size, data + 1, sizeof(row_size));
    butil::IOBuf buf;
    buf.append(data + 5, size - 5);
    hybridse::codec::Row row;
    if (!openmldb::codec::DecodeRpcRow(buf, 0, row_size, slice_num, &row)) return 0;
    volatile uint32_t acc = 0;
    for (int32_t i = 0; i < row.GetRowPtrCnt(); i++) {
        const int8_t* p = row.buf(i);
        int32_t n = row.size(i);
        for (int32_t j = 0; p != nullptr && j < n; j++) acc = acc + static_cast<uint8_t>(p[j]);
    }
    (void)acc;
    return 0;
}
