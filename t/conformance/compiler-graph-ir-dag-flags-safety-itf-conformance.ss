;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/graph-ir/dag-flags.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/graph-ir/dag-flags)

(include "conformance-funflow-runner.ss")

(.def (CompilerGraphIrDagFlagsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-graph-ir-dag-flags-safety"
  source-path:          "compiler/graph-ir/dag-flags.ss"
  boundary-probe-id:    "compiler-graph-ir-dag-flags-safety:bounds"
  concurrency-probe-id: "compiler-graph-ir-dag-flags-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Compile-time macro-verified disjoint category masks & count
    (cf-assert-true! "masks-disjoint" (dag-flags-masks-disjoint?))
    (cf-assert-eq!   "flag-count"     +dag-flag-count+ 29)
    (cf-assert-eq!   "custody-mask"   +dag-custody-flags-mask+ +dag-require-0ulp+)
    (cf-assert-eq!   "owner-mask"     +dag-ownership-flags-mask+ +dag-scheme-owned+)
    (cf-assert-eq!   "known-union"
      (bitwise-ior +dag-default-flags+
                   +dag-fast-only-flags-mask+
                   +dag-custody-flags-mask+
                   +dag-ownership-flags-mask+)
      +dag-known-flags-mask+)

    ;; 2. O(1) symbol -> bit & bit -> category lookups
    (cf-assert-eq!    "sym-0ulp"    (dag-flag-bit-for-symbol '+dag-require-0ulp+) +dag-require-0ulp+)
    (cf-assert-eq!    "sym-fast"    (dag-flag-bit-for-symbol '+dag-metal-fast-b1-decode+) +dag-metal-fast-b1-decode+)
    (cf-assert-eq!    "sym-own"     (dag-flag-bit-for-symbol '+dag-scheme-owned+) +dag-scheme-owned+)
    (cf-assert-false! "sym-unk"     (dag-flag-bit-for-symbol '+dag-nonexistent+))
    (cf-assert-false! "sym-notsym"  (dag-flag-bit-for-symbol "bad"))

    (cf-assert-eq!    "cat-b0"      (dag-flag-category-for-bit 0)  'default)
    (cf-assert-eq!    "cat-b10"     (dag-flag-category-for-bit 10) 'custody)
    (cf-assert-eq!    "cat-b11"     (dag-flag-category-for-bit 11) 'fast-only)
    (cf-assert-eq!    "cat-b31"     (dag-flag-category-for-bit 31) 'ownership)
    (cf-assert-false! "cat-b28"     (dag-flag-category-for-bit 28))
    (cf-assert-false! "cat-neg"     (dag-flag-category-for-bit -1))
    (cf-assert-false! "cat-oob"     (dag-flag-category-for-bit 32))

    ;; 3. Unknown-bit rejection & Audit0ULP custody latch invariant
    (let ((unk-bit (arithmetic-shift 1 28))
          (mixed   (bitwise-ior +dag-default-flags+ +dag-metal-fast-b1-decode+))
          (bad0ulp (bitwise-ior +dag-require-0ulp+ +dag-metal-fast-b1-decode+)))
      (cf-assert-true!  "known-0"     (dag-flags-known? 0))
      (cf-assert-true!  "known-all"   (dag-flags-known? +dag-known-flags-mask+))
      (cf-assert-false! "known-unk"   (dag-flags-known? unk-bit))
      (cf-assert-false! "known-neg"   (dag-flags-known? -1))
      (cf-assert-false! "known-over"  (dag-flags-known? (+ #xFFFFFFFF 1)))
      (cf-assert-false! "known-float" (dag-flags-known? 1.0))

      (cf-assert-true!  "0ulp-def"    (dag-flags-audit-0ulp-safe? (bitwise-ior +dag-default-flags+ +dag-require-0ulp+)))
      (cf-assert-true!  "0ulp-fast"   (dag-flags-audit-0ulp-safe? mixed))
      (cf-assert-false! "0ulp-breach" (dag-flags-audit-0ulp-safe? bad0ulp))
      (cf-assert-false! "0ulp-unk"    (dag-flags-audit-0ulp-safe? unk-bit))

      ;; 4. Fail-closed sanitizers (`strip-fast-only` & `enforce-0ulp`)
      (let ((stripped (dag-flags-strip-fast-only mixed))
            (enforced (dag-flags-enforce-0ulp mixed)))
        (cf-assert-eq!   "strip-exact" stripped +dag-default-flags+)
        (cf-assert-eq!   "enf-exact"   enforced (bitwise-ior +dag-default-flags+ +dag-require-0ulp+))
        (cf-assert-true! "enf-safe"    (dag-flags-audit-0ulp-safe? enforced))
        (cf-assert-eq!   "enf-no-fast" (bitwise-and enforced +dag-fast-only-flags-mask+) 0))
      (cf-assert-true! "strip-rej-unk"
        (cf-rejects-error? (lambda () (dag-flags-strip-fast-only unk-bit))))
      (cf-assert-true! "enf-rej-unk"
        (cf-rejects-error? (lambda () (dag-flags-enforce-0ulp unk-bit))))))

  state-check!:
  (lambda (st _idx)
    (let* ((r0  (cf-jbool (cf-jref st "require0Ulp")))
           (fb  (cf-jint (cf-jref st "fastOnlyBits")))
           (ub  (cf-jint (cf-jref st "unknownBits")))
           (fc  (cf-jint (cf-jref st "flagCount")))
           (md  (cf-jbool (cf-jref st "masksDisjoint")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (raw (bitwise-ior +dag-default-flags+
                             (if (fx> fb 0) +dag-metal-fast-b1-decode+ 0)
                             (if r0 +dag-require-0ulp+ 0))))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-disjoint"  (and md (dag-flags-masks-disjoint?)))
      (cf-assert-eq!    "st-fc"        fc +dag-flag-count+)
      (cf-assert-eq!    "st-ub"        ub 0)
      (cf-assert-true!  "st-known"     (dag-flags-known? raw))
      (cf-assert-true!  "st-0ulp-safe" (dag-flags-audit-0ulp-safe? raw))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((mixed (bitwise-ior +dag-default-flags+ +dag-metal-fast-b1-decode+
                               (if (fx= (fxmodulo (fx+ wid it) 2) 0) +dag-scheme-owned+ 0)))
           (enf   (dag-flags-enforce-0ulp mixed)))
      (cf-assert-true! "w-disjoint" (dag-flags-masks-disjoint?))
      (cf-assert-true! "w-safe"     (dag-flags-audit-0ulp-safe? enf))
      (cf-assert-eq!   "w-cat"      (dag-flag-category-for-bit 10) 'custody)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((r0  (cf-jbool (cf-jref final-st "require0Ulp")))
           (fb  (cf-jint (cf-jref final-st "fastOnlyBits")))
           (ub  (cf-jint (cf-jref final-st "unknownBits")))
           (bad-0ulp (bitwise-ior (if r0 +dag-require-0ulp+ 0)
                                  (if (fx> fb 0) +dag-metal-fast-b1-decode+ 0)))
           (bad-unk  (if (fx> ub 0) (arithmetic-shift 1 28) 0)))
      (cf-assert-false! "atk-0ulp-rej" (dag-flags-audit-0ulp-safe? bad-0ulp))
      (cf-assert-false! "atk-unk-rej"  (dag-flags-known? bad-unk))
      (cf-assert-true!  "atk-enf-rej"  (cf-rejects-error? (lambda () (dag-flags-enforce-0ulp bad-unk)))))))

(def (main . args)
  (conformance-funflow-main! CompilerGraphIrDagFlagsSafetySpec. args))
