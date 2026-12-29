;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Native FP16 Plane-B KV 2D (4-Batch x 2-QHead = 8-Way)
;;; Fused EMMU Super32 Executor (`runtime/emmu-kv/half-precision-kv-executor.ss`, ADR-0101).
;;;
;;; Aligned with `docs/30-39-architecture/31.01-kontinuum-architecture-and-runtime.org`
;;; and `docs/40-49-specs/41.01-emmu-kv-memory-and-residency.org`.
;;; Layer Rank 2 (strictly above `runtime/substrate-actuators` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports,
;;; zero unused transitive imports).
;;; Strictly ZERO `:t`/`:Any`, ZERO blocking thread sleeps, ZERO env overrides.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def .@ object? force-object)
        :tao3k/kontinuum/runtime/emmu-kv/emmu-attention-kernels
        :tao3k/kontinuum/std/contracts/substrate-isa-caps-port-capability
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(export HalfPrecisionKvExecutorContract.
        half-precision-kv-executor-sealed?
        emmu-fp16-kv-2d-plan-valid?
        emmu-fp16-kv-2d-plan
        make-emmu-fp16-kv-2d-plan
        emmu-fp16-kv-2d-plan?
        emmu-fp16-kv-2d-plan-batch-size
        emmu-fp16-kv-2d-plan-n-q-heads
        emmu-fp16-kv-2d-plan-n-kv-heads
        emmu-fp16-kv-2d-plan-n-pairs
        emmu-fp16-kv-2d-plan-n-blocks
        emmu-fp16-kv-2d-plan-blk-tokens
        emmu-fp16-kv-2d-plan-head-dim
        emmu-fp16-kv-2d-plan-wave-domain
        emmu-fp16-kv-2d-plan-n-sink
        emmu-fp16-kv-2d-plan-n-local
        emmu-fp16-kv-2d-plan-threshold
        emmu-fp16-kv-2d-plan-workers
        emmu-fp16-kv-2d-plan-plane-b-fp16-bytes
        emmu-fp16-kv-2d-plan-plane-b-fp32-bytes
        compile-emmu-fp16-kv-2d-plan/caps
        compile-emmu-fp16-kv-2d-plan
        execute-emmu-fp16-kv-2d-fanout!)

(defstruct emmu-fp16-kv-2d-plan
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
   (plane-b-fp16-bytes : :integer)
   (plane-b-fp32-bytes : :integer))
  final: #t)

(def (compile-emmu-fp16-kv-2d-plan/caps (caps : substrate-caps)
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
                                        (desired-workers : :fixnum := 0)) => emmu-fp16-kv-2d-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-fp16-kv-2d-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= batch-size 1) (fx<= batch-size 64)
               (fx>= (u32vector-length req-domains) batch-size)
               (fx> wave-domain 0)
               (fx> n-kv-heads 0) (fx> n-q-heads 0)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (let ((gqa (fxquotient n-q-heads n-kv-heads)))
                 (and (fx>= gqa 2) (fx= (fxand gqa 1) 0)))
               (fx>= n-blocks 1) (fx<= n-blocks 1024)
               (fx>= blk-tokens 1)
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0)
               (fx>= n-sink 0) (fx>= n-local 0)
               (flonum? threshold) (finite? threshold))
    (error "compile-emmu-fp16-kv-2d-plan/caps: invalid FP16-KV 2D dims, odd GQA ratio, or non-finite threshold"
           batch-size n-q-heads n-kv-heads n-blocks head-dim wave-domain threshold))
  ;; Fail-closed Weaver tenant equality check
  (let lp ((b 0 :- :fixnum))
    (when (fx< b batch-size)
      (let ((rd (u32vector-ref req-domains b)))
        (unless (fx= rd wave-domain)
          (error "compile-emmu-fp16-kv-2d-plan/caps: cross-tenant Weaver violation"
                 b rd wave-domain)))
      (lp (fx+ b 1))))
  (let* ((n-pairs (fxarithmetic-shift-right n-q-heads 1))
         (hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers (fxmin n-pairs
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr)))
         (elems   (* n-kv-heads n-blocks blk-tokens head-dim))
         (b16     (* elems 2))
         (b32     (* elems 4)))
    (make-emmu-fp16-kv-2d-plan
      batch-size n-q-heads n-kv-heads n-pairs n-blocks blk-tokens head-dim
      wave-domain n-sink n-local threshold workers b16 b32)))

