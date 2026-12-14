;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme Fused EMMU Super32 Pipeline & Dual-Engine Overlap Wave Compiler
;;; (`runtime/framework/emmu-pipeline-compiler.ss`, ADR-0097).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; 1. Fused Plane-A -> Plane-B EMMU Super32 Batched Pipeline:
;;;    Compiles & executes single-pass outward-rounded FP16 [K_min, K_max] pruning
;;;    directly into batched 4-query shared-KV sparse attention over Actor-Fanout 8W
;;;    (`qh_lo..qh_hi` sharding -> Qwen4 16Q/2KV & Gemma-4 16Q/8KV both use 8 P-cores;
;;;    closes Red-Team tampered `kept_blocks` / dirty-Seqlock / cross-tenant escape).
;;; 2. Asynchronous Dual-Engine CPU-EMMU / GPU-VPT Overlap Wave Scheduler:
;;;    Overlaps CPU 8-P-core EMMU Super32 / 5-Tier GDN waves with GPU/co-processor
;;;    MoE waves via lock-free `dynamic-wave-execute-async!` + `dynamic-wave-await!`,
;;;    enforcing fail-closed Weaver tenant, epoch-fence, and disjoint write-region guards.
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

(export emmu-fused-pipeline-plan
        make-emmu-fused-pipeline-plan
        emmu-fused-pipeline-plan?
        emmu-fused-pipeline-plan-batch-size
        emmu-fused-pipeline-plan-n-q-heads
        emmu-fused-pipeline-plan-n-kv-heads
        emmu-fused-pipeline-plan-n-blocks
        emmu-fused-pipeline-plan-blk-tokens
        emmu-fused-pipeline-plan-head-dim
        emmu-fused-pipeline-plan-wave-domain
        emmu-fused-pipeline-plan-n-sink
        emmu-fused-pipeline-plan-n-local
        emmu-fused-pipeline-plan-threshold
        emmu-fused-pipeline-plan-workers
        compile-emmu-fused-pipeline-plan/caps
        compile-emmu-fused-pipeline-plan
        execute-emmu-fused-pipeline-fanout!
        emmu-dual-engine-overlap-plan
        make-emmu-dual-engine-overlap-plan
        emmu-dual-engine-overlap-plan?
        emmu-dual-engine-overlap-plan-wave-domain
        emmu-dual-engine-overlap-plan-wave-epoch
        emmu-dual-engine-overlap-plan-cpu-write-region
        emmu-dual-engine-overlap-plan-gpu-write-region
        emmu-dual-engine-overlap-plan-cpu-est-us
        emmu-dual-engine-overlap-plan-gpu-est-us
        emmu-dual-engine-overlap-plan-overlap-est-us
        emmu-dual-engine-overlap-plan-saved-us
        compile-emmu-dual-engine-overlap-plan/caps
        compile-emmu-dual-engine-overlap-plan
        execute-emmu-overlap-wave-fanout!)

