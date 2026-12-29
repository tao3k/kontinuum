#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 tao3k team and Contributors
# SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
#
# Unified Formal Verification Dispatcher (`dev/formal-dispatch.sh`).
# Centralizes `leanpoo-verify` detection, `.olean` emission, Quint policy routing,
# and git-diff changed-target resolution so `dev/just/proofs.just` stays thin & DRY.

set -euo pipefail

ROOT="${KONTINUUM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
LP="${KONTINUUM_LEAN_POO_DIR:-$ROOT/dev/proofs/lean}"
WORKERS="${KONTINUUM_FORMAL_WORKERS:-$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null || nproc 2>/dev/null || echo 4)}"
if [ -d "$LP/.lake/build/lib/lean/LeanPoo" ] || [ -x "$LP/.lake/build/bin/leanpoo-verify" ]; then
  LP_BUILD="$LP/.lake/build"
elif [ -f "$LP/lake-manifest.json" ] && grep -q '"name": "LeanPoo"' "$LP/lake-manifest.json" 2>/dev/null; then
  LP_BUILD="$LP/.lake/packages/LeanPoo/.lake/build"
else
  LP_BUILD="$LP/.lake/build"
fi
LP_BIN="$LP_BUILD/bin/leanpoo-verify"
LP_LIB="$LP_BUILD/lib/lean"
LP_DYLIB_DIR="$LP_BUILD/lib"
POL="$ROOT/dev/proofs/quint/quint-policy.json"
OLEAN="$ROOT/.cache/lean-olean"
LCACHE="$ROOT/.cache/lean-verify"

has_lp_bin() { [ -x "$LP_BIN" ]; }
has_lp_full() { [ -x "$LP_BIN" ] && [ -d "$LP_LIB" ]; }
ensure_lake_deps() {
  if [ -f "$LP/lakefile.toml" ] && [ -f "$LP/lake-manifest.json" ]; then
    if [ ! -x "$LP_BIN" ] || { [ ! -f "$LP_DYLIB_DIR/libLeanPoo_LeanPoo.dylib" ] && [ ! -f "$LP_DYLIB_DIR/libLeanPoo_LeanPoo.so" ]; }; then
      (cd "$LP" && lake build LeanPoo:shared leanpoo-verify)
    fi
  fi
}
require_lp_bin() { ensure_lake_deps; has_lp_bin || { echo "ERROR: Missing $LP_BIN (run: just sync-lean-deps)" >&2; exit 1; }; }
require_lp_full() { ensure_lake_deps; has_lp_full || { echo "ERROR: Missing $LP_BIN or $LP_LIB (run: just sync-lean-deps)" >&2; exit 1; }; }

run_funflow() {
  local scope="$1"; shift
  KONTINUUM_QUINT_STEPS="${KONTINUUM_QUINT_STEPS:-25}" \
  KONTINUUM_QUINT_SAMPLES="${KONTINUUM_QUINT_SAMPLES:-2000}" \
    gerbil env gxi "-:p${WORKERS},max-heap=${KONTINUUM_MAX_HEAP:-2G}" \
    "$ROOT/dev/verify-formal-funflow.ss" --scope "$scope" --workers "$WORKERS" "$@"
}

build_quint_oleans() {
  require_lp_full
  "$LP_BIN" --lean-scan "$ROOT/dev/proofs/lean" --lean-subdir QuintProjection \
    --lean-path "$LP_LIB" --olean-dir "$OLEAN" --cache-dir "$LCACHE" --workers "$WORKERS" --quiet
}

run_quint_main() {
  (cd "$LP" && lake env env LEAN_PATH="$LP_LIB:$OLEAN" \
    lean --run "$ROOT/dev/proofs/lean/QuintProjection/Main.lean" "$@")
}

