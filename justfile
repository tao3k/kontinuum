# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

# Thin command facade over native Gerbil v0.19 Actor-Fanout tooling (`gerbil deps`,
# `gerbil build`, `gerbil test`, `gerbil clean`, `gerbil env`), where CAS,
# parallel compilation, workspace daemon attach, incremental test caching,
# copy-on-write zygote workers, and DRR host scheduling are all ON by default.

set shell := ["bash", "-euo", "pipefail", "-c"]
set dotenv-load

export GERBIL_PATH := env_var_or_default("GERBIL_PATH", justfile_directory() + "/.gerbil")
export GERBIL_BUILD_CORES := env_var_or_default("GERBIL_BUILD_CORES", `sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4`)
gerbil_max_heap := env_var_or_default("KONTINUUM_MAX_HEAP", "2G")
export GAMBOPT := env_var_or_default("GAMBOPT", "max-heap=" + gerbil_max_heap + ",debug=q")

native_runtime_dir := GERBIL_PATH + "/runtime"
native_lib_ext := if os() == "macos" { "dylib" } else { "so" }
native_lib_path := native_runtime_dir + "/libkontinuum_substrate." + native_lib_ext

homebrew_openssl := if os() == "macos" { `command -v brew >/dev/null 2>&1 && brew --prefix openssl@3 2>/dev/null || true` } else { "" }
darwin_host_macos := if os() == "macos" { `sw_vers -productVersion 2>/dev/null | awk -F. '{print $1".0"}'` } else { "" }
darwin_cc_extra := if os() == "macos" { " -fno-asynchronous-unwind-tables -fno-unwind-tables -Wno-disabled-optimization" } else { " -Wno-disabled-optimization" }
darwin_ld_extra := if os() == "macos" { " -Wl,-no_compact_unwind" } else { "" }
darwin_env := if os() == "macos" { "env -u SDKROOT -u DEVELOPER_DIR -u CPATH -u LIBRARY_PATH MACOSX_DEPLOYMENT_TARGET='" + darwin_host_macos + "' MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin='" + darwin_host_macos + "' COMPILER_PATH=/usr/bin CPATH='" + homebrew_openssl + "/include' LIBRARY_PATH='" + homebrew_openssl + "/lib' PKG_CONFIG_PATH='" + homebrew_openssl + "/lib/pkgconfig:${PKG_CONFIG_PATH:-}'" } else { "env" }
run_env := if os() == "macos" { darwin_env + " DYLD_FALLBACK_LIBRARY_PATH=\"" + native_runtime_dir + ":${DYLD_FALLBACK_LIBRARY_PATH:-}\"" } else { "env LD_LIBRARY_PATH=\"" + native_runtime_dir + ":${LD_LIBRARY_PATH:-}\"" }

[group('discovery')]
default:
    @just --list

import 'dev/just/build.just'
import 'dev/just/test.just'
import 'dev/just/bench.just'
import 'dev/just/serve.just'
import 'dev/just/proofs.just'
