;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/contracts/objects.ss`.

(import :std/sync/threads
        :std/sync/atomic
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc .call)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/objects)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(.def (StdContractsObjectsSpec. @ ConformanceFunflowSpec.)
  target-name:          "std-contracts-memo-and-wire-dtype-codec-safety"
  source-path:          "std/contracts/objects.ss"
  boundary-probe-id:    "std-contracts-memo-and-wire-dtype-codec-safety:bounds"
  concurrency-probe-id: "std-contracts-memo-and-wire-dtype-codec-safety:p8-storm"
  attack-probe-id:      "std-contracts-memo-and-wire-dtype-codec-safety:attack:wire-drift-or-miss"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((wid (cf-jint (cf-jref st "wireId")))
           (sym (ggml-wire-dtype->symbol/strict wid))
           (spec (quant-dtype-block-spec/strict sym))
           (bpw  (quant-dtype-bytes-per-weight/strict sym)))
      (cf-assert-true! "replay-wid-valid" (ggml-wire-dtype-id-valid? wid))
      (cf-assert-eq! "replay-roundtrip" (symbol->ggml-wire-dtype/strict sym) wid)
      (cf-assert-true! "replay-spec-valid" (quant-dtype-block-spec-valid? spec))
      (cf-assert-true! "replay-bpw-pos" (> bpw 0.0))))

  boundary-check!:
  (lambda ()
    ;; 1. POO base prototype, checked instantiation (object + plist + invalid), CLOS describe
    (let ((eng (.call AlgorithmEngineClass .new/checked
                 (.o feature-name: 'test-feat implementation-name: 'test-impl zero-ulp-exact?: #t)))
          (eng2 (.call AlgorithmEngineClass .new/checked
                  (list feature-name: 'test-feat-2 implementation-name: 'test-impl-2 zero-ulp-exact?: #t))))
      (cf-assert-eq! "describe-feat" (cdr (assq 'feature (engine-describe eng))) 'test-feat)
      (cf-assert-eq! "describe-impl" (cdr (assq 'implementation (engine-describe eng))) 'test-impl)
      (cf-assert-eq! "describe-feat2" (cdr (assq 'feature (engine-describe eng2))) 'test-feat-2))
    (cf-assert-rejects! "new-checked-bad-type" (lambda () (.call AlgorithmEngineClass .new/checked 123)))
    (cf-assert-rejects! "new-checked-bad-contract"
                        (lambda () (.call AlgorithmEngineClass .new/checked
                                     (.o feature-name: "not-a-symbol" implementation-name: 'ok))))

    ;; 2. SpinlockMemoizedMixin falsy-value sentinel caching & contract guards
    (let* ((cache (.call SpinlockMemoizedMixin. make-memo-cache))
           (runs  (make-atomic-box 0))
           (falsy-thunk (lambda ()
                          (atomic-box-set! runs (fx+ (atomic-box-ref runs) 1))
                          #f)))
      ;; Repeated lookups of `#f` MUST compute thunk exactly ONCE (no cache-miss storm!)
      (cf-assert-false! "memo-falsy-1" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k-false falsy-thunk))
      (cf-assert-false! "memo-falsy-2" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k-false falsy-thunk))
      (cf-assert-false! "memo-falsy-3" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k-false falsy-thunk))
      (cf-assert-eq! "memo-falsy-runs-once" (atomic-box-ref runs) 1)
      ;; Truthy caching
      (cf-assert-eq! "memo-truthy" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k-val (lambda () 42)) 42)
      (cf-assert-eq! "memo-truthy-hit" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k-val (lambda () 99)) 42)
      ;; Clear forces recomputation
      (.call SpinlockMemoizedMixin. memo-clear! cache)
      (cf-assert-false! "memo-after-clear" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k-false falsy-thunk))
      (cf-assert-eq! "memo-runs-after-clear" (atomic-box-ref runs) 2)
      ;; Fail-closed bad args
      (cf-assert-rejects! "memo-bad-cache" (lambda () (.call SpinlockMemoizedMixin. memo-ref-or-compute 'bad 'k (lambda () 1))))
      (cf-assert-rejects! "memo-bad-thunk" (lambda () (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k 'not-a-fn)))
      (cf-assert-rejects! "memo-clear-bad" (lambda () (.call SpinlockMemoizedMixin. memo-clear! 'bad))))

    ;; 3. Bijective O(1) LUT/hash GGML wire-dtype codec (strict & permissive)
    (cf-assert-true! "table-bijective" (ggml-wire-dtype-table-bijective? +ggml-wire-dtype-table+))
    (cf-assert-false! "table-empty" (ggml-wire-dtype-table-bijective? '()))
    (cf-assert-false! "table-neg-id" (ggml-wire-dtype-table-bijective? '((-1 . f32))))
    (cf-assert-false! "table-dup-id" (ggml-wire-dtype-table-bijective? '((0 . f32) (0 . q4_0))))
    (cf-assert-false! "table-dup-sym" (ggml-wire-dtype-table-bijective? '((0 . f32) (2 . f32))))
    (cf-assert-false! "table-bad-entry" (ggml-wire-dtype-table-bijective? '(bad)))

    (for-each (lambda (p)
                (let ((wid (car p)) (sym (cdr p)))
                  (cf-assert-true! "wid-valid" (ggml-wire-dtype-id-valid? wid))
                  (cf-assert-true! "sym-valid" (ggml-wire-dtype-symbol-valid? sym))
                  (cf-assert-eq! "wid->sym" (ggml-wire-dtype->symbol wid) sym)
                  (cf-assert-eq! "wid->sym-strict" (ggml-wire-dtype->symbol/strict wid) sym)
                  (cf-assert-eq! "sym->sym-strict" (ggml-wire-dtype->symbol/strict sym) sym)
                  (cf-assert-eq! "sym->wid" (symbol->ggml-wire-dtype sym) wid)
                  (cf-assert-eq! "sym->wid-strict" (symbol->ggml-wire-dtype/strict sym) wid)
                  (let ((bs (quant-dtype-block-spec/strict sym))
                        (bpw (quant-dtype-bytes-per-weight/strict sym)))
                    (cf-assert-true! "bs-valid" (quant-dtype-block-spec-valid? bs))
                    (cf-assert-eq! "bs-same" (quant-dtype-block-spec sym) bs)
                    (cf-assert-eq! "bpw-same" (quant-dtype-bytes-per-weight sym) bpw)
                    (cf-assert-true! "bpw-pos" (> bpw 0.0)))))
              +ggml-wire-dtype-table+)

    ;; Boundary & unknown inputs
    (for-each (lambda (bad-id)
                (cf-assert-false! "bad-wid" (ggml-wire-dtype-id-valid? bad-id))
                (cf-assert-eq! "permissive-wid-fallback" (ggml-wire-dtype->symbol bad-id) 'f32)
                (cf-assert-rejects! "strict-wid-reject" (lambda () (ggml-wire-dtype->symbol/strict bad-id))))
              '(-1 1 3 142 144 999))
    (cf-assert-false! "bad-wid-sym" (ggml-wire-dtype-id-valid? 'f32))
    (cf-assert-false! "bad-sym-pred" (ggml-wire-dtype-symbol-valid? 'bogus_dtype))
    (cf-assert-false! "bad-sym-int" (ggml-wire-dtype-symbol-valid? 0))
    (cf-assert-eq! "permissive-sym-fallback" (symbol->ggml-wire-dtype 'bogus_dtype) 0)
    (cf-assert-eq! "permissive-int-fallback" (symbol->ggml-wire-dtype 99) 0)
    (cf-assert-rejects! "strict-sym-reject" (lambda () (symbol->ggml-wire-dtype/strict 'bogus_dtype)))
    (cf-assert-rejects! "strict-non-sym-reject" (lambda () (symbol->ggml-wire-dtype/strict 143)))
    (cf-assert-rejects! "strict-bogus-sym-wid" (lambda () (ggml-wire-dtype->symbol/strict 'bogus_dtype)))

    ;; Quant block geometry boundary checks
    (cf-assert-true! "spec-valid-ok" (quant-dtype-block-spec-valid? '(18 . 32)))
    (cf-assert-false! "spec-valid-zero-b" (quant-dtype-block-spec-valid? '(0 . 32)))
    (cf-assert-false! "spec-valid-zero-e" (quant-dtype-block-spec-valid? '(18 . 0)))
    (cf-assert-false! "spec-valid-atom" (quant-dtype-block-spec-valid? 4))
    (cf-assert-eq! "permissive-spec-fallback" (quant-dtype-block-spec 'bogus_dtype) '(4 . 1))
    (cf-assert-eq! "permissive-bpw-fallback" (quant-dtype-bytes-per-weight 'bogus_dtype) 4.0)
    (cf-assert-rejects! "strict-spec-reject" (lambda () (quant-dtype-block-spec/strict 'bogus_dtype)))
    (cf-assert-rejects! "strict-bpw-reject" (lambda () (quant-dtype-bytes-per-weight/strict 'bogus_dtype))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((cache (.call SpinlockMemoizedMixin. make-memo-cache))
           (k     (fxmodulo (fx+ tid iter) 3))
           (wid   (cond ((fx= k 0) 2) ((fx= k 1) 8) (else 143)))
           (sym   (ggml-wire-dtype->symbol/strict wid)))
      (cf-assert-eq! "w-roundtrip" (symbol->ggml-wire-dtype/strict sym) wid)
      (cf-assert-false! "w-memo-falsy" (.call SpinlockMemoizedMixin. memo-ref-or-compute cache 'k (lambda () #f)))
      (cf-assert-true! "w-bpw-pos" (> (quant-dtype-bytes-per-weight/strict sym) 0.0))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((wid (cf-jint (cf-jref final-st "wireId")))
          (bb  (cf-jint (cf-jref final-st "blockBytes")))
          (be  (cf-jint (cf-jref final-st "blockElems"))))
      (cf-assert-false! "attack-wid-invalid" (ggml-wire-dtype-id-valid? wid))
      (cf-assert-rejects! "attack-wid-strict-rejects" (lambda () (ggml-wire-dtype->symbol/strict wid)))
      (cf-assert-false! "attack-spec-invalid" (quant-dtype-block-spec-valid? (cons bb be))))))

(def (main . args)
  (conformance-funflow-main! StdContractsObjectsSpec. args))