(defstruct emmu-fused-pipeline-plan
  ((batch-size  : :fixnum)
   (n-q-heads   : :fixnum)
   (n-kv-heads  : :fixnum)
   (n-blocks    : :fixnum)
   (blk-tokens  : :fixnum)
   (head-dim    : :fixnum)
   (wave-domain : :fixnum)
   (n-sink      : :fixnum)
   (n-local     : :fixnum)
   (threshold   : :flonum)
   (workers     : :fixnum))
  final: #t)

(defstruct emmu-dual-engine-overlap-plan
  ((wave-domain      : :fixnum)
   (wave-epoch       : :fixnum)
   (cpu-write-region : :fixnum)
   (gpu-write-region : :fixnum)
   (cpu-est-us       : :fixnum)
   (gpu-est-us       : :fixnum)
   (overlap-est-us   : :fixnum)
   (saved-us         : :fixnum))
  final: #t)

(def (compile-emmu-fused-pipeline-plan/caps (caps : substrate-caps)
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
                                            (desired-workers : :fixnum := 0)) => emmu-fused-pipeline-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-fused-pipeline-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= batch-size 1) (fx<= batch-size 64)
               (fx>= (u32vector-length req-domains) batch-size)
               (fx> wave-domain 0)
               (fx> n-kv-heads 0) (fx> n-q-heads 0)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (fx>= n-blocks 1) (fx<= n-blocks 1024)
               (fx>= blk-tokens 1)
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0)
               (fx>= n-sink 0) (fx>= n-local 0))
    (error "compile-emmu-fused-pipeline-plan/caps: invalid fused EMMU pipeline dims"
           batch-size n-q-heads n-kv-heads n-blocks head-dim wave-domain))
  (let lp ((b 0 :- :fixnum))
    (when (fx< b batch-size)
      (let ((rd (u32vector-ref req-domains b)))
        (unless (fx= rd wave-domain)
          (error "compile-emmu-fused-pipeline-plan/caps: cross-tenant Weaver violation"
                 b rd wave-domain)))
      (lp (fx+ b 1))))
  (let* ((hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers (fxmin n-q-heads
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr))))
    (make-emmu-fused-pipeline-plan
      batch-size n-q-heads n-kv-heads n-blocks blk-tokens head-dim
      wave-domain n-sink n-local threshold workers)))

(def (compile-emmu-fused-pipeline-plan (batch-size : :fixnum)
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
                                       (desired-workers : :fixnum := 0)) => emmu-fused-pipeline-plan
  (compile-emmu-fused-pipeline-plan/caps (active-substrate-caps)
                                         batch-size n-q-heads n-kv-heads n-blocks
                                         blk-tokens head-dim wave-domain req-domains
                                         n-sink n-local threshold desired-workers))

