;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Cold-Peer Zero-Stall Power-of-2 GPU Residency & PSO Warmup
;;; (`runtime/residency/epistemic-session-warmup.ss`).
;;;
;;; Implements the formally proved warmup lifecycle
;;; (`TileAlignedTraceJitWarmupSafety.lean` Theorems 1, 6, 7, 9, `[RED-NEG 52..53]`):
;;;   1. Pre-compiles decode PSOs & tapes for the power-of-2 batch set
;;;      `'(1 2 4 8 16 32)` and resolves recurrent / MoE / LM-head / compact PSOs.
;;;   2. Derives target GPU batch capacity from model topology + Trace-JIT state
;;;      (`16` for dense/GDN with Trace-JIT, `8` for MoE cold — zero hardcoding).
;;;   3. Executes live GPU residency warmup for `B = 1`, `B = 4` linear, `B = 8`
;;;      readonly tree, and (when `cap >= 16`) `B = 16` linear (`save-rec = 1`)
;;;      so Cold Peer B Turn 1 Wave 1 hits 100% resident Metal PSOs & pre-sized
;;;      batch buffers with ZERO first-touch JIT compilation stall.
;;;   4. Wraps all GPU residency steps in unconditional `dynamic-wind` calling
;;;      `model-session-reset!` so `kvPos = 0` and `recPos = 0` always hold.
;;;
;;; Strictly pure Gerbil Scheme + native POO: ZERO C/FFI, ZERO `server/` imports,
;;; ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-program-waves
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-pool pre-wired-expert-slab-driver-staging
                 pre-wired-expert-slab-driver-layers pre-wired-expert-slab-driver-wave-epoch
                 pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-split-ind-batch-ready?
                 pre-wired-expert-slab-driver-shared-chunk-mode?
                 pre-wired-expert-slab-driver-quiescent-promote!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-transient-staging
                 pre-wired-transient-staging pre-wired-transient-staging?
                 pre-wired-transient-layer-live-hot
                 pre-wired-transient-staging-lumi-slab)
        (only-in :tao3k/kontinuum/runtime/wavefront/lumi-nocache-slab
                 lumi-nocache-slab lumi-nocache-slab?
                 lumi-nocache-slab-surge-cap lumi-nocache-slab-surge-live-at)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/interface ewm.)
        (only-in :tao3k/kontinuum/runtime/wavefront/expert-overlay-loader
                 expert-extract-top-candidates expert-fill-free-dynamic-layers!)
        (only-in :tao3k/kontinuum/runtime/wavefront/topic-expert-lifecycle
                 topic-lifecycle-export-sediment-records)
        (only-in :tao3k/kontinuum/runtime/config/active-snapshot
                 active-headroom-bkl-single-cb-min-cap-pct)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry
                 host-memory-telemetry-kernel-pressure-level
                 host-memory-telemetry-swapout-pages-per-s)
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-quiescent-promote-admissible?)
        (only-in :tao3k/kontinuum/std/lease/pre-wired-expert-slab-pool
                 pre-wired-pool-state pre-wired-pool-state? pre-wired-pool-complete-epoch!
                 pre-wired-pool-state-cap-per-layer pre-wired-pool-state-n-experts
                 pre-wired-pool-state-top-k pre-wired-pool-state-e2s-vec)
        (only-in :tao3k/kontinuum/runtime/wavefront/lineage-expert-hot-reloader
                 lineage-expert-reloader? lineage-expert-reloader-for-prog
                 lineage-expert-reloader-base-core-cap
                 lineage-expert-reloader-remove-overlay!)
        (only-in :tao3k/kontinuum/runtime/wavefront/logit-entropy-sensor
                 logit-entropy-sensor logit-entropy-sensor?
                 logit-entropy-sensor-supported? logit-entropy-sensor-discover!
                 logit-entropy-sensor-free! logit-entropy-sensor-poll-wave!)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack
                 c4-rewriter-stack? c4-rewriter-stack-active-logit-entropy-sensor
                 c4-rewriter-stack-set-logit-entropy-sensor!)
        (only-in :tao3k/kontinuum/runtime/wavefront/exact-lmhead-pruner
                 exact-lmhead-pruner exact-lmhead-pruner?
                 exact-lmhead-pruner-wave-nonce exact-lmhead-pruner-last-margin)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/calibrated-pruner-and-resident-dflash-policy
                 zpr-pruner-calibrated-entropy-bits)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-tree-governor
                 entropy-tree-governor? entropy-governor-observe-silicon-entropy!)
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree)

