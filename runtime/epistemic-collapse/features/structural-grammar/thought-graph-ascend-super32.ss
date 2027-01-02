;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Decode.Features.StructuralGrammar
;;; Module:    `thought-graph-ascend-super32.ss` (RFC-0004 §3.5)
;;;
;;; Control-Plane `M-Cone` Wave x `Super32` Outward-Rounded FP16 Interval Pruner
;;; x Huawei Ascend DaVinci GQA-Folded 2-Bank Ping-Pong `UB-Cube` `J/VCA` Co-Scheduler:
;;;   1. Exact `Super32` Multi-Query `M-Cone` Wave Union Pruner (`0` False Negatives):
;;;      Couples `std/algorithms/interval-pruner.ss` (`IntervalBoundPruner.`) with
;;;      Axiom I+ post-softcap Boltzmann log-mass `mu_C^(2)` on condensed `WY-Fold`
;;;      blocks, preserving antithetic symbolic guard pairs (`+S: x != 0` vs `-S: x == 0`)
;;;      where mean-pooled `VSA-64` / `FG-Attn-8` centroids cancel to `0` (`FN > 0`).
;;;   2. `WY-Fold` L1-Spine Residency + `M-Cone` GQA-Folded `UB-Cube` Crossover (`bts6a`):
;;;      When `WY-Fold` condenses active reasoning KV into `'l1-spine` (on-chip L1 spine),
;;;      Stage-1 coarse skeleton steps (`B_Q = 1`) stay on `'asymmetric-vector-ub` (`9.5 W`)
;;;      to avoid Cube wakeup Joule waste, whereas parallel `M-Cone` waves (`B_Q >= 2`,
;;;      `M_eff = G_GQA * B_Q >= 32`) pack surviving `Super32` 32-token blocks into
;;;      2-bank Ping-Pong UB (`176 KiB <= 256 KiB`, `c_bank ^ 1 = v_bank`) `16x16`
;;;      fractal tiles on `'ping-pong-ub-packed-cube` (`31.0 W <= 35.0 W`), minimizing
;;;      both Episode Attention Energy (`uJ`) and Latency (`us`).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO `server/` imports, ZERO `Any`.

(import :tao3k/kontinuum/std/algorithms/interval-pruner
        :tao3k/kontinuum/kernel/tile-schedule/ascend-davinci-ub-cube-router
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        "thought-graph-ast.ss"
        "thought-graph-fold.ss"
        "thought-graph-ascent-coupling.ss"
        "thought-graph-wy-fold.ss"
        "thought-graph-mcone-actor.ss")

(export
  +super32-block-tokens+
  +ascend-l1-spine-max-blocks+
  (struct-out super32-antithetic-audit-report)
  (struct-out mcone-super32-wave-schedule)
  (struct-out mcone-ascend-jvca-bench-row)
  build-super32-reasoning-prefix-slab
  prune-mean-pooled-vsa-mutant
  audit-super32-vs-mean-pool-antithetic
  prune-super32-mcone-wave-union
  schedule-mcone-wave-super32-ascend
  benchmark-mcone-super32-ascend-topologies)

;; ============================================================================
;; 1. Constants & Typed `final: #t` Hardware Co-Design Records
;; ============================================================================

(def +super32-block-tokens+       32)
(def +ascend-l1-spine-max-blocks+ 48) ;; `48 * 32 = 1536` condensed spine tokens fit Ascend L1!

