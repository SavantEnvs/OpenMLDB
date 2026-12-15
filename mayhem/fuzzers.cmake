# Fuzz harness targets for the hybridse SQL engine (see project_include.cmake).
# MAYHEM_FUZZ_ENGINE (e.g. -fsanitize=fuzzer), MAYHEM_STANDALONE_MAIN and MAYHEM_LSAN_OFF
# (mayhem/lsan_off.cc) come from build.sh.
set(_hs ${CMAKE_SOURCE_DIR}/hybridse/src)

# clang 19 rejects contrib/simdjson's simdjson.h (unqualified member access in an uninstantiated
# CRTP template; gcc, upstream's compiler, accepts it). Its only user is json_defs.cc: parse that
# one file's templates at instantiation, as gcc does. No source is changed.
set_source_files_properties(${_hs}/udf/default_defs/json_defs.cc DIRECTORY ${_hs}
                            PROPERTIES COMPILE_OPTIONS -fdelayed-template-parsing)

# src/base/slice.h and src/log/*.h use uint32_t/uint64_t without <cstdint>; gcc 8's libstdc++
# (upstream's toolchain) pulled it in through <string>, clang 19's does not. Force-include it
# for the compiles of the src/ libraries the harnesses and tests below use; no source is changed.
set(_fz_src_libs openmldb_codec log base openmldb_proto)
foreach(_l ${_fz_src_libs})
  target_compile_options(${_l} PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-include$<SEMICOLON>cstdint>)
endforeach()
get_directory_property(_fz_src_inc DIRECTORY ${CMAKE_SOURCE_DIR}/src INCLUDE_DIRECTORIES)
get_directory_property(_fz_inc DIRECTORY ${CMAKE_SOURCE_DIR}/hybridse/src INCLUDE_DIRECTORIES)
get_target_property(_fz_libs simple_engine_demo LINK_LIBRARIES)

if(NOT MAYHEM_FUZZ_ENGINE)
  # Test build (mayhem/build.sh step 2): upstream's own src/ tests for the code the src/ harnesses
  # fuzz (codec/codec_test.cc: openmldb::codec::RowView, row-view; codec/sql_rpc_row_codec_test.cc:
  # DecodeRpcRow, rpc-row), linked against just the libraries they use (codec_test includes
  # storage/segment.h but uses none of its symbols, so the include path is enough);
  # upstream's own target for it links the whole server stack (TEST_LIBS: tablet, nameserver,
  # zookeeper, rocksdb, ...). log/log_test.cc is left out: built this way
  # it is nondeterministic (TestWait/TestGoBack fail in one run, a segfault in the next).
  add_custom_target(mayhem_src_tests)
  foreach(_t codec/codec_test codec/sql_rpc_row_codec_test)
    get_filename_component(_n ${_t} NAME)
    get_filename_component(_d ${_t} DIRECTORY)
    set(_e mayhem_${_n})
    add_executable(${_e} EXCLUDE_FROM_ALL ${CMAKE_SOURCE_DIR}/src/${_t}.cc)
    target_include_directories(${_e} PRIVATE ${CMAKE_SOURCE_DIR}/src ${CMAKE_BINARY_DIR}/src
                               ${_fz_src_inc} ${_fz_inc})
    target_compile_options(${_e} PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-include$<SEMICOLON>cstdint>)
    target_link_libraries(${_e} PRIVATE ${_fz_src_libs} ${_fz_libs} ${BRPC_LIBS} ${GTEST_LIBRARIES})
    set_target_properties(${_e} PROPERTIES OUTPUT_NAME ${_n}
                          RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/mayhem-src-tests/${_d})
    add_dependencies(mayhem_src_tests ${_e})
  endforeach()
  return()
endif()
get_directory_property(_fz_defs DIRECTORY ${_hs} COMPILE_DEFINITIONS)
get_directory_property(_fz_opts DIRECTORY ${_hs} COMPILE_OPTIONS)
# simple_engine_demo is upstream's minimal program over hybridse_core: same link line (_fz_libs
# above). The src/ (openmldb) harnesses also take src/'s include dirs (incl. the generated proto
# headers) and link its own static libraries first (_fz_src_libs above; and brpc, for
# butil::IOBuf): the row codec, the binlog reader (with flags.cc, which defines the gflags it
# reads), base and the protos.

add_custom_target(mayhem_fuzzers)
foreach(_f fuzz_sql_plan fuzz_sql_batch fuzz_sql_request fuzz_row_view fuzz_rpc_row)
  if(_f MATCHES "^fuzz_sql_")
    set(_inc ${_fz_inc})
    set(_libs ${_fz_libs})
  else()
    set(_inc ${CMAKE_SOURCE_DIR}/src ${CMAKE_BINARY_DIR}/src ${_fz_src_inc} ${_fz_inc})
    set(_libs ${_fz_src_libs} ${_fz_libs} ${BRPC_LIBS})
  endif()
  foreach(_v fuzz standalone)
    if(_v STREQUAL "fuzz")
      set(_t ${_f})
      set(_extra "")
    else()
      set(_t ${_f}-standalone)
      set(_extra ${MAYHEM_STANDALONE_MAIN})
    endif()
    add_executable(${_t} EXCLUDE_FROM_ALL ${CMAKE_SOURCE_DIR}/mayhem/${_f}.cc
                   ${MAYHEM_LSAN_OFF} ${_extra})
    target_include_directories(${_t} PRIVATE ${CMAKE_SOURCE_DIR}/mayhem ${_inc})
    target_compile_definitions(${_t} PRIVATE ${_fz_defs})
    target_compile_options(${_t} PRIVATE ${_fz_opts} $<$<COMPILE_LANGUAGE:CXX>:-include$<SEMICOLON>cstdint>)
    target_link_libraries(${_t} PRIVATE ${_libs})
    if(_v STREQUAL "fuzz")
      target_link_options(${_t} PRIVATE ${MAYHEM_FUZZ_ENGINE})
    endif()
    set_target_properties(${_t} PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/mayhem-bin)
    add_dependencies(mayhem_fuzzers ${_t})
  endforeach()
endforeach()
