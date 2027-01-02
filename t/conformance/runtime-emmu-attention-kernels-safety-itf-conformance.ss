;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/emmu-attention-kernels.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .@ object?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels)

(include "conformance-funflow-runner.ss")

(def (%approx? (a : :flonum) (b : :flonum) (tol : :flonum))
  (fl<= (flabs (fl- a b)) tol))

(.def (RuntimeEmmuAttentionKernelsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-attention-kernels-safety"
  source-path:          "runtime/emmu-kv/emmu-attention-kernels.ss"
  boundary-probe-id:    "runtime-emmu-attention-kernels-safety:bounds"
  concurrency-probe-id: "runtime-emmu-attention-kernels-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Eager POO sealing & contract slots
    (cf-assert-true! "sealed"     (emmu-attention-kernels-sealed?))
    (cf-assert-true! "facade"     (object? EmmuAttentionKernelsContract.))
    (cf-assert-eq!   "lut-32"     (.@ EmmuAttentionKernelsContract. f16-exp-lut-len) 32)
    (cf-assert-eq!   "ffn-2"      (.@ EmmuAttentionKernelsContract. ffn-slot-count) 2)
    (cf-assert-eq!   "seq-4"      (.@ EmmuAttentionKernelsContract. seqlock-stride) 4)
    (cf-assert-true! "zero-ffi"   (.@ EmmuAttentionKernelsContract. zero-ffi?))

    ;; 2. O(1) FP16 LUT exact IEEE-754 decode + tier byte thresholds
    (cf-assert-true! "f16-0"      (fl= (emmu-f16->f32 #x0000) 0.0))
    (cf-assert-true! "f16-neg0"   (fl= (emmu-f16->f32 #x8000) 0.0))
    (cf-assert-true! "f16-sub"    (%approx? (emmu-f16->f32 #x0001) (expt 2.0 -24) 1e-12))
    (cf-assert-true! "f16-1"      (fl= (emmu-f16->f32 #x3C00) 1.0))
    (cf-assert-true! "f16-neg1"   (fl= (emmu-f16->f32 #xBC00) -1.0))
    (cf-assert-true! "f16-1.5"    (fl= (emmu-f16->f32 #x3E00) 1.5))
    (cf-assert-true! "f16-2"      (fl= (emmu-f16->f32 #x4000) 2.0))
    (cf-assert-true! "f16-inf"    (fl= (emmu-f16->f32 #x7C00) +inf.0))
    (cf-assert-true! "f16-ninf"   (fl= (emmu-f16->f32 #xFC00) -inf.0))
    (cf-assert-true! "f16-nan"    (flnan? (emmu-f16->f32 #x7E00)))
    (cf-assert-eq!   "tier-0"     (emmu-tier-required-bytes 0) 0)
    (cf-assert-eq!   "tier-1"     (emmu-tier-required-bytes 1) 0)
    (cf-assert-eq!   "tier-2"     (emmu-tier-required-bytes 2) 9216)
    (cf-assert-eq!   "tier-3"     (emmu-tier-required-bytes 3) 17408)
    (cf-assert-eq!   "tier-4"     (emmu-tier-required-bytes 4) 32768)
    (cf-assert-eq!   "tier-5"     (emmu-tier-required-bytes 5) 0)

    ;; 3. INT8 & Q4 quantization parity + GDN state quantizer
    (let* ((src (f32vector 1.0 -0.5 0.25 -1.0 0.0 0.0 0.0 0.0))
           (q8  (make-u8vector 8 0))
           (s8  (make-f32vector 2 0.0))
           (q4  (make-u8vector 4 0))
           (s4  (make-f32vector 2 0.0)))
      (cf-assert-eq!   "q8-rc"   (emmu-int8-quantize-slab! src 2 4 q8 s8) 1)
      (cf-assert-true! "q8-s0"   (%approx? (f32vector-ref s8 0) (/ 1.0 127.0) 1e-6))
      (cf-assert-true! "q8-s1"   (fl= (f32vector-ref s8 1) 0.0))
      (cf-assert-eq!   "q4-rc"   (emmu-q4-quantize-slab! src 2 4 q4 s4) 1)
      (cf-assert-true! "q4-s0"   (%approx? (f32vector-ref s4 0) (/ 1.0 7.0) 1e-6))
      (cf-assert-eq!   "gdn-q8"  (emmu-gdn-q8-quantize-state! src 1 2 4 q8 s8) 1))

    ;; 4. Super32 attention kept-only + NaN-pruned isolation + fail-closed bounds
    (let* ((q    (f32vector 1.0 0.0))
           (k    (f32vector 1.0 0.0 +nan.0 +nan.0))
           (v    (f32vector 3.5 7.5 +nan.0 +nan.0))
           (kept (u32vector 0))
           (out  (make-f32vector 2 0.0)))
      (cf-assert-eq!   "s32-ok"     (emmu-super32-attn-range! q k v 1 1 0 1 2 1 2 kept 1 1.0 out) 1)
      (cf-assert-true! "s32-v0"     (%approx? (f32vector-ref out 0) 3.5 1e-5))
      (cf-assert-true! "s32-v1"     (%approx? (f32vector-ref out 1) 7.5 1e-5))
      (cf-assert-eq!   "s32-negk"   (emmu-super32-attn-range! q k v 1 1 0 1 2 1 2 kept -1 1.0 out) 0)
      (cf-assert-eq!   "s32-oob"    (emmu-super32-attn-range! q k v 1 1 0 1 2 1 2 (u32vector 2) 1 1.0 out) 0)
      (cf-assert-eq!   "s32-badh"   (emmu-super32-attn-range! q k v 1 1 1 0 2 1 2 kept 1 1.0 out) 0)
      ;; Batched attention domain & visibility isolation
      (let ((vis (u8vector 1 0))
            (rdom-ok (u32vector 7))
            (rdom-bad (u32vector 9))
            (kept2 (u32vector 0 1)))
        (cf-assert-eq!   "bat-ok"   (emmu-super32-batched-attn-range! q k v 1 1 1 0 1 2 1 2 7 rdom-ok kept2 2 vis 1.0 out) 1)
        (cf-assert-true! "bat-fin"  (%approx? (f32vector-ref out 0) 3.5 1e-5))
        (cf-assert-eq!   "bat-wdom" (emmu-super32-batched-attn-range! q k v 1 1 1 0 1 2 1 2 0 rdom-ok kept2 2 vis 1.0 out) 0)
        (cf-assert-eq!   "bat-mis"  (emmu-super32-batched-attn-range! q k v 1 1 1 0 1 2 1 2 7 rdom-bad kept2 2 vis 1.0 out) 0)))

    ;; 5. In-place Q8<->Q4 tier migration + anchor immunity + seqlock stride 4 + mixed attention
    (let* ((nb 3) (bt 1) (hd 4)
           (src (f32vector 1.0 -0.5 0.25 0.5  0.8 -0.4 0.2 -0.8  0.3 0.6 -0.3 0.9))
           (k8 (make-u8vector 12 0)) (k8s (make-f32vector 3 0.0))
           (v8 (make-u8vector 12 0)) (v8s (make-f32vector 3 0.0))
           (k4 (make-u8vector 6 0))  (k4s (make-f32vector 3 0.0))
           (v4 (make-u8vector 6 0))  (v4s (make-f32vector 3 0.0))
           (bdom (u32vector 5 5 5))
           (bseq (u32vector 0 0 0))
           (btier (u8vector 0 0 0))
           (rdom (u32vector 5))
           (q (f32vector 1.0 0.0 0.0 0.0  0.0 1.0 0.0 0.0))
           (out (make-f32vector 8 0.0))
           (stats3 (make-u32vector 3 0))
           (cfg (u32vector 1 2 1 0 1 3 1 4 5 1 1)))
      (emmu-int8-quantize-slab! src 3 4 k8 k8s)
      (emmu-int8-quantize-slab! src 3 4 v8 v8s)
      ;; Fail-closed rejections: zero domain, sink anchor (blk 0), local anchor (blk 2), wrong domain, dirty seqlock, bad tier
      (cf-assert-eq! "mig-zdom"   (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 1 1 nb bt hd 0 1 1 1) 0)
      (cf-assert-eq! "mig-sink"   (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 0 1 nb bt hd 5 1 1 1) 0)
      (cf-assert-eq! "mig-local"  (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 2 1 nb bt hd 5 1 1 1) 0)
      (cf-assert-eq! "mig-xdom"   (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 1 1 nb bt hd 9 1 1 1) 0)
      (cf-assert-eq! "mig-tier2"  (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 1 1 nb bt hd 5 1 1 2) 0)
      (u32vector-set! bseq 1 1)
      (cf-assert-eq! "mig-dirty"  (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 1 1 nb bt hd 5 1 1 1) 0)
      (u32vector-set! bseq 1 0)
      ;; Valid middle-block offload Q8->Q4 & promote Q4->Q8
      (cf-assert-eq! "mig-off"    (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 1 1 nb bt hd 5 1 1 1) 1)
      (cf-assert-eq! "mig-t1"     (u8vector-ref btier 1) 1)
      (cf-assert-eq! "mig-seq4"   (u32vector-ref bseq 1) 4)
      ;; Mixed KV & head-role QP succeed on valid tier layout and fail closed on bad cfg/anchor tier
      (cf-assert-eq! "attn3-ok"   (emmu-attn3-head-role-qp! q #f #f bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdom cfg 0.0 1 out stats3) 1)
      (cf-assert-eq! "attn3-rh"   (u32vector-ref stats3 0) 1)
      (cf-assert-eq! "attn3-lh"   (u32vector-ref stats3 1) 1)
      (cf-assert-eq! "attn3-ev"   (u32vector-ref stats3 2) 6)
      (cf-assert-eq! "attn3-shrt" (emmu-attn3-head-role-qp! q #f #f bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdom (u32vector 1 2) 0.0 1 out stats3) 0)
      ;; Anchor tier tamper -> fail closed 0!
      (u8vector-set! btier 0 1)
      (cf-assert-eq! "attn3-anc"  (emmu-attn3-head-role-qp! q #f #f bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdom cfg 0.0 1 out stats3) 0)
      (u8vector-set! btier 0 0)
      (cf-assert-eq! "mig-prom"   (emmu-migrate-block-tier! bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s 0 1 1 nb bt hd 5 1 1 0) 1)
      (cf-assert-eq! "mig-t0"     (u8vector-ref btier 1) 0)
      (cf-assert-eq! "mig-seq8"   (u32vector-ref bseq 1) 8))

    ;; 6. Direct-box 2-slot Async FFN FSM (SiLU + GeGLU + fail-closed domain/slot)
    (let* ((wg (f32vector 1.0 0.0  0.0 1.0))
           (wu (f32vector 2.0 0.0  0.0 3.0))
           (x  (f32vector 1.0 2.0))
           (y  (make-f32vector 2 0.0)))
      (cf-assert-eq!   "ffn-av"    (emmu-ffn-is-available) 1)
      (cf-assert-eq!   "ffn-bad0"  (emmu-ffn-init-pool! 0 2 2 wg wu) 0)
      (cf-assert-eq!   "ffn-init"  (emmu-ffn-init-pool! 2 2 2 wg wu) 1)
      (cf-assert-eq!   "ffn-s0"    (emmu-ffn-submit-async! 0 x 1 2 2 0 11 11) 1)
      (cf-assert-eq!   "ffn-busy"  (emmu-ffn-submit-async! 0 x 1 2 2 0 11 11) 0)
      (cf-assert-eq!   "ffn-xdom"  (emmu-ffn-submit-async! 1 x 1 2 2 1 11 12) 0)
      (cf-assert-eq!   "ffn-act2"  (emmu-ffn-submit-async! 1 x 1 2 2 2 11 11) 0)
      (cf-assert-eq!   "ffn-s1"    (emmu-ffn-submit-async! 1 x 1 2 2 1 11 11) 1)
      (cf-assert-eq!   "ffn-awbad" (emmu-ffn-await! 0 y 1 2 99) 0)
      (cf-assert-eq!   "ffn-aw0"   (emmu-ffn-await! 0 y 1 2 11) 1)
      (cf-assert-true! "ffn-silu"  (fl> (f32vector-ref y 0) 1.0))
      (cf-assert-eq!   "ffn-aw0d"  (emmu-ffn-await! 0 y 1 2 11) 0)
      (cf-assert-eq!   "ffn-aw1"   (emmu-ffn-await! 1 y 1 2 11) 1)
      (cf-assert-true! "ffn-geglu" (fl> (f32vector-ref y 1) 5.0))))

  worker-step!:
  (lambda (_ctx wid iter)
    (cf-assert-true! "p8-sealed" (emmu-attention-kernels-sealed?))
    (cf-assert-true! "p8-f16"    (fl= (emmu-f16->f32 #x3C00) 1.0))
    (cf-assert-eq!   "p8-tier"   (emmu-tier-required-bytes (fx+ 2 (fxmodulo (fx+ wid iter) 3)))
                                 (case (fx+ 2 (fxmodulo (fx+ wid iter) 3)) ((2) 9216) ((3) 17408) (else 32768))))

  check-state!:
  (lambda (st tag)
    (let ((lut   (cf-state-int  st "f16LutLen"))
          (slots (cf-state-int  st "ffnSlots"))
          (seq   (cf-state-int  st "seqlockEpoch"))
          (anc?  (cf-state-bool st "anchorOffloadObserved"))
          (dom?  (cf-state-bool st "domainLeakObserved"))
          (seal? (cf-state-bool st "contractSealed"))
          (uns?  (cf-state-bool st "unsafeObserved")))
      (cf-assert-eq!    (string-append tag ":lut") lut 32)
      (cf-assert-eq!    (string-append tag ":slots") slots 2)
      (cf-assert-true!  (string-append tag ":seq") (and (fx>= seq 0) (fx= (fxand seq 3) 0)))
      (cf-assert-false! (string-append tag ":no-anc") anc?)
      (cf-assert-false! (string-append tag ":no-dom") dom?)
      (cf-assert-true!  (string-append tag ":sealed") (and seal? (emmu-attention-kernels-sealed?)))
      (cf-assert-false! (string-append tag ":no-unsafe") uns?))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuAttentionKernelsSafetySpec. args))
