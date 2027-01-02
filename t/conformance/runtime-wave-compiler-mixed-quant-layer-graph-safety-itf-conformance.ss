;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/wave-compiler/mixed-quant-layer-graph.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/mixed-quant-layer-graph)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(.def (RuntimeWaveCompilerMixedQuantLayerGraphSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-wave-compiler-mixed-quant-layer-graph-safety"
  source-path:          "runtime/wave-compiler/mixed-quant-layer-graph.ss"
  boundary-probe-id:    "runtime-wave-compiler-mixed-quant-layer-graph-safety:bounds"
  concurrency-probe-id: "runtime-wave-compiler-mixed-quant-layer-graph-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"  (mixed-quant-layer-graph-sealed?))
    (cf-assert-true! "coord"   (object? MixedQuantLayerGraphCoordinator.))
    (cf-assert-eq!   "sb-256"  (.@ MixedQuantLayerGraphCoordinator. q6k-superblock-align) 256)
    (cf-assert-eq!   "tr-8"    (.@ MixedQuantLayerGraphCoordinator. tile-row-align) 8)

    ;; 2. Pure admissibility boundaries
    (cf-assert-true!  "adm-ok"  (mixed-quant-q6k-plan-admissible? 1 16 256 8 1))
    (cf-assert-true!  "adm-ok2" (mixed-quant-q6k-plan-admissible? 4 64 512 16 2))
    (cf-assert-false! "adm-b0"  (mixed-quant-q6k-plan-admissible? 0 16 256 8 1))
    (cf-assert-false! "adm-r0"  (mixed-quant-q6k-plan-admissible? 1 0 256 8 1))
    (cf-assert-false! "adm-c0"  (mixed-quant-q6k-plan-admissible? 1 16 0 8 1))
    (cf-assert-false! "adm-cna" (mixed-quant-q6k-plan-admissible? 1 16 255 8 1))
    (cf-assert-false! "adm-t7"  (mixed-quant-q6k-plan-admissible? 1 16 256 7 1))
    (cf-assert-false! "adm-t10" (mixed-quant-q6k-plan-admissible? 1 16 256 10 1))
    (cf-assert-false! "adm-w0"  (mixed-quant-q6k-plan-admissible? 1 16 256 8 0))

    ;; 3. Compile Q6_K GEMM plan & fail-closed dimension checks
    (let* ((caps (active-substrate-caps))
           (p1   (compile-q6k-gemm-plan/caps caps 1 32 256 #f 0))
           (p2   (compile-q6k-gemm-plan 2 64 512 #t 1)))
      (cf-assert-true! "p1-ok"   (q6k-gemm-plan? p1))
      (cf-assert-eq!   "p1-b"    (q6k-gemm-plan-batch p1) 1)
      (cf-assert-eq!   "p1-r"    (q6k-gemm-plan-rows p1) 32)
      (cf-assert-eq!   "p1-c"    (q6k-gemm-plan-cols p1) 256)
      (cf-assert-false! "p1-res" (q6k-gemm-plan-has-residual? p1))
      (cf-assert-true! "p1-adm"  (mixed-quant-q6k-plan-admissible?
                                   (q6k-gemm-plan-batch p1) (q6k-gemm-plan-rows p1)
                                   (q6k-gemm-plan-cols p1) (q6k-gemm-plan-tile-rows p1)
                                   (q6k-gemm-plan-workers p1)))
      (cf-assert-true! "p2-res"  (q6k-gemm-plan-has-residual? p2))
      (cf-assert-eq!   "p2-w1"   (q6k-gemm-plan-workers p2) 1)
      (%assert-throws! "bad-b0"  (lambda () (compile-q6k-gemm-plan 0 32 256)))
      (%assert-throws! "bad-r0"  (lambda () (compile-q6k-gemm-plan 1 0 256)))
      (%assert-throws! "bad-c25" (lambda () (compile-q6k-gemm-plan 1 32 255)))
      ;; Fail-closed buffer-length guard on execute
      (let ((pool (create-worker-slab-pool 1))
            (short-x (make-f32vector 4 0.0))
            (ok-x    (make-f32vector 256 0.0))
            (w-u8    (make-u8vector 16 0))
            (short-o (make-f32vector 4 0.0))
            (ok-o    (make-f32vector 32 0.0)))
        (%assert-throws! "exec-short-x"
          (lambda () (execute-q6k-gemm-plan-fanout! p1 short-x w-u8 ok-o pool)))
        (%assert-throws! "exec-short-o"
          (lambda () (execute-q6k-gemm-plan-fanout! p1 ok-x w-u8 short-o pool)))
        (%assert-throws! "exec-short-r"
          (lambda () (execute-q6k-gemm-plan-with-residual-fanout! p1 ok-x w-u8 short-o ok-o pool))))
      ;; Real tail-row execution (`M = 10` not divisible by `tile-rows = 8`) exercises `fxmin M (fx+ rlo trows)`
      (let* ((p-tail (compile-q6k-gemm-plan/caps caps 1 10 256 #t 1))
             (pool2  (create-worker-slab-pool 1))
             (x-t    (make-f32vector 256 0.0))
             (w-t    (make-u8vector (fx* 10 210) 0))
             (res-t  (make-f32vector 10 1.5))
             (out-t  (make-f32vector 10 0.0))
             (nt1    (execute-q6k-gemm-plan-fanout! p-tail x-t w-t out-t pool2))
             (nt2    (execute-q6k-gemm-plan-with-residual-fanout! p-tail x-t w-t res-t out-t pool2)))
        (cf-assert-true! "tail-nt1" (fx>= nt1 2))
        (cf-assert-true! "tail-nt2" (fx>= nt2 2))
        (cf-assert-true! "tail-res" (= (f32vector-ref out-t 9) 1.5))))

    ;; 4. Unified mixed-quant FFN block plan (Stage 1 Q4_K_M GLU -> Stage 2 Q6_K Down+Res)
    (%assert-throws! "fp-bad-act" (lambda () (compile-mixed-quant-ffn-block-plan 'silu 1 256 256 1)))
    (let ((fp (compile-mixed-quant-ffn-block-plan 'swiglu 1 256 256 1)))
      (cf-assert-true! "fp-ok"   (mixed-quant-ffn-block-plan? fp))
      (cf-assert-eq!   "fp-act"  (mixed-quant-ffn-block-plan-act-symbol fp) 'swiglu)
      (cf-assert-eq!   "fp-b"    (mixed-quant-ffn-block-plan-batch fp) 1)
      (cf-assert-eq!   "fp-h"    (mixed-quant-ffn-block-plan-hidden-dim fp) 256)
      (cf-assert-eq!   "fp-f"    (mixed-quant-ffn-block-plan-ffn-dim fp) 256)
      (cf-assert-true! "fp-s2"   (q6k-gemm-plan-has-residual? (mixed-quant-ffn-block-plan-stage2 fp)))
      (cf-assert-true! "fp-save" (> (mixed-quant-ffn-block-plan-total-saved-bytes fp) 0))))

  worker-step!:
  (lambda (_ctx wid _iter)
    (cf-assert-true! "p8-seal" (mixed-quant-layer-graph-sealed?))
    (let ((p (compile-q6k-gemm-plan 1 (fx* (fx+ wid 1) 16) 256 #f 1)))
      (cf-assert-true! "p8-adm" (mixed-quant-q6k-plan-admissible?
                                  (q6k-gemm-plan-batch p) (q6k-gemm-plan-rows p)
                                  (q6k-gemm-plan-cols p) (q6k-gemm-plan-tile-rows p)
                                  (q6k-gemm-plan-workers p)))))

  check-state!:
  (lambda (st tag)
    (let ((plans  (cf-st-get st "compiledPlans" -1))
          (km     (cf-st-get st "kMod256" 1))
          (tm     (cf-st-get st "tileMod8" 1))
          (w      (cf-st-get st "workers" 0))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":plans")  (and (fixnum? plans) (fx>= plans 0) (fx<= plans 5)))
      (cf-assert-eq!    (string-append tag ":k256")   km 0)
      (cf-assert-eq!    (string-append tag ":t8")     tm 0)
      (cf-assert-true!  (string-append tag ":w")      (and (fixnum? w) (fx>= w 1) (fx<= w 4)))
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe))))

(def (main . args)
  (conformance-funflow-main! RuntimeWaveCompilerMixedQuantLayerGraphSafetySpec. args))
