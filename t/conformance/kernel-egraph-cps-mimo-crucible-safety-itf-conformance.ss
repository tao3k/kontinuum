;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `kernel/tile-crucible/egraph-cps-mimo-crucible.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/kernel/tile-crucible/egraph-cps-mimo-crucible)

(include "conformance-funflow-runner.ss")

(.def (KernelEgraphCpsMimoCrucibleSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "kernel-egraph-cps-mimo-crucible-safety"
  source-path:          "kernel/tile-crucible/egraph-cps-mimo-crucible.ss"
  boundary-probe-id:    "kernel-egraph-cps-mimo-crucible-safety:bounds"
  concurrency-probe-id: "kernel-egraph-cps-mimo-crucible-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed POO prototypes & 8-operation O(1) direct dispatch LUT
    (cf-assert-true!  "crucible-sealed" (egraph-cps-mimo-crucible-sealed?))
    (for-each
      (lambda (op)
        (cf-assert-true! (string-append "op-known:" (symbol->string op))
                         (crucible-operation-known? op)))
      '(limits annihilation-eval quotient-verify make-egraph
        saturate-egraph! compile-megakernel schedule-mimo admit-cartridge))
    (cf-assert-false! "op-bogus"  (crucible-operation-known? 'nonexistent))
    (cf-assert-false! "op-str"    (crucible-operation-known? "limits"))
    (cf-assert-eq!    "ref-lim"   (crucible-operation-ref 'limits) KernelHardwareEnvelope.)
    (cf-assert-eq!    "ref-ann"   (crucible-operation-ref 'annihilation-eval) evaluate-super-affine-ieee-annihilation)
    (cf-assert-eq!    "ref-qv"    (crucible-operation-ref 'quotient-verify) verify-idempotent-quotient-wave)
    (cf-assert-eq!    "ref-mk"    (crucible-operation-ref 'make-egraph) make-ordered-tile-egraph)
    (cf-assert-eq!    "ref-sat"   (crucible-operation-ref 'saturate-egraph!) egraph-saturate-ordered-zero-ulp!)
    (cf-assert-eq!    "ref-cmp"   (crucible-operation-ref 'compile-megakernel) compile-egraph-to-cps-megakernel)
    (cf-assert-eq!    "ref-sch"   (crucible-operation-ref 'schedule-mimo) schedule-phase-split-mimo-wave)
    (cf-assert-eq!    "ref-adm"   (crucible-operation-ref 'admit-cartridge) admit-epistemic-trace-cartridge)
    (cf-assert-true!  "ref-err-s" (cf-rejects-error? (lambda () (crucible-operation-ref 'unknown-op))))
    (cf-assert-true!  "ref-err-n" (cf-rejects-error? (lambda () (crucible-operation-ref 42))))

    ;; 2. O(1) Quotient-mode, MIMO-phase & 0-ULP rewrite-rule LUTs
    (cf-assert-true!  "qm-strict" (crucible-quotient-mode-known? 'strict-bit-zero-ulp))
    (cf-assert-true!  "qm-canon"  (crucible-quotient-mode-known? 'canonical-quotient-zero-ulp))
    (cf-assert-false! "qm-bogus"  (crucible-quotient-mode-known? 'approximate))
    (cf-assert-false! "qm-str"    (crucible-quotient-mode-known? "strict-bit-zero-ulp"))
    (cf-assert-true!  "mp-dense"  (crucible-mimo-phase-known? 'dense-projection))
    (cf-assert-true!  "mp-attn"   (crucible-mimo-phase-known? 'attention-or-gdn))
    (cf-assert-true!  "mp-moe"    (crucible-mimo-phase-known? 'routed-moe))
    (cf-assert-false! "mp-bogus"  (crucible-mimo-phase-known? 'other))
    (cf-assert-true!  "rw-k-soa"  (crucible-rewrite-rule-known? 'soa-coalesced-load))
    (cf-assert-true!  "rw-k-rms"  (crucible-rewrite-rule-known? 'fuse-rmsnorm-into-ordered-mma))
    (cf-assert-true!  "rw-k-rea"  (crucible-rewrite-rule-known? 'fp-reassociate-reduction))
    (cf-assert-true!  "rw-k-fma"  (crucible-rewrite-rule-known? 'unguarded-fma-contraction))
    (cf-assert-false! "rw-k-bad"  (crucible-rewrite-rule-known? 'bogus-rule))
    (cf-assert-true!  "rw-s-soa"  (crucible-rewrite-rule-zero-ulp-safe? 'soa-coalesced-load))
    (cf-assert-true!  "rw-s-rms"  (crucible-rewrite-rule-zero-ulp-safe? 'fuse-rmsnorm-into-ordered-mma))
    (cf-assert-false! "rw-s-rea"  (crucible-rewrite-rule-zero-ulp-safe? 'fp-reassociate-reduction))
    (cf-assert-false! "rw-s-fma"  (crucible-rewrite-rule-zero-ulp-safe? 'unguarded-fma-contraction))
    (cf-assert-false! "rw-s-bad"  (crucible-rewrite-rule-zero-ulp-safe? 'bogus-rule))

    ;; 3. Live end-to-end crucible execution through direct dispatch LUT
    (let* ((w (witness-ieee-f32-non-associativity))
           (eg ((crucible-operation-ref 'make-egraph)))
           (r-good (egraph-propose-rewrite! eg 'fuse-rmsnorm-into-ordered-mma))
           (r-bad  (egraph-propose-rewrite! eg 'fp-reassociate-reduction)))
      (cf-assert-true!  "ieee-nonassoc" (.@ w strictly-unequal?))
      (cf-assert-true!  "eg-good"       (.@ r-good admitted?))
      (cf-assert-false! "eg-bad"        (.@ r-bad admitted?))))

  concurrency-worker!:
  (lambda (_tid)
    (let lp ((i 0))
      (when (fx< i 200)
        (cf-assert-true!  "p8-sealed" (egraph-cps-mimo-crucible-sealed?))
        (cf-assert-eq!    "p8-ref"    (crucible-operation-ref 'limits) KernelHardwareEnvelope.)
        (cf-assert-true!  "p8-safe"   (crucible-rewrite-rule-zero-ulp-safe? 'soa-coalesced-load))
        (cf-assert-false! "p8-unsafe" (crucible-rewrite-rule-zero-ulp-safe? 'fp-reassociate-reduction))
        (lp (fx+ i 1)))))

  trace-step-check!:
  (lambda (st idx)
    (let ((oc    (hash-ref st "operationCount" 0))
          (sc    (hash-ref st "safeRewriteCount" 0))
          (bad?  (hash-ref st "nonAssocOrUnkOpAdmitted" #f))
          (seal? (hash-ref st "crucibleSealed" #f))
          (uns?  (hash-ref st "unsafeObserved" #f)))
      (unless (and (fx= oc 8) (fx= sc 2) (not bad?) seal? (not uns?))
        (error (string-append "egraph-cps-mimo-crucible invariant violated at step "
                              (number->string idx)))))))

(def (main . args)
  (conformance-funflow-main! KernelEgraphCpsMimoCrucibleSafetySpec. args))
