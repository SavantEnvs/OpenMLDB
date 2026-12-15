// SQL text compiled (physical plan + LLVM JIT codegen) and run in batch mode over a
// fixed in-memory SimpleCatalog. A fresh Engine per input, so no compile cache carries over.
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

#include "fuzz_common.h"

static std::shared_ptr<hybridse::vm::SimpleCatalog> g_catalog;

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    g_catalog = fuzz_fixture::MakeCatalog();
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    std::string sql(reinterpret_cast<const char*>(data), size);
    hybridse::vm::EngineOptions options;
    hybridse::vm::Engine engine(g_catalog, options);
    hybridse::base::Status status;
    hybridse::vm::BatchRunSession session;
    if (!engine.Get(sql, "db", session, status) || status.code != hybridse::common::kOk) return 0;
    std::vector<hybridse::codec::Row> out;
    if (session.Run(out) != 0) return 0;
    hybridse::codec::RowView view(session.GetSchema());
    for (auto& r : out) {
        if (r.empty()) continue;
        view.Reset(r.buf(), r.size());
        for (int i = 0; i < session.GetSchema().size(); ++i) (void)view.GetAsString(i);
    }
    return 0;
}