cmd="${1:-help}"; shift || true
case "$cmd" in
  lean)
    if has_lp_full; then
      "$LP_BIN" --lean-scan "$ROOT/dev/proofs/lean" --lean-path "$LP_LIB" \
        --olean-dir "$OLEAN" --cache-dir "$LCACHE" --workers "$WORKERS" --quiet "$@"
      echo "KONTINUUM_LEAN_ALL_VERIFY_OK"
    else
      run_funflow lean "$@"
    fi ;;

  lean-suite)
    t="${1%/}"; shift; s=$(basename "$t" .lean)
    has_lp_full || ensure_lake_deps
    if has_lp_full; then
      if [ -f "$t" ]; then flag=(--lean-file "${t#dev/proofs/lean/}")
      elif [ -f "$ROOT/dev/proofs/lean/$t" ]; then flag=(--lean-file "$t")
      else flag=(--lean-only "$s"); fi
      "$LP_BIN" --lean-scan "$ROOT/dev/proofs/lean" "${flag[@]}" --lean-path "$LP_LIB" \
        --olean-dir "$OLEAN" --cache-dir "$LCACHE" --workers "$WORKERS" "$@"
    else
      run_funflow lean --filter "lean/${s}" "$@"
    fi
    echo "LEAN_SUITE_OK (suite=${s} warning_as_error=true)" ;;

  quint)
    if has_lp_full; then
      build_quint_oleans
      run_quint_main --check "$ROOT"
      "$LP_BIN" --quint-policy --policy "$POL" --quiet --workers "$WORKERS" --root "$ROOT" "$@"
      echo "KONTINUUM_QUINT_ALL_VERIFY_OK"
    else
      run_funflow quint "$@"
    fi ;;

  quint-spec)
    t="${1%/}"; shift; s=$(basename "$t" .qnt); s="${s%_adversarial}"
    if has_lp_bin; then
      if [ -f "$t" ]; then flag=(--file "$t")
      elif [ -f "$ROOT/dev/proofs/quint/$t" ]; then flag=(--file "dev/proofs/quint/$t")
      elif [ -d "$t" ]; then flag=(--scan "$t")
      elif [ -d "$ROOT/dev/proofs/quint/$t" ]; then flag=(--scan "dev/proofs/quint/$t")
      else flag=(--only "$s"); fi
      "$LP_BIN" --quint-policy --policy "$POL" "${flag[@]}" --workers "$WORKERS" --root "$ROOT" "$@"
    else
      run_funflow quint --filter "/${s}" "$@"
    fi
    echo "QUINT_SPEC_OK (spec=${s})" ;;

  quint-policy)
    require_lp_bin
    "$LP_BIN" --quint-policy --policy "$POL" --workers "$WORKERS" --root "$ROOT" "$@" ;;

  quint-dir)
    dir="$1"; shift; require_lp_bin
    "$LP_BIN" --quint-policy --policy "$POL" --scan "$dir" --workers "$WORKERS" --root "$ROOT" "$@" ;;

  emit-quint)
    build_quint_oleans
    run_quint_main --emit "$ROOT" "$@" ;;

  verify-leanpoo-quint)
    build_quint_oleans
    run_quint_main --check "$ROOT"
    run_quint_main --quint-policy --policy "$POL" --workers "$WORKERS" --root "$ROOT" "$@"
    echo "KONTINUUM_LEANPOO_QUINT_VERIFY_ALL_OK" ;;

  verify-leanpoo-quint-bmc)
    build_quint_oleans
    run_quint_main --check "$ROOT"
    run_quint_main --quint-policy --policy "$POL" \
      --overlay "$ROOT/dev/proofs/quint/overlays/bmc-apalache.json" --root "$ROOT" "$@" ;;

  audit)
    require_lp_full
    "$LP_BIN" --audit --root "$ROOT" --scan dev/proofs/quint --lean-scan dev/proofs/lean --lean-path "$LP_LIB" "$@" ;;

  conformance)
    require_lp_bin
    "$LP_BIN" --refute-suite "$ROOT/t/conformance/refutation-suite.json" --root "$ROOT" \
      --cache-dir "$ROOT/.cache/refutation-receipts" \
      --emit-receipts dev/proofs/lean/LiveRefutationReceipts.lean \
      --receipt-namespace Kontinuum.LiveRefutationReceipts --spdx \
      --audit-lean dev/proofs/lean/LiveRefutationReceipts.lean \
      --audit-proof-dir dev/proofs/lean \
      --exclude-proof dev/proofs/lean/CodeBoundEmpiricalProtocols.lean \
      --require-theorem-witness \
      --source-mutation-cache-dir "$ROOT/.cache/suite-source-mutations" \
      --strict-source-mutations --workers "$WORKERS" "$@"
    echo "KONTINUUM_CONFORMANCE_OK" ;;

  mutations)
    require_lp_bin
    gerbil env "$LP_BIN" --verify-mutations --root "$ROOT" --pkg-prefix tao3k/kontinuum \
      --test-dir t/conformance --test-dir t/yanxu --cache-dir "$ROOT/.cache/source-mutations" \
      --workers "$WORKERS" "$@" ;;

  discovery)
    require_lp_bin
    "$LP_BIN" --verify-mutations --root "$ROOT" --pkg-prefix tao3k/kontinuum \
      --test-dir t/yanxu --test-dir t/integration --test-dir t/conformance --list "$@" ;;

  formal)
    if has_lp_full; then
      "$0" lean "$@"
      "$0" quint
      run_funflow cbmc "$@"
      "$0" audit
    else
      run_funflow all "$@"
    fi ;;

  unit)
    u="$1"; shift
    if has_lp_full && [ -d "$ROOT/dev/proofs/quint/$u" ] && [[ " $* " != *" --list "* ]]; then
      "$0" quint-dir "dev/proofs/quint/$u"
      run_funflow non-quint --unit "$u" "$@"
    else
      run_funflow all --unit "$u" "$@"
    fi
    echo "FORMAL_UNIT_OK (unit=${u})" ;;

  scope)
    printf '%s\n' "$@" | xargs -P "$WORKERS" -n 1 bash -c '
      set -euo pipefail; disp="$1"; root="$2"; t="${3%/}"
      if [[ "$t" == *.qnt ]] || [ -d "$root/dev/proofs/quint/$t" ]; then "$disp" quint-spec "$t"
      elif [[ "$t" == *.lean ]] || [ -f "$root/dev/proofs/lean/$t.lean" ] || [ -f "$root/dev/proofs/lean/$t" ]; then "$disp" lean-suite "$t"
      elif [[ "$t" == */harness.c ]] || [ -f "$root/dev/proofs/cbmc/$t/harness.c" ] || [ -f "$t/harness.c" ]; then
        r="$t"; [ "$(basename "$r")" = "harness.c" ] && r=$(dirname "$r")
        "$disp" cbmc-harness "$(basename "$r")"
      else echo "ERROR: Formal target not found: $3" >&2; exit 1; fi' _ "$0" "$ROOT" ;;

  cbmc-harness)
    r="${1%/}"; shift; [ "$(basename "$r")" = "harness.c" ] && r=$(dirname "$r"); n=$(basename "$r")
    run_funflow cbmc --filter "cbmc/${n}/" "$@"
    echo "CBMC_HARNESS_OK (harness=${n})" ;;

  sync-lean-deps)
    [ -f "$LP/lakefile.toml" ] || { echo "ERROR: Missing $LP/lakefile.toml" >&2; exit 1; }
    (cd "$LP" && lake build LeanPoo:shared leanpoo-verify)
    echo "KONTINUUM_LEAN_LAKE_DEPS_OK (lp=$LP)" ;;

  build-leanpoo-ffi)
    ensure_lake_deps
    LP_ABS="$(cd "$LP" && pwd)"
    [ -f "$LP_DYLIB_DIR/libLeanPoo_LeanPoo.dylib" ] || [ -f "$LP_DYLIB_DIR/libLeanPoo_LeanPoo.so" ] || {
      echo "ERROR: Missing LeanPoo shared library in $LP_DYLIB_DIR (run: just sync-lean-deps)" >&2
      exit 1
    }
    MACOS_MAJ="$(sw_vers -productVersion 2>/dev/null | cut -d. -f1 || true)"
    DARWIN_CC=""; DARWIN_LD=""
    if [ -n "$MACOS_MAJ" ]; then
      unset SDKROOT DEVELOPER_DIR
      export COMPILER_PATH=/usr/bin
      export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-${MACOS_MAJ}.0}"
      export MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin="${MACOSX_DEPLOYMENT_TARGET}"
      DARWIN_CC=" -fno-asynchronous-unwind-tables -fno-unwind-tables -Wno-disabled-optimization"
      DARWIN_LD=" -Wl,-no_compact_unwind"
    fi
    LEAN_RPATH_LD=""
    if [ -n "${KONTINUUM_LEAN_LIB_DIR:-}" ] && [ -d "${KONTINUUM_LEAN_LIB_DIR}" ]; then
      LEAN_RPATH_LD=" -Wl,-rpath,${KONTINUUM_LEAN_LIB_DIR}"
    elif [ -f "$LP_ABS/lean-toolchain" ] && [ -n "${HOME:-}" ]; then
      TC_SLUG="$(tr -d ' \t\r\n' < "$LP_ABS/lean-toolchain" | sed 's|/|__|g; s|---|:::|g; s|:|---|g; s|__|--|g')"
      TC_DIR="$HOME/.elan/toolchains/$TC_SLUG/lib/lean"
      [ -d "$TC_DIR" ] && LEAN_RPATH_LD=" -Wl,-rpath,$TC_DIR"
    fi
    [ -d "$LP_DYLIB_DIR" ] && LEAN_RPATH_LD="${LEAN_RPATH_LD} -Wl,-rpath,$LP_DYLIB_DIR"
    GPATH="${GERBIL_PATH:-$ROOT/.gerbil/smp-home}"
    rm -f "$GPATH/lib/tao3k/kontinuum/std/contracts/formal-proof-kernel-capability"* \
          "$GPATH/lib/tao3k/kontinuum/csrc/ffi-proof-kernel"* \
          "$GPATH/lib/tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter"* \
          "$GPATH/lib/tao3k/kontinuum/runtime/config/config-evolution"*
    (cd "$ROOT" && \
      gxc -d "$GPATH/lib" -O \
        -cc-options "-O2 -I$ROOT/csrc/include${DARWIN_CC}" \
        -ld-options "${DARWIN_LD}${LEAN_RPATH_LD}" \
        std/contracts/formal-proof-kernel-capability.ss \
        csrc/ffi-proof-kernel.ss \
        runtime/substrate-actuators/blind-proof-kernel-adapter.ss \
        runtime/config/config-evolution.ss)
    echo "KONTINUUM_LEANPOO_FFI_BUILD_OK (lp=$LP_ABS)" ;;

  lean-scheme-equivalence)
    LP_ABS="$(cd "$LP" && pwd)"
    ORACLE_LIB="$LP_ABS/.lake/build/lib/libKontinuumProofs_DomainEquivalenceOracle"
    if [ ! -f "${ORACLE_LIB}.dylib" ] && [ ! -f "${ORACLE_LIB}.so" ]; then
      (cd "$LP_ABS" && lake build DomainEquivalenceOracle:shared)
    elif [ "$LP_ABS/BeyondTransformerEdvm/DomainEquivalenceOracle.lean" -nt "${ORACLE_LIB}.dylib" ] 2>/dev/null; then
      (cd "$LP_ABS" && lake build DomainEquivalenceOracle:shared)
    fi
    MACOS_MAJ="$(sw_vers -productVersion 2>/dev/null | cut -d. -f1 || true)"
    DARWIN_CC=""; DARWIN_LD=""
    if [ -n "$MACOS_MAJ" ]; then
      unset SDKROOT DEVELOPER_DIR
      export COMPILER_PATH=/usr/bin
      export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-${MACOS_MAJ}.0}"
      export MACOSX_DEPLOYMENT_TARGET_arm64_apple_darwin="${MACOSX_DEPLOYMENT_TARGET}"
      DARWIN_CC=" -fno-asynchronous-unwind-tables -fno-unwind-tables -Wno-disabled-optimization"
      DARWIN_LD=" -Wl,-no_compact_unwind"
    fi
    LEAN_RPATH_LD=""
    TC_DIR=""
    if [ -f "$LP_ABS/lean-toolchain" ] && [ -n "${HOME:-}" ]; then
      TC_SLUG="$(tr -d ' \t\r\n' < "$LP_ABS/lean-toolchain" | sed 's|/|__|g; s|---|:::|g; s|:|---|g; s|__|--|g')"
      TC_DIR="$HOME/.elan/toolchains/$TC_SLUG/lib/lean"
      [ -d "$TC_DIR" ] && LEAN_RPATH_LD=" -Wl,-rpath,$TC_DIR"
    fi
    [ -d "$LP_ABS/.lake/build/lib" ] && LEAN_RPATH_LD="${LEAN_RPATH_LD} -Wl,-rpath,$LP_ABS/.lake/build/lib"
    [ -d "$LP_DYLIB_DIR" ] && LEAN_RPATH_LD="${LEAN_RPATH_LD} -Wl,-rpath,$LP_DYLIB_DIR"
    GPATH="${GERBIL_PATH:-$ROOT/.gerbil/smp-home}"
    MOD_LIBDIR="$GPATH/lib"
    (cd "$ROOT" && \
      GERBIL_PATH="$GPATH" GERBIL_LOADPATH="$MOD_LIBDIR" \
      gxc -O -d "$MOD_LIBDIR" \
        -cc-options "-O2 -D___SINGLE_HOST_LIMIT=512${DARWIN_CC}" \
        -ld-options "${DARWIN_LD}${LEAN_RPATH_LD}" \
        dev/verify-lean-scheme-equivalence.ss && \
      DYLD_FALLBACK_LIBRARY_PATH="${TC_DIR}:$LP_ABS/.lake/build/lib:$LP_DYLIB_DIR:${DYLD_FALLBACK_LIBRARY_PATH:-}" \
      LD_LIBRARY_PATH="${TC_DIR}:$LP_ABS/.lake/build/lib:$LP_DYLIB_DIR:${LD_LIBRARY_PATH:-}" \
      GERBIL_PATH="$GPATH" GERBIL_LOADPATH="$MOD_LIBDIR" \
      gxi -e '(import :tao3k/kontinuum/dev/verify-lean-scheme-equivalence) (verify-all-lean-scheme-equivalences! "." 10000)') ;;

  changed)
    base="${1:-HEAD}"
    changed=$( { git -C "$ROOT" diff --name-only "$base" 2>/dev/null || true; git -C "$ROOT" diff --cached --name-only "$base" 2>/dev/null || true; git -C "$ROOT" ls-files --others --exclude-standard 2>/dev/null || true; } | sort -u )
    q_targets=(); l_files=(); c_targets=(); has_lp_quint=0; ran=0
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case "$f" in
        dev/proofs/quint/*.qnt) [ -f "$ROOT/$f" ] && q_targets+=("$f") ;;
        dev/proofs/quint/*/*) feat=$(echo "$f" | cut -d/ -f4); [ -d "$ROOT/dev/proofs/quint/$feat" ] && q_targets+=("$feat") ;;
        dev/proofs/lean/QuintProjection/*.lean) [ -f "$ROOT/$f" ] && has_lp_quint=1 && l_files+=("$f") ;;
        dev/proofs/lean/*.lean|dev/proofs/lean/*/*.lean) [ -f "$ROOT/$f" ] && l_files+=("$f") ;;
        dev/proofs/cbmc/*/*) hc=$(echo "$f" | cut -d/ -f4); [ -f "$ROOT/dev/proofs/cbmc/$hc/harness.c" ] && c_targets+=("$hc") ;;
      esac
    done <<< "$changed"
    if [ "${#l_files[@]}" -gt 0 ]; then
      ran=1
      if has_lp_full; then
        l_args=(); for lf in "${l_files[@]}"; do l_args+=(--lean-file "${lf#dev/proofs/lean/}"); done
        "$LP_BIN" --lean-scan "$ROOT/dev/proofs/lean" "${l_args[@]}" --lean-path "$LP_LIB" \
          --olean-dir "$OLEAN" --cache-dir "$LCACHE" --workers "$WORKERS"
      else
        for lf in "${l_files[@]}"; do "$0" lean-suite "$lf"; done
      fi
    fi
    if [ "$has_lp_quint" = "1" ] && has_lp_full; then ran=1; "$0" verify-leanpoo-quint --quiet; fi
    if [ "${#q_targets[@]}" -gt 0 ] || [ "${#c_targets[@]}" -gt 0 ]; then
      ran=1
      uniq_targets=()
      while IFS= read -r ut; do [ -n "$ut" ] && uniq_targets+=("$ut"); done < <(printf '%s\n' "${q_targets[@]}" "${c_targets[@]}" | sort -u)
      "$0" scope "${uniq_targets[@]}"
    fi
    [ "$ran" = "1" ] || echo "FORMAL_CHANGED_NONE (base=${base})" ;;

  *) echo "Usage: $0 {lean|lean-suite|quint|quint-spec|quint-policy|quint-dir|emit-quint|verify-leanpoo-quint|verify-leanpoo-quint-bmc|audit|conformance|mutations|discovery|formal|unit|scope|cbmc-harness|sync-lean-deps|build-leanpoo-ffi|lean-scheme-equivalence|changed}" >&2; exit 2 ;;
esac
