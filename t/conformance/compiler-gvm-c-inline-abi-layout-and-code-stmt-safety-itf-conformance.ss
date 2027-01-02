;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/gvm-c-inline.ss`.

(import :std/sync/threads
        :std/misc/ports
        :std/encoding/json
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@ .cc)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/gvm-c-inline)

(include "conformance-funflow-runner.ss")

(def (cf-assert-rejects! label thunk)
  (cf-assert-true! label (cf-rejects-error? thunk)))

(def (%layout-for-idx idx)
  (cond
    ((fx= idx 0)
     (compute-c-abi-struct-layout 's0 '((uint64_t a) (uint64_t b)) 1))
    ((fx= idx 1)
     (compute-c-abi-struct-layout 's1 '((uint8_t tag) (uint64_t ptr) (uint32_t len)) 8))
    ((fx= idx 2)
     (compute-c-abi-struct-layout 's2 '((uint64_t a) (uint64_t b) (uint64_t c) (uint8_t d)) 16))
    (else (error "unknown layoutIdx" idx))))

(.def (CompilerGvmCInlineSpec. @ ConformanceFunflowSpec.)
  target-name:          "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety"
  source-path:          "compiler/abi/gvm-c-inline.ss"
  boundary-probe-id:    "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:bounds"
  concurrency-probe-id: "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:p8-storm"
  attack-probe-id:      "compiler-gvm-c-inline-abi-layout-and-code-stmt-safety:attack:bad-align-or-dup"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((idx (cf-jint (cf-jref st "layoutIdx")))
           (al  (cf-jint (cf-jref st "structAlign")))
           (sz  (cf-jint (cf-jref st "structSize")))
           (tp  (cf-jint (cf-jref st "tailPad")))
           (lay (%layout-for-idx idx)))
      (cf-assert-true! "replay-layout-valid" (c-abi-layout-valid? lay))
      (cf-assert-eq! "replay-align" (cdr (assq 'align lay)) al)
      (cf-assert-eq! "replay-sizeof" (cdr (assq 'sizeof lay)) sz)
      (cf-assert-eq! "replay-tail-pad" (cdr (assq 'tail-pad lay)) tp)))

  boundary-check!:
  (lambda ()
    ;; 1. Power-of-two and scalar size/align coverage
    (cf-assert-false! "pow2-zero" (c-abi-power-of-two? 0))
    (cf-assert-false! "pow2-neg" (c-abi-power-of-two? -4))
    (cf-assert-false! "pow2-three" (c-abi-power-of-two? 3))
    (cf-assert-false! "pow2-six" (c-abi-power-of-two? 6))
    (cf-assert-true! "pow2-one" (c-abi-power-of-two? 1))
    (cf-assert-true! "pow2-eight" (c-abi-power-of-two? 8))
    (cf-assert-true! "pow2-sixteen" (c-abi-power-of-two? 16))
    (cf-assert-eq! "sz-u8" (car (c-abi-scalar-size-align 'uint8_t)) 1)
    (cf-assert-eq! "sz-u16" (car (c-abi-scalar-size-align 'uint16_t)) 2)
    (cf-assert-eq! "sz-f32" (car (c-abi-scalar-size-align 'float)) 4)
    (cf-assert-eq! "sz-f64" (car (c-abi-scalar-size-align 'double)) 8)
    (cf-assert-rejects! "sz-bad-type" (lambda () (c-abi-scalar-size-align 'int128_t)))

    ;; 2. Struct layout padding, arrays, and C-AST node rendering
    (let* ((lay-arr (compute-c-abi-struct-layout
                      'vec_hdr '((uint8_t kind) (uint32_t lanes 4) (uint8_t tail)) 8))
           (nodes   (c-abi-layout->c-nodes lay-arr))
           (rendered (c-tree->string (c-translation-unit nodes))))
      (cf-assert-true! "arr-layout-valid" (c-abi-layout-valid? lay-arr))
      (cf-assert-eq! "arr-sizeof" (cdr (assq 'sizeof lay-arr)) 24)
      (cf-assert-eq! "arr-align" (cdr (assq 'align lay-arr)) 8)
      (cf-assert-eq! "arr-tail-pad" (cdr (assq 'tail-pad lay-arr)) 3)
      (cf-assert-eq! "nodes-count" (length nodes) 2)
      (cf-assert-true! "rendered-nonempty" (fx> (string-length rendered) 20)))

    (let* ((lay0  (%layout-for-idx 0))
           (nodes (c-abi-layout->c-nodes lay0)))
      (cf-assert-eq! "lay0-nodes" (length nodes) 2))

    ;; 3. Fail-closed rejections on malformed layouts
    (cf-assert-rejects! "bad-struct-name"
      (lambda () (compute-c-abi-struct-layout "not_sym" '((uint32_t x)) 1)))
    (cf-assert-rejects! "bad-min-align-zero"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t x)) 0)))
    (cf-assert-rejects! "bad-min-align-three"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t x)) 3)))
    (cf-assert-rejects! "empty-fields"
      (lambda () (compute-c-abi-struct-layout 's '() 1)))
    (cf-assert-rejects! "malformed-field-spec"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t)) 1)))
    (cf-assert-rejects! "non-symbol-field"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t "x")) 1)))
    (cf-assert-rejects! "dup-field-name"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t x) (uint64_t x)) 1)))
    (cf-assert-rejects! "reserved-pad-tail"
      (lambda () (compute-c-abi-struct-layout 's '((uint8_t _pad_tail)) 1)))
    (cf-assert-rejects! "zero-array-cnt"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t x 0)) 1)))
    (cf-assert-rejects! "neg-array-cnt"
      (lambda () (compute-c-abi-struct-layout 's '((uint32_t x -2)) 1)))
    (cf-assert-false! "invalid-layout-pred"
      (c-abi-layout-valid? '((struct-name . s) (sizeof . 10) (align . 8) (tail-pad . 2) (fields . ()))))
    (cf-assert-rejects! "nodes-reject-invalid"
      (lambda () (c-abi-layout->c-nodes '((struct-name . s) (sizeof . 10) (align . 8) (tail-pad . 2) (fields . ())))))

    ;; 4. GVM ABI tag predicates and ##c-code statement synthesis across all tags
    (let ((all-args '(fixnum i32 u32 i64 u64 bool f64 u8vector u8vector-ro
                      u16vector u32vector s32vector u64vector f32vector
                      f32vector-ro f64vector scmobj)))
      (for-each (lambda (t) (cf-assert-true! "arg-tag-ok" (gvm-abi-arg-tag-valid? t))) all-args)
      (cf-assert-false! "arg-tag-bad" (gvm-abi-arg-tag-valid? 'raw-ptr))
      (for-each (lambda (rt)
                  (cf-assert-true! "ret-tag-ok" (gvm-abi-ret-tag-valid? rt))
                  (let ((stmt (build-gvm-c-code-stmt 'kont_kern all-args rt)))
                    (cf-assert-true! "stmt-nonempty" (and (string? stmt) (fx> (string-length stmt) 10)))))
                '(fixnum bool void scmobj))
      (cf-assert-false! "ret-tag-bad" (gvm-abi-ret-tag-valid? 'f64))
      (cf-assert-rejects! "stmt-bad-callee"
        (lambda () (build-gvm-c-code-stmt "kont_kern" '(fixnum) 'void)))
      (cf-assert-rejects! "stmt-bad-arg-tag"
        (lambda () (build-gvm-c-code-stmt 'kont_kern '(bogus) 'void)))
      (cf-assert-rejects! "stmt-bad-ret-tag"
        (lambda () (build-gvm-c-code-stmt 'kont_kern '(fixnum) 'bogus)))
      (cf-assert-rejects! "stmt-too-many-args"
        (lambda () (build-gvm-c-code-stmt 'kont_kern (make-list 65 'fixnum) 'void)))))

  worker-step!:
  (lambda (_ctx tid iter)
    (let* ((idx (fxmodulo (fx+ tid iter) 3))
           (lay (%layout-for-idx idx))
           (stmt (build-gvm-c-code-stmt 'kont_inline '(fixnum u8vector f32vector-ro bool) 'fixnum)))
      (cf-assert-true! "w-layout-valid" (c-abi-layout-valid? lay))
      (cf-assert-eq! "w-nodes" (length (c-abi-layout->c-nodes lay)) 2)
      (cf-assert-true! "w-stmt-ok" (fx> (string-length stmt) 10))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((ma (cf-jint (cf-jref final-st "minAlign")))
          (ac (cf-jint (cf-jref final-st "argCount"))))
      (cf-assert-false! "attack-bad-pow2" (c-abi-power-of-two? ma))
      (cf-assert-rejects! "attack-bad-align-reject"
        (lambda () (compute-c-abi-struct-layout 'bad '((uint32_t x)) ma)))
      (cf-assert-rejects! "attack-dup-field-reject"
        (lambda () (compute-c-abi-struct-layout 'bad '((uint32_t x) (uint32_t x)) 1)))
      (cf-assert-rejects! "attack-too-many-args-reject"
        (lambda () (build-gvm-c-code-stmt 'bad (make-list ac 'fixnum) 'void))))))

(def (main . args)
  (conformance-funflow-main! CompilerGvmCInlineSpec. args))
