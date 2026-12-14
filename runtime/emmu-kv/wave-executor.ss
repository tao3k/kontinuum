;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Gerbil-Scheme EMMU-Native Memory-Compute Wave Executor
;;; (`runtime/framework/emmu-wave-executor.ss`, ADR-0095).
;;;
;;; Layer Rank 2 (strictly above `substrate-bridge.ss` [1] and C Substrate [0];
;;; zero reverse imports from `server/`, zero umbrella `csrc/ffi` imports).
;;;
;;; 100% EMMU-Native Execution (zero generic dense KV Flash):
;;;   1. EMMU Columnar Super32-Pruned Sparse Block Attention:
;;;      Consumes surviving block indices from `kont_emmu_super32_prune_neon`
;;;      with Weaver tenant & 2-bit Seqlock/DRed discipline (`0` Plane-B reads
;;;      on pruned cold KV blocks; 4-query-head NEON register sharing on kept
;;;      blocks across Actor-Fanout Chase-Lev workers -> `1W == 8W` 0-ULP).
;;;   2. EMMU 5-Tier Stratified Chunked-WY GDN:
;;;      Directly executes EMMU's 5 head tiers (`COW_PARENT` 0B zero-copy,
;;;      `FAST_ELIDED` 0B zero-state skip, `FAST_Q4`, `MID_Q8`, `SLOW_FP16`)
;;;      over `ADR-0094` Chunked-WY across Actor-Fanout workers (`1W == 8W` 0-ULP).
;;; Strictly ZERO dynamic Any types, ZERO blocking thread sleeps, ZERO env overrides.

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

(export +emmu-tier-cow-parent+
        +emmu-tier-fast-elided+
        +emmu-tier-fast-q4+
        +emmu-tier-mid-q8+
        +emmu-tier-slow-fp16+
        emmu-super32-attn-plan
        make-emmu-super32-attn-plan
        emmu-super32-attn-plan?
        emmu-super32-attn-plan-n-q-heads
        emmu-super32-attn-plan-n-kv-heads
        emmu-super32-attn-plan-n-blocks
        emmu-super32-attn-plan-n-kept
        emmu-super32-attn-plan-blk-tokens
        emmu-super32-attn-plan-head-dim
        emmu-super32-attn-plan-weaver-domain
        emmu-super32-attn-plan-workers
        emmu-super32-attn-plan-kv-skip-milli
        emmu-strat-gdn-plan
        make-emmu-strat-gdn-plan
        emmu-strat-gdn-plan?
        emmu-strat-gdn-plan-n-heads
        emmu-strat-gdn-plan-chunk-len
        emmu-strat-gdn-plan-dk
        emmu-strat-gdn-plan-dv
        emmu-strat-gdn-plan-workers
        emmu-strat-gdn-plan-raw-fp32-bytes
        emmu-strat-gdn-plan-emmu-bytes
        compile-emmu-super32-attn-plan/caps
        compile-emmu-super32-attn-plan
        execute-emmu-super32-attn-fanout!
        emmu-tier-serialized-bytes
        compile-emmu-strat-gdn-plan/caps
        compile-emmu-strat-gdn-plan
        execute-emmu-strat-gdn-wy-fanout!
        emmu-batched-super32-plan
        make-emmu-batched-super32-plan
        emmu-batched-super32-plan?
        emmu-batched-super32-plan-batch-size
        emmu-batched-super32-plan-n-q-heads
        emmu-batched-super32-plan-n-kv-heads
        emmu-batched-super32-plan-n-blocks
        emmu-batched-super32-plan-n-kept
        emmu-batched-super32-plan-blk-tokens
        emmu-batched-super32-plan-head-dim
        emmu-batched-super32-plan-wave-domain
        emmu-batched-super32-plan-workers
        emmu-batched-super32-plan-kv-load-groups
        emmu-batched-super32-plan-compound-saving-milli
        compile-emmu-batched-super32-plan/caps
        compile-emmu-batched-super32-plan
        execute-emmu-super32-batched-attn-fanout!)

