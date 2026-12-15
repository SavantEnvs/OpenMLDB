// SQL compiled and run in request mode (window/union/key-generator paths) over a fixed
// SimpleCatalog. Input layout: 4 bytes int32, 8 bytes int64, 8 bytes timestamp, 1 byte key
// length n, n bytes key, then the SQL text. Those fields fill the request row of table t1.
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <string>

#include "fuzz_common.h"

static std::shared_ptr<hybridse::vm::SimpleCatalog> g_catalog;
static hybridse::type::TableDef g_table;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    g_catalog = fuzz_fixture::MakeCatalog();
    g_table = fuzz_fixture::MakeTable();
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 21) return -1;
    int32_t i32;
    int64_t i64, ts;
    memcpy(&i32, data, 4);
    memcpy(&i64, data + 4, 8);
    memcpy(&ts, data + 12, 8);
    size_t klen = data[20];
    data += 21;
    size -= 21;
    if (klen > size) return -1;
    std::string key(reinterpret_cast<const char*>(data), klen);
    std::string sql(reinterpret_cast<const char*>(data + klen), size - klen);

    hybridse::vm::EngineOptions options;
    hybridse::vm::Engine engine(g_catalog, options);
    hybridse::base::Status status;
    hybridse::vm::RequestRunSession session;
    if (!engine.Get(sql, "db", session, status) || status.code != hybridse::common::kOk) return 0;
    // RequestRunSession::Run takes a row encoded with GetRequestSchema(); only t1/t2 share the
    // schema the row is built with, so a query whose request table differs is not run.
    const auto& rs = session.GetRequestSchema();
    if (rs.size() != g_table.columns_size()) return 0;
    for (int c = 0; c < rs.size(); ++c) {
        if (rs.Get(c).type() != g_table.columns(c).type()) return 0;
    }
    hybridse::codec::Row req = fuzz_fixture::MakeRow(g_table, key, i32, i64, ts, 0.5);
    hybridse::codec::Row out;
    if (session.Run(req, &out) != 0) return 0;
    if (!out.empty()) {
        hybridse::codec::RowView view(session.GetSchema());
        view.Reset(out.buf(), out.size());
        for (int i = 0; i < session.GetSchema().size(); ++i) (void)view.GetAsString(i);
    }
    return 0;
}
