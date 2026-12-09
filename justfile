# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

set shell := ["bash", "-euo", "pipefail", "-c"]
set dotenv-load

export GERBIL_BUILD_CORES := env_var_or_default("GERBIL_BUILD_CORES", `sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4`)
test_workers := env_var_or_default("KONTINUUM_TEST_WORKERS", GERBIL_BUILD_CORES)
e2e_workers := env_var_or_default("KONTINUUM_E2E_WORKERS", "4")
gerbil_max_heap := env_var_or_default("KONTINUUM_MAX_HEAP", "2G")
gerbil_runtime_opts := "-:max-heap=" + gerbil_max_heap + ",debug=q"
export GAMBOPT := env_var_or_default("GAMBOPT", "max-heap=" + gerbil_max_heap + ",debug=q")

gerbil_path := env_var_or_default("GERBIL_PATH", justfile_directory() + "/.gerbil")
ghq_root := env_var_or_default("GHQ_ROOT", env_var_or_default("HOME", ".") + "/ghq")
worktrees_root := parent_directory(justfile_directory())

upstream_lab_root := env_var_or_default("AGENTIC_AI_LAB_UPSTREAM_ROOT", ghq_root + "/github.com/tao3k/agentic-ai-lab/.gerbil")
default_lab_root := if path_exists(ghq_root + "/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil/pkg/github.com/tao3k/agentic-ai-lab.tag") == "true" { ghq_root + "/github.com/hardenedlinux/deterministic-engineering-qnt/.gerbil" } else { gerbil_path }
lab_cohort_root := env_var_or_default("AGENTIC_AI_LAB_GERBIL_PATH", default_lab_root)
upstream_lab_lib := if path_exists(upstream_lab_root + "/lib/tao3k/agentic-ai-lab") == "true" { upstream_lab_root + "/lib:" } else { "" }
kontinuum_loadpath := gerbil_path + "/lib:" + upstream_lab_lib + lab_cohort_root + "/lib:" + justfile_directory()

smp_upstream_worktree := env_var_or_default("KONTINUUM_SMP_UPSTREAM_WORKTREE", worktrees_root + "/gerbil-smp")
smp_kontinuum_worktree := env_var_or_default("KONTINUUM_SMP_KONTINUUM_WORKTREE", worktrees_root + "/gerbil-smp-kontinuum")
default_smp_bin := if path_exists(smp_kontinuum_worktree + "/build/bin/gxi") == "true" { smp_kontinuum_worktree + "/build/bin" } else if path_exists(smp_upstream_worktree + "/build/bin/gxi") == "true" { smp_upstream_worktree + "/build/bin" } else { "" }
smp_gerbil_bin := env_var_or_default("KONTINUUM_SMP_GERBIL_BIN", default_smp_bin)
smp_gerbil_home := if smp_gerbil_bin != "" { parent_directory(smp_gerbil_bin) } else { "" }
smp_gsc_bin := if smp_gerbil_bin != "" { smp_gerbil_bin + "/gsc" } else { "" }
smp_gerbil_path := gerbil_path + "/smp-home"
smp_lib_dir := gerbil_path + "/smp-lib"

homebrew_openssl := `if command -v brew >/dev/null 2>&1; then brew --prefix openssl@3 2>/dev/null || true; fi`
darwin_host_macos := if os() == "macos" { `sw_vers -productVersion 2>/dev/null | awk -F. '{print $1".0"}'` } else { "" }
darwin_env := if os() == "macos" { "env -u SDKROOT -u DEVELOPER_DIR -u CPATH -u LIBRARY_PATH MACOSX_DEPLOYMENT_TARGET='" + darwin_host_macos + "' MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin='" + darwin_host_macos + "' COMPILER_PATH=/usr/bin CPATH='" + homebrew_openssl + "/include' LIBRARY_PATH='" + homebrew_openssl + "/lib'" } else { "env" }

native_runtime_dir := gerbil_path + "/runtime"
native_lib_ext := if os() == "macos" { "dylib" } else { "so" }
native_lib_path := native_runtime_dir + "/libkontinuum_substrate." + native_lib_ext

# Shared tool environments (eliminates repeated GERBIL_* exports across dev/just/*.just).
std_env := "GERBIL_PATH=\"" + gerbil_path + "\" GERBIL_LOADPATH=\"" + kontinuum_loadpath + "\" " + darwin_env
smp_env := "GERBIL_PATH=\"" + smp_gerbil_path + "\" GERBIL_HOME=\"" + smp_gerbil_home + "\" GERBIL_GSC=\"" + smp_gsc_bin + "\" DYLD_FALLBACK_LIBRARY_PATH=\"" + smp_gerbil_home + "/lib:" + native_runtime_dir + "\" GERBIL_LOADPATH=\"" + smp_lib_dir + ":" + smp_gerbil_path + "/lib:" + smp_gerbil_home + "/lib:" + justfile_directory() + "\" " + darwin_env

[group('discovery')]
default:
    @just --list

import 'dev/just/build.just'
import 'dev/just/test.just'
import 'dev/just/bench.just'
import 'dev/just/serve.just'
import 'dev/just/proofs.just'
