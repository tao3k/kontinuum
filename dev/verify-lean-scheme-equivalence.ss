;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin CLI Runner for Kontinuum's Production Lean-Scheme Differential Oracle
;;; (`dev/verify-lean-scheme-equivalence.ss`).
;;;
;;; Pure Scheme with ZERO C/FFI boilerplate: delegates execution through
;;; `std/testing/lean-equivalence-oracle` -> `FormalProofKernelCap.` ->
;;; `csrc/ffi-proof-kernel` (`c-kont-pk-eval-oracle-law`) and loads all 11
;;; atomic domain PBT suites from `t/yanxu/Runtime/lean-equivalence/`.
;;;
;;; Usage:
;;;   gxi dev/verify-lean-scheme-equivalence.ss [samples=10000] [suite-name]
;;;   gerbil test --no-cache t/yanxu/Runtime/lean-equivalence/

(import :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/std/testing/lean-equivalence-oracle
        "../t/yanxu/Runtime/lean-equivalence/mcone-and-spacetime-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/quaternary-and-federation-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/trim-gateway-and-dag-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/lumi-and-ontology-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/surge-refresh-and-dflash-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/surge-union-and-q2-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/waterfill-and-rdq3-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/tri-tier-and-zero-pingpong-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/backoff-and-control-plane-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/superwave-roofline-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/hardware-roofline-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/register-direct-roofline-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/quad-shuffle-roofline-renewal-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/wks-moe-dual-pass-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/adaptive-swizzle-wave-confidence-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/unified-loop-graph-epistemic-evolution-oracle-test"
        "../t/yanxu/Runtime/lean-equivalence/contiguous-q6k-shortlist-oracle-test")

(export main verify-all-lean-scheme-equivalences!)

(def (verify-all-lean-scheme-equivalences! (samples : :fixnum := 10000) (only-suite #f))
  (dock-formal-proof-kernel-capability!)
  (unless (lean-oracle-available?)
    (error "Native Lean DomainEquivalenceOracle shared library is not loaded; run `lake build DomainEquivalenceOracle:shared`"))
  (let-values (((nl nc nm) (run-all-lean-equivalence-suites! samples only-suite)))
    (displayln "LEAN_SCHEME_C_ABI_DIFFERENTIAL_EQUIVALENCE_OK laws=" nl
               " samples_per_law=" samples
               " total_checks=" nc
               " mismatches=" nm)
    nc))

(def (main . args)
  (let* ((samples (if (and (pair? args) (string->number (car args)))
                    (inexact->exact (string->number (car args)))
                    10000))
         (only    (cond
                    ((and (pair? args) (pair? (cdr args))) (string->symbol (cadr args)))
                    ((and (pair? args) (not (string->number (car args)))) (string->symbol (car args)))
                    (else #f))))
    (verify-all-lean-scheme-equivalences! samples only)))