(def +emmu-tier-cow-parent+  0)
(def +emmu-tier-fast-elided+ 1)
(def +emmu-tier-fast-q4+     2)
(def +emmu-tier-mid-q8+      3)
(def +emmu-tier-slow-fp16+   4)

(defstruct emmu-super32-attn-plan
  ((n-q-heads     : :fixnum)
   (n-kv-heads    : :fixnum)
   (n-blocks      : :fixnum)
   (n-kept        : :fixnum)
   (blk-tokens    : :fixnum)
   (head-dim      : :fixnum)
   (weaver-domain : :fixnum)
   (workers       : :fixnum)
   (kv-skip-milli : :fixnum))
  final: #t)

(defstruct emmu-strat-gdn-plan
  ((n-heads        : :fixnum)
   (chunk-len      : :fixnum)
   (dk             : :fixnum)
   (dv             : :fixnum)
   (workers        : :fixnum)
   (raw-fp32-bytes : :integer)
   (emmu-bytes     : :integer))
  final: #t)

(defstruct emmu-batched-super32-plan
  ((batch-size            : :fixnum)
   (n-q-heads             : :fixnum)
   (n-kv-heads            : :fixnum)
   (n-blocks              : :fixnum)
   (n-kept                : :fixnum)
   (blk-tokens            : :fixnum)
   (head-dim              : :fixnum)
   (wave-domain           : :fixnum)
   (workers               : :fixnum)
   (kv-load-groups        : :fixnum)
   (compound-saving-milli : :fixnum))
  final: #t)

(def (emmu-tier-serialized-bytes (tier : :fixnum)) => :fixnum
  (cond
   ((fx= tier +emmu-tier-cow-parent+)  0)
   ((fx= tier +emmu-tier-fast-elided+) 0)
   ((fx= tier +emmu-tier-fast-q4+)     9216)
   ((fx= tier +emmu-tier-mid-q8+)      17408)
   ((fx= tier +emmu-tier-slow-fp16+)   32768)
   (else (error "emmu-tier-serialized-bytes: invalid EMMU tier" tier))))

(def (compile-emmu-super32-attn-plan/caps (caps : substrate-caps)
                                          (n-q-heads : :fixnum)
                                          (n-kv-heads : :fixnum)
                                          (n-blocks : :fixnum)
                                          (n-kept : :fixnum)
                                          (blk-tokens : :fixnum)
                                          (head-dim : :fixnum)
                                          (weaver-domain : :fixnum)
                                          (desired-workers : :fixnum := 0)) => emmu-super32-attn-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-super32-attn-plan/caps: C substrate boundary invalid"))
  (unless (and (fx> weaver-domain 0)
               (fx> n-kv-heads 0) (fx> n-q-heads 0)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (fx>= n-blocks 1) (fx>= n-kept 1) (fx<= n-kept n-blocks)
               (fx>= blk-tokens 1)
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0))
    (error "compile-emmu-super32-attn-plan/caps: invalid EMMU Super32 plan"
           n-q-heads n-kv-heads n-blocks n-kept head-dim weaver-domain))
  (let* ((hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers (fxmin n-kv-heads
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr)))
         (skip-m  (fxquotient (fx* (fx- n-blocks n-kept) 1000) n-blocks)))
    (make-emmu-super32-attn-plan
      n-q-heads n-kv-heads n-blocks n-kept blk-tokens head-dim
      weaver-domain workers skip-m)))

(def (compile-emmu-super32-attn-plan (n-q-heads : :fixnum)
                                     (n-kv-heads : :fixnum)
                                     (n-blocks : :fixnum)
                                     (n-kept : :fixnum)
                                     (blk-tokens : :fixnum)
                                     (head-dim : :fixnum)
                                     (weaver-domain : :fixnum)
                                     (desired-workers : :fixnum := 0)) => emmu-super32-attn-plan
  (compile-emmu-super32-attn-plan/caps (active-substrate-caps)
                                       n-q-heads n-kv-heads n-blocks n-kept
                                       blk-tokens head-dim weaver-domain desired-workers))

(def (execute-emmu-super32-attn-fanout! (plan : emmu-super32-attn-plan)
                                     (q-f32 : :f32vector)
                                     (k-slab : :f32vector)
                                     (v-slab : :f32vector)
                                     (kept-u32 : :u32vector)
                                     (out-f32 : :f32vector)
                                     (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-super32-attn-plan)
    (let* ((nq      p.n-q-heads)
           (nkv     p.n-kv-heads)
           (nb      p.n-blocks)
           (nk      p.n-kept)
           (bt      p.blk-tokens)
           (hd      p.head-dim)
           (inv-sd  (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (workers p.workers)
           (per     (fxquotient (fx+ nkv (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nkv (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (emmu-super32-attn-range!
                    q-f32 k-slab v-slab nq nkv 0 nkv nb bt hd kept-u32 nk inv-sd out-f32)))
          (unless (fx= ok 1)
            (error "execute-emmu-super32-attn-fanout!: C EMMU Super32 attn failed" nq nkv nk))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin nkv (fx+ lo per)))
                     (ok (emmu-super32-attn-range!
                           q-f32 k-slab v-slab nq nkv lo hi nb bt hd kept-u32 nk inv-sd out-f32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-super32-attn-fanout!: C slice failed" lo hi nk))))
            slices 1)
          slices)))))

(def (compile-emmu-strat-gdn-plan/caps (caps : substrate-caps)
                                       (tiers-u8 : :u8vector)
                                       (n-heads : :fixnum)
                                       (chunk-len : :fixnum)
                                       (dk : :fixnum := 128)
                                       (dv : :fixnum := 128)
                                       (desired-workers : :fixnum := 0)) => emmu-strat-gdn-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-strat-gdn-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= n-heads 1) (fx<= n-heads (u8vector-length tiers-u8))
               (fx>= chunk-len 1) (fx<= chunk-len 32)
               (fx>= dk 16) (fx<= dk 128) (fx= (fxand dk 15) 0)
               (fx>= dv 16) (fx<= dv 128) (fx= (fxand dv 15) 0))
    (error "compile-emmu-strat-gdn-plan/caps: invalid EMMU stratified GDN dimensions"
           n-heads chunk-len dk dv))
  (let* ((hw-thr  (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers (fxmin n-heads
                         (if (fx> desired-workers 0)
                           (fxmin desired-workers hw-thr)
                           hw-thr)))
         (raw-b   (* n-heads dk dv 4))
         (emmu-b  (let lp ((h 0 :- :fixnum) (acc 0 :- :integer)) => :integer
                    (if (fx>= h n-heads) acc
                      (lp (fx+ h 1) (+ acc (emmu-tier-serialized-bytes (u8vector-ref tiers-u8 h))))))))
    (make-emmu-strat-gdn-plan n-heads chunk-len dk dv workers raw-b emmu-b)))

(def (compile-emmu-strat-gdn-plan (tiers-u8 : :u8vector)
                                  (n-heads : :fixnum)
                                  (chunk-len : :fixnum)
                                  (dk : :fixnum := 128)
                                  (dv : :fixnum := 128)
                                  (desired-workers : :fixnum := 0)) => emmu-strat-gdn-plan
  (compile-emmu-strat-gdn-plan/caps (active-substrate-caps)
                                    tiers-u8 n-heads chunk-len dk dv desired-workers))

(def (execute-emmu-strat-gdn-wy-fanout! (plan : emmu-strat-gdn-plan)
                                     (tiers-u8 : :u8vector)
                                     (packed-u8 : :u8vector)
                                     (offs-u32 : :u32vector)
                                     (caps-u32 : :u32vector)
                                     (parent-s-f32 : :f32vector)
                                     (q-f32 : :f32vector)
                                     (k-f32 : :f32vector)
                                     (v-f32 : :f32vector)
                                     (alpha-f32 : :f32vector)
                                     (beta-f32 : :f32vector)
                                     (commit-len : :fixnum)
                                     (delta-f32 : :f32vector)
                                     (out-f32 : :f32vector)
                                     (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-strat-gdn-plan)
    (let* ((nh      p.n-heads)
           (T       p.chunk-len)
           (dk      p.dk)
           (dv      p.dv)
           (workers p.workers)
           (per     (fxquotient (fx+ nh (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nh (fx- per 1)) per)))
      (unless (and (fx>= commit-len 0) (fx<= commit-len T))
        (error "execute-emmu-strat-gdn-wy-fanout!: invalid commit-len" commit-len T))
      (if (fx= slices 1)
        (let ((ok (emmu-strat-gdn-wy-range!
                    tiers-u8 packed-u8 offs-u32 caps-u32 parent-s-f32
                    q-f32 k-f32 v-f32 alpha-f32 beta-f32
                    nh 0 nh T commit-len dk dv delta-f32 out-f32)))
          (unless (fx= ok 1)
            (error "execute-emmu-strat-gdn-wy-fanout!: C EMMU strat GDN failed" nh T commit-len))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin nh (fx+ lo per)))
                     (ok (emmu-strat-gdn-wy-range!
                           tiers-u8 packed-u8 offs-u32 caps-u32 parent-s-f32
                           q-f32 k-f32 v-f32 alpha-f32 beta-f32
                           nh lo hi T commit-len dk dv delta-f32 out-f32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-strat-gdn-wy-fanout!: C slice failed" lo hi T))))
            slices 1)
          slices)))))

;;; --- ADR-0096: Red-Team / Blue-Team Hardened Batched Shared-Prefix EMMU Super32 ---

(def (compile-emmu-batched-super32-plan/caps (caps : substrate-caps)
                                             (batch-size : :fixnum)
                                             (n-q-heads : :fixnum)
                                             (n-kv-heads : :fixnum)
                                             (n-blocks : :fixnum)
                                             (n-kept : :fixnum)
                                             (blk-tokens : :fixnum)
                                             (head-dim : :fixnum)
                                             (wave-domain : :fixnum)
                                             (req-domains : :u32vector)
                                             (desired-workers : :fixnum := 0)) => emmu-batched-super32-plan
  (unless (and (substrate-caps-valid? caps)
               (fx= (substrate-caps-policy-bits caps) 0))
    (error "compile-emmu-batched-super32-plan/caps: C substrate boundary invalid"))
  (unless (and (fx>= batch-size 1) (fx<= batch-size 64)
               (fx>= (u32vector-length req-domains) batch-size)
               (fx> wave-domain 0)
               (fx> n-kv-heads 0) (fx> n-q-heads 0)
               (fx= (fxmodulo n-q-heads n-kv-heads) 0)
               (fx>= n-blocks 1) (fx>= n-kept 1) (fx<= n-kept n-blocks)
               (fx>= blk-tokens 1)
               (fx>= head-dim 16) (fx<= head-dim 256) (fx= (fxand head-dim 15) 0))
    (error "compile-emmu-batched-super32-plan/caps: invalid batched EMMU Super32 dims"
           batch-size n-q-heads n-kv-heads n-blocks n-kept head-dim wave-domain))
  ;; Red-Team Defense (REQ-EMMUBATCH-1): Fail-closed Weaver tenant equality check.
  (let lp ((b 0 :- :fixnum))
    (when (fx< b batch-size)
      (let ((rd (u32vector-ref req-domains b)))
        (unless (fx= rd wave-domain)
          (error "compile-emmu-batched-super32-plan/caps: cross-tenant Weaver domain violation"
                 b rd wave-domain)))
      (lp (fx+ b 1))))
  ;; Shard across query heads (`n-q-heads`) so Qwen4 (`n_q=16, n_kv=2`) & Gemma-4 both scale to 8 P-cores!
  (let* ((hw-thr   (fxmax 1 (substrate-caps-pool-threads caps)))
         (workers  (fxmin n-q-heads
                          (if (fx> desired-workers 0)
                            (fxmin desired-workers hw-thr)
                            hw-thr)))
         (kv-grps  (fxquotient (fx+ batch-size 3) 4))
         (dense-ld (* batch-size n-blocks))
         (act-ld   (* kv-grps n-kept))
         (sav-m    (quotient (* (- dense-ld act-ld) 1000) dense-ld)))
    (make-emmu-batched-super32-plan
      batch-size n-q-heads n-kv-heads n-blocks n-kept blk-tokens head-dim
      wave-domain workers kv-grps sav-m)))

(def (compile-emmu-batched-super32-plan (batch-size : :fixnum)
                                        (n-q-heads : :fixnum)
                                        (n-kv-heads : :fixnum)
                                        (n-blocks : :fixnum)
                                        (n-kept : :fixnum)
                                        (blk-tokens : :fixnum)
                                        (head-dim : :fixnum)
                                        (wave-domain : :fixnum)
                                        (req-domains : :u32vector)
                                        (desired-workers : :fixnum := 0)) => emmu-batched-super32-plan
  (compile-emmu-batched-super32-plan/caps (active-substrate-caps)
                                          batch-size n-q-heads n-kv-heads n-blocks n-kept
                                          blk-tokens head-dim wave-domain req-domains desired-workers))

(def (execute-emmu-super32-batched-attn-fanout! (plan : emmu-batched-super32-plan)
                                             (q-batch-f32 : :f32vector)
                                             (k-slab : :f32vector)
                                             (v-slab : :f32vector)
                                             (req-domains : :u32vector)
                                             (kept-u32 : :u32vector)
                                             (vis-mask-u8 : :u8vector)
                                             (out-batch-f32 : :f32vector)
                                             (slab-pool : worker-slab-pool)) => :fixnum
  (using (p plan :- emmu-batched-super32-plan)
    (let* ((B       p.batch-size)
           (nq      p.n-q-heads)
           (nkv     p.n-kv-heads)
           (nb      p.n-blocks)
           (nk      p.n-kept)
           (bt      p.blk-tokens)
           (hd      p.head-dim)
           (wdom    p.wave-domain)
           (inv-sd  (fl/ 1.0 (flsqrt (exact->inexact hd))))
           (workers p.workers)
           (per     (fxquotient (fx+ nq (fx- workers 1)) workers))
           (slices  (fxquotient (fx+ nq (fx- per 1)) per)))
      (if (fx= slices 1)
        (let ((ok (emmu-super32-batched-attn-range!
                    q-batch-f32 k-slab v-slab B nq nkv 0 nq nb bt hd wdom
                    req-domains kept-u32 nk vis-mask-u8 inv-sd out-batch-f32)))
          (unless (fx= ok 1)
            (error "execute-emmu-super32-batched-attn-fanout!: C batched EMMU Super32 failed" B nq nk wdom))
          1)
        (begin
          (dynamic-wave-execute-fanout!
            slices slab-pool
            (lambda (_wid _slab sidx)
              (let* ((lo (fx* sidx per))
                     (hi (fxmin nq (fx+ lo per)))
                     (ok (emmu-super32-batched-attn-range!
                           q-batch-f32 k-slab v-slab B nq nkv lo hi nb bt hd wdom
                           req-domains kept-u32 nk vis-mask-u8 inv-sd out-batch-f32)))
                (unless (fx= ok 1)
                  (error "execute-emmu-super32-batched-attn-fanout!: C batched slice failed" lo hi B wdom))))
            slices 1)
          slices)))))
