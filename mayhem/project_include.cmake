# Injected with -DCMAKE_PROJECT_openmldb_INCLUDE=<this file> by mayhem/build.sh. It defers
# mayhem/fuzzers.cmake to the end of the top-level CMakeLists.txt, when every upstream target
# (hybridse_core, simple_engine_demo) exists, so the harnesses reuse upstream's own link line
# without editing any upstream file. Both builds in build.sh use it (see fuzzers.cmake).
# Deferred arguments are expanded when the call runs, so expand this file's directory now.
cmake_language(EVAL CODE
  "cmake_language(DEFER DIRECTORY \"${CMAKE_SOURCE_DIR}\" CALL include \"${CMAKE_CURRENT_LIST_DIR}/fuzzers.cmake\")")