(export
  +epistemic-warmup-pow2-batches+
  epistemic-session-target-warmup-batch-cap
  epistemic-session-warmup-decode-psos!
  epistemic-session-warmup-gpu-residency!
  epistemic-session-sync-mtp-after-prefill!
  epistemic-mtp-roi-admissible-with-split-ind?
  epistemic-session-mtp-roi-admissible?
  epistemic-session-quiescent-promote-turn-end!
  epistemic-session-extract-sediment-layer-scores
  epistemic-session-premount-hydrated-topic-slots!
  epistemic-session-attach-default-entropy-hook!
  EpistemicSessionWarmup.)

(def +epistemic-warmup-pow2-batches+ '(1 2 4 8 16 32))

;; Hardware-derived target GPU batch capacity for residency warmup
;; (`TileAlignedTraceJitWarmupSafety.lean` `targetWarmupBatchCap`):
;;   - Dense / GDN with Trace-JIT enabled: `16` (`mg_qmm_q4gpu_m16` linear chain)
;;   - MoE cold or Trace-JIT disabled:      `8` (`mg_qmm_q4gpu_m8` / readonly tree)
(def (epistemic-session-target-warmup-batch-cap prog
                                                (enable-trace-jit? : :boolean := #t))
  => :fixnum
  ;; Trigger lazy topology scan (`gpu-prog-has-recurrent?`) before reading
  ;; `gpu-program-has-moe?` so fresh MoE `gpu-program` instances always report `#t`.
  (when prog (gpu-prog-has-recurrent? prog))
  (if (and enable-trace-jit? prog (not (gpu-program-has-moe? prog)))
    16
    8))

;; Pre-resolve decode PSOs & warm CPU tape cache for power-of-2 batch widths
;; so first-touch live decode waves never stall on Metal JIT compilation.
(def (epistemic-session-warmup-decode-psos! prog tenc
                                            (bs : :list := +epistemic-warmup-pow2-batches+))
  => :void
  (let ((nops (gpu-prog-op-count prog)))
    (when (fx> nops 0)
      (for-each
        (lambda (B)
          (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops B 0 #t 0))
        bs)
      (when (fx> nops 1)
        (graph-tape-compile-or-patch-concurrent-range! tenc 0 (fx- nops 1) 1 0 #f 0))
      (let ((pso-names
              (append
                '("mg_lmhead_shortlist" "mg_kv_compact_tree" "mg_compact_rows_by_plan"
                  "mg_gqa_attn_d128_b" "mg_gqa_attn_d256_b" "mg_gqa_attn_d512_b"
                  "mg_gqa_rsh_d128_b" "mg_gqa_rsh_d256_b" "mg_gqa_rsh_d512_b"
                  "mg_gqa_vgrp_d128_b" "mg_gqa_vgrp_d256_b" "mg_gqa_vgrp_d512_b")
                (if (gpu-prog-has-recurrent? prog)
                  '("mg_gdn_conv1d_silu_b" "mg_gdn_l2norm_qk_b"
                    "mg_gdn_recurrence_b" "mg_gdn_recurrence_b1"
                    "mg_gdn_recurrence_narrow_b" "mg_gdn_recurrence_tree_narrow_b")
                  '())
                (if (gpu-program-has-moe? prog)
                  '("mg_router_sel_mass_b")
                  '()))))
        (for-each
          (lambda (nm)
            (gpu-prog-resolve-pso! prog 1 nm -1 0 0 0 0))
          pso-names))))
  (void))

(def (%warm-linear-wave! prog tenc (nops : :fixnum) (B : :fixnum) (st4 : :u32vector)) => :void
  (let ((toks (make-s32vector B 0))
        (outs (make-s32vector B -1)))
    (when (fx= (gpu-prog-begin-wave! prog toks B 1 #f) 0)
      (let ((tk (graph-tape-submit-range! tenc 0 nops B 0 1 0)))
        (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
        (gpu-prog-release-tickets! prog)
        (gpu-prog-end-wave! prog B 1 0 outs st4)
        (when (gpu-prog-has-recurrent? prog)
          (gpu-prog-recur-restore-and-replay! prog 2)))))
  (void))

;; Warm live GPU shader residency & batch buffers (`B=1`, `B=4` linear, `B=8`
;; readonly tree, plus `B=16` linear `save-rec=1` when `cap >= 16`) under an
;; unconditional `dynamic-wind` `model-session-reset!` guard (`[RED-NEG 53]`).
;; Returns the target warmed batch capacity.
(def (epistemic-session-warmup-gpu-residency! sess prog tenc prn
                                              enable-trace-jit?: (enable-trace-jit? : :boolean := #t))
  => :fixnum
  (let ((cap (epistemic-session-target-warmup-batch-cap prog enable-trace-jit?)))
    (when (and (fx= (gpu-prog-pos prog) 0) (fx> (gpu-prog-op-count prog) 0))
      (dynamic-wind
        void
        (lambda ()
          (let ((m4   (make-u32vector 4 0))
                (st4  (make-u32vector 4 0))
                (nops (gpu-prog-op-count prog)))
            (gpu-prog-run-step! prog tenc 0 0.0 0 m4 prn)
            (gpu-prog-ensure-batch-capacity! prog cap)
            (%warm-linear-wave! prog tenc nops 4 st4)
            (let ((tok8 (make-s32vector 8 0))
                  (out8 (make-s32vector 8 -1))
                  (par8 (s32vector -1 0 1 2 0 1 2 3))
                  (kst  (make-emmu-kv-tree 64)))
              (emmu-kv-stage-tree! kst 0 tok8 par8 8 #f #f 8)
              (emmu-kv-pack-plan-u8! kst 0 1)
              (when (fx= (gpu-prog-begin-wave! prog tok8 8 1 (emmu-kv-tree-state-plan-u8 kst)) 0)
                (let ((tk (graph-tape-submit-range! tenc 0 nops 8 0 1 0)))
                  (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
                  (gpu-prog-release-tickets! prog)
                  (gpu-prog-end-wave! prog 8 1 0 out8 st4)
                  (when (gpu-prog-has-recurrent? prog)
                    (gpu-prog-recur-restore-and-replay! prog 2)))))
            ;; Warm `B = 16` linear (`save-rec = 1`) after a clean mid-reset so peak
            ;; warmup KV length stays `<= 17` even on small synthetic test graphs,
            ;; eliminating Cold Peer B's Turn-1 Metal PSO & buffer allocation stall!
            (when (fx>= cap 16)
              (model-session-reset! sess)
              (gpu-prog-run-step! prog tenc 0 0.0 0 m4 prn)
              (%warm-linear-wave! prog tenc nops 16 st4))))
        (lambda ()
          (model-session-reset! sess)
          ;; `ND-11c`: Reclaim dummy `tok = 0` residency-warmup experts from dynamic slots
          ;; `[base-core-cap .. cap - 1]` via `:gerbil-ascent` while preserving Base-Core!
          (let ((pdrv (pre-wired-expert-slab-driver-for-prog prog)))
            (when (pre-wired-expert-slab-driver? pdrv)
              (let ((pool (pre-wired-expert-slab-driver-pool pdrv)))
                (when (pre-wired-pool-state? pool)
                  (pre-wired-pool-complete-epoch! pool (pre-wired-expert-slab-driver-wave-epoch pdrv))))
              (unless (pre-wired-expert-slab-driver-shared-chunk-mode? pdrv)
                (lineage-expert-reloader-remove-overlay! prog 'gpu-residency-warmup max-removes-per-layer: 64)))))))
    cap))

;; Synchronize native GGUF MTP head (`blk.N.nextn`) prompt KV cache and
;; `last-slot` right after `epistemic-chat-begin-turn-tokens!` prefills `del-n`
;; tokens (`MGS-3`: restores `mtpKvPos == mainKvPos` before Turn k Wave 1).
(def (epistemic-session-sync-mtp-after-prefill! sess (s32 : :s32vector)
                                                (eff-st : :fixnum) (del-n : :fixnum)) => :void
  (when (and (model-session-mtp-draft-fn sess) (fx> del-n 0))
    (let ((n (s32vector-length s32)))
      (when (fx= eff-st 0)
        (let ((pids (let lp ((i 0) (acc '()))
                      (if (fx>= i n) (reverse acc) (lp (fx+ i 1) (cons (s32vector-ref s32 i) acc))))))
          (model-session-mtp-reset! sess pids)))
      (let* ((last-cb (if (fx<= del-n 2048) del-n (let ((r (fxremainder del-n 2048))) (if (fx= r 0) 2048 r))))
             (c0      (fx- (fx+ eff-st del-n) last-cb))
             (mc      (fxmin last-cb (fxmax 0 (fx- (fx- n 2) c0)))))
        (if (fx> mc 0)
          (let ((min2 (make-s32vector mc 0)))
            (do ((j 0 (fx+ j 1))) ((fx>= j mc))
              (s32vector-set! min2 j (s32vector-ref s32 (fx+ c0 (fx+ j 1)))))
            (model-session-mtp-prefill-chunk! sess min2 mc c0 (fx- last-cb 1)))
          (model-session-mtp-prefill-chunk! sess '#s32() 0 c0 (fx- last-cb 1))))))
  (void))

;; Pure Lean-bound native MTP ROI admissibility (`mtpRoiAdmissibleWithSplitInd`
;; in `PhaseADeterministicLeverageSafety.lean`):
;;   - In-RAM Strided: always admissible (0 cold-expert misses).
;;   - Over-RAM with 1-CB Split-Indirect `B = 2..8`: admits above `split-bkl-min-pct`
;;     (default `28%`, unlocking native GGUF MTP heads on 35B Over-RAM models).
;;   - Legacy non-split Over-RAM: preserves `legacy-min-pct` (`50%`) guard.
(def (epistemic-mtp-roi-admissible-with-split-ind?
       (inram-strided? : :boolean)
       (split-ind-batch-ready? : :boolean)
       (cap : :fixnum)
       (E : :fixnum)
       (split-bkl-min-pct : :fixnum := 28)
       (legacy-min-pct : :fixnum := 50)) => :boolean
  (cond
    (inram-strided? #t)
    ((fx<= E 0) #t)
    (split-ind-batch-ready? (fx>= (fx* cap 100) (fx* E split-bkl-min-pct)))
    (else (fx>= (fx* cap 100) (fx* E legacy-min-pct)))))

(def (epistemic-session-mtp-roi-admissible? prog (min-pct : :fixnum := 50)) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (cond
      ((not (pre-wired-expert-slab-driver? pdrv)) #t)
      ((pre-wired-expert-slab-driver-inram-strided? pdrv) #t)
      (else
       (let ((pool (pre-wired-expert-slab-driver-pool pdrv)))
         (if (not (pre-wired-pool-state? pool))
           #t
           (let* ((cap    (pre-wired-pool-state-cap-per-layer (:- pool pre-wired-pool-state)))
                  (E      (pre-wired-pool-state-n-experts     (:- pool pre-wired-pool-state)))
                  (top-k  (fxmax 1 (pre-wired-pool-state-top-k (:- pool pre-wired-pool-state))))
                  (stg    (pre-wired-expert-slab-driver-staging pdrv))
                  (lslab  (and (pre-wired-transient-staging? stg)
                               (pre-wired-transient-staging-lumi-slab (:- stg pre-wired-transient-staging))))
                  (sg-cap (if (lumi-nocache-slab? lslab) (lumi-nocache-slab-surge-cap (:- lslab lumi-nocache-slab)) 0))
                  (sg-liv (lumi-nocache-slab-surge-live-at lslab 0))
                  (eff-c  (ewm.srm-effective-residency cap sg-cap E))
                  (sp-b?  (pre-wired-expert-slab-driver-split-ind-batch-ready? pdrv))
                  (bkl-p  (fxmax 25 (fxmin 75 (active-headroom-bkl-single-cb-min-cap-pct))))
                  (tel    (host-os-detailed-memory-telemetry))
                  (prs    (host-memory-telemetry-kernel-pressure-level tel))
                  (swp    (host-memory-telemetry-swapout-pages-per-s tel)))
             (and (fx= prs 0) (fx= swp 0)
                  (or (and sp-b? (fx>= sg-liv top-k) (fx>= eff-c (fx* top-k 2)))
                      (epistemic-mtp-roi-admissible-with-split-ind? #f sp-b? eff-c E bkl-p min-pct))))))))))

;; Quiescent turn-boundary Hot-Core promotion (`MGS-5`: runs ONLY after turn
;; completion under calm UMA headroom with `0 ms` active-decode IOMMU stall).
(def (epistemic-session-quiescent-promote-turn-end! prog (max-per-layer : :fixnum := 4)) => :fixnum
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      0
      (let* ((tel (host-os-detailed-memory-telemetry))
             (swp (host-memory-telemetry-swapout-pages-per-s tel))
             (prs (host-memory-telemetry-kernel-pressure-level tel)))
        (if (wave-gov-quiescent-promote-admissible? #t swp prs)
          (pre-wired-expert-slab-driver-quiescent-promote! pdrv max-per-layer)
          0)))))

;; Pure parser for `topic-sediment-export-records` alists (`nd13_alist_premount_free_slot_reserve_sound`):
;; aggregates per-layer `(layer-topk . (((eid . score) ...) ...))` across hydrated topic clusters
;; into `nl` dense `s32vector`s of length `E`, returning `(values sv-vec total-positive-score)`.
(def (epistemic-session-extract-sediment-layer-scores
       (recs : :list) (nl : :fixnum) (E : :fixnum))
  (let ((sv-vec (make-vector (fxmax 0 nl) #f))
        (tot    0))
    (do ((li 0 (fx+ li 1))) ((fx>= li nl))
      (vector-set! sv-vec li (make-s32vector (fxmax 0 E) 0)))
    (when (and (fx> nl 0) (fx> E 0))
      (for-each
        (lambda (rec)
          (when (pair? rec)
            (let ((lt-cell (assq 'layer-topk rec)))
              (when (and (pair? lt-cell) (list? (cdr lt-cell)))
                (let lp ((rows (cdr lt-cell)) (li 0))
                  (when (and (pair? rows) (fx< li nl))
                    (let ((row (car rows))
                          (dst (:- (vector-ref sv-vec li) :s32vector)))
                      (when (list? row)
                        (for-each
                          (lambda (pr)
                            (when (and (pair? pr) (fixnum? (car pr)) (fixnum? (cdr pr)))
                              (let ((eid (:- (car pr) :fixnum))
                                    (sc  (:- (cdr pr) :fixnum)))
                                (when (and (fx>= eid 0) (fx< eid E) (fx> sc 0))
                                  (s32vector-set! dst eid (fx+ (s32vector-ref dst eid) sc))
                                  (set! tot (fx+ tot sc))))))
                          row)))
                    (lp (cdr rows) (fx+ li 1))))))))
        recs))
    (values sv-vec tot)))

;; Pre-mount top-ranked hydrated `nd13` topic-sediment experts into FREE dynamic
;; Tier-1 slots `[bcap .. cap - 1]` during Over-RAM silence-warm (`0` evictions,
;; strictly reserves `>= 16` dynamic slots per layer for Turn-1 lazy expansion,
;; and lifts `hot0` up to `min(cap - 16, hot0 + max-per-layer)` so Split-Ind `1-CB`
;; + native `B = 2` MTP activate cleanly on Turn 1 Wave 1!).
(def (epistemic-session-premount-hydrated-topic-slots!
       prog (max-per-layer : :fixnum := 88)) => :fixnum
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if (or (not (pre-wired-expert-slab-driver? pdrv))
            (pre-wired-expert-slab-driver-inram-strided? pdrv)
            (fx<= max-per-layer 0))
      0
      (let* ((pool (pre-wired-expert-slab-driver-pool pdrv))
             (stg  (pre-wired-expert-slab-driver-staging pdrv))
             (lays (pre-wired-expert-slab-driver-layers pdrv))
             (rel  (lineage-expert-reloader-for-prog prog))
             (nl   (if (vector? lays) (vector-length lays) 0))
             (cap  (if (pre-wired-pool-state? pool) (pre-wired-pool-state-cap-per-layer pool) 0))
             (E    (if (pre-wired-pool-state? pool) (pre-wired-pool-state-n-experts pool) 0))
             (bcap (if (lineage-expert-reloader? rel) (lineage-expert-reloader-base-core-cap rel) (fxquotient cap 2)))
             (hot0 (if (pre-wired-transient-staging? stg) (pre-wired-transient-layer-live-hot stg 0) 0))
             (recs (if (and (fx> nl 0) (fx> E 0) (fx> cap 16))
                     (topic-lifecycle-export-sediment-records prog)
                     '()))
             ;; Strictly reserve `>= 16` free dynamic slots per layer (`cap - 16`).
             (avail (fxmax 0 (fx- (fxmax 0 (fx- cap 16)) hot0)))
             (want  (fxmin max-per-layer avail)))
        (if (or (null? recs) (fx<= want 0))
          0
          (let-values (((sv-vec tot) (epistemic-session-extract-sediment-layer-scores recs nl E)))
            (if (fx<= tot 0)
              0
              (let ((lvec (make-vector nl '()))
                    (e2sv (pre-wired-pool-state-e2s-vec pool)))
                ;; `SMH-4b`: Zero already-resident Tier-1 experts (`e2s[ei] >= 0`) BEFORE
                ;; extracting top `want` candidates so Base-Core overlap never truncates
                ;; authorized dynamic premount slots (strictly preserves `>= 16` reserve!).
                (do ((li 0 (fx+ li 1))) ((fx>= li nl))
                  (let ((sv  (:- (vector-ref sv-vec li) :s32vector))
                        (e2s (and (vector? e2sv) (fx< li (vector-length e2sv))
                                  (:- (vector-ref e2sv li) :s32vector))))
                    (when e2s
                      (do ((ei 0 (fx+ ei 1))) ((fx>= ei E))
                        (when (fx>= (s32vector-ref e2s ei) 0)
                          (s32vector-set! sv ei 0))))
                    (vector-set! lvec li
                      (map car (expert-extract-top-candidates sv E 1 (fxmin E want))))))
                (expert-fill-free-dynamic-layers! pdrv nl E bcap lvec want)))))))))

;; Attach Law 1 `LogitEntropySensor.` (`528 B` GPU footprint) onto `c4stk` and build
;; the default zero-blind-spot dual-sensor wave hook (`RFC-0007` `SC-2`):
;; prefers fresh `LogitEntropySensor.` (`gpuWaves > lastSeenGpuWaves`), falling back
;; to fresh `ExactBitplaneLmHeadPruner.` exact margin on `B = 1` pruned steps, and
;; feeds `entropy-governor-observe-silicon-entropy!` so `live-h-valid? = #t` by default.
(def (epistemic-session-attach-default-entropy-hook! prog tenc c4stk prn egov)
  (let* ((existing (and (c4-rewriter-stack? c4stk)
                        (c4-rewriter-stack-active-logit-entropy-sensor c4stk)))
         (sens     (cond
                     ((logit-entropy-sensor? existing) existing)
                     ((and prog tenc (c4-rewriter-stack? c4stk))
                      (let ((s (logit-entropy-sensor-discover! prog)))
                        (if (and (logit-entropy-sensor? s)
                                 (logit-entropy-sensor-supported? (:- s logit-entropy-sensor)))
                          (begin
                            (c4-rewriter-stack-set-logit-entropy-sensor!
                              c4stk tenc (:- s logit-entropy-sensor))
                            s)
                          (begin
                            (when (logit-entropy-sensor? s)
                              (logit-entropy-sensor-free! (:- s logit-entropy-sensor)))
                            #f))))
                     (else #f)))
         (has-p?   (exact-lmhead-pruner? prn)))
    (if (or (not (entropy-tree-governor? egov)) (and (not sens) (not has-p?)))
      #f
      (let ((last-pn (if has-p? (exact-lmhead-pruner-wave-nonce (:- prn exact-lmhead-pruner)) 0)))
        (lambda (eff-b)
          (let ((s-cur (and (c4-rewriter-stack? c4stk)
                            (c4-rewriter-stack-active-logit-entropy-sensor c4stk))))
            (let-values (((fresh? _max-h spine-h _min-mrg)
                          (if (logit-entropy-sensor? s-cur)
                            (logit-entropy-sensor-poll-wave! (:- s-cur logit-entropy-sensor) eff-b)
                            (values #f 0.0 0.0 0.0))))
              (if fresh?
                (entropy-governor-observe-silicon-entropy! egov spine-h)
                (when has-p?
                  (let* ((p   (:- prn exact-lmhead-pruner))
                         (cur (exact-lmhead-pruner-wave-nonce p)))
                    (when (fx> cur last-pn)
                      (set! last-pn cur)
                      (entropy-governor-observe-silicon-entropy!
                        egov
                        (zpr-pruner-calibrated-entropy-bits
                          (exact-lmhead-pruner-last-margin p 0))))))))))))))

(.def (EpistemicSessionWarmup. self [AlgorithmEngineBase.])
  feature-name:        'residency-pow2-gpu-session-warmup
  implementation-name: 'zero-stall-dynamic-wind-pow2-residency-warmup
  zero-ulp-exact?:     #t
  pow2-batches:        +epistemic-warmup-pow2-batches+
  target-batch-cap:    epistemic-session-target-warmup-batch-cap
  warmup-psos!:        epistemic-session-warmup-decode-psos!
  warmup-residency!:   epistemic-session-warmup-gpu-residency!)
