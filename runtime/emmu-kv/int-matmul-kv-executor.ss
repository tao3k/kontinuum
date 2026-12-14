;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme EMMU Plane-B Q8_0 INT8 KV + ARM64 I8MM (SMMLA) 2D Executor
;;; (`runtime/emmu-kv/int-matmul-kv-executor.ss`, ADR-0102).
;;;
;;; Layer Rank 2 (strictly above `runtime/substrate-bridge` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;; Strictly ZERO `:t`/`:Any`, ZERO blocking thread sleeps, ZERO env overrides.

(import
 :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/runtime/substrate-bridge/simd-kernels
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/runtime/emmu-kv/wave-engine
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/spec-orchestrator
        :tao3k/kontinuum/runtime/emmu-kv/logits-sampler 
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(export emmu-int8-i8mm-kv-2d-plan
        make-emmu-int8-i8mm-kv-2d-plan
        emmu-int8-i8mm-kv-2d-plan?
        emmu-int8-i8mm-kv-2d-plan-batch-size
        emmu-int8-i8mm-kv-2d-plan-n-q-heads
        emmu-int8-i8mm-kv-2d-plan-n-kv-heads
        emmu-int8-i8mm-kv-2d-plan-n-pairs
        emmu-int8-i8mm-kv-2d-plan-n-blocks
        emmu-int8-i8mm-kv-2d-plan-blk-tokens
        emmu-int8-i8mm-kv-2d-plan-head-dim
        emmu-int8-i8mm-kv-2d-plan-wave-domain
        emmu-int8-i8mm-kv-2d-plan-n-sink
        emmu-int8-i8mm-kv-2d-plan-n-local
        emmu-int8-i8mm-kv-2d-plan-threshold
        emmu-int8-i8mm-kv-2d-plan-workers
        emmu-int8-i8mm-kv-2d-plan-plane-b-int8-bytes
        emmu-int8-i8mm-kv-2d-plan-plane-b-fp16-bytes
        emmu-int8-i8mm-kv-2d-plan-plane-b-fp32-bytes
        compile-emmu-int8-i8mm-kv-2d-plan/caps
        compile-emmu-int8-i8mm-kv-2d-plan
        quantize-emmu-int8-kv-slab!
        execute-emmu-int8-i8mm-kv-2d-fanout!)

(defstruct emmu-int8-i8mm-kv-2d-plan
  ((batch-size         : :fixnum)
   (n-q-heads          : :fixnum)
   (n-kv-heads         : :fixnum)
   (n-pairs            : :fixnum)
   (n-blocks           : :fixnum)
   (blk-tokens         : :fixnum)
   (head-dim           : :fixnum)
   (wave-domain        : :fixnum)
   (n-sink             : :fixnum)
   (n-local            : :fixnum)
   (threshold          : :flonum)
   (workers            : :fixnum)
   (plane-b-int8-bytes : :integer)
   (plane-b-fp16-bytes : :integer)
   (plane-b-fp32-bytes : :integer))
  final: #t)

(def (compile-emmu-int8-i8mm-kv-2d-plan/caps (caps : substrate-caps)
                                             (batch-size : :fixnum)
                                             (n-q-heads : :fixnum)
                                             (n-kv-heads : :fixnum)
                                             (n-blocks : :fixnum)
                                             (blk-tokens : :fixnum)
                                             (head-dim : :fixnum)
                                             (wave-domain : :fixnum)
                                             (req-domains : :u32vector)
                                             (n-sink : :fixnum)
                                             (n-local : :fixnum)
                                             (threshold : :flonum)
                                             (desired-workers : :fixnum := 0)) => emmu-int8-i8mm-kv-2d-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-int8-i8mm-kv-2d-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= batch-size 1) (fx<= batch-size 64)
               (fx>= (u32vector-length req-domains) batch-size)
               (fx> wave-domain 0)
               (fx> n-kv-heads 0) (fx> n-q-heads 0)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (let ((gqa (fxquotient n-q-heads n-kv-heads)))
                 (and (fx>= gqa 2) (fx= (fxand gqa 1) 0)))
               (fx>= n-blocks 1) (fx<= n-blocks 1024)
               (fx>= blk-tokens 1)
               ;; Exact int32->FP32 ceiling (`hd <= 256 -> 256*127*127 < 2^24`) & 16B SMMLA alignment
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0)
               (fx>= n-sink 0) (fx>= n-local 0))
    (error "compile-emmu-int8-i8mm-kv-2d-plan/caps: invalid INT8-I8MM-KV dims or odd GQA ratio"
           batch-size n-q-heads n-kv-heads n-blocks head-dim wave-domain))
  ;; Fail-closed Weaver tenant equality check
  (let lp ((b 0 :- :fixnum))
    (when (fx< b batch-size)
      (let ((rd (u32vector-ref req-domains b)))
        (unless (fx= rd wave-domain)
          (error "compile-emmu-int8-i8mm-kv-2d-plan/caps: cross-tenant Weaver violation"
                 b rd wave-domain)))
      (lp (fx+ b 1))))
  (let* ((n-pairs (fxarithmetic-shift-right n-q-heads 1))
         (hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers (fxmin n-pairs
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr)))
         (elems   (* n-kv-heads n-blocks blk-tokens head-dim))
         (b8      elems)
         (b16     (* elems 2))
         (b32     (* elems 4)))
    (make-emmu-int8-i8mm-kv-2d-plan
      batch-size n-q-heads n-kv-heads n-pairs n-blocks blk-tokens head-dim
      wave-domain n-sink n-local threshold workers b8 b16 b32)))

