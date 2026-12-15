// SQL text -> zetasql parser -> AST converter -> logical planner (hybridse PlanAPI).
#include <cstddef>
#include <cstdint>
#include <string>

#include "gflags/gflags.h"
#include "glog/logging.h"
#include "node/node_manager.h"
#include "plan/plan_api.h"

extern "C" int LLVMFuzzerInitialize(int*, char***) {
    FLAGS_minloglevel = 3;
    FLAGS_logtostderr = false;
    return 0;
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
    if (size < 1) return -1;
    const bool batch = data[0] & 1;
    const bool cluster = data[0] & 2;
    std::string sql(reinterpret_cast<const char*>(data + 1), size - 1);
    hybridse::node::NodeManager nm;
    hybridse::node::PlanNodeList trees;
    hybridse::base::Status st;
    hybridse::plan::PlanAPI::CreatePlanTreeFromScript(sql, trees, &nm, st, batch, cluster);
    return 0;
}
