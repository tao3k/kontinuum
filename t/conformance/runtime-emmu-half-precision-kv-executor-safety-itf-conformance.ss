;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/half-precision-kv-executor.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/emmu-kv/half-precision-kv-executor)

(include "conformance-funflow-runner.ss")

(def (%assert-throws! label thunk)
  (let ((threw? #f))
    (with-catch (lambda (_e) (set! threw? #t)) thunk)
    (cf-assert-true! label threw?)))

(def (%make-domains batch dom)
  (let ((v (make-u32vector batch dom)))
    v))

(.def (RuntimeEmmuHalfPrecisionKvExecutorSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-half-precision-kv-executor-safety"
  source-path:          "runtime/emmu-kv/half-precision-kv-executor.ss"
  boundary-probe-id:    "runtime-emmu-half-precision-kv-executor-safety:bounds"
  concurrency-probe-id: "runtime-emmu-half-precision-kv-executor-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO contract sealing
    (cf-assert-true! "sealed"  (half-precision-kv-executor-sealed?))
    (cf-assert-true! "facade"  (object? HalfPrecisionKvExecutorContract.))
    (cf-assert-eq!   "c-maxb"  (.@ HalfPrecisionKvExecutorContract. max-batch-size) 64)
    (cf-assert-eq!   "c-maxbl" (.@ HalfPrecisionKvExecutorContract. max-blocks) 1024)
    (cf-assert-eq!   "c-minhd" (.@ HalfPrecisionKvExecutorContract. min-head-dim) 16)
    (cf-assert-eq!   "c-maxhd" (.@ HalfPrecisionKvExecutorContract. max-head-dim) 256)

    ;; 2. Valid plan compilation via active caps + exact geometry & 2x byte conservation
    (let* ((caps (active-substrate-caps))
           (doms (%make-domains 4 7))
           (p1   (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 doms 2 4 0.5 2))
           (p2   (compile-emmu-fp16-kv-2d-plan 4 8 2 16 16 128 7 doms 2 4 0.5 0))
           (pmax (compile-emmu-fp16-kv-2d-plan/caps caps 64 4 2 1024 1 256 1 (%make-domains 64 1) 0 0 0.0 99))
           (pmin (compile-emmu-fp16-kv-2d-plan/caps caps 1 2 1 1 1 16 1 (%make-domains 1 1) 0 0 -1.0 1)))
      (cf-assert-true! "p1-valid"   (emmu-fp16-kv-2d-plan-valid? p1))
      (cf-assert-true! "p2-valid"   (emmu-fp16-kv-2d-plan-valid? p2))
      (cf-assert-true! "pmax-valid" (emmu-fp16-kv-2d-plan-valid? pmax))
      (cf-assert-true! "pmin-valid" (emmu-fp16-kv-2d-plan-valid? pmin))
      (cf-assert-eq!   "p1-batch"   (emmu-fp16-kv-2d-plan-batch-size p1) 4)
      (cf-assert-eq!   "p1-nq"      (emmu-fp16-kv-2d-plan-n-q-heads p1) 8)
      (cf-assert-eq!   "p1-nkv"     (emmu-fp16-kv-2d-plan-n-kv-heads p1) 2)
      (cf-assert-eq!   "p1-npairs"  (emmu-fp16-kv-2d-plan-n-pairs p1) 4)
      (cf-assert-eq!   "p1-nblk"    (emmu-fp16-kv-2d-plan-n-blocks p1) 16)
      (cf-assert-eq!   "p1-bt"      (emmu-fp16-kv-2d-plan-blk-tokens p1) 16)
      (cf-assert-eq!   "p1-hd"      (emmu-fp16-kv-2d-plan-head-dim p1) 128)
      (cf-assert-eq!   "p1-wdom"    (emmu-fp16-kv-2d-plan-wave-domain p1) 7)
      (cf-assert-eq!   "p1-nsink"   (emmu-fp16-kv-2d-plan-n-sink p1) 2)
      (cf-assert-eq!   "p1-nloc"    (emmu-fp16-kv-2d-plan-n-local p1) 4)
      (cf-assert-eq!   "p1-b16"     (emmu-fp16-kv-2d-plan-plane-b-fp16-bytes p1) (* 2 16 16 128 2))
      (cf-assert-eq!   "p1-b32"     (emmu-fp16-kv-2d-plan-plane-b-fp32-bytes p1) (* 2 16 16 128 4))
      (cf-assert-true! "p1-w-cap"   (and (fx>= (emmu-fp16-kv-2d-plan-workers p1) 1)
                                         (fx<= (emmu-fp16-kv-2d-plan-workers p1) 2)))
      (cf-assert-true! "pmax-w-cap" (fx<= (emmu-fp16-kv-2d-plan-workers pmax) 2))

      ;; 3. Fail-closed rejections: batch bounds, short req-domains, wave-domain<=0,
      ;;    odd GQA, non-divisible GQA, block bounds, head-dim bounds/align,
      ;;    negative sink/local, non-finite threshold, cross-tenant mismatch
      (%assert-throws! "rej-b0"     (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 0 8 2 16 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-b65"    (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 65 8 2 16 16 128 7 (%make-domains 65 7) 0 0 0.5 1)))
      (%assert-throws! "rej-short"  (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 (%make-domains 3 7) 0 0 0.5 1)))
      (%assert-throws! "rej-wdom0"  (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 0 (%make-domains 4 0) 0 0 0.5 1)))
      (%assert-throws! "rej-nkv0"   (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 0 16 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-oddgqa" (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 6 2 16 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-gqa1"   (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 2 2 16 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-nondiv" (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 7 2 16 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-blk0"   (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 0 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-blkhi"  (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 1025 16 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-bt0"    (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 0 128 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-hd15"   (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 15 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-hd24"   (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 24 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-hd272"  (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 272 7 doms 0 0 0.5 1)))
      (%assert-throws! "rej-sink"   (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 doms -1 0 0.5 1)))
      (%assert-throws! "rej-loc"    (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 doms 0 -1 0.5 1)))
      (%assert-throws! "rej-nan"    (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 doms 0 0 +nan.0 1)))
      (%assert-throws! "rej-inf"    (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 doms 0 0 +inf.0 1)))
      (let ((bad-doms (u32vector 7 7 9 7)))
        (%assert-throws! "rej-xten" (lambda () (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 16 16 128 7 bad-doms 0 0 0.5 1))))

      ;; 4. Validator rejects non-plan and forged malformed plans
      (cf-assert-false! "val-nonplan" (emmu-fp16-kv-2d-plan-valid? 'not-a-plan))
      (cf-assert-false! "val-badbytes"
        (emmu-fp16-kv-2d-plan-valid?
          (make-emmu-fp16-kv-2d-plan 4 8 2 4 16 16 128 7 0 0 0.5 2 100 100)))))

  worker-step!:
  (lambda (_ctx _wid _iter)
    (let* ((caps (active-substrate-caps))
           (doms (%make-domains 4 11))
           (p    (compile-emmu-fp16-kv-2d-plan/caps caps 4 8 2 8 16 128 11 doms 1 2 0.25 2)))
      (cf-assert-true! "p8-seal"  (half-precision-kv-executor-sealed?))
      (cf-assert-true! "p8-valid" (emmu-fp16-kv-2d-plan-valid? p))))

  check-state!:
  (lambda (st tag)
    (let ((b      (cf-st-get st "batchSize" 0))
          (nq     (cf-st-get st "qHeads" 0))
          (nkv    (cf-st-get st "kvHeads" 0))
          (hd     (cf-st-get st "headDim" 0))
          (w      (cf-st-get st "workers" 0))
          (b16    (cf-st-get st "fp16Bytes" 0))
          (b32    (cf-st-get st "fp32Bytes" 0))
          (xten   (cf-st-get st "crossTenantBypass" #t))
          (sealed (cf-st-get st "contractSealed" #f))
          (unsafe (cf-st-get st "unsafeObserved" #t)))
      (cf-assert-true!  (string-append tag ":b")      (and (fixnum? b) (fx>= b 1) (fx<= b 64)))
      (cf-assert-true!  (string-append tag ":gqa")    (and (fixnum? nkv) (fixnum? nq) (fx> nkv 0) (fx> nq 0) (fx= (fxmodulo nq nkv) 0)
                                                           (let ((g (fxquotient nq nkv)))
                                                             (and (fx>= g 2) (fx= (fxand g 1) 0)))))
      (cf-assert-true!  (string-append tag ":hd")     (and (fixnum? hd) (fx>= hd 16) (fx<= hd 256) (fx= (fxand hd 15) 0)))
      (cf-assert-true!  (string-append tag ":w")      (and (fixnum? w) (fx>= w 1) (fx<= w (fxarithmetic-shift-right nq 1))))
      (cf-assert-eq!    (string-append tag ":bytes")  (* b16 2) b32)
      (cf-assert-false! (string-append tag ":xten")   xten)
      (cf-assert-true!  (string-append tag ":seal")   sealed)
      (cf-assert-false! (string-append tag ":unsafe") unsafe)
      (let ((p (compile-emmu-fp16-kv-2d-plan b nq nkv 4 16 hd 5 (%make-domains b 5) 1 1 0.5 w)))
        (cf-assert-true! (string-append tag ":live-plan") (emmu-fp16-kv-2d-plan-valid? p))))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuHalfPrecisionKvExecutorSafetySpec. args))
