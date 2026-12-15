// Shared fixture for the hybridse SQL engine harnesses: a fixed in-memory
// SimpleCatalog with one indexed table, built once and only read afterwards.
#pragma once
#include <memory>
#include <string>
#include <vector>

#include "codec/fe_row_codec.h"
#include "gflags/gflags.h"
#include "glog/logging.h"
#include "vm/engine.h"
#include "vm/simple_catalog.h"

namespace fuzz_fixture {

inline hybridse::type::TableDef MakeTable() {
    hybridse::type::TableDef t;
    t.set_name("t1");
    t.set_catalog("db");
    auto add = [&](hybridse::type::Type ty, const char* n) {
        auto* c = t.add_columns();
        c->set_type(ty);
        c->set_name(n);
    };
    add(hybridse::type::kVarchar, "col0");
    add(hybridse::type::kInt32, "col1");
    add(hybridse::type::kInt64, "col2");
    add(hybridse::type::kTimestamp, "ts");
    add(hybridse::type::kDouble, "col3");
    auto* idx = t.add_indexes();
    idx->set_name("index1");
    idx->add_first_keys("col0");
    idx->set_second_key("ts");
    return t;
}

inline hybridse::codec::Row MakeRow(const hybridse::type::TableDef& t, const std::string& s, int32_t i,
                                    int64_t l, int64_t ts, double d) {
    hybridse::codec::RowBuilder b(t.columns());
    uint32_t size = b.CalTotalLength(s.size());
    int8_t* p = static_cast<int8_t*>(malloc(size));
    b.SetBuffer(p, size);
    b.AppendString(s.data(), s.size());
    b.AppendInt32(i);
    b.AppendInt64(l);
    b.AppendTimestamp(ts);
    b.AppendDouble(d);
    return hybridse::codec::Row(hybridse::base::RefCountedSlice::Create(p, size));
}

inline std::shared_ptr<hybridse::vm::SimpleCatalog> MakeCatalog() {
    static bool inited = [] {
        FLAGS_minloglevel = 3;
        FLAGS_logtostderr = false;
        hybridse::vm::Engine::InitializeGlobalLLVM();
        return true;
    }();
    (void)inited;
    auto catalog = std::make_shared<hybridse::vm::SimpleCatalog>(true);
    hybridse::type::Database db;
    db.set_name("db");
    auto t = MakeTable();
    *db.add_tables() = t;
    auto t2 = MakeTable();
    t2.set_name("t2");
    *db.add_tables() = t2;
    catalog->AddDatabase(db);
    std::vector<hybridse::codec::Row> rows;
    const char* keys[] = {"a", "b", ""};
    for (int i = 0; i < 6; ++i) {
        rows.push_back(MakeRow(t, keys[i % 3], i, 1576571615000LL - i, 1000LL * i, i * 1.5));
    }
    catalog->InsertRows("db", "t1", rows);
    catalog->InsertRows("db", "t2", rows);
    return catalog;
}

}  // namespace fuzz_fixture
