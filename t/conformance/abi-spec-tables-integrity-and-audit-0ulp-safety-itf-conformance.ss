;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/spec-tables.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/spec-tables)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (AbiSpecTablesIntegritySpec. @ ConformanceFunflowSpec.)
  target-name:          "abi-spec-tables-integrity-and-audit-0ulp-safety"
  source-path:          "compiler/abi/spec-tables.ss"
  boundary-probe-id:    "abi-spec-tables-integrity-and-audit-0ulp-safety:dag-ffi-limit-dtype-table-and-0ulp-mask-bounds"
  concurrency-probe-id: "abi-spec-tables-integrity-and-audit-0ulp-safety:concurrent-8thread-abi-table-lookup-and-mask-storm"
  attack-probe-id:      "abi-spec-tables-integrity-and-audit-0ulp-safety:attack:dup-flag-bit-stride-drift-or-0ulp-fast-only-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((bp   (cf-jint (cf-jref st "flagBit")))
           (req0 (cf-jbool (cf-jref st "require0Ulp")))
           (fast (cf-jbool (cf-jref st "fastOnlySet")))
           (mw   (cf-jint (cf-jref st "maxW")))
           (str  (cf-jint (cf-jref st "stride")))
           (dt   (cf-jint (cf-jref st "dtypeSlot")))
           (cust (dag-flag-bit-mask 'custody))
           (fmsk (dag-flag-bit-mask 'fast-only))
           (dmsk (dag-flag-bit-mask 'default))
           (mask (bitwise-ior (if req0 cust 0)
                              (if fast fmsk 0)
                              (bitwise-and dmsk (arithmetic-shift 1 bp)))))
      (cf-assert-true! "replay-flag-spec" (pair? (lookup-dag-flag-spec bp)))
      (cf-assert-true! "replay-dtype-spec" (pair? (lookup-dtype-capability-spec dt)))
      (cf-assert-eq! "replay-stride-eq" str (fx+ mw 1))
      (cf-assert-true! "replay-mask-admissible" (dag-flags-audit-0ulp-admissible? mask))))

  boundary-check!:
  (lambda ()
    ;; 1. Production ABI tables integrity & load-time assertion
    (cf-assert-true! "prod-all-tables-ok" (assert-abi-spec-tables-valid!))
    (cf-assert-true! "prod-dag-ok" (dag-flag-specs-valid? +dag-flag-specs+))
    (cf-assert-true! "prod-ffi-ok" (model-prop-ffi-specs-valid? +model-prop-ffi-specs+))
    (cf-assert-true! "prod-limits-ok" (spec-limit-specs-valid? +spec-limit-specs+))
    (cf-assert-true! "prod-dtypes-ok" (dtype-capability-specs-valid? +dtype-capability-specs+))

    ;; 2. Lookups & exact ABI stride invariant
    (cf-assert-eq! "limit-max-w" (lookup-spec-limit "KONT_SPEC_ALLOC_MAX_W") 63)
    (cf-assert-eq! "limit-stride" (lookup-spec-limit "+spec-alloc-stride+") 64)
    (cf-assert-false! "limit-missing" (lookup-spec-limit "NO_SUCH_LIMIT"))
    (cf-assert-false! "limit-non-str" (lookup-spec-limit 123))
    (cf-assert-true! "lookup-flag-c" (pair? (lookup-dag-flag-spec "KONT_DAG_REQUIRE_0ULP")))
    (cf-assert-true! "lookup-flag-s" (pair? (lookup-dag-flag-spec "+dag-scheme-owned+")))
    (cf-assert-true! "lookup-flag-bit" (pair? (lookup-dag-flag-spec 31)))
    (cf-assert-false! "lookup-flag-miss" (lookup-dag-flag-spec 29))
    (cf-assert-true! "lookup-dt-sym" (pair? (lookup-dtype-capability-spec 'ptq1_0)))
    (cf-assert-true! "lookup-dt-idx" (pair? (lookup-dtype-capability-spec 7)))
    (cf-assert-true! "lookup-dt-str" (pair? (lookup-dtype-capability-spec "KONT_DTYPE_Q4_0")))
    (cf-assert-false! "lookup-dt-miss" (lookup-dtype-capability-spec 'fp4_bogus))

    ;; 3. Fail-closed DAG flag spec rejections
    (cf-assert-false! "dag-empty" (dag-flag-specs-valid? '()))
    (cf-assert-false! "dag-bit-oob" (dag-flag-spec-valid? '("KONT_X" "+x+" 32 default "doc")))
    (cf-assert-false! "dag-bit-neg" (dag-flag-spec-valid? '("KONT_X" "+x+" -1 default "doc")))
    (cf-assert-false! "dag-bad-cat" (dag-flag-spec-valid? '("KONT_X" "+x+" 1 bogus "doc")))
    (cf-assert-false! "dag-dup-bit"
      (dag-flag-specs-valid?
        '(("KONT_DAG_REQUIRE_0ULP" "+a+" 10 custody "c")
          ("KONT_DAG_DUP" "+b+" 10 default "d")
          ("KONT_DAG_SCHEME_OWNED" "+c+" 31 ownership "o"))))
    (cf-assert-false! "dag-missing-custody"
      (dag-flag-specs-valid? '(("KONT_DAG_SCHEME_OWNED" "+c+" 31 ownership "o"))))

    ;; 4. Fail-closed FFI, spec-limit, and dtype table rejections
    (cf-assert-false! "ffi-bad-ret" (model-prop-ffi-specs-valid? '((c-fn "c_fn" float32))))
    (cf-assert-false! "ffi-dup-sym" (model-prop-ffi-specs-valid? '((c-a "a" unsigned-int32) (c-a "b" unsigned-int32))))
    (cf-assert-false! "limits-stride-drift"
      (spec-limit-specs-valid?
        '(("KONT_SPEC_ALLOC_MAX_W" "+w+" 63 "w")
          ("KONT_SPEC_ALLOC_STRIDE" "+s+" 63 "s"))))
    (cf-assert-false! "limits-nonpos"
      (spec-limit-specs-valid?
        '(("KONT_SPEC_ALLOC_MAX_W" "+w+" 0 "w")
          ("KONT_SPEC_ALLOC_STRIDE" "+s+" 1 "s"))))
    (cf-assert-false! "dtype-non-contig"
      (dtype-capability-specs-valid?
        '((1 bf16 "KONT_DTYPE_BF16" "bf16" "L" "F" specialized 16 16384 (tiled-amx audit-0ulp)))))
    (cf-assert-false! "dtype-non-pow2"
      (dtype-capability-specs-valid?
        '((0 bf16 "KONT_DTYPE_BF16" "bf16" "L" "F" specialized 24 16384 (tiled-amx audit-0ulp)))))
    (cf-assert-false! "dtype-missing-0ulp"
      (dtype-capability-specs-valid?
        '((0 bf16 "KONT_DTYPE_BF16" "bf16" "L" "F" specialized 16 16384 (tiled-amx)))))

    ;; 5. Audit0ULP custody bit vs fast-only exclusion
    (let ((cust (dag-flag-bit-mask 'custody))
          (fast (dag-flag-bit-mask 'fast-only))
          (dflt (dag-flag-bit-mask 'default)))
      (cf-assert-true! "0ulp-with-default-ok" (dag-flags-audit-0ulp-admissible? (bitwise-ior cust dflt)))
      (cf-assert-true! "fast-without-0ulp-ok" (dag-flags-audit-0ulp-admissible? (bitwise-ior fast dflt)))
      (cf-assert-false! "0ulp-with-fast-rej" (dag-flags-audit-0ulp-admissible? (bitwise-ior cust fast)))
      (cf-assert-false! "mask-neg-rej" (dag-flags-audit-0ulp-admissible? -1))
      (cf-assert-false! "mask-u32-oob-rej" (dag-flags-audit-0ulp-admissible? #x100000000))
      (cf-assert-rejects! "bad-category-mask-rej" (lambda () (dag-flag-bit-mask 'unknown-cat)))))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx _w _i)
    (let ((cust (dag-flag-bit-mask 'custody))
          (fast (dag-flag-bit-mask 'fast-only)))
      (cf-assert-true! "conc-abi-ok" (assert-abi-spec-tables-valid!))
      (cf-assert-eq! "conc-stride" (lookup-spec-limit "KONT_SPEC_ALLOC_STRIDE") 64)
      (cf-assert-false! "conc-0ulp-fast-rej" (dag-flags-audit-0ulp-admissible? (bitwise-ior cust fast)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((bp   (cf-jint (cf-jref final-st "flagBit")))
          (req0 (cf-jbool (cf-jref final-st "require0Ulp")))
          (fast (cf-jbool (cf-jref final-st "fastOnlySet")))
          (mw   (cf-jint (cf-jref final-st "maxW")))
          (str  (cf-jint (cf-jref final-st "stride")))
          (us   (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (and req0 fast) (not (fx= str (fx+ mw 1))) (fx< bp 0) (fx> bp 31))
        (cf-assert-false! "attack-0ulp-fast-only"
          (dag-flags-audit-0ulp-admissible?
            (bitwise-ior (dag-flag-bit-mask 'custody) (dag-flag-bit-mask 'fast-only))))
        (cf-assert-false! "attack-stride-drift"
          (spec-limit-specs-valid?
            (list (list "KONT_SPEC_ALLOC_MAX_W" "+w+" mw "w")
                  (list "KONT_SPEC_ALLOC_STRIDE" "+s+" str "s"))))
        (cf-assert-false! "attack-oob-bit"
          (dag-flag-spec-valid? (list "KONT_BAD" "+bad+" bp 'default "bad")))))))

(def (main . args)
  (conformance-funflow-main! AbiSpecTablesIntegritySpec. args))