(def (execute-emmu-fused-pipeline-fanout! (plan : emmu-fused-pipeline-plan)
                                       (q-batch-f32 : :f32vector)
                                       (k-min-u16 : :u16vector)
                                       (k-max-u16 : :u16vector)
                                       (blk-dom-u32 : :u32vector)
                                       (blk-seq-u32 : :u32vector)
                                       (k-slab : :f32vector)
                                       (v-slab : :f32vector)
                                       (req-domains : :u32vector)
                                       (out-batch-f32 : :f32vector)
                                       (kept-out-u32 : :u32vector)
                                       (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-fused-pipeline-plan)
    (let* ((B       p.batch-size)
           (nq      p.n-q-heads)
           (nkv     p.n-kv-heads)
           (nb      p.n-blocks)
           (bt      p.blk-tokens)
           (hd      p.head-dim)
           (wdom    p.wave-domain)
           (nsink   p.n-sink)
           (nloc    p.n-local)
           (thresh  p.threshold)
           (inv-sd  (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (workers p.workers)
           (per     (fxquotient (fx+ nq (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nq (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (emmu-s32-fused-prune-batched-attn-range!
                    q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32
                    k-slab v-slab B nq nkv 0 nq nb bt hd wdom req-domains
                    nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
          (unless (fx= ok 1)
            (error "execute-emmu-fused-pipeline-fanout!: C fused EMMU pipeline failed" B nq nb wdom))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin nq (fx+ lo per)))
                     (ok (emmu-s32-fused-prune-batched-attn-range!
                           q-batch-f32 k-min-u16 k-max-u16 blk-dom-u32 blk-seq-u32
                           k-slab v-slab B nq nkv lo hi nb bt hd wdom req-domains
                           nsink nloc thresh inv-sd out-batch-f32 kept-out-u32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-fused-pipeline-fanout!: C fused slice failed" lo hi B wdom))))
            slices 1)
          slices)))))

;;; --- Asynchronous Dual-Engine CPU-EMMU / GPU-VPT Overlap Wave Scheduler ---

(def (compile-emmu-dual-engine-overlap-plan/caps (caps : substrate-caps)
                                                 (wave-domain : :fixnum)
                                                 (cpu-domain : :fixnum)
                                                 (gpu-domain : :fixnum)
                                                 (wave-epoch : :fixnum)
                                                 (fence-epoch : :fixnum)
                                                 (cpu-write-region : :fixnum)
                                                 (gpu-write-region : :fixnum)
                                                 (cpu-est-us : :fixnum)
                                                 (gpu-est-us : :fixnum)) => emmu-dual-engine-overlap-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-dual-engine-overlap-plan/caps: C substrate boundary invalid"))
  ;; Red-Team Defense (REQ-EMMUPIPE-2): Fail-closed Weaver tenant, epoch fence & disjoint write regions.
  (unless (and (fx> wave-domain 0)
               (fx= cpu-domain wave-domain)
               (fx= gpu-domain wave-domain))
    (error "compile-emmu-dual-engine-overlap-plan/caps: cross-tenant overlap violation"
           wave-domain cpu-domain gpu-domain))
  (unless (fx= fence-epoch wave-epoch)
    (error "compile-emmu-dual-engine-overlap-plan/caps: stale epoch fence drift"
           wave-epoch fence-epoch))
  (unless (and (fx> cpu-write-region 0)
               (fx> gpu-write-region 0)
               (not (fx= cpu-write-region gpu-write-region)))
    (error "compile-emmu-dual-engine-overlap-plan/caps: aliased CPU/GPU write region"
           cpu-write-region gpu-write-region))
  (unless (and (fx>= cpu-est-us 0) (fx>= gpu-est-us 0))
    (error "compile-emmu-dual-engine-overlap-plan/caps: negative cost estimate"
           cpu-est-us gpu-est-us))
  (let ((ov-us (fxmax cpu-est-us gpu-est-us))
        (sv-us (fxmin cpu-est-us gpu-est-us)))
    (make-emmu-dual-engine-overlap-plan
      wave-domain wave-epoch cpu-write-region gpu-write-region
      cpu-est-us gpu-est-us ov-us sv-us)))

(def (compile-emmu-dual-engine-overlap-plan (wave-domain : :fixnum)
                                            (cpu-domain : :fixnum)
                                            (gpu-domain : :fixnum)
                                            (wave-epoch : :fixnum)
                                            (fence-epoch : :fixnum)
                                            (cpu-write-region : :fixnum)
                                            (gpu-write-region : :fixnum)
                                            (cpu-est-us : :fixnum)
                                            (gpu-est-us : :fixnum)) => emmu-dual-engine-overlap-plan
  (compile-emmu-dual-engine-overlap-plan/caps (active-substrate-caps)
                                              wave-domain cpu-domain gpu-domain
                                              wave-epoch fence-epoch
                                              cpu-write-region gpu-write-region
                                              cpu-est-us gpu-est-us))

;; Overlaps CPU-EMMU async Chase-Lev wave (`cpu-slices`) with concurrent `gpu-submit-thunk`
;; (e.g., Metal VPT MoE dispatch) on the caller thread, then awaits the async handle.
(def (execute-emmu-overlap-wave-fanout! (plan : emmu-dual-engine-overlap-plan)
                                     (cpu-slices : :fixnum)
                                     (slab-pool : worker-slab-pool)
                                     (cpu-slice-fn : :procedure)
                                     (gpu-submit-thunk : :procedure)
                                     (cpu-workers : :fixnum := 0)) => :fixnum
  (using (p plan :- emmu-dual-engine-overlap-plan)
    (unless (and (fx> p.wave-domain 0)
                 (not (fx= p.cpu-write-region p.gpu-write-region))
                 (fx>= cpu-slices 1))
      (error "execute-emmu-overlap-wave-fanout!: invalid overlap plan" p.wave-domain cpu-slices))
    (let ((handle (dynamic-wave-execute-async! cpu-slices slab-pool cpu-slice-fn cpu-workers 1)))
      (gpu-submit-thunk)
      (dynamic-wave-await! handle))))