(def (compile-emmu-fp16-kv-2d-plan (batch-size : :fixnum)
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
                                   (desired-workers : :fixnum := 0)) => emmu-fp16-kv-2d-plan
  (compile-emmu-fp16-kv-2d-plan/caps (active-substrate-caps)
                                     batch-size n-q-heads n-kv-heads n-blocks
                                     blk-tokens head-dim wave-domain req-domains
                                     n-sink n-local threshold desired-workers))

(def (execute-emmu-fp16-kv-2d-fanout! (plan : emmu-fp16-kv-2d-plan)
                                   (q-batch-f32 : :f32vector)
                                   (k-min-u16 : :u16vector)
                                   (k-max-u16 : :u16vector)
                                   (blk-dom-u32 : :u32vector)
                                   (blk-seq-u32 : :u32vector)
                                   (k-slab-u16 : :u16vector)
                                   (v-slab-u16 : :u16vector)
                                   (req-domains : :u32vector)
                                   (out-batch-f32 : :f32vector)
                                   (kept-out-u32 : :u32vector)
                                   (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-fp16-kv-2d-plan)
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
        (let ((ok (emmu-s32-fp16-kv-2d-range!
                    q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32
                    k-slab-u16 v-slab-u16 B nq nkv 0 npairs nb bt hd wdom
                    req-domains nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
          (unless (fx= ok 1)
            (error "execute-emmu-fp16-kv-2d-fanout!: C FP16-KV 2D failed" B nq nb wdom))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin npairs (fx+ lo per)))
                     (ok (emmu-s32-fp16-kv-2d-range!
                           q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32
                           k-slab-u16 v-slab-u16 B nq nkv lo hi nb bt hd wdom
                           req-domains nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-fp16-kv-2d-fanout!: C FP16-KV 2D slice failed" lo hi B wdom))))
            slices 1)
          slices)))))

;; Pure structural invariant validator matching the compiled plan geometry.
(def (emmu-fp16-kv-2d-plan-valid? plan) => :boolean
  (and (emmu-fp16-kv-2d-plan? plan)
       (using (p plan :- emmu-fp16-kv-2d-plan)
         (and (fx>= p.batch-size 1) (fx<= p.batch-size 64)
              (fx> p.wave-domain 0)
              (fx> p.n-kv-heads 0) (fx> p.n-q-heads 0)
              (fx= (fxmodulo p.n-q-heads p.n-kv-heads) 0)
              (fx= p.n-pairs (fxarithmetic-shift-right p.n-q-heads 1))
              (let ((gqa (fxquotient p.n-q-heads p.n-kv-heads)))
                (and (fx>= gqa 2) (fx= (fxand gqa 1) 0)))
              (fx>= p.n-blocks 1) (fx<= p.n-blocks 1024)
              (fx>= p.blk-tokens 1)
              (fx>= p.head-dim 16) (fx<= p.head-dim 256) (fx= (fxand p.head-dim 15) 0)
              (fx>= p.n-sink 0) (fx>= p.n-local 0)
              (flonum? p.threshold) (finite? p.threshold)
              (fx>= p.workers 1) (fx<= p.workers p.n-pairs)
              (= (* p.plane-b-fp16-bytes 2) p.plane-b-fp32-bytes)))))

(.def HalfPrecisionKvExecutorContract.
  identity: 'runtime/emmu-kv/half-precision-kv-executor-contract
  max-batch-size: 64
  max-blocks: 1024
  min-head-dim: 16
  max-head-dim: 256
  requires-even-gqa?: #t
  fail-closed-tenant-equality?: #t
  fp16-half-fp32-bytes?: #t)

(force-object HalfPrecisionKvExecutorContract.)

(def (half-precision-kv-executor-sealed?) => :boolean
  (if (and (object? HalfPrecisionKvExecutorContract.)
           (.@ HalfPrecisionKvExecutorContract. fail-closed-tenant-equality?)
           (.@ HalfPrecisionKvExecutorContract. fp16-half-fp32-bytes?))
    #t #f))
