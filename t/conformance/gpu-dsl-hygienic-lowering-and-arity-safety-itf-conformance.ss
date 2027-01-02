;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `compiler/abi/gpu-dsl.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/gpu-dsl)

(include "conformance-funflow-runner.ss")

(def (%unit-code->kind code)
  (case code
    ((0) 'portable)
    ((1) 'msl)
    ((2) 'cuda)
    (else 'invalid-unit-kind)))

(def (%build-live-msl-unit)
  (gpu-dsl-unit msl #f
    (include <metal_stdlib>)
    (using metal)
    (inline-fn float helper_add ((float a) (float b))
      (return (fadd-rn a b)))
    (kernel add_kernel (((device const float*) x)
                        ((device float*) y)
                        (uint n))
      (tg-array float smem 16)
      (const-decl uint tid (call helper_add x y))
      (when (< tid n)
        (set! (ref smem tid) (fma (f 1.0) (ref x tid) (f 0.0)))
        (tg-barrier)
        (dev-barrier)
        (set! (ref y tid) (ref smem tid)))
      (return))))

(def (%build-live-cuda-unit)
  (gpu-dsl-unit cuda #t
    (include "<cuda_runtime.h>")
    (kernel scale_kernel (((const float*) x)
                          ((float*) y)
                          (uint n))
      (decl float acc (f 0.0))
      (decl uint mask (u 1))
      (<<= mask (u 2))
      (unroll-for i 4
        (+= acc (fmul-rn (ref x i) (f 2.0))))
      (if (< (u 0) n)
        ((set! (ref y (u 0)) acc))
        ((return))))))

(.def (GpuDslHygienicLoweringSpec. @ ConformanceFunflowSpec.)
  target-name:          "gpu-dsl-hygienic-lowering-and-arity-safety"
  source-path:          "compiler/abi/gpu-dsl.ss"
  boundary-probe-id:    "gpu-dsl-hygienic-lowering-and-arity-safety:unit-kind-expr-stmt-barrier-arity-and-macro-bounds"
  concurrency-probe-id: "gpu-dsl-hygienic-lowering-and-arity-safety:concurrent-8thread-gpu-dsl-validate-and-lower-storm"
  attack-probe-id:      "gpu-dsl-hygienic-lowering-and-arity-safety:attack:bad-unit-kind-extra-barrier-arg-or-zero-dim-bypass"
  worker-threads:       8
  worker-iters:         8

  replay-state!:
  (lambda (st)
    (let* ((uk   (cf-jint (cf-jref st "unitKindCode")))
           (bargs (cf-jint (cf-jref st "barrierArgs")))
           (bar  (cf-jint (cf-jref st "binaryArity")))
           (dv   (cf-jint (cf-jref st "dimVal")))
           (hdr? (cf-jbool (cf-jref st "hdrNonEmpty")))
           (kind (%unit-code->kind uk))
           (bop  (cons '+ (let lp ((i 0) (acc '()))
                            (if (fx>= i bar) acc (lp (fx+ i 1) (cons 'x acc)))))))
      (cf-assert-true! "replay-unit-kind-ok" (gpu-dsl-unit-kind? kind))
      (cf-assert-eq! "replay-barrier-zero-args" bargs 0)
      (cf-assert-true! "replay-hdr-ok" hdr?)
      (cf-assert-true! "replay-expr-ok" (gpu-dsl-expr-form-valid? bop))
      (cf-assert-true! "replay-unit-ok"
        (gpu-dsl-unit-form-valid? kind
          (list '(include <metal_stdlib>)
                (list 'tg-array 'float 'smem dv)
                '(tg-barrier)
                '(dev-barrier)
                (list 'set! 'out bop))))))

  boundary-check!:
  (lambda ()
    ;; 1. Live hygienic macro lowering for MSL and CUDA targets
    (let* ((u-msl  (%build-live-msl-unit))
           (u-cuda (%build-live-cuda-unit))
           (e-fma  (gpu-dsl-expr #f (fma a b (f 1.0))))
           (e-vec  (gpu-dsl-expr #t (vec4 x y z w)))
           (s-ret  (gpu-dsl-stmt #f (return (sqrtf x))))
           (ss-two (gpu-dsl-stmts #f (continue) (break))))
      (cf-assert-true! "live-msl-unit-node" (c-node? u-msl))
      (cf-assert-true! "live-cuda-unit-node" (c-node? u-cuda))
      (cf-assert-true! "live-expr-fma-node" (c-node? e-fma))
      (cf-assert-true! "live-expr-vec-node" (c-node? e-vec))
      (cf-assert-true! "live-stmt-ret-node" (c-node? s-ret))
      (cf-assert-eq! "live-stmts-len" (length ss-two) 2))

    ;; 2. Domain predicates
    (cf-assert-true! "unit-portable" (gpu-dsl-unit-kind? 'portable))
    (cf-assert-true! "unit-msl" (gpu-dsl-unit-kind? 'msl))
    (cf-assert-true! "unit-cuda" (gpu-dsl-unit-kind? 'cuda))
    (cf-assert-false! "unit-bad-sym" (gpu-dsl-unit-kind? 'vulkan))
    (cf-assert-false! "unit-bad-type" (gpu-dsl-unit-kind? "msl"))
    (cf-assert-true! "lit-u" (gpu-dsl-lit-kind? 'u))
    (cf-assert-false! "lit-bad" (gpu-dsl-lit-kind? 'double))
    (cf-assert-true! "unary-sqrtf" (gpu-dsl-unary-op? 'sqrtf))
    (cf-assert-false! "unary-bad" (gpu-dsl-unary-op? 'cosf))
    (cf-assert-true! "binary-fadd" (gpu-dsl-binary-op? 'fadd-rn))
    (cf-assert-false! "binary-bad" (gpu-dsl-binary-op? 'powf))
    (cf-assert-true! "barrier-tg" (gpu-dsl-barrier-scope? 'threadgroup))
    (cf-assert-true! "barrier-dev" (gpu-dsl-barrier-scope? 'device))
    (cf-assert-false! "barrier-bad" (gpu-dsl-barrier-scope? 'warp))

    ;; 3. Expression validator positive and negative arity checks
    (cf-assert-true! "expr-atom-sym" (gpu-dsl-expr-form-valid? 'tid))
    (cf-assert-true! "expr-atom-int" (gpu-dsl-expr-form-valid? 42))
    (cf-assert-true! "expr-atom-flt" (gpu-dsl-expr-form-valid? 1.5))
    (cf-assert-false! "expr-atom-str-rej" (gpu-dsl-expr-form-valid? "raw-c"))
    (cf-assert-true! "expr-fma-ok" (gpu-dsl-expr-form-valid? '(fma a b c)))
    (cf-assert-false! "expr-fma-arity-rej" (gpu-dsl-expr-form-valid? '(fma a b)))
    (cf-assert-true! "expr-vec4-ok" (gpu-dsl-expr-form-valid? '(vec4 a b c d)))
    (cf-assert-false! "expr-vec4-arity-rej" (gpu-dsl-expr-form-valid? '(vec4 a b c)))
    (cf-assert-true! "expr-ref2-ok" (gpu-dsl-expr-form-valid? '(ref2 a i j)))
    (cf-assert-false! "expr-ref-arity-rej" (gpu-dsl-expr-form-valid? '(ref a)))
    (cf-assert-true! "expr-cast-ok" (gpu-dsl-expr-form-valid? '(cast float x)))
    (cf-assert-true! "expr-call-t-ok" (gpu-dsl-expr-form-valid? '(call-t warp_sum (32) x)))
    (cf-assert-false! "expr-unary-arity-rej" (gpu-dsl-expr-form-valid? '(sqrtf a b)))
    (cf-assert-false! "expr-binary-1arg-rej" (gpu-dsl-expr-form-valid? '(+ a)))
    (cf-assert-false! "expr-unknown-op-rej" (gpu-dsl-expr-form-valid? '(bogus a b)))

    ;; 4. Statement & unit validator fail-closed checks
    (cf-assert-true! "stmt-include-sym-ok" (gpu-dsl-stmt-form-valid? '(include <metal_stdlib>)))
    (cf-assert-true! "stmt-include-str-ok" (gpu-dsl-stmt-form-valid? '(include "\"defs.h\"")))
    (cf-assert-false! "stmt-include-empty-rej" (gpu-dsl-stmt-form-valid? '(include "")))
    (cf-assert-false! "stmt-include-num-rej" (gpu-dsl-stmt-form-valid? '(include 123)))
    (cf-assert-true! "stmt-tg-barrier-ok" (gpu-dsl-stmt-form-valid? '(tg-barrier)))
    (cf-assert-false! "stmt-tg-barrier-extra-rej" (gpu-dsl-stmt-form-valid? '(tg-barrier 1)))
    (cf-assert-false! "stmt-dev-barrier-extra-rej" (gpu-dsl-stmt-form-valid? '(dev-barrier x)))
    (cf-assert-false! "stmt-continue-extra-rej" (gpu-dsl-stmt-form-valid? '(continue 1)))
    (cf-assert-false! "stmt-break-extra-rej" (gpu-dsl-stmt-form-valid? '(break 1)))
    (cf-assert-false! "stmt-const-no-init-rej" (gpu-dsl-stmt-form-valid? '(const-decl float x)))
    (cf-assert-true! "stmt-const-init-ok" (gpu-dsl-stmt-form-valid? '(const-decl float x (f 1.0))))
    (cf-assert-false! "stmt-tg-array-zero-dim-rej" (gpu-dsl-stmt-form-valid? '(tg-array float s 0)))
    (cf-assert-false! "stmt-array-neg-dim-rej" (gpu-dsl-stmt-form-valid? '(array-decl float s -4)))
    (cf-assert-true! "stmt-unroll-for-ok" (gpu-dsl-stmt-form-valid? '(unroll-for i 4 (set! a i))))
    (cf-assert-false! "stmt-unroll-zero-rej" (gpu-dsl-stmt-form-valid? '(unroll-for i 0 (set! a i))))
    (cf-assert-false! "unit-bad-kind-rej" (gpu-dsl-unit-form-valid? 'opencl '((tg-barrier))))
    (cf-assert-false! "unit-bad-stmt-rej" (gpu-dsl-unit-form-valid? 'msl '((tg-barrier 1)))))

  worker-setup:
  (lambda () #t)

  worker-step!:
  (lambda (_ctx _w i)
    (let ((u (if (even? i) (%build-live-msl-unit) (%build-live-cuda-unit))))
      (cf-assert-true! "conc-unit-node" (c-node? u))
      (cf-assert-true! "conc-valid-unit"
        (gpu-dsl-unit-form-valid? (if (even? i) 'msl 'cuda)
          (list '(include <metal_stdlib>)
                (list 'tg-array 'float 'smem (fx+ 1 (fxmodulo i 16)))
                '(tg-barrier))))
      (cf-assert-false! "conc-extra-barrier-rej"
        (gpu-dsl-stmt-form-valid? '(tg-barrier extra)))))

  attack-check!:
  (lambda (final-st _doc)
    (let ((uk    (cf-jint (cf-jref final-st "unitKindCode")))
          (bargs (cf-jint (cf-jref final-st "barrierArgs")))
          (bar   (cf-jint (cf-jref final-st "binaryArity")))
          (dv    (cf-jint (cf-jref final-st "dimVal")))
          (hdr?  (cf-jbool (cf-jref final-st "hdrNonEmpty")))
          (us    (cf-jbool (cf-jref final-st "unsafeObserved"))))
      (when (or us (fx< uk 0) (fx> uk 2) (not (fx= bargs 0)) (fx< bar 2) (fx< dv 1) (not hdr?))
        (cf-assert-false! "attack-bad-unit-kind"
          (gpu-dsl-unit-kind? (%unit-code->kind uk)))
        (cf-assert-false! "attack-extra-barrier-arg"
          (gpu-dsl-stmt-form-valid? '(tg-barrier bogus)))
        (cf-assert-false! "attack-zero-dim"
          (gpu-dsl-stmt-form-valid? (list 'tg-array 'float 'smem dv)))
        (cf-assert-false! "attack-empty-hdr"
          (gpu-dsl-stmt-form-valid? '(include "")))))))

(def (main . args)
  (conformance-funflow-main! GpuDslHygienicLoweringSpec. args))