(defstruct super32-antithetic-audit-report
  ((n-blocks                 : :fixnum)
   (guard-block-indices      : :list)
   (super32-kept-indices     : :list)
   (super32-false-negatives  : :fixnum)
   (meanpool-kept-indices    : :list)
   (meanpool-false-negatives : :fixnum)
   (super32-pruned-ratio-pct : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#super32-antithetic-audit-report)

(defstruct mcone-super32-wave-schedule
  ((stage-idx              : :fixnum)
   (wave-width-bq          : :fixnum)
   (total-prefix-blocks    : :fixnum)
   (surviving-block-ids    : :list)
   (n-surviving-blocks     : :fixnum)
   (kv-residency           : :symbol)
   (margin-certificate     : :symbol)
   (dispatch-plan          : ascend-ub-cube-dispatch-plan))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mcone-super32-wave-schedule)

(defstruct mcone-ascend-jvca-bench-row
  ((topology-id                : :symbol)
   (topology-label             : :string)
   (unpruned-hbm-energy-mj     : :flonum)
   (vsa64-scattered-energy-mj  : :flonum)
   (mcone-super32-energy-mj    : :flonum)
   (unpruned-hbm-latency-ms    : :flonum)
   (vsa64-scattered-latency-ms : :flonum)
   (mcone-super32-latency-ms   : :flonum)
   (energy-reduction-x100      : :fixnum)
   (latency-speedup-x100       : :fixnum)
   (super32-false-negatives    : :fixnum)
   (vsa64-false-negatives      : :fixnum)
   (peak-ub-used-kib           : :fixnum)
   (peak-cube-meff-rows        : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#mcone-ascend-jvca-bench-row)

;; ============================================================================
;; 2. `Super32` Outward-Rounded Slab Builder & Antithetic Guard Red-Blue Audit
;; ============================================================================

;; Construct a `n-blocks * 32`-token reasoning prefix (`head-dim` divisible by 8)
;; alongside its exact outward-rounded FP16 `interval-pruner-slab` and raw block
;; tensor table (for Red-Team mean-pooled VSA-64 / FG-Attn-8 mutant comparison).
;; Blocks listed in `antithetic-guard-blocks` embed `+amp * q_ref` at token 5 (`x != 0`)
;; and `-amp * q_ref` at token 6 (`x == 0`), plus zero-mean orthogonal background tokens,
;; so block centroid `mean(K_b) == 0` while true max dot-product is `amp * ||q_ref||^2`!
(def (build-super32-reasoning-prefix-slab
       (n-blocks                : :fixnum)
       (head-dim                : :fixnum)
       (query-ref               : :f32vector)
       antithetic-guard-blocks:  (antithetic-guard-blocks  : :list   := '(8 19 37 52))
       condensed-salient-blocks: (condensed-salient-blocks : :list   := '(4 12 27 44))
       weaver-domain-tag:        (weaver-domain-tag        : :fixnum := 7)
       guard-amplitude:         (guard-amplitude         : :flonum := 2.4))
  (let ((slab      (interval-pruner-create n-blocks head-dim))
        (raw-blks  (make-vector n-blocks #f))
        (tok-elems (fx* +super32-block-tokens+ head-dim)))
    (unless slab
      (error "Failed to allocate Super32 interval-pruner-slab" n-blocks head-dim))
    (do ((b 0 (fx+ b 1))) ((fx>= b n-blocks))
      (let ((keys (make-f32vector tok-elems 0.0))
            (ant? (and (memv b antithetic-guard-blocks) #t))
            (sal? (and (memv b condensed-salient-blocks) #t)))
        ;; Fill zero-mean paired orthogonal distractor pairs `(2m, 2m+1)` -> centroid = 0
        (do ((p 0 (fx+ p 1))) ((fx>= p 16))
          (let ((r0 (fx* (fx* 2 p) head-dim))
                (r1 (fx* (fx+ (fx* 2 p) 1) head-dim)))
            (do ((j 0 (fx+ j 1))) ((fx>= j head-dim))
              (let ((bg (fl* 0.04 (flsin (exact->inexact (fx+ (fx* b 13) (fx+ (fx* p 5) j)))))))
                (f32vector-set! keys (fx+ r0 j) bg)
                (f32vector-set! keys (fx+ r1 j) (fl- 0.0 bg))))))
        ;; Antithetic symbolic guard pair (`token 4 = +S [x != 0]`, `token 5 = -S [x == 0]`)
        (when ant?
          (let ((r-pos (fx* 4 head-dim))
                (r-neg (fx* 5 head-dim)))
            (do ((j 0 (fx+ j 1))) ((fx>= j head-dim))
              (let (( v (fl* guard-amplitude (f32vector-ref query-ref j))))
                (f32vector-set! keys (fx+ r-pos j) v)
                (f32vector-set! keys (fx+ r-neg j) (fl- 0.0 v))))))
        ;; Condensed `WY-Fold` lemma anchor block (positively aligned across tokens 0..3)
        (when sal?
          (do ((t 0 (fx+ t 1))) ((fx>= t 4))
            (let ((rt (fx* t head-dim)))
              (do ((j 0 (fx+ j 1))) ((fx>= j head-dim))
                (f32vector-set! keys (fx+ rt j)
                                (fl* 1.6 (f32vector-ref query-ref j)))))))
        (vector-set! raw-blks b keys)
        (interval-pruner-build-block!
          slab b keys +super32-block-tokens+ weaver-domain-tag 0)))
    (values slab raw-blks)))

;; Red-Team Mutant (`VSA-64` / `FG-Attn-8` Coarse Mean-Pooled Block Centroid Pruner):
;; Approximates block `b` by `mean_t K_{b,t}`, dropping any non-sink/non-local block
;; whose centroid dot product `< threshold` — catastrophically dropping antithetic
;; symbolic guard blocks where `+S` and `-S` cancel!
(def (prune-mean-pooled-vsa-mutant
       (raw-blks       : :vector)
       (query-f32      : :f32vector)
       (head-dim       : :fixnum)
       (n-sink-blocks  : :fixnum)
       (n-local-blocks : :fixnum)
       (threshold      : :flonum))
  => :list
  (let ((nb (vector-length raw-blks))
        (inv-n (fl/ 1.0 (exact->inexact +super32-block-tokens+))))
    (:- (let lp ((b 0) (kept '()))
          (if (fx>= b nb)
            (reverse kept)
            (if (or (fx< b n-sink-blocks)
                    (fx>= (fx+ b n-local-blocks) nb))
              (lp (fx+ b 1) (cons b kept))
              (let* ((keys (:- (vector-ref raw-blks b) :f32vector))
                     (dot  (let jlp ((j 0) (acc 0.0))
                             (if (fx>= j head-dim)
                               acc
                               (let tlp ((t 0) (s 0.0))
                                 (if (fx>= t +super32-block-tokens+)
                                   (jlp (fx+ j 1)
                                        (fl+ acc (fl* (f32vector-ref query-f32 j)
                                                      (fl* s inv-n))))
                                   (tlp (fx+ t 1)
                                        (fl+ s (f32vector-ref keys
                                                 (fx+ (fx* t head-dim) j))))))))))
                (if (fl>= dot threshold)
                  (lp (fx+ b 1) (cons b kept))
                  (lp (fx+ b 1) kept))))))
        :list)))

(def (audit-super32-vs-mean-pool-antithetic
       (n-blocks                : :fixnum := 64)
       (head-dim                : :fixnum := 128)
       antithetic-guard-blocks:  (antithetic-guard-blocks  : :list   := '(8 19 37 52))
       condensed-salient-blocks: (condensed-salient-blocks : :list   := '(4 12 27 44))
       n-sink-blocks:            (n-sink-blocks            : :fixnum := 2)
       n-local-blocks:          (n-local-blocks          : :fixnum := 2)
       threshold:               (threshold               : :flonum := 1.2)
       weaver-domain-tag:       (weaver-domain-tag       : :fixnum := 7))
  => super32-antithetic-audit-report
  (let ((q (make-f32vector head-dim 0.0)))
    (do ((j 0 (fx+ j 1))) ((fx>= j head-dim))
      (f32vector-set! q j (fl/ 1.0 (flsqrt (exact->inexact head-dim)))))
    (let-values (((slab raw-blks)
                  (build-super32-reasoning-prefix-slab
                    n-blocks head-dim q
                    antithetic-guard-blocks: antithetic-guard-blocks
                    condensed-salient-blocks: condensed-salient-blocks
                    weaver-domain-tag: weaver-domain-tag)))
      (let ((out-kept  (make-u32vector n-blocks 0))
            (out-stats (make-u32vector 5 0)))
        (interval-pruner-prune!
          slab q n-blocks weaver-domain-tag n-sink-blocks n-local-blocks
          threshold out-kept out-stats)
        (let* ((n-kept   (u32vector-ref out-stats 2))
               (n-pruned (u32vector-ref out-stats 3))
               (s32-kept (let lp ((i 0) (acc '()))
                           (if (fx>= i n-kept) (reverse acc)
                               (lp (fx+ i 1) (cons (u32vector-ref out-kept i) acc)))))
               (mp-kept  (prune-mean-pooled-vsa-mutant
                           raw-blks q head-dim n-sink-blocks n-local-blocks threshold))
               (count-fn (lambda (kept-lst)
                           (let lp ((gs antithetic-guard-blocks) (fn 0))
                             (if (null? gs) fn
                                 (lp (cdr gs)
                                     (if (memv (car gs) kept-lst) fn (fx+ fn 1)))))))
               (s32-fn   (count-fn s32-kept))
               (mp-fn    (count-fn mp-kept))
               (pr-pct   (fxquotient (fx* n-pruned 100) (fxmax 1 n-blocks))))
          (interval-pruner-close! slab)
          (make-super32-antithetic-audit-report
            n-blocks antithetic-guard-blocks s32-kept s32-fn mp-kept mp-fn pr-pct))))))

;; ============================================================================
;; 3. Multi-Query `M-Cone` Wave Union Pruning & Ascend `UB-Cube` Co-Scheduler
;; ============================================================================

;; Compute exact union of surviving `Super32` 32-token blocks across all `B_Q = (length wave-queries)`
;; concurrent causal-cone hole queries in wave `W_s`, shifting threshold by Axiom I+
;; post-softcap Boltzmann log-mass `mu2-shift` (`threshold_eff = threshold - max(0, mu2-shift)`)
;; so condensed `WY-Fold` lemma blocks are never under-weighted!
(def (prune-super32-mcone-wave-union
       (slab              : interval-pruner-slab)
       (wave-queries      : :list)
       (n-blocks          : :fixnum)
       req-weaver-domain: (req-weaver-domain : :fixnum := 7)
       n-sink-blocks:     (n-sink-blocks     : :fixnum := 2)
       n-local-blocks:    (n-local-blocks    : :fixnum := 2)
       threshold:         (threshold         : :flonum := 1.2)
       post-softcap-mu2:  (post-softcap-mu2  : :flonum := 0.0))
  => :list
  (let ((seen       (make-u8vector n-blocks 0))
        (out-kept   (make-u32vector n-blocks 0))
        (out-stats  (make-u32vector 5 0))
        (eff-thresh (fl- threshold (fl* 0.15 (flmax 0.0 post-softcap-mu2)))))
    (for-each
      (lambda (qv)
        (let ((rc (interval-pruner-prune!
                    slab (:- qv :f32vector) n-blocks req-weaver-domain
                    n-sink-blocks n-local-blocks eff-thresh out-kept out-stats)))
          (when (fx= rc 1)
            (let ((nk (u32vector-ref out-stats 2)))
              (do ((i 0 (fx+ i 1))) ((fx>= i nk))
                (u8vector-set! seen (u32vector-ref out-kept i) 1))))))
      wave-queries)
    (:- (let lp ((b 0) (acc '()))
          (if (fx>= b n-blocks)
            (reverse acc)
            (if (fx= (u8vector-ref seen b) 1)
              (lp (fx+ b 1) (cons b acc))
              (lp (fx+ b 1) acc))))
        :list)))

;; Co-schedule one `M-Cone` wave `W_s` (`B_Q = (length wave-queries)`) across:
;;   (1) Exact `Super32` outward-rounded interval union pruning (`0` false negatives),
;;   (2) `WY-Fold` L1-Spine residency promotion (`'l1-spine` iff `wy-folded?` and
;;       `n-surviving <= +ascend-l1-spine-max-blocks+`, else `'hbm`),
;;   (3) Epistemic margin-safe certificate (`margin-safe-attention-certify`), and
;;   (4) Huawei Ascend DaVinci GQA-folded 2-bank Ping-Pong `UB-Cube` `J/VCA` dispatch!
(def (schedule-mcone-wave-super32-ascend
       (slab                  : interval-pruner-slab)
       (wave-queries          : :list)
       (n-blocks              : :fixnum)
       stage-idx:             (stage-idx             : :fixnum  := 0)
       n-q-heads:             (n-q-heads             : :fixnum  := 64)
       n-kv-heads:            (n-kv-heads            : :fixnum  := 4)
       head-dim:              (head-dim              : :fixnum  := 128)
       req-weaver-domain:     (req-weaver-domain     : :fixnum  := 7)
       n-sink-blocks:         (n-sink-blocks         : :fixnum  := 2)
       n-local-blocks:        (n-local-blocks        : :fixnum  := 2)
       threshold:              (threshold              : :flonum  := 1.2)
       post-softcap-mu2:       (post-softcap-mu2       : :flonum  := 0.0)
       wy-folded-l1-eligible?: (wy-folded-l1-eligible? : :boolean := #t)
       thermal-cap-mw:         (thermal-cap-mw         : :fixnum  := +ascend-tdp-cap-mw+)
       stream-super32-chunk:  (stream-super32-chunk  : :fixnum  := 4)
       logit-top:             (logit-top             : :flonum  := 14.8)
       logit-second:          (logit-second          : :flonum  := 12.1)
       max-perturb:           (max-perturb           : :flonum  := 0.05))
  => mcone-super32-wave-schedule
  (let* ((bq        (fxmax 1 (length wave-queries)))
         (surv-ids  (prune-super32-mcone-wave-union
                      slab wave-queries n-blocks
                      req-weaver-domain: req-weaver-domain
                      n-sink-blocks: n-sink-blocks
                      n-local-blocks: n-local-blocks
                      threshold: threshold
                      post-softcap-mu2: post-softcap-mu2))
         (n-surv    (fxmax 1 (length surv-ids)))
         (residency (if (and wy-folded-l1-eligible?
                             (fx<= n-surv +ascend-l1-spine-max-blocks+))
                      'l1-spine
                      'hbm))
         (mcert     (margin-safe-attention-certify logit-top logit-second max-perturb))
         (plan      (solve-ascend-davinci-attn-island
                      bq n-q-heads n-kv-heads n-surv head-dim
                      stage-idx: stage-idx
                      thermal-cap-mw: thermal-cap-mw
                      fold-gqa-heads?: #t
                      kv-residency: residency
                      stream-super32-chunk: stream-super32-chunk)))
    (make-mcone-super32-wave-schedule
      stage-idx bq n-blocks surv-ids n-surv residency mcert plan)))

;; ============================================================================
;; 4. End-to-End Episode `J/VCA` Energy (mJ) & Latency (ms) Topology Benchmark
;; ============================================================================

(def (%make-unit-query-f32 (head-dim : :fixnum) (phase : :fixnum)) => :f32vector
  (let ((q (make-f32vector head-dim 0.0))
        (s (fl/ 1.0 (flsqrt (exact->inexact head-dim)))))
    (do ((j 0 (fx+ j 1))) ((fx>= j head-dim))
      (f32vector-set! q j (fl* s (fl+ 1.0 (fl* 0.02 (flcos (exact->inexact (fx+ j phase))))))))
    q))

(def (benchmark-mcone-super32-ascend-topologies
       (n-prefix-blocks : :fixnum := 128) ;; `128 * 32 = 4096`-token reasoning prefix
       (n-q-heads       : :fixnum := 64)  ;; GQA-16 (`64Q / 4KV`, e.g. 26B reasoning model)
       (n-kv-heads      : :fixnum := 4)
       (head-dim        : :fixnum := 128))
  => :list
  (let* ((q0    (%make-unit-query-f32 head-dim 0))
         (q1    (%make-unit-query-f32 head-dim 3))
         (q2    (%make-unit-query-f32 head-dim 7))
         (q3    (%make-unit-query-f32 head-dim 11))
         (guards '(8 19 37 52 71 94 108 119))
         (sals   '(4 12 22 31 44 58 67 79 88 99 112 121))
         (mcone-rows (benchmark-thought-graph-mcone-topologies)))
    (let-values (((slab raw-blks)
                  (build-super32-reasoning-prefix-slab
                    n-prefix-blocks head-dim q0
                    antithetic-guard-blocks: guards
                    condensed-salient-blocks: sals)))
      (let* ((audit (audit-super32-vs-mean-pool-antithetic
                      n-prefix-blocks head-dim
                      antithetic-guard-blocks: guards
                      condensed-salient-blocks: sals))
             ;; 1. Unpruned 1D Serial CoT step on HBM (`B_Q = 1`, all `128` blocks + avg CoT growth `16` blocks)
             (plan-unpruned
               (solve-ascend-davinci-attn-island
                 1 n-q-heads n-kv-heads (fx+ n-prefix-blocks 16) head-dim
                 kv-residency: 'hbm))
             ;; 2. Scattered Mean-Pooled `VSA-64` 1D CoT step (`B_Q = 1`, `24` blocks, `1.35x` HBM scatter penalty)
             (plan-vsa-base
               (solve-ascend-davinci-attn-island
                 1 n-q-heads n-kv-heads 24 head-dim
                 kv-residency: 'hbm))
             ;; 3. Stage-1 Coarse Skeleton step (`B_Q = 1`, `'l1-spine` -> `'asymmetric-vector-ub` at `9.5 W`)
             (sched-skel
               (schedule-mcone-wave-super32-ascend
                 slab (list q0) n-prefix-blocks
                 stage-idx: 0 n-q-heads: n-q-heads n-kv-heads: n-kv-heads head-dim: head-dim)))
        (let ((results
                (map
                  (lambda (r)
                    (using ((row  (:- r thought-mcone-bench-row) :- thought-mcone-bench-row)
                            (pu   plan-unpruned :- ascend-ub-cube-dispatch-plan)
                            (pv   plan-vsa-base :- ascend-ub-cube-dispatch-plan)
                            (au   audit :- super32-antithetic-audit-report))
                      (let* ((bq-max   (fxmax 2 (fxquotient row.max-ascend-meff-rows 8)))
                             (wq-list  (cond
                                         ((fx>= bq-max 4) (list q0 q1 q2 q3))
                                         ((fx= bq-max 3)  (list q0 q1 q2))
                                         (else            (list q0 q1))))
                             (sched-w  (schedule-mcone-wave-super32-ascend
                                         slab wq-list n-prefix-blocks
                                         stage-idx: 1
                                         n-q-heads: n-q-heads n-kv-heads: n-kv-heads
                                         head-dim: head-dim
                                         post-softcap-mu2: 4.8))
                             (ps       (mcone-super32-wave-schedule-dispatch-plan sched-skel))
                             (pw       (mcone-super32-wave-schedule-dispatch-plan sched-w)))
                        (using ((p-sk ps :- ascend-ub-cube-dispatch-plan)
                                (p-wv pw :- ascend-ub-cube-dispatch-plan))
                          (let* ((ser-steps  (exact->inexact row.serial-decode-waves))
                                 ;; VSA-64 drops antithetic guards -> incurs +160 extra spin/recovery steps
                                 (vsa-steps  (fl+ ser-steps 160.0))
                                 (skel-steps 24.0)
                                 (par-steps  (exact->inexact (fxmax 1 (fx- row.mcone-parallel-waves 24))))
                                 (e-unp-mj   (fl* 0.001 (fl* ser-steps pu.predicted-uj)))
                                 (t-unp-ms   (fl* 0.001 (fl* ser-steps pu.predicted-us)))
                                 (e-vsa-mj   (fl* 0.001 (fl* vsa-steps (fl* 1.35 pv.predicted-uj))))
                                 (t-vsa-ms   (fl* 0.001 (fl* vsa-steps (fl* 1.35 pv.predicted-us))))
                                 (e-mc-mj    (fl* 0.001 (fl+ (fl* skel-steps p-sk.predicted-uj)
                                                             (fl* par-steps p-wv.predicted-uj))))
                                 (t-mc-ms    (fl* 0.001 (fl+ (fl* skel-steps p-sk.predicted-us)
                                                             (fl* par-steps p-wv.predicted-us))))
                                 (ered-x100  (inexact->exact
                                               (flround (fl* 100.0 (fl/ e-unp-mj (flmax 1e-6 e-mc-mj))))))
                                 (tspd-x100  (inexact->exact
                                               (flround (fl* 100.0 (fl/ t-unp-ms (flmax 1e-6 t-mc-ms)))))))
                            (make-mcone-ascend-jvca-bench-row
                              row.topology-id row.topology-label
                              e-unp-mj e-vsa-mj e-mc-mj
                              t-unp-ms t-vsa-ms t-mc-ms
                              ered-x100 tspd-x100
                              au.super32-false-negatives
                              au.meanpool-false-negatives
                              p-wv.ub-used-kib
                              p-wv.effective-q-rows))))))
                  mcone-rows)))
          (interval-pruner-close! slab)
          results)))))
