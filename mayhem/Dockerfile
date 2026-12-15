# syntax=docker/dockerfile:1.7
#
# Commit-image Dockerfile (SMALL form, PREFERRED) — builds ON TOP of the org C/C++ base
# image (ghcr.io/savantenvs/base). The base already provides debian + clang/llvm +
# libFuzzer/afl++ + the identities + the build-contract ENV, so this only adds the
# per-commit build (built on top of the prebuilt base, rather than building the toolchain in-image).
#
# Build (from the repo root):
#   DOCKER_BUILDKIT=1 docker build -f mayhem/Dockerfile \
#       --build-arg COMMIT=$(git rev-parse HEAD) \
#       [--build-arg SOURCE_DATE_EPOCH=$(date +%s)] \
#       -t mytag .

# The org base, pinned to a fixed DATE-tagged base (YYYYMMDD; shared by all integrations
# minted against it). Use the current dated tag; pin by digest in production: ...base@sha256:<digest>.
FROM ghcr.io/savantenvs/base:20261023

ARG COMMIT
ARG REPO_URL
# SOURCE_DATE_EPOCH stays an ARG (available to build.sh); do NOT bake it as an ENV — an
# empty value breaks clang ("must be a non-negative decimal integer") both here and for
# any in-image rebuild. build.sh unsets it when empty.
ARG SOURCE_DATE_EPOCH

# Sanitizer override: the base exports SANITIZER_FLAGS (ASan+UBSan, halting) as the default.
# To change it for a build (e.g. ASan-only, or add MSan): --build-arg SANITIZER_FLAGS="...".
# Declare it WITHOUT a default (no '='): an undefaulted ARG lets the base ENV flow through to
# build.sh when not passed, and an explicit --build-arg overrides it. (An empty default — `=` —
# would instead shadow the base ENV and silently wipe the sanitizers.)
ARG SANITIZER_FLAGS
# Coverage (optional, off by default): instrument the TEST build to measure how much of the project
# the suite exercises — --build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping".
# Empty by default (no effect on the normal oracle build); build.sh appends it to the test build only.
ARG COVERAGE_FLAGS=
# Build parallelism (optional). build.sh falls back to nproc when unset: --build-arg MAYHEM_JOBS=8
ARG MAYHEM_JOBS=

# If mayhem/build.sh needs EXTRA apt packages, install them as root before the build
# (re-pin to SOURCE_DATE_EPOCH first for reproducibility — repro-sources-list.sh ships
# in the base):
#   USER root
#   RUN [ -n "$SOURCE_DATE_EPOCH" ] && repro-sources-list.sh || true ; \
#       apt-get update && apt-get install -yq --no-install-recommends <pkgs> \
#    && rm -rf /var/lib/apt/lists/*
#   USER mayhem

# Anything the upstream build would download, or a library apt lacks or ships at the wrong version, is
# built once from pinned source into a static prefix under /opt/toolchains/deps/<name>-<version>/
# (root-owned, world-readable, no .so); build.sh just points at it, e.g. via PKG_CONFIG_PATH
# (SPEC §6.2 item 19). The source stays in $d/src and the build runs out of tree with -gdwarf-3, so
# backtraces show /opt/toolchains/deps/... paths and the harness binary stays DWARF <= 3. Example:
#   USER root
#   ARG JANSSON_VER=2.14.1
#   ARG JANSSON_SHA256=<sha256 of the tarball>
#   RUN d=/opt/toolchains/deps/jansson-${JANSSON_VER} && mkdir -p "$d/src" /tmp/dep-build \
#    && curl -fsSL -o /tmp/dep.tgz \
#         https://github.com/akheron/jansson/releases/download/v${JANSSON_VER}/jansson-${JANSSON_VER}.tar.gz \
#    && echo "${JANSSON_SHA256}  /tmp/dep.tgz" | sha256sum -c - \
#    && tar -xzf /tmp/dep.tgz --strip-components=1 -C "$d/src" && cd /tmp/dep-build \
#    && "$d/src/configure" --prefix="$d" --disable-shared --enable-static CFLAGS="-O2 -g -gdwarf-3" \
#    && make -j"$(nproc)" install \
#    && cd / && rm -rf /tmp/dep-build /tmp/dep.tgz && chmod -R a+rX "$d"
#   USER mayhem

