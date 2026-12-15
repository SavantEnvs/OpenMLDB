// Fuzz target: OpenMLDB's storage row codec, openmldb::codec::RowView (src/codec/codec.h). Tablets
// decode rows they receive from clients, SDKs and replicas (Put / binlog replay / scans) with it.
// A fixed schema covers every column type; the input is the encoded row. RowView::Reset is the
// codec's own validation (header size == input length); every column is then read through the
// typed getters and GetStrValue, as the SDK and tablet do when they decode a row.
#include <stdint.h>
#include <string.h>

#include <memory>
#include <string>

#include "codec/codec.h"

using openmldb::codec::RowView;
using openmldb::codec::Schema;
namespace type = openmldb::type;

static Schema* g_schema;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    g_schema = new Schema();
    const type::DataType types[] = {type::kBool,   type::kSmallInt, type::kInt,       type::kBigInt,
                                    type::kFloat,  type::kDouble,   type::kVarchar,   type::kDate,
                                    type::kTimestamp, type::kString, type::kVarchar};
    int i = 0;
    for (auto t : types) {
        auto* c = g_schema->Add();
        c->set_name("c" + std::to_string(i++));
        c->set_data_type(t);
    }
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size > UINT32_MAX) return -1;
    // Exact-size heap copy so reads past the row are caught.
    std::unique_ptr<int8_t[]> row(new int8_t[size ? size : 1]);
    if (size) memcpy(row.get(), data, size);
    RowView view(*g_schema);
    if (!view.Reset(row.get(), static_cast<uint32_t>(size))) return -1;
    for (int i = 0; i < g_schema->size(); i++) {
        std::string s;
        view.GetStrValue(i, &s);
        bool b; int16_t i16; int32_t i32; int64_t i64; float f; double d; uint32_t y, m, dd;
        char* p = nullptr; uint32_t len = 0;
        switch (g_schema->Get(i).data_type()) {
            case type::kBool: view.GetBool(i, &b); break;
            case type::kSmallInt: view.GetInt16(i, &i16); break;
            case type::kInt: view.GetInt32(i, &i32); break;
            case type::kBigInt: view.GetInt64(i, &i64); break;
            case type::kFloat: view.GetFloat(i, &f); break;
            case type::kDouble: view.GetDouble(i, &d); break;
            case type::kDate: view.GetDate(i, &y, &m, &dd); view.GetDate(i, &i32); break;
            case type::kTimestamp: view.GetTimestamp(i, &i64); break;
            default:
                if (view.GetString(i, &p, &len) == 0 && len) {
                    volatile char c = p[0] ^ p[len - 1];
                    (void)c;
                }
        }
    }
    return 0;
}