(def (compile-emmu-int8-i8mm-kv-2d-plan (batch-size : :fixnum)
                                        (n-q-heads : :fixnum)
                                        (n-kv-heads : :fixnum)
                                        (n-blocks : :fixnum)
                                        (blk-tokens : :fixnum)
                                        (head-dim : :fixnum)
                                        (wave-domain : :fixnum)
                                        (req-domains : :u32vector)
                                        (n-sink : :fixnum)
                                        (n-local : :fixnum)
                                        (threshold : :flonum)
                                        (desired-workers : :fixnum := 0)) => emmu-int8-i8mm-kv-2d-plan
  (compile-emmu-int8-i8mm-kv-2d-plan/caps (active-substrate-caps)
                                          batch-size n-q-heads n-kv-heads n-blocks
                                          blk-tokens head-dim wave-domain req-domains
                                          n-sink n-local threshold desired-workers))

(def (quantize-emmu-int8-kv-slab! (src-f32 : :f32vector)
                                  (n-vecs : :fixnum)
                                  (head-dim : :fixnum)
                                  (dst-u8 : :u8vector)
                                  (dst-scales : :f32vector)) => :boolean
  (let ((ok (emmu-int8-quantize-slab! src-f32 n-vecs head-dim dst-u8 dst-scales)))
    (unless (fx= ok 1)
      (error "quantize-emmu-int8-kv-slab!: C Q8_0 quantization rejected (non-finite or bad head_dim)"
             n-vecs head-dim))
    #t))

(def (execute-emmu-int8-i8mm-kv-2d-fanout! (plan : emmu-int8-i8mm-kv-2d-plan)
                                        (q-batch-f32 : :f32vector)
                                        (k-min-u16 : :u16vector)
                                        (k-max-u16 : :u16vector)
                                        (blk-dom-u32 : :u32vector)
                                        (blk-seq-u32 : :u32vector)
                                        (k-slab-u8 : :u8vector)
                                        (k-scales-f32 : :f32vector)
                                        (v-slab-u8 : :u8vector)
                                        (v-scales-f32 : :f32vector)
                                        (req-domains : :u32vector)
                                        (out-batch-f32 : :f32vector)
                                        (kept-out-u32 : :u32vector)
                                        (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-int8-i8mm-kv-2d-plan)
    (let* ((B       p.batch-size)
           (nq      p.n-q-heads)
           (nkv     p.n-kv-heads)
           (npairs  p.n-pairs)
           (nb      p.n-blocks)
           (bt      p.blk-tokens)
           (hd      p.head-dim)
           (wdom    p.wave-domain)
           (nsink   p.n-sink)
           (nloc    p.n-local)
           (thresh  p.threshold)
           (inv-sd  (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (workers p.workers)
           (per     (fxquotient (fx+ npairs (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ npairs (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (emmu-s32-int8-kv-2d-range!
                    q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32
                    k-slab-u8 k-scales-f32 v-slab-u8 v-scales-f32
                    B nq nkv 0 npairs nb bt hd wdom
                    req-domains nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
          (unless (fx= ok 1)
            (error "execute-emmu-int8-i8mm-kv-2d-fanout!: C INT8-I8MM-KV 2D failed" B nq nb wdom))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin npairs (fx+ lo per)))
                     (ok (emmu-s32-int8-kv-2d-range!
                           q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32
                           k-slab-u8 k-scales-f32 v-slab-u8 v-scales-f32
                           B nq nkv lo hi nb bt hd wdom
                           req-domains nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-int8-i8mm-kv-2d-fanout!: C INT8-I8MM-KV 2D slice failed" lo hi B wdom))))
            slices 1)
          slices)))))
