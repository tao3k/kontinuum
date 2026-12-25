;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/types)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def +dtype-syms+
  (vector 'q4_0 'q8_0 'q4_k 'q5_k 'q6_k 'iq4_xs 'bf16 'ptq1_0 'f32))

(.def (StdContractsTypesFinitenessSpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-types-finiteness-and-scope-algebra-safety"
  source-path:          "std/contracts/types.ss"
  boundary-probe-id:    "std-contracts-types-finiteness-and-scope-algebra-safety:finite-real-dtype-record-mix-and-scope-factory-bounds"
  concurrency-probe-id: "std-contracts-types-finiteness-and-scope-algebra-safety:concurrent-8thread-contract-element-and-scope-factory-storm"
  attack-probe-id:      "std-contracts-types-finiteness-and-scope-algebra-safety:attack:nonfinite-pos-real-oob-unit-or-zero-mop-version-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((pv    (cf-jint (cf-jref st "posVal")))
           (um    (cf-jint (cf-jref st "unitMilli")))
           (fin?  (cf-jbool (cf-jref st "finiteFlag")))
           (dt    (cf-jint (cf-jref st "dtypeIdx")))
           (mv    (cf-jint (cf-jref st "mopVersion")))
           (se?   (cf-jbool (cf-jref st "scopeExportBound"))))
      (cf-assert-true! "replay-finite-flag" fin?)
      (cf-assert-true! "replay-pos-int" (element? PositiveInt pv))
      (cf-assert-true! "replay-unit-real" (element? UnitIntervalReal (/ (exact->inexact um) 1000.0)))
      (cf-assert-true! "replay-dtype" (element? QuantDtypeSymbol (vector-ref +dtype-syms+ dt)))
      (let* ((eng (.o feature-name: 'demo
                      implementation-name: 'impl
                      zero-ulp-exact?: #t
                      mop-protocol-version: mv))
             (sc  (make-feature-scope-contract 'replay/scope 'feat 'demo 'impl
                    required-export-slot: (if se? 'run! #f))))
        (cf-assert-true! "replay-engine-proto" (element? EngineProtocolContract eng))
        (cf-assert-true! "replay-scope-match"
          (element? sc
            (.o feat: (if se?
                        (.o feature: 'demo implementation: 'impl run!: (lambda () #t))
                        (.o feature: 'demo implementation: 'impl))))))))

  boundary-check!:
  (lambda ()
    ;; 1. Pure finite scalar & enum predicates
    (cf-assert-true! "pos-int-1" (element? PositiveInt 1))
    (cf-assert-false! "pos-int-0" (element? PositiveInt 0))
    (cf-assert-false! "pos-int-neg" (element? PositiveInt -3))
    (cf-assert-false! "pos-int-flt" (element? PositiveInt 1.5))

    (cf-assert-true! "nonneg-int-0" (element? NonNegativeInt 0))
    (cf-assert-true! "nonneg-int-5" (element? NonNegativeInt 5))
    (cf-assert-false! "nonneg-int-neg" (element? NonNegativeInt -1))
    (cf-assert-false! "nonneg-int-flt" (element? NonNegativeInt 0.0))

    (cf-assert-true! "pos-real-ok" (and (positive-finite-real? 0.001) (element? PositiveReal 2)))
    (cf-assert-false! "pos-real-zero" (element? PositiveReal 0.0))
    (cf-assert-false! "pos-real-neg" (element? PositiveReal -1.0))
    (cf-assert-false! "pos-real-inf" (element? PositiveReal +inf.0))
    (cf-assert-false! "pos-real-ninf" (element? PositiveReal -inf.0))
    (cf-assert-false! "pos-real-nan" (element? PositiveReal +nan.0))
    (cf-assert-false! "pos-real-str" (element? PositiveReal "1.0"))

    (cf-assert-true! "nonneg-real-0" (and (non-negative-finite-real? 0.0) (element? NonNegativeReal 0)))
    (cf-assert-false! "nonneg-real-neg" (element? NonNegativeReal -0.001))
    (cf-assert-false! "nonneg-real-inf" (element? NonNegativeReal +inf.0))
    (cf-assert-false! "nonneg-real-nan" (element? NonNegativeReal +nan.0))

    (cf-assert-true! "unit-real-0" (and (unit-interval-real? 0.0) (element? UnitIntervalReal 0.5) (element? UnitIntervalReal 1.0)))
    (cf-assert-false! "unit-real-neg" (element? UnitIntervalReal -0.01))
    (cf-assert-false! "unit-real-gt1" (element? UnitIntervalReal 1.01))
    (cf-assert-false! "unit-real-inf" (element? UnitIntervalReal +inf.0))
    (cf-assert-false! "unit-real-nan" (element? UnitIntervalReal +nan.0))

    ;; 2. Closed enums & algebraic domain types
    (for-each (lambda (s)
                (cf-assert-true! "quant-sym-ok" (and (quant-dtype-symbol? s) (element? QuantDtypeSymbol s))))
              '(q4_0 q8_0 q4_k q5_k q6_k iq4_xs bf16 ptq1_0 f32))
    (cf-assert-false! "quant-sym-bad" (or (quant-dtype-symbol? 'fp8) (element? QuantDtypeSymbol 'fp8)))
    (cf-assert-true! "acc-prec-ok"
      (and (accumulator-precision-symbol? 'fp32-zero-ulp)
           (accumulator-precision-symbol? 'fp16-high-throughput)
           (element? AccumulatorPrecisionSymbol 'fp32-zero-ulp)))
    (cf-assert-false! "acc-prec-bad" (or (accumulator-precision-symbol? 'fp16) (element? AccumulatorPrecisionSymbol 'fp16)))

    (let ((lr (make-lifecycle-result #t 'ok 42 '((step . 1)))))
      (cf-assert-true! "proc-type-ok" (and (element? ProcedureType car) (not (element? ProcedureType 1))))
      (cf-assert-true! "hash-type-ok" (and (element? HashTableType (hash ("a" 1))) (not (element? HashTableType '()))))
      (cf-assert-true! "vec-type-all6"
        (and (element? VectorType (vector 1))
             (element? VectorType (u8vector 1))
             (element? VectorType (f32vector 1.0))
             (element? VectorType (f64vector 1.0))
             (element? VectorType (s32vector 1))
             (element? VectorType (u64vector 1))
             (not (element? VectorType '(1)))))
      (cf-assert-true! "struct-type-not-poo"
        (and (element? StructRecordType lr)
             (not (element? StructRecordType (.o a: 1)))))
      (cf-assert-true! "lifecycle-result-type"
        (and (element? LifecycleResultType lr)
             (lifecycle-result-admitted? lr)
             (eq? (lifecycle-result-reason lr) 'ok)
             (eqv? (lifecycle-result-value lr) 42)
             (not (element? LifecycleResultType 'not-lr)))))

    ;; 3. Composed Record/.mix contracts
    (let ((alg (.o feature-name: 'f implementation-name: 'i zero-ulp-exact?: #t))
          (eng (.o feature-name: 'f implementation-name: 'i zero-ulp-exact?: #f mop-protocol-version: 2))
          (bad-eng (.o feature-name: 'f implementation-name: 'i zero-ulp-exact?: #t mop-protocol-version: 0))
          (slab (.o feature-name: 's implementation-name: 'i zero-ulp-exact?: #t mop-protocol-version: 1
                    cacheline-bytes: 64 stride-words: 8 pad-words: 0 field-count: 2
                    field-offsets: '((a . 0) (b . 1)) field-masks: '((a . 1) (b . 2)))))
      (cf-assert-true! "alg-contract-ok" (and (element? AlgorithmContract alg) (element? AlgorithmRecordType alg)))
      (cf-assert-true! "eng-contract-ok" (element? EngineProtocolContract eng))
      (cf-assert-false! "eng-contract-zero-ver" (element? EngineProtocolContract bad-eng))
      (cf-assert-true! "slab-contract-ok" (element? StillSlabSchemaContract slab)))

    ;; 4. `make-feature-scope-contract` + fail-closed symbol validation
    (let ((sc1 (make-feature-scope-contract 'test/s1 'slot-a 'feat-a 'impl-a))
          (sc2 (make-feature-scope-contract 'test/s2 'slot-b 'feat-b 'impl-b required-export-slot: 'entry)))
      (cf-assert-true! "sc1-match" (element? sc1 (.o slot-a: (.o feature: 'feat-a implementation: 'impl-a))))
      (cf-assert-false! "sc1-wrong-impl" (element? sc1 (.o slot-a: (.o feature: 'feat-a implementation: 'wrong))))
      (cf-assert-true! "sc2-match"
        (element? sc2 (.o slot-b: (.o feature: 'feat-b implementation: 'impl-b entry: (lambda () 1)))))
      (cf-assert-false! "sc2-missing-export"
        (element? sc2 (.o slot-b: (.o feature: 'feat-b implementation: 'impl-b))))
      (cf-assert-rejects! "sc-empty-id" (lambda () (make-feature-scope-contract (string->symbol "") 'a 'b 'c)))
      (cf-assert-rejects! "sc-non-sym-slot" (lambda () (make-feature-scope-contract 'id "slot" 'b 'c)))
      (cf-assert-rejects! "sc-non-sym-feat" (lambda () (make-feature-scope-contract 'id 'slot 42 'c)))
      (cf-assert-rejects! "sc-non-sym-impl" (lambda () (make-feature-scope-contract 'id 'slot 'b "c")))
      (cf-assert-rejects! "sc-bad-req-export"
        (lambda () (make-feature-scope-contract 'id 'slot 'b 'c required-export-slot: "bad")))
      (cf-assert-rejects! "sc-empty-req-export"
        (lambda () (make-feature-scope-contract 'id 'slot 'b 'c required-export-slot: (string->symbol ""))))))

  worker-step!:
  (lambda (_ctx _tid iter)
    (let* ((sc (make-feature-scope-contract 'conc/scope 'feat 'f 'i required-export-slot: 'fn))
           (v  (.o feat: (.o feature: 'f implementation: 'i fn: (lambda () iter)))))
      (cf-assert-true! "conc-scope-ok" (element? sc v))
      (cf-assert-false! "conc-inf-rejected" (element? PositiveReal +inf.0))
      (cf-assert-true! "conc-unit-ok" (element? UnitIntervalReal (/ (exact->inexact (fxmodulo iter 10)) 10.0)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((pv   (cf-jint (cf-jref final-st "posVal")))
          (um   (cf-jint (cf-jref final-st "unitMilli")))
          (fin? (cf-jbool (cf-jref final-st "finiteFlag")))
          (mv   (cf-jint (cf-jref final-st "mopVersion"))))
      (when (or (fx<= pv 0) (fx< um 0) (fx> um 1000) (not fin?) (fx<= mv 0))
        (cf-assert-false! "attack-pos-int-reject" (element? PositiveInt pv))
        (cf-assert-false! "attack-pos-real-inf-reject" (element? PositiveReal +inf.0))
        (cf-assert-false! "attack-unit-oob-reject" (element? UnitIntervalReal (/ (exact->inexact um) 1000.0)))
        (cf-assert-false! "attack-eng-zero-mv-reject"
          (element? EngineProtocolContract
            (.o feature-name: 'f implementation-name: 'i zero-ulp-exact?: #t mop-protocol-version: mv)))))))

(def (main . args)
  (conformance-funflow-main! StdContractsTypesFinitenessSpec. args))