# OpenMLDB's build expects upstream's prebuilt third-party bundle (LLVM 9, zetasql, protobuf 3.6,
# absl, boost, brpc, glog/gflags, ICU, yaml-cpp, gtest, swig, ...) at one prefix; building it from
# source needs bazel and hours. Both bundles are the ones upstream's own build image uses
# (third-party/CMakeLists.txt), pinned by sha256. Shared objects are dropped (static-only rule), along
# with the LLVM CMake export checks that point at them (libLTO/libRemarks, unused here).
# contrib/rapidjson is a git submodule missing from the CI checkout: pinned to upstream's gitlink.
USER root
ARG HYBRIDSQL_TP_VER=0.7.1
ARG HYBRIDSQL_TP_SHA256=a4f62982cd70a5d491f80d08f459b18c941c7f55a247550b76b4757d35377d6f
ARG ZETASQL_VER=0.3.5
ARG ZETASQL_SHA256=88d6bf813562e2388285df97f6cd69b24a7a0c0d840c67bfc3a869208dec8eef
RUN d=/opt/toolchains/deps/hybridsql-thirdparty-${HYBRIDSQL_TP_VER} && mkdir -p "$d" \
 && curl -fsSL -o /tmp/tp.tgz https://github.com/4paradigm/hybridsql-asserts/releases/download/v${HYBRIDSQL_TP_VER}/thirdparty-${HYBRIDSQL_TP_VER}-linux-gnu-x86_64-ubuntu.tar.gz \
 && echo "${HYBRIDSQL_TP_SHA256}  /tmp/tp.tgz" | sha256sum -c - \
 && curl -fsSL -o /tmp/zs.tgz https://github.com/4paradigm/zetasql/releases/download/v${ZETASQL_VER}/libzetasql-${ZETASQL_VER}-linux-gnu-x86_64-ubuntu.tar.gz \
 && echo "${ZETASQL_SHA256}  /tmp/zs.tgz" | sha256sum -c - \
 && tar -xzf /tmp/tp.tgz --strip-components=1 -C "$d" \
 && tar -xzf /tmp/zs.tgz --strip-components=1 -C "$d" \
 && find "$d" -name '*.so' -o -name '*.so.*' | xargs -r rm -f \
 && sed -i -e '/_IMPORT_CHECK_TARGETS \(LTO\|Remarks\) )/d' -e '/_IMPORT_CHECK_FILES_FOR_\(LTO\|Remarks\) /d' "$d/lib/cmake/llvm/LLVMExports-release.cmake" \
 && rm -f /tmp/tp.tgz /tmp/zs.tgz && chmod -R a+rX "$d"
ARG RAPIDJSON_COMMIT=f54b0e47a08782a6131cc3d60f94d038fa6e0a51
ARG RAPIDJSON_SHA256=4a76453d36770c9628d7d175a2e9baccbfbd2169ced44f0cb72e86c5f5f2f7cd
RUN d=/opt/toolchains/deps/rapidjson-f54b0e4 && mkdir -p "$d/src" \
 && curl -fsSL -o /tmp/rj.tgz https://github.com/Tencent/rapidjson/archive/${RAPIDJSON_COMMIT}.tar.gz \
 && echo "${RAPIDJSON_SHA256}  /tmp/rj.tgz" | sha256sum -c - \
 && tar -xzf /tmp/rj.tgz --strip-components=1 -C "$d/src" && rm -f /tmp/rj.tgz && chmod -R a+rX "$d"
USER mayhem

# Source enters from the build CONTEXT (the CI checkout): the FULL repo (incl. .git
# history) is copied to /mayhem as `mayhem`; build.sh builds in place.
USER mayhem
WORKDIR /mayhem
COPY --chown=2000:2000 . /mayhem

# Anything a Dockerfile step materializes into the tree (downloaded fixtures, generated headers,
# vendored deps) MUST be committed or (re)created by build.sh: rlenv's patch grader runs
# `git clean -ffdX` before every graded build, so a gitignored, untracked file is gone by then and
# every honest patch scores zero (SPEC §6.2 item 16; verify-repo.sh checks it).
#
# OPTIONAL compile-cache pre-fill (SPEC §6.2 item 18). Bases minted with /opt/mayhem/ccache/prefill
# run the build under rlenv's pinned ccache, so the patch grader's first (otherwise cold) rebuild is
# warm — this is what keeps large C/C++ targets inside the build time limit. Older bases fall back to
# the plain build; a missing or stale pre-fill only costs a cold cache. Never enable ccache in
# build.sh or via ENV/PATH, and keep the compiler resolving by name (CC=clang) or nothing is cached.
RUN if [ -x /opt/mayhem/ccache/prefill ]; then /opt/mayhem/ccache/prefill bash mayhem/build.sh; \
    else bash mayhem/build.sh; fi

# Run the project's functional tests at build time IF the repo ships them (mayhem/test.sh is
# optional — omit it only when the repo has no tests meaningful for RL). A failing suite fails the
# image build, so the commit image is guaranteed to build AND pass its own tests.
RUN if [ -f mayhem/test.sh ]; then bash mayhem/test.sh; else echo "no mayhem/test.sh — repo ships no functional tests"; fi

LABEL org.opencontainers.image.source="${REPO_URL}" \
      org.opencontainers.image.revision="${COMMIT}" \
      rlenv.tier="commit" \
      rlenv.source_date_epoch="${SOURCE_DATE_EPOCH}" \
      rlenv.user="mayhem"

USER mayhem
WORKDIR /mayhem
