;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Parallel Single-Pass Block-Diffusion (`DFlash`) Speculative Drafter
;;; Runtime (`M in 1..8`, `Ld in 1..8`, `<= 384 MiB`), Per-Layer FP16 Context-KV,
;;; `Q4_0_GPU` MMA Packer, Full-Vocab AMX LM-Head, & `SB-18..20` Tap/Stash Driver.
;;; Strictly ZERO engine-side training, ZERO Python, ZERO C/FFI, ZERO `Any`.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le f32->u8v-le u8-put-u32-le! pack-gpu-dispatch-256b!)
        :tao3k/kontinuum/std/contracts/objects :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec)
        :tao3k/kontinuum/runtime/wavefront/device-program :tao3k/kontinuum/runtime/wavefront/graph-dispatch-encoder
        (only-in :tao3k/kontinuum/runtime/wavefront/oopp-wave-planner current-oopp-active-tail-cap)
        (only-in :tao3k/kontinuum/runtime/wavefront/composable-rewriter-stack c4-register-post-tap-hook!)
        (only-in :tao3k/kontinuum/runtime/wavefront/pre-wired-expert-slab-driver
                 pre-wired-expert-slab-driver? pre-wired-expert-slab-driver-for-prog
                 pre-wired-expert-slab-driver-cert-kind pre-wired-expert-slab-driver-inram-strided?
                 pre-wired-expert-slab-driver-coal-ready?)
        "eagle-keg3-codec.ss" "eagle-safetensors-loader.ss" "dflash-tree-builder.ss" "dflash-real-ckpt-loader.ss"
        (only-in "dflash-config-and-taps.ss" DFlashDrafterPolicy. dflash-coord-rollback-plan dflash-ground-rebase-needed?
                 dflash-prefill-ground-plan dflash-effective-chunk-tap-bounds dflash-chunk-ground-plan dflash-tap-grid-rows dflash-effective-tap-cap
                 dflash-tap-sample-fresh? dflash-frspec-q4gpu-pack-admissible? dflash-effective-step-obs-ms)
        "features/jacobi-lookahead/types.ss" "features/jacobi-lookahead/engine.ss"
        "speculative-roi-gate.ss"
        (only-in "features/jacobi-lookahead/shannon-bpat-optimality-policy.ss"
                 shannon-bpat-dflash-cal-scale-milli shannon-bpat-dflash-canary-backoff-next
                 shannon-bpat-marginal-cold-expert-admissible?)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))
(export +dflash-max-ram-mb+ +dflash-default-block-size+ (struct-out dflash-layer-bufs) (struct-out dflash-block-engine)
        dflash-select-entropy-gated-span dflash-build-entropy-tree! dflash-build-synthetic-safetensors dflash-resolve-companion-path
        dflash-engine-create dflash-engine-load-safetensors! dflash-engine-set-frspec-shortlist! dflash-engine-refresh-frspec!
        dflash-engine-install-tap-hook! dflash-engine-ground-context! dflash-engine-ground-context-span! dflash-engine-ground-context-rows!
        dflash-engine-on-prefill-chunk! dflash-engine-sync-prefill-context! dflash-engine-rollback-ctx! dflash-engine-veto-periodic-loop!
        dflash-engine-sample-tap-hamming-dist! dflash-tap-hamming-sample-admissible? dflash-engine-propose-block! dflash-engine-propose-tree! dflash-engine-commit-wave!
        dflash-engine-roi-admit? dflash-engine-roi-observe! dflash-engine-reset-roi-gate!
        dflash-renewal-reward-ms-per-tok
        dflash-warm-splitk-ctx
        dflash-clean-obs-update-admissible?
        dflash-attn-regime-bucket
        dflash-tape-patch-safe?
        dflash-init-tau-b2
        dflash-init-tau-b4
        dflash-init-tau-b8
        dflash-init-tau-b16
        dflash-effective-cert-rank
        dflash-asymmetric-tau-lane
        dflash-unified-asymmetric-tau-lane
        dflash-prefetch-reuse-admissible?
        dflash-init-tau-for-cert
        dflash-init-tau-for-regime
        dflash-frspec-head-size
        dflash-plan-frspec-tail-pin!
        dflash-pure-verify-wave-ms
        dflash-topk-splitk-count
        dflash-tree-node-cold-byte-admissible?
        dflash-engine-observe-cert-tau!
        dflash-engine-clear-telemetry!
        dflash-fifo-pipeline-safe?
        dflash-async-ground-write-safe?
        dflash-tap-scatter-b-imm-offset
        dflash-effective-cal-scale
        dflash-engine-reset! dflash-engine-stats dflash-engine->sub-ms-draft-slot DFlashBlockDrafter.)

;; Pure Lean-bound single-calibration non-compounding selector
;; (`shannon_prefill_deadline_warm_prime_and_single_cal_sound`):
;; once `total-blocks >= 4`, live `diff-cal-q16` directly calibrates `el-raw`
;; against observed `n-acc / el-raw`; returning `1.0` prevents double-discounting
;; `cal-scale * diff-cal-q16` that causes false entropy blocks and canary sleeps.
(def (dflash-effective-cal-scale (emp-p-milli : :fixnum) (total-blocks : :fixnum)) => :flonum
  (if (fx>= total-blocks 4)
    1.0
    (fl/ (:- (exact->inexact (shannon-bpat-dflash-cal-scale-milli emp-p-milli)) :flonum) 1000.0)))

;; Pure Lean-bound serial FIFO GPU queue stash-flush pipelining predicate
;; (`shannon_adaptive_gg_superwave_and_fifo_pipeline_sound`):
;; pipelining stash-flush asynchronously right before a waited barrier CB on the
;; exact same FIFO command queue cuts host waits `2 -> 1` while preserving causal order.
(def (dflash-fifo-pipeline-safe?
       (same-fifo-queue? : :boolean) (flush-seq : :fixnum)
       (bar-seq : :fixnum) (stash-n : :fixnum) (host-waits : :fixnum)) => :boolean
  (and same-fifo-queue?
       (fx> stash-n 0)
       (fx< flush-seq bar-seq)
       (fx= host-waits 1)))

;; Pure Lean-bound async DFlash context-grounding `acc-idx` hazard-freedom guard
;; (`shannon_q40_coalesced_ind_and_async_dflash_ground_sound`):
;; forbids overwriting `acc-idx` on the host while an unwaited async ground ticket is live
;; unless the ticket is drained first.
(def (dflash-async-ground-write-safe?
       (pending-tk-valid? : :boolean)
       (needs-acc-idx-write? : :boolean)
       (drained-before-write? : :boolean)) => :boolean
  (or (not needs-acc-idx-write?)
      (not pending-tk-valid?)
      drained-before-write?))

;; Pure Lean-bound isolated target-verify wave timing (`dflash_pure_verify_tau_and_coordinator_mirror_sound`):
;; sampled strictly `[t-ver0-us .. t-ver1-us]` around `jacobi-device-exec-wave!` so `tau(B)`
;; is provably invariant to DFlash draft and stash-flush GPU sync durations.
(def (dflash-pure-verify-wave-ms (t-ver0-us : :flonum) (t-ver1-us : :flonum)) => :flonum
  (flmax 1.0 (fl/ (flmax 0.0 (fl- t-ver1-us t-ver0-us)) 1000.0)))

;; Pure Lean-bound adaptive Split-K chunk count (`dflash_splitk_partitioned_entropy_merge_exact_sound`):
;; `S = clamp(cdiv(K_fr, 2048), 1, 32)` (ZERO hardcoded GPU core count; <= 8 regs/thread for K_fr <= 65536).
(def (dflash-topk-splitk-count (k-fr : :fixnum)) => :fixnum
  (fxmax 1 (fxmin 32 (fxquotient (fx+ (fxmax 1 k-fr) 2047) 2048))))

;; Pure Lean-bound DFlash cold-byte tree filter (`delimited_control_http_purity_adaptive_headroom_and_dflash_cold_filter_sound`):
;; In-RAM Strided (`inram-strided? = #t`) executes with ZERO pruning overhead;
;; Over-RAM / Elastic-VMM (`inram-strided? = #f`) delegates to `shannon-bpat-marginal-cold-expert-admissible?`,
;; preserving depth-0 `0-ULP` anchors while pruning low-probability cold-DMA forks pre-verify!
(def (dflash-tree-node-cold-byte-admissible?
       (inram-strided? : :boolean)
       (depth : :fixnum)
       (is-fork? : :boolean)
       (prob : :flonum)
       (base-bytes : :fixnum := 2000)
       (delta-compute-bytes : :fixnum := 200)
       (d-cold-spine : :fixnum := 1)
       (d-cold-fork : :fixnum := 3)
       (exp-bytes : :fixnum := 2)
       (rho-tier-bps : :fixnum := 500000)
       (min-gain-bps : :fixnum := 10300)) => :boolean
  (if inram-strided?
    #t
    (let ((pi-bps (fxmax 0 (fxmin 10000 (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 prob)) 10000.0))))))
          (d-cold (if is-fork? d-cold-fork d-cold-spine)))
      (shannon-bpat-marginal-cold-expert-admissible?
        depth pi-bps base-bytes delta-compute-bytes d-cold exp-bytes rho-tier-bps min-gain-bps))))

;; Pure Lean-bound Split-K DFlash warm-prime context length (`inram_prewarm_closure_sound`):
;; primes `p-bidir-sw-amx-sk` + `p-bidir-sw-sk-red` (`ctx >= 64`) during load/warm
;; instead of triggering a 106ms Metal PSO compile spike on live Wave 0!
(def (dflash-warm-splitk-ctx (real-mtap? : :boolean) (max-ctx : :fixnum) (block-size : :fixnum)) => :fixnum
  (if (and real-mtap? (fx>= max-ctx (fx+ 128 block-size))) 128 0))

;; Pure Lean-bound guard (`dflash_cold_compile_never_poisons_clean_obs`):
;; steady-state `clean-diff-ms-ewma` may ONLY be updated on warm tape-cache hits
;; with zero queued async context-grounding CBs, eliminating cold PSO compile poisoning.
(def (dflash-clean-obs-update-admissible? (tape-hit? : :boolean) (had-pend? : :boolean)) => :boolean
  (and tape-hit? (not had-pend?)))

;; Pure Lean-bound In-RAM Strided vs Over-RAM `DFlash` initial `tau(B)` priors & cert-rank invariance
;; (`dflash_inram_cert_invariant_tau_and_reset_persistence_sound`):
;; On In-RAM Strided (`stage_copies == 0`), all certificate ranks execute identical exact GPU kernels,
;; so `tau(B)` collapses onto shared lane `0` (breaking the `rk=2` `2.55/3.45` exploration deadlock!);
;; on Over-RAM staging (`inram-strided? = #f`), strict cert-rank isolation (`0/1/2`) is preserved.
(def (dflash-init-tau-b2 (inram-strided? : :boolean)) => :flonum (if inram-strided? 1.25 1.55))
(def (dflash-init-tau-b4 (inram-strided? : :boolean)) => :flonum (if inram-strided? 1.70 2.05))
(def (dflash-init-tau-b8 (inram-strided? : :boolean)) => :flonum (if inram-strided? 2.40 2.70))
(def (dflash-init-tau-b16 (inram-strided? : :boolean)) => :flonum (if inram-strided? 2.90 3.55))

(def (dflash-effective-cert-rank (inram-strided? : :boolean) (cert-rank : :fixnum)) => :fixnum
  (if inram-strided?
    0
    (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))

;; Pure Lean-bound Regime-Stratified Asymmetric Tau Lane (`AsymmetricRegimeDecouplingSafety.lean`):
;; Keeps `BoundedKl (0)`, `ArgmaxInvariant (1)`, and `ZeroUlpExact (2)` strictly isolated
;; whenever In-RAM Asymmetric Wave-Union (`inram-strided? && coal-ready?`) OR Over-RAM is active,
;; preventing occasional `ZeroUlpExact` snaps from poisoning `BoundedKl` Wave-Union `tau(B)`.
(def (dflash-asymmetric-tau-lane (inram-strided? : :boolean)
                                 (coal-ready? : :boolean)
                                 (cert-rank : :fixnum)) => :fixnum
  (if (and inram-strided? (not coal-ready?))
    0
    (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))

;; Pure Lean-bound Unified Asymmetric Tau Lane (`UnifiedDecodeParityAndGovernanceSafety.lean`):
;; Under In-RAM Strided + Coalesced Root-Exact Wave-Union, both `BoundedKl (0)` and
;; `ArgmaxInvariant (1)` execute the identical `u_cap` bounded coalesced MoE kernel
;; (Row 0 0-ULP exact), so both collapse onto shared lane `0` (eliminating mid-turn
;; margin-snap tau inflation and false `eblk`), while `ZeroUlpExact (2)` (unbounded
;; experts) stays strictly isolated on lane `2`. Over-RAM preserves all 3 lanes.
(def (dflash-unified-asymmetric-tau-lane (inram-strided? : :boolean)
                                         (coal-ready? : :boolean)
                                         (cert-rank : :fixnum)) => :fixnum
  (cond
    ((and inram-strided? coal-ready?)
     (if (fx>= cert-rank 2) 2 0))
    (inram-strided? 0)
    (else
     (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2)))))

;; Pure Lean-bound Async Post-Commit Prefetch Coherence Guard
;; (`UnifiedDecodeParityAndGovernanceSafety.lean`: `prefetchReuseAdmissible`):
;; Admits prefetched block diffusion strictly iff valid, ticket live, anchor matches,
;; context epoch unchanged, pending stash empty, and neither stability veto nor hard escape intervened.
(def (dflash-prefetch-reuse-admissible?
       (valid? : :boolean)
       (pf-anchor : :fixnum)
       (pf-epoch : :fixnum)
       (pf-tk : :fixnum)
       (req-anchor : :fixnum)
       (req-epoch : :fixnum)
       (pending-stash : :fixnum)
       (veto-active? : :boolean)
       (hard-escape? : :boolean)) => :boolean
  (and valid?
       (fx>= pf-tk 0)
       (fx= pf-anchor req-anchor)
       (fx= pf-epoch req-epoch)
       (fx= pending-stash 0)
       (not veto-active?)
       (not hard-escape?)))

(def (dflash-init-tau-for-cert (inram-strided? : :boolean) (cert-rank : :fixnum) (width-bucket : :fixnum)) => :flonum
  (let ((eff (dflash-effective-cert-rank inram-strided? cert-rank)))
    (cond
      ((fx<= width-bucket 2)
       (if inram-strided? (dflash-init-tau-b2 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b2 #f)) ((fx= eff 1) 1.75) (else 1.60))))
      ((fx<= width-bucket 4)
       (if inram-strided? (dflash-init-tau-b4 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b4 #f)) ((fx= eff 1) 2.35) (else 2.55))))
      ((fx<= width-bucket 8)
       (if inram-strided? (dflash-init-tau-b8 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b8 #f)) ((fx= eff 1) 3.15) (else 3.45))))
      (else
       (if inram-strided? (dflash-init-tau-b16 #t)
         (cond ((fx= eff 0) (dflash-init-tau-b16 #f)) ((fx= eff 1) 4.05) (else 4.45)))))))

;; Regime-calibrated double-monotone `tau(lane, B)` initial priors
;; (`dflashInitTauForRegimeMilli` / `dflashInitTauQuadCoalMilli` in Lean 4).
(def (dflash-init-tau-for-regime (inram-strided? : :boolean)
                                 (coal-ready? : :boolean)
                                 (cert-rank : :fixnum)
                                 (width-bucket : :fixnum)) => :flonum
  (if (and inram-strided? coal-ready?)
    (let ((lane (dflash-asymmetric-tau-lane #t #t cert-rank)))
      (cond
        ((fx<= width-bucket 2)
         (cond ((fx= lane 0) 1.25) ((fx= lane 1) 1.35) (else 1.45)))
        ((fx<= width-bucket 4)
         (cond ((fx= lane 0) 1.55) ((fx= lane 1) 1.75) (else 1.95)))
        ((fx<= width-bucket 8)
         (cond ((fx= lane 0) 1.95) ((fx= lane 1) 2.25) (else 2.55)))
        (else
         (cond ((fx= lane 0) 2.40) ((fx= lane 1) 2.80) (else 3.20)))))
    (dflash-init-tau-for-cert inram-strided? cert-rank width-bucket)))

(def (%dflash-inram-strided? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and (pre-wired-expert-slab-driver? pdrv)
         (pre-wired-expert-slab-driver-inram-strided? pdrv)
         #t)))

(def (%dflash-coal-ready? prog) => :boolean
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (and (pre-wired-expert-slab-driver? pdrv)
         (pre-wired-expert-slab-driver-coal-ready? pdrv)
         #t)))

;; Pure Lean-bound Prompt-Pinned FR-Spec Tail partition (`frspecHeadSize`):
;; preserves at least 87.5% of the shortlist (`[0 .. k-head)`) as an immutable
;; universal bilingual core while reserving `[k-head .. k-fr)` for dynamic prompt tokens.
(def (dflash-frspec-head-size (k-fr : :fixnum) (max-pin : :fixnum)) => :fixnum
  (if (and (fx>= k-fr 256) (fx>= max-pin 0) (fx<= max-pin (fxquotient k-fr 8)))
    (fx- k-fr max-pin)
    k-fr))

(def (%build-frspec-core-set (ids : :u32vector) (k-fr : :fixnum))
  (let* ((max-pin (fxmin 1024 (fxquotient k-fr 8)))
         (k-head  (dflash-frspec-head-size k-fr max-pin))
         (lim     (fxmin k-head (u32vector-length ids)))
         (ht      (make-hash-table-eqv)))
    (do ((i 0 (fx+ i 1))) ((fx>= i lim) ht)
      (hash-put! ht (u32vector-ref ids i) #t))))

;; Pure in-place set-idempotent tail planner (`AsymmetricRegimeDecouplingSafety.lean`):
;; never modifies `[0 .. k-head)`, pins ONLY genuinely missing valid out-of-core prompt
;; tokens into `[k-head .. k-fr)` (so reordered prompts with the same vocabulary do 0 GPU work),
;; and returns `(values added-count changed?)`.
(def (dflash-plan-frspec-tail-pin! (ids : :u32vector) core-ht (k-fr : :fixnum)
                                   (vocab-size : :fixnum) ctx-toks)
  (let* ((max-pin (fxmin 1024 (fxquotient k-fr 8)))
         (k-head  (dflash-frspec-head-size k-fr max-pin))
         (tail-n  (fx- (fxmin k-fr (u32vector-length ids)) k-head)))
    (if (or (fx<= tail-n 0) (not (hash-table? core-ht)) (not (pair? ctx-toks)))
      (values 0 #f)
      (let ((cur-tail (make-hash-table-eqv))
            (seen     (make-hash-table-eqv))
            (want     (make-u32vector tail-n 0))
            (wn       0))
        (do ((i 0 (fx+ i 1))) ((fx>= i tail-n))
          (hash-put! cur-tail (u32vector-ref ids (fx+ k-head i)) #t))
        ;; Collect ONLY genuinely missing valid out-of-core tokens (most recent first)
        (let ((rev (reverse ctx-toks)))
          (let lp ((xs rev))
            (when (and (pair? xs) (fx< wn tail-n))
              (let ((tk (car xs)))
                (when (and (fixnum? tk) (fx>= tk 0) (fx< tk vocab-size)
                           (not (hash-key? core-ht tk))
                           (not (hash-key? cur-tail tk))
                           (not (hash-key? seen tk)))
                  (hash-put! seen tk #t)
                  (u32vector-set! want wn tk)
                  (set! wn (fx+ wn 1))))
              (lp (cdr xs)))))
        (if (fx<= wn 0)
          (values 0 #f)
          (let ((filled wn))
            ;; Preserve existing tail entries after the newly pinned tokens
            (do ((i 0 (fx+ i 1))) ((or (fx>= i tail-n) (fx>= filled tail-n)))
              (let ((old-tk (u32vector-ref ids (fx+ k-head i))))
                (when (and (not (hash-key? core-ht old-tk))
                           (not (hash-key? seen old-tk)))
                  (hash-put! seen old-tk #t)
                  (u32vector-set! want filled old-tk)
                  (set! filled (fx+ filled 1)))))
            (do ((i 0 (fx+ i 1))) ((fx>= i filled))
              (u32vector-set! ids (fx+ k-head i) (u32vector-ref want i)))
            (values wn #t)))))))

;; Pure Lean-bound cached diffusion tape regime & patch bounds (`dflash_cached_tape_patch_exact_sound`):
;; strictly separates `ctx < 64` (0), `64 <= ctx < 128` (`nsp = 2`, 1), and `ctx >= 128` (`nsp = 4`, 2).
(def (dflash-attn-regime-bucket (real-mtap? : :boolean) (has-splitk? : :boolean) (ctx-len : :fixnum)) => :fixnum
  (cond
    ((and real-mtap? has-splitk? (fx>= ctx-len 128)) 2)
    ((and real-mtap? has-splitk? (fx>= ctx-len 64))  1)
    (else 0)))

(def (dflash-tape-patch-safe? (tape-bytes : :fixnum) (patch-off : :fixnum)) => :boolean
  (and (fx>= patch-off 0) (fx<= (fx+ patch-off 4) tape-bytes)))

;; Pure Lean-bound immediate byte offset for `B` (slot 1 after `H` at slot 0 = 176)
;; in 256-byte `GpuDispatch` records for `mg_dflash_tap_scatter_f16`:
;; `176 + 4 * 1 = 180` (refuting the `176` dyadic-patch corruption of `H := B`!).
(def (dflash-tap-scatter-b-imm-offset) => :fixnum
  (fx+ 176 (fx* 4 1)))

(def +dflash-max-ram-mb+ 384) (def +dflash-default-block-size+ 8)
(def +dflash-tap-max-rows+ 128) (def +dflash-real-tap-max-rows+ 448)
(def +dflash-stash-base+ 448) (def +dflash-stash-cap+ 64) (def +dflash-tap-buf-rows+ 512)
(def +dflash-ground-chunk-rows+ 64) (def +dflash-max-frspec-k+ 32768) (def +dflash-q4gpu-tile-bytes+ 1152)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (host-clock-now-s)))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))
(def (%pack1d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(defstruct dflash-layer-bufs
  ((wn-attn : :fixnum) (w-qkv : :fixnum) (w-kv : :fixnum) (wn-q : :fixnum) (wn-k : :fixnum)
   (w-o : :fixnum) (wn-ffn : :fixnum) (w-gate : :fixnum) (w-up : :fixnum) (w-down : :fixnum)
   (ctx-k : :fixnum) (ctx-v : :fixnum) (win-len : :fixnum))
  transparent: #t final: #t)

(defstruct dflash-block-engine
  (prog (taps : eagle-hidden-taps) (governor : entropy-tree-governor)
   (has-weights? : :boolean) (packed-q4gpu? : :boolean) (real-mtap? : :boolean)
   (fc-packed-q4gpu? : :boolean) (use-full-vocab? : :boolean)
   (H : :fixnum) (I-d : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
   (n-layers : :fixnum) (block-size : :fixnum) (max-ctx : :fixnum) (ctx-len : :fixnum)
   (K-fr : :fixnum) (max-ram-mb : :fixnum) (max-obs-frac : :flonum) (eps : :flonum) (rope-theta : :flonum)
   (ram-mb : :fixnum) (tap-valid? : :boolean) (fc-in-mult : :fixnum)
   (mask-stride : :fixnum) (mask-token-id : :fixnum) (act-kind : :fixnum) (target-layer-ids : :t) (frspec-ids-u32 : :u32vector)
   (w-fc-bid : :fixnum) (wn-hid-bid : :fixnum) (w-ctx-kv-bid : :fixnum)
   (wn-ctx-k-bid : :fixnum) (mask-emb-bid : :fixnum) (wn-out-bid : :fixnum) (layers : :vector)
   (tap-lo-bid : :fixnum) (tap-mid-bid : :fixnum) (tap-hi-bid : :fixnum)
   (tap-mh-f16-bid : :fixnum) (tap-max-rows : :fixnum) (pending-stash : :fixnum) (acc-idx-bid : :fixnum)
   (ctx-3h-bid : :fixnum) (ctx-h-bid : :fixnum) (ctx-kv-tmp-bid : :fixnum)
   (ctx-k-bid : :fixnum) (ctx-v-bid : :fixnum)
   (tok1-bid : :fixnum) (emb-tmp-bid : :fixnum) (blk-h-bid : :fixnum) (blk-norm-bid : :fixnum)
   (blk-qkv-bid : :fixnum) (blk-attn-bid : :fixnum) (blk-proj-bid : :fixnum) (blk-ffn-bid : :fixnum)
   (split-o-bid : :fixnum) (split-ml-bid : :fixnum)
   (frspec-ids-bid : :fixnum) (fr-q4gpu-bid : :fixnum) (logits-bid : :fixnum)
   (splitk-f32-bid : :fixnum) (splitk-u32-bid : :fixnum)
   (cbn-val-bid : :fixnum) (cbn-idx-bid : :fixnum) (cbn-n-blks : :fixnum)
   (out-toks-bid : :fixnum) (out-meta-bid : :fixnum)
   (p-tap : :fixnum) (p-concat : :fixnum) (p-ctx-concat : :fixnum) (p-embed : :fixnum)
   (p-seed : :fixnum) (p-norm : :fixnum) (p-qknorm : :fixnum) (p-lin : :fixnum) (p-glu : :fixnum)
   (p-pack-q4gpu : :fixnum) (p-q4-lin-m8 : :fixnum) (p-q4-lin-m16 : :fixnum)
   (p-q4-glu-m8 : :fixnum) (p-q4-glu-m16 : :fixnum) (p-ctx-kv : :fixnum) (p-bidir : :fixnum)
   (p-frspec : :fixnum) (p-frspec-blk : :fixnum) (p-frspec-pack : :fixnum) (p-topk : :fixnum)
   (p-topk-sk : :fixnum) (p-topk-mg : :fixnum)
   (p-bf16-q4 : :fixnum) (p-f32-q4 : :fixnum) (p-tap-sc : :fixnum) (p-gather : :fixnum) (p-ckv-f16 : :fixnum)
   (p-bidir-sw : :fixnum) (p-bidir-sw-amx : :fixnum)
   (p-bidir-sw-amx-sk : :fixnum) (p-bidir-sw-sk-red : :fixnum)
   (p-cbn-m8 : :fixnum) (p-cbn-m16 : :fixnum) (p-cbn-red : :fixnum)
   (tape-u8 : :u8vector) (host-tok1 : :u32vector) (host-acc-idx : :u32vector)
   (host-toks : :u32vector) (host-meta : :f32vector) (host-probs : :f32vector)
   (total-blocks : :fixnum) (total-proposed : :fixnum) (total-tree-forks : :fixnum)
   (entropy-blocked : :fixnum) (cooldown-rem : :fixnum) (veto-cooldown-rem : :fixnum) (backoff-h-mbits : :fixnum) (consec-blocks : :fixnum) (pre-draft-skips : :fixnum)
   (last-prop-n : :fixnum) (emp-p-ewma : :flonum) (diff-cal-q16 : :fixnum)
   (tau-b2-by-cert : :f64vector) (tau-b4-by-cert : :f64vector) (tau-b8-by-cert : :f64vector) (tau-b16-by-cert : :f64vector)
   (tau-inram-regime? : :boolean) (tau-coal-regime? : :boolean)
   (frspec-core-set : :t) (frspec-tail-repacks : :fixnum)
   (last-draft-ms : :flonum) (last-flush-ms : :flonum) (last-obs-ms : :flonum) (last-el : :flonum)
   (base-pos : :fixnum) (ctx-epoch : :fixnum) (ctx-rebases : :fixnum) (loop-vetoes : :fixnum)
   (tap-ema64 : :f32vector) (tap-cur64 : :f32vector) (tap-prev-sign64 : :u8vector) (tap-ema-init? : :boolean)
   (tap-write-epoch : :fixnum) (tap-sampled-epoch : :fixnum)
   (last-tap-rows : :fixnum) (tap-rows-min : :fixnum) (tap-rows-max : :fixnum)
   (pending-prefill-rows : :fixnum) (pending-prefill-end-pos : :fixnum)
   (pending-ground-tk : :fixnum)
   (prefetch-valid? : :boolean) (prefetch-anchor : :fixnum) (prefetch-epoch : :fixnum) (prefetch-tk : :fixnum)
   (prefetch-hits : :fixnum) (prefetch-discards : :fixnum)
   (clean-diff-ms-ewma : :flonum)
   (roi-gate : speculative-roi-gate)
   (roi-backoff-h-mbits : :fixnum)
   (diff-tape-cache : :t))
  transparent: #t final: #t)

(def (%dflash-drain-prefetch! (e : dflash-block-engine)) => :void
  (when (fx>= e.prefetch-tk 0)
    (let ((tk e.prefetch-tk))
      (set! e.prefetch-tk -1)
      (set! e.prefetch-valid? #f)
      (set! e.prefetch-anchor -1)
      (set! e.prefetch-discards (fx+ e.prefetch-discards 1))
      (gpu-prog-wait-ticket! e.prog tk)
      (gpu-prog-release-tickets! e.prog)))
  (set! e.prefetch-valid? #f)
  (void))

(def (%dflash-drain-pending-ground! (e : dflash-block-engine)) => :void
  (%dflash-drain-prefetch! e)
  (when (fx>= e.pending-ground-tk 0)
    (let ((tk e.pending-ground-tk))
      (set! e.pending-ground-tk -1)
      (gpu-prog-wait-ticket! e.prog tk)
      (gpu-prog-release-tickets! e.prog)))
  (void))

(def (%frspec-pso-for-dtype prog (dt : :fixnum) (blk? : :boolean)) => :fixnum
  (if blk?
    (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_blk_q4_0_b"))
          ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_blk_q6_k_b"))
          ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_blk_q8_0_b"))
          (else -1))
    (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_q4_0_b"))
          ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_q6_k_b"))
          ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_q8_0_b"))
          (else -1))))

(def (%cbn-pso-for-dtype prog (dt : :fixnum) (m16? : :boolean)) => :fixnum
  (cond ((fx= dt 14) (%pso1 prog (if m16? "mg_lmhead_cbn_m16_q6_k" "mg_lmhead_cbn_m8_q6_k")))
        ((fx= dt 2)  (%pso1 prog (if m16? "mg_lmhead_cbn_m16_q4_0" "mg_lmhead_cbn_m8_q4_0")))
        (else -1)))

(def (dflash-engine-create prog governor: (gov #f) block-size: (block-size : :fixnum := +dflash-default-block-size+)
                           max-ctx: (max-ctx : :fixnum := 2048) max-frspec-k: (max-frspec-k : :fixnum := 8192) frspec-ids-opt: (fr-ids-opt #f))
  (let* ((taps (discover-eagle-hidden-taps prog)) (spec (current-epistemic-collapse-think-oopp-spec))
         (mram (:- (.@ spec dflash-max-ram-mib) :fixnum))
         (mobs (fl/ (exact->inexact (:- (.@ spec dflash-max-obs-frac-pct) :fixnum)) 100.0))
         (fv?  (:- (.@ spec dflash-use-full-vocab-amx) :boolean))
         (bd   (cond ((fx>= block-size 16) 16) ((fx>= block-size 8) 8) (else 4))))
    (if (not (eagle-hidden-taps-supported? taps)) #f
      (using (tp taps :- eagle-hidden-taps)
        (let* ((H tp.hidden-dim) (V tp.vocab-size)
               (raw-k (if (and (u32vector? fr-ids-opt) (fx>= (u32vector-length fr-ids-opt) 256)) (u32vector-length fr-ids-opt) max-frspec-k))
               (kfr (fxmin V (fxmin +dflash-max-frspec-k+ (fxmax 256 (fx* (fxquotient raw-k 64) 64)))))
               (mctx (fxmax 64 (fxmin 4096 max-ctx))) (egov (or gov (create-entropy-tree-governor)))
               (p-fr (%frspec-pso-for-dtype prog tp.lm-dtype #f)) (p-frb (%frspec-pso-for-dtype prog tp.lm-dtype #t))
               (p-frpk (cond ((fx= tp.lm-dtype 2) (%pso1 prog "mg_dflash_pack_frspec_q4gpu"))
                             ((fx= tp.lm-dtype 14) (%pso1 prog "mg_dflash_pack_frspec_q6k_q4gpu")) (else -1)))
               (p-tap (%pso1 prog "mg_eagle_tap_copy_b")) (p-cat (%pso1 prog "mg_eagle_concat_norm_b1"))
               (p-ccat (%pso1 prog "mg_dflash_ctx_concat_b")) (p-emb (%pso1 prog "mg_embed_gather_b"))
               (p-seed (%pso1 prog "mg_dflash_block_seed_b")) (p-norm (%pso1 prog "mg_dflash_rmsnorm_b"))
               (p-qkn (%pso1 prog "mg_dflash_qk_rmsnorm_b")) (p-lin (%pso1 prog "mg_dflash_q4_lin_b"))
               (p-glu (%pso1 prog "mg_dflash_q4_glu_b")) (p-pk4 (%pso1 prog "mg_pack_q4_gpu_tile"))
               (p-ql8 (%pso1 prog "mg_qmm_q4gpu_m8")) (p-ql16 (%pso1 prog "mg_qmm_q4gpu_m16"))
               (p-qg8 (%pso1 prog "mg_glu_q4gpu_m8")) (p-qg16 (%pso1 prog "mg_glu_q4gpu_m16"))
               (p-ckv (%pso1 prog "mg_dflash_ctx_kv_write_b")) (p-att (%pso1 prog "mg_dflash_bidir_attn_b"))
               (p-top (%pso1 prog "mg_dflash_block_topk_entropy_b"))
               (p-tsk (%pso1 prog "mg_dflash_topk_splitk_b")) (p-tmg (%pso1 prog "mg_dflash_topk_merge_b"))
               (p-b2q (%pso1 prog "mg_dflash_bf16_to_q4_0"))
               (p-f2q (%pso1 prog "mg_dflash_f32_to_q4_0")) (p-tsc (%pso1 prog "mg_dflash_tap_scatter_f16_b"))
               (p-gth (%pso1 prog "mg_dflash_gather_f16_to_f32_b")) (p-ck16 (%pso1 prog "mg_dflash_ctx_kv_write_f16_b"))
               (p-asw (%pso1 prog "mg_dflash_bidir_attn_sw_f16_b"))
               (p-aswa (%pso1 prog "mg_dflash_bidir_attn_sw_amx_f16_b"))
               (p-aswsk (%pso1 prog "mg_dflash_bidir_attn_sw_amx_sk_f16_b"))
               (p-aswred (%pso1 prog "mg_dflash_bidir_attn_sw_sk_reduce_f16_b"))
               (p-cb8 (%cbn-pso-for-dtype prog tp.lm-dtype #f))
               (p-cb16 (%cbn-pso-for-dtype prog tp.lm-dtype #t)) (p-cbr (%pso1 prog "mg_dflash_cbn_reduce_top2_b")) (nblks (%cdiv V 32)))
          (if (or (fx< p-fr 0) (fx< p-seed 0) (fx< p-norm 0) (fx< p-lin 0) (fx< p-glu 0) (fx< p-ckv 0) (fx< p-att 0) (fx< p-top 0)) #f
            (let* ((tap-b (fx* (fx* +dflash-tap-max-rows+ H) 4)) (fr-u32 (make-u32vector kfr 0))
                   (fr-bid (gpu-prog-alloc-raw-buf! prog (fx* kfr 4) 0))
                   (use-cbn? (and fv? (fx>= p-cbr 0) (or (fx>= p-cb8 0) (fx>= p-cb16 0)))))
              (if (and (u32vector? fr-ids-opt) (fx>= (u32vector-length fr-ids-opt) kfr))
                (do ((i 0 (fx+ i 1))) ((fx>= i kfr)) (u32vector-set! fr-u32 i (u32vector-ref fr-ids-opt i)))
                (do ((i 0 (fx+ i 1))) ((fx>= i kfr)) (u32vector-set! fr-u32 i i)))
              (gpu-prog-write-u32! prog fr-bid 0 fr-u32 kfr)
              (make-dflash-block-engine
                prog taps egov #f #f #f #f use-cbn? H 0 0 0 0 0 bd mctx 0 kfr mram mobs 1e-6 1000000.0 0 #f 3 0 -1 1 #f fr-u32
                -1 -1 -1 -1 -1 -1 '#() (gpu-prog-alloc-raw-buf! prog tap-b 0) (gpu-prog-alloc-raw-buf! prog tap-b 0) (gpu-prog-alloc-raw-buf! prog tap-b 0)
                -1 +dflash-tap-max-rows+ 0 (gpu-prog-alloc-raw-buf! prog 256 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* +dflash-tap-max-rows+ (fx* 3 H)) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* +dflash-tap-max-rows+ H) 4) 0) -1 -1 -1
                (gpu-prog-alloc-raw-buf! prog 16 0) (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0) (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                -1 -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0) -1 -1 -1 fr-bid -1
                (if use-cbn? -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd kfr) 4) 0))
                (if use-cbn? -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 32) 24) 0))
                (if use-cbn? -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 32) 8) 0))
                (if use-cbn? (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd nblks) 4) 0) -1)
                (if use-cbn? (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd nblks) 4) 0) -1) nblks
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 2) 4) 0) (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 4) 4) 0)
                p-tap p-cat p-ccat p-emb p-seed p-norm p-qkn p-lin p-glu p-pk4 p-ql8 p-ql16 p-qg8 p-qg16
                p-ckv p-att p-fr p-frb p-frpk p-top p-tsk p-tmg p-b2q p-f2q p-tsc p-gth p-ck16 p-asw p-aswa p-aswsk p-aswred p-cb8 p-cb16 p-cbr
                (make-u8vector (fx* 160 +dev-disp-bytes+) 0) (make-u32vector 4 0) (make-u32vector 64 0)
                (make-u32vector (fx* bd 2) 0) (make-f32vector (fx* bd 4) 0.0) (make-f32vector bd 0.0)
                0 0 0 0 0 0 0 0 0 0 0.72 78643
                (let ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog)))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 2) (dflash-init-tau-for-regime ir? cr? 1 2) (dflash-init-tau-for-regime ir? cr? 2 2)))
                (let ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog)))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 4) (dflash-init-tau-for-regime ir? cr? 1 4) (dflash-init-tau-for-regime ir? cr? 2 4)))
                (let ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog)))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 8) (dflash-init-tau-for-regime ir? cr? 1 8) (dflash-init-tau-for-regime ir? cr? 2 8)))
                (let ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog)))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 16) (dflash-init-tau-for-regime ir? cr? 1 16) (dflash-init-tau-for-regime ir? cr? 2 16)))
                (%dflash-inram-strided? prog) (%dflash-coal-ready? prog)
                (%build-frspec-core-set fr-u32 kfr) 0
                0.0 0.0 0.0 1.0 0 1 0 0
                (make-f32vector 64 0.0) (make-f32vector 64 0.0) (make-u8vector 64 0) #f 0 0 0 0 0 0 -1 -1 #f -1 0 -1 0 0 0.0
                (make-speculative-roi-gate-from-policy
                  (if (%dflash-inram-strided? prog) InramDflashSpeculativeRoiPolicy. DflashSpeculativeRoiPolicy.))
                0
                (make-hash-table)))))))))

(def (%lookup-any idx (names : :list)) (safetensors-lookup idx names))
(def (%lookup-layer idx (pfx : :string) (l : :fixnum) (suffix : :string))
  (safetensors-lookup idx (list (string-append pfx "layers." (number->string l) "." suffix))))

(def (%embed-mask-token! (e : dflash-block-engine) (mask-tid : :fixnum) (dst-bid : :fixnum)) => :void
  (using (tp e.taps :- eagle-hidden-taps)
    (u32vector-set! e.host-tok1 0 (fxmax 0 (fxmin (fx- tp.vocab-size 1) mask-tid)))
    (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 1)
    (pack-gpu-dispatch-256b! e.tape-u8 0 +dev-disp-threads+ e.p-embed e.H 1 1 256 1 1
      `((0 ,(%h-w tp.embed-wid)) (1 ,(%h-dev dst-bid)) (2 ,(%h-dev e.tok1-bid)))
      `((3 ,(u32s->u8v-le '(1))) (4 ,(u32s->u8v-le (list e.H)))
        (5 ,(u32s->u8v-le (list tp.embed-dtype))) (6 ,(u32s->u8v-le '(1)))
        (7 ,(u32s->u8v-le (list tp.embed-scale)))))
    (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
      (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
      (gpu-prog-release-tickets! e.prog)))
  (void))

;; Zero-training HuggingFace `.safetensors` + `config.json` loader (legacy 3-tap & real M-tap).
(def (dflash-engine-load-safetensors! (eng : dflash-block-engine) path-or-u8 shortlist-u32: (shortlist-u32 #f)) => :boolean
  (using (e eng :- dflash-block-engine)
    (when (hash-table? e.diff-tape-cache) (hash-clear! e.diff-tape-cache))
    (let* ((src (dflash-open-st-source path-or-u8)) (cfg (dflash-read-sibling-config path-or-u8)))
      (if (not src) #f
        (let* ((idx (dflash-st-source-index src)) (H e.H)
               (pfx (cond ((safetensors-lookup idx '("layers.0.self_attn.q_proj.weight")) "")
                          ((safetensors-lookup idx '("model.layers.0.self_attn.q_proj.weight")) "model.")
                          ((safetensors-lookup idx '("dflash.layers.0.self_attn.q_proj.weight")) "dflash.") (else "")))
               (e-fc (%lookup-any idx '("fc.weight" "model.fc.weight" "dflash.fc.weight")))
               (e-hn (%lookup-any idx '("hidden_norm.weight" "model.hidden_norm.weight" "dflash.hidden_norm.weight")))
               (e-no (%lookup-any idx '("norm.weight" "model.norm.weight" "dflash.norm.weight")))
               (e-mk (%lookup-any idx '("mask_embedding.weight" "mask_embedding" "model.mask_embedding.weight" "dflash.mask_embedding")))
               (n-lay (let lp ((l 0))
                        (if (fx>= l 8) l
                          (if (and (%lookup-layer idx pfx l "self_attn.q_proj.weight") (%lookup-layer idx pfx l "mlp.gate_proj.weight")) (lp (fx+ l 1)) l)))))
          (if (or (fx<= n-lay 0) (not e-fc)) #f
            (let* ((e-q0 (%lookup-layer idx pfx 0 "self_attn.q_proj.weight")) (e-k0 (%lookup-layer idx pfx 0 "self_attn.k_proj.weight"))
                   (e-g0 (%lookup-layer idx pfx 0 "mlp.gate_proj.weight")) (e-qn0 (%lookup-layer idx pfx 0 "self_attn.q_norm.weight"))
                   (qdim (:- (car (safetensors-tensor-entry-shape e-q0)) :fixnum)) (kvdim (:- (car (safetensors-tensor-entry-shape e-k0)) :fixnum))
                   (Id (:- (car (safetensors-tensor-entry-shape e-g0)) :fixnum)) (fc-c (:- (cadr (safetensors-tensor-entry-shape e-fc)) :fixnum))
                   (hd (cond (e-qn0 (:- (car (safetensors-tensor-entry-shape e-qn0)) :fixnum))
                             ((and (fx= (fxmodulo kvdim 256) 0) (fx= (fxmodulo qdim 256) 0) (fx>= qdim 4096) (fx>= kvdim 1024)) 256)
                             ((and (fx= (fxmodulo kvdim 128) 0) (fx= (fxmodulo qdim 128) 0)) 128) (else 64)))
                   (nq (fxquotient qdim hd)) (nkv (fxquotient kvdim hd)) (qkv-d (+ qdim (* 2 kvdim)))
                   (fc-m (if (and (fx> H 0) (fx= (fxmodulo fc-c H) 0)) (fxquotient fc-c H) 1))
                   (tids (dflash-ckpt-config-target-layer-ids cfg))
                   (real? (and (or (pair? tids) (fx> fc-m 3)) (fx>= fc-m 1) (fx<= fc-m 8)
                               (fx>= e.p-tap-sc 0) (fx>= e.p-gather 0) (fx>= e.p-ckv-f16 0) (fx>= e.p-bidir-sw 0)))
                   (tp e.taps)
                   (can-fr-q4? (and (not e.use-full-vocab?) (fx>= e.p-q4-lin-m8 0) (fx>= e.p-q4-lin-m16 0) (fx= (fxmodulo H 64) 0)
                                    (or (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype tp) H e.K-fr (fx>= e.p-frspec-pack 0) #t)
                                        (and (fx>= e.p-embed 0) (fx>= e.p-f32-q4 0) (fx>= e.p-pack-q4gpu 0)))))
                   (fr-q4-bytes (if can-fr-q4? (* (%cdiv e.K-fr 32) (fxquotient H 64) +dflash-q4gpu-tile-bytes+) 0))
                   (kv-extra (if real? (* n-lay (* 2 kvdim) (eagle-qrow-bytes H +eagle-dt-q4-0+)) 0))
                   (w-bytes (+ (* H (eagle-qrow-bytes fc-c +eagle-dt-q4-0+)) fr-q4-bytes kv-extra
                               (* n-lay (+ (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+)) (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+))
                                           (* 2 Id (eagle-qrow-bytes H +eagle-dt-q4-0+)) (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+))))))
                   (kv-bytes (if real? (* n-lay 2 e.max-ctx kvdim 2) (* 2 e.max-ctx kvdim 4)))
                   (tap-ex (if real? (* +dflash-tap-buf-rows+ fc-c 2) 0))
                   (ram-mb (fxmax 1 (%cdiv (+ w-bytes kv-bytes tap-ex (* 6 1048576)) 1048576)))
                   (ram-lim (if real? (fxmax +dflash-max-ram-mb+ e.max-ram-mb) 128))
                   (can-pk? (and (fx>= e.p-pack-q4gpu 0) (fx>= e.p-q4-lin-m8 0) (fx>= e.p-q4-lin-m16 0)
                                 (fx>= e.p-q4-glu-m8 0) (fx>= e.p-q4-glu-m16 0)
                                 (fx= (fxmodulo H 64) 0) (fx= (fxmodulo qdim 64) 0) (fx= (fxmodulo Id 64) 0)))
                   (fc-pk? (and can-pk? (fx= (fxmodulo fc-c 64) 0))))
              (if (or (fx> ram-mb ram-lim) (fx<= hd 0) (fx> hd 256)
                      (not (fx= (fxmodulo H 32) 0)) (not (fx= (fxmodulo Id 32) 0)) (not (fx= (fxmodulo qdim 32) 0))
                      (fx<= nq 0) (fx<= nkv 0) (fx> nkv nq))
                #f
                (let* ((max-16 (max (* H fc-c 2) (* qkv-d H 2) (* H qdim 2) (* Id H 2) (* H Id 2)))
                       (max-q4 (max (* H (eagle-qrow-bytes fc-c +eagle-dt-q4-0+)) (* qkv-d (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                    (* H (eagle-qrow-bytes qdim +eagle-dt-q4-0+)) (* Id (eagle-qrow-bytes H +eagle-dt-q4-0+))
                                    (* H (eagle-qrow-bytes Id +eagle-dt-q4-0+)) (if can-fr-q4? (* e.K-fr (eagle-qrow-bytes H +eagle-dt-q4-0+)) 0)))
                       (bf16-tmp (if (fx>= e.p-bf16-q4 0) (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-16) 0) -1))
                       (q4-tmp (if can-pk? (gpu-prog-alloc-raw-buf! e.prog (fxmax 16 max-q4) 0) -1))
                       (pk? (and can-pk? (fx>= q4-tmp 0))) (lays (make-vector n-lay #f))
                       (lsv (dflash-ckpt-config-layer-sliding-v cfg)) (sw (dflash-ckpt-config-sliding-window cfg)) (ok? #t))
                  (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l n-lay)))
                    (let* ((eq (%lookup-layer idx pfx l "self_attn.q_proj.weight")) (ek (%lookup-layer idx pfx l "self_attn.k_proj.weight"))
                           (ev (%lookup-layer idx pfx l "self_attn.v_proj.weight")) (eo (%lookup-layer idx pfx l "self_attn.o_proj.weight"))
                           (eg (%lookup-layer idx pfx l "mlp.gate_proj.weight")) (eu (%lookup-layer idx pfx l "mlp.up_proj.weight"))
                           (ed (%lookup-layer idx pfx l "mlp.down_proj.weight")) (na (%lookup-layer idx pfx l "input_layernorm.weight"))
                           (nf (%lookup-layer idx pfx l "post_attention_layernorm.weight"))
                           (nqw (%lookup-layer idx pfx l "self_attn.q_norm.weight")) (nkw (%lookup-layer idx pfx l "self_attn.k_norm.weight"))
                           (is-sw? (and (fx< l (vector-length lsv)) (vector-ref lsv l))))
                      (if (not (and eq ek ev eo eg eu ed)) (set! ok? #f)
                        (vector-set! lays l
                          (make-dflash-layer-bufs
                            (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src na H))
                            (dflash-src-upload-q4gpu! e.prog src (list eq ek ev) pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8)
                            (if real? (dflash-src-upload-q4gpu! e.prog src (list ek ev) pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8) -1)
                            (if nqw (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src nqw hd)) -1)
                            (if nkw (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src nkw hd)) -1)
                            (dflash-src-upload-q4gpu! e.prog src (list eo) pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8)
                            (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src nf H))
                            (dflash-src-upload-q4gpu! e.prog src (list eg) pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8)
                            (dflash-src-upload-q4gpu! e.prog src (list eu) pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8)
                            (dflash-src-upload-q4gpu! e.prog src (list ed) pk? e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8)
                            (if real? (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 2) 0) -1)
                            (if real? (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 2) 0) -1)
                            (if (and real? is-sw? (fx> sw 0)) sw 0))))))
                  (let ((w-fc (and ok? (dflash-src-upload-q4gpu! e.prog src (list e-fc) (and real? fc-pk? pk?) e.p-bf16-q4 e.p-pack-q4gpu bf16-tmp q4-tmp e.tape-u8))))
                    (if (not ok?)
                      (begin (when (fx>= bf16-tmp 0) (gpu-prog-free-buf! e.prog bf16-tmp)) (when (fx>= q4-tmp 0) (gpu-prog-free-buf! e.prog q4-tmp)) #f)
                      (let* ((ek0 (%lookup-layer idx pfx 0 "self_attn.k_proj.weight")) (ev0 (%lookup-layer idx pfx 0 "self_attn.v_proj.weight"))
                             (e-ck (%lookup-any idx '("ctx_k_proj.weight" "model.ctx_k_proj.weight" "dflash.ctx_k_proj.weight")))
                             (e-cv (%lookup-any idx '("ctx_v_proj.weight" "model.ctx_v_proj.weight" "dflash.ctx_v_proj.weight")))
                             (m-sh (and e-mk (safetensors-tensor-entry-shape e-mk)))
                             (m-rows (if (and m-sh (pair? (cdr m-sh))) (:- (car m-sh) :fixnum) 1))
                             (mtid (dflash-ckpt-config-mask-token-id cfg))
                             (m-bid (if e-mk (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src e-mk (* m-rows H)))
                                      (let ((mb (gpu-prog-alloc-raw-buf! e.prog (fx* H 4) 0)))
                                        (if (and (fx>= mtid 0) (fx>= e.p-embed 0) (fx>= (eagle-hidden-taps-embed-wid tp) 0))
                                          (%embed-mask-token! e mtid mb) (gpu-prog-write-f32! e.prog mb 0 (make-f32vector H 0.0) H)) mb)))
                             (k0-norm (dflash-layer-bufs-wn-k (vector-ref lays 0))))
                        (set! e.I-d Id) (set! e.n-q nq) (set! e.n-kv nkv) (set! e.hd hd) (set! e.n-layers n-lay) (set! e.ram-mb ram-mb)
                        (set! e.fc-in-mult fc-m) (set! e.packed-q4gpu? pk?) (set! e.real-mtap? real?) (set! e.fc-packed-q4gpu? (and real? fc-pk? pk?))
                        (set! e.eps (dflash-ckpt-config-rms-norm-eps cfg)) (set! e.rope-theta (dflash-ckpt-config-rope-theta cfg))
                        (set! e.mask-token-id mtid) (set! e.act-kind (dflash-ckpt-config-act-kind cfg))
                        (set! e.target-layer-ids (and (pair? tids) (list->vector tids)))
                        (set! e.mask-stride (if (and e-mk (fx>= m-rows (fx- e.block-size 1))) H 0))
                        (set! e.w-fc-bid w-fc) (set! e.wn-hid-bid (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src e-hn H)))
                        (set! e.mask-emb-bid m-bid) (set! e.wn-out-bid (dflash-alloc-f32v! e.prog (dflash-src-read-f32v src e-no H))) (set! e.layers lays)
                        (if real?
                          (let ((gr +dflash-ground-chunk-rows+))
                            (set! e.tap-max-rows +dflash-real-tap-max-rows+)
                            (set! e.tap-mh-f16-bid (gpu-prog-alloc-raw-buf! e.prog (* +dflash-tap-buf-rows+ fc-c 2) 0))
                            (set! e.ctx-3h-bid (gpu-prog-alloc-raw-buf! e.prog (* gr fc-c 4) 0))
                            (set! e.ctx-h-bid (gpu-prog-alloc-raw-buf! e.prog (* gr H 4) 0))
                            (set! e.ctx-kv-tmp-bid (gpu-prog-alloc-raw-buf! e.prog (* gr 2 kvdim 4) 0)))
                          (begin
                            (set! e.w-ctx-kv-bid (dflash-src-upload-q4gpu! e.prog src (list (or e-ck ek0) (or e-cv ev0)) #f e.p-bf16-q4 -1 -1 -1 e.tape-u8))
                            (set! e.wn-ctx-k-bid (if e-ck -1 k0-norm))
                            (set! e.ctx-kv-tmp-bid (gpu-prog-alloc-raw-buf! e.prog (* +dflash-tap-max-rows+ 2 kvdim 4) 0))
                            (set! e.ctx-k-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))
                            (set! e.ctx-v-bid (gpu-prog-alloc-raw-buf! e.prog (* e.max-ctx kvdim 4) 0))))
                        (set! e.blk-qkv-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qkv-d 4) 0))
                        (set! e.blk-attn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size qdim 4) 0))
                        (set! e.blk-ffn-bid (gpu-prog-alloc-raw-buf! e.prog (* e.block-size Id 4) 0))
                        (when (and real? (fx= hd 128) (fx> nkv 0) (fx= (fxmodulo nq nkv) 0))
                          (let ((max-rows (* nq e.block-size)))
                            (set! e.split-o-bid (gpu-prog-alloc-raw-buf! e.prog (* max-rows 4 128 4) 0))
                            (set! e.split-ml-bid (gpu-prog-alloc-raw-buf! e.prog (* max-rows 4 2 4) 0))))
                        (when (and (u32vector? shortlist-u32) (fx>= e.frspec-ids-bid 0))
                          (let ((n-sl (fxmin e.K-fr (u32vector-length shortlist-u32))))
                            (when (fx> n-sl 0)
                              (do ((i 0 (fx+ i 1))) ((fx>= i n-sl)) (u32vector-set! e.frspec-ids-u32 i (u32vector-ref shortlist-u32 i)))
                              (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 n-sl))))
                        (when can-fr-q4?
                          (if (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype tp) H e.K-fr (fx>= e.p-frspec-pack 0) #t)
                            (let ((fbid (gpu-prog-alloc-raw-buf! e.prog fr-q4-bytes 0)))
                              (when (fx>= fbid 0)
                                (%pack2d! e.tape-u8 0 e.p-frspec-pack (%cdiv e.K-fr 32) (fxquotient H 64) 128
                                          `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev fbid)))
                                          `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list H)))))
                                (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                                  (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk)) (gpu-prog-release-tickets! e.prog))
                                (set! e.fr-q4gpu-bid fbid)))
                            (when (and (fx>= bf16-tmp 0) (fx>= q4-tmp 0))
                              (let ((fbid (dflash-pack-any-lmhead-q4gpu! e.prog (eagle-hidden-taps-lm-wid tp) (eagle-hidden-taps-lm-dtype tp)
                                            e.frspec-ids-u32 e.K-fr H e.p-embed e.p-f32-q4 e.p-pack-q4gpu bf16-tmp max-16 q4-tmp e.tape-u8)))
                                (when (fx>= fbid 0) (set! e.fr-q4gpu-bid fbid))))))
                        (when (fx>= bf16-tmp 0) (gpu-prog-free-buf! e.prog bf16-tmp)) (when (fx>= q4-tmp 0) (gpu-prog-free-buf! e.prog q4-tmp))
                        (set! e.base-pos 0) (set! e.ctx-len 0) (set! e.pending-stash 0) (set! e.has-weights? #t)
                        ;; Tri-regime warm-prime closure + unpoisoned warm-hit calibration
                        ;; (`shannon_dflash_warm_prime_and_adaptive_pre_draft_liveness_sound`,
                        ;; `dflash_cold_compile_never_poisons_clean_obs`):
                        ;; pre-compile ALL 3 attention regimes (`ctx = 1` reg=0, `ctx = 64` reg=1,
                        ;; `ctx = wctx` reg=2) so mid-turn `ctx = 64` transitions NEVER cold-compile,
                        ;; then run ONE warm tape-cache hit pass to seed true `clean-diff-ms-ewma`.
                        (let ((wctx (dflash-warm-splitk-ctx e.real-mtap? e.max-ctx e.block-size)))
                          (dynamic-wind
                            void
                            (lambda ()
                              (set! e.ctx-len 1)
                              (%dflash-run-block-diffusion! eng 0)
                              (when (and e.real-mtap? (fx>= e.max-ctx (fx+ 64 e.block-size)))
                                (set! e.ctx-len 64)
                                (%dflash-run-block-diffusion! eng 0))
                              (when (fx> wctx 1)
                                (set! e.ctx-len wctx)
                                (%dflash-run-block-diffusion! eng 0))
                              ;; Warm tape-cache hit pass (`hit = #t`, `had-pend? = #f`) seeds true `clean-diff-ms-ewma`
                              ;; so post-sleep canary probes never inherit cold shader compile latency.
                              (set! e.ctx-len 1)
                              (set! e.clean-diff-ms-ewma 0.0)
                              (%dflash-run-block-diffusion! eng 0))
                            (lambda () (set! e.ctx-len 0))))
                        (let ((warm-clean e.clean-diff-ms-ewma))
                          (dflash-engine-clear-telemetry! eng)
                          (set! e.clean-diff-ms-ewma warm-clean)) #t))))))))))))

;; Update byte-complete ranked `FR-Spec` shortlist and repack `Q4_0_GPU` tiles if already packed.
(def (dflash-engine-set-frspec-shortlist! (eng : dflash-block-engine) (ids-u32 : :u32vector)) => :boolean
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-prefetch! e)
    (when (hash-table? e.diff-tape-cache) (hash-clear! e.diff-tape-cache))
    (let ((n-sl (if (and (fx>= e.frspec-ids-bid 0) (u32vector? ids-u32)) (fxmin e.K-fr (u32vector-length ids-u32)) 0)))
      (if (fx<= n-sl 0) #f
        (begin
          (do ((i 0 (fx+ i 1))) ((fx>= i n-sl)) (u32vector-set! e.frspec-ids-u32 i (u32vector-ref ids-u32 i)))
          (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr))
          (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 n-sl)
          (when (and e.has-weights? (fx>= e.fr-q4gpu-bid 0) (fx>= e.p-frspec-pack 0)
                     (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype e.taps) e.H e.K-fr #t #t))
            (let ((tp e.taps))
              (%pack2d! e.tape-u8 0 e.p-frspec-pack (%cdiv e.K-fr 32) (fxquotient e.H 64) 128
                        `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.fr-q4gpu-bid)))
                        `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list e.H)))))
              (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
                (gpu-prog-release-tickets! e.prog))
              (%dflash-run-block-diffusion! eng 0)
              (set! e.total-blocks (fxmax 0 (fx- e.total-blocks 1)))))
          #t)))))

;; Refresh FR-Spec shortlist with active context tokens:
;;   - Packed Q4_0_GPU mode (`fr-q4gpu-bid >= 0`): pins unique out-of-core prompt tokens
;;     into `[k-head .. k-fr)` (preserving the immutable universal bilingual core `[0 .. k-head)`),
;;     repacks in-place on GPU (`~1 ms`) ONLY when tail changes, with ZERO `diff-tape-cache` invalidation!
;;   - Unpacked direct LM-head gather mode (`fr-q4gpu-bid < 0`): updates `frspec-ids-bid` directly.
(def (dflash-engine-refresh-frspec! (eng : dflash-block-engine) ctx-toks) => :void
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-prefetch! e)
    (when (and e.has-weights? (not e.use-full-vocab?) (fx>= e.frspec-ids-bid 0))
      (cond
        ((fx< e.fr-q4gpu-bid 0)
         (let-values (((ids n) (eagle-build-frspec-ids-u32 (eagle-hidden-taps-vocab-size e.taps) ctx-toks e.K-fr #f)))
           (when (fx> n 0) (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 ids n))))
        ((and (fx>= e.p-frspec-pack 0)
              (dflash-frspec-q4gpu-pack-admissible? (eagle-hidden-taps-lm-dtype e.taps) e.H e.K-fr #t #t))
         (unless (hash-table? e.frspec-core-set)
           (set! e.frspec-core-set (%build-frspec-core-set e.frspec-ids-u32 e.K-fr)))
         (let-values (((_added changed?)
                       (dflash-plan-frspec-tail-pin!
                         e.frspec-ids-u32 e.frspec-core-set e.K-fr
                         (eagle-hidden-taps-vocab-size e.taps) ctx-toks)))
           (when changed?
             (gpu-prog-write-u32! e.prog e.frspec-ids-bid 0 e.frspec-ids-u32 e.K-fr)
             (let ((tp e.taps))
               (%pack2d! e.tape-u8 0 e.p-frspec-pack (%cdiv e.K-fr 32) (fxquotient e.H 64) 128
                         `((0 ,(%h-w (eagle-hidden-taps-lm-wid tp))) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.fr-q4gpu-bid)))
                         `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list e.H)))))
               (let ((tk (gpu-prog-submit-tape! e.prog e.tape-u8 1)))
                 (when (fx>= tk 0) (gpu-prog-wait-ticket! e.prog tk))
                 (gpu-prog-release-tickets! e.prog))
               (set! e.frspec-tail-repacks (fx+ e.frspec-tail-repacks 1)))))))))
  (void))

;; Install in-CB multi-depth residual tap capture hook (`SB-18` C4-safe, `SB-19` dyadic) + streaming prefill observer.
(def (dflash-engine-install-tap-hook! (eng : dflash-block-engine) tenc) => :void
  (using (e eng :- dflash-block-engine)
    (let ((prev-ps (graph-tape-encoder-pre-submit-hook tenc)))
      (unless (and (pair? prev-ps) (eq? (car prev-ps) 'dflash-tap-rows))
        (graph-tape-set-pre-submit-hook! tenc 'dflash-tap-rows
          (lambda (enc op-start op-end B pos0 lm? akb)
            (when (and (fx= op-start 0) (fx> B 0))
              (when (and e.has-weights? (fx> e.pending-prefill-rows 0) (fx= pos0 e.pending-prefill-end-pos))
                (let ((prows e.pending-prefill-rows))
                  (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
                  (%dflash-flush-stash! e)
                  (dflash-engine-ground-context-rows! eng #f prows 0)))
              (when (and e.has-weights? (fx< pos0 (fx+ e.base-pos (fx+ e.ctx-len e.pending-stash))))
                (dflash-engine-rollback-ctx! eng pos0))
              (let ((rows (dflash-tap-grid-rows B e.tap-max-rows)))
                (set! e.last-tap-rows rows)
                ;; Clear stale compiled tap-row bounds before each wave so tape-cache hits
                ;; use `e.last-tap-rows` instead of an earlier chunk's compiled row count.
                (set! e.tap-rows-min 0)
                (set! e.tap-rows-max 0)
                (if (and (not lm?) (fx> B 1))
                  (begin (set! e.pending-prefill-rows rows) (set! e.pending-prefill-end-pos (fx+ pos0 B)))
                  (begin (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)))))
            (when (and (pair? prev-ps) (procedure? (cdr prev-ps)))
              ((cdr prev-ps) enc op-start op-end B pos0 lm? akb))))))
    (if (and e.real-mtap? (fx>= e.p-tap-sc 0) (fx>= e.tap-mh-f16-bid 0))
      (let* ((lops (discover-target-layer-end-ops e.prog)) (nL (vector-length lops)) (M e.fc-in-mult)
             (tids (if (and (vector? e.target-layer-ids) (fx= (vector-length e.target-layer-ids) M)) e.target-layer-ids
                     (let ((v (make-vector M 0))) (do ((m 0 (fx+ m 1))) ((fx>= m M) v) (vector-set! v m (fxmin (fx- nL 1) (fxquotient (fx* (fx+ m 1) nL) (fx+ M 1))))))))
             (op-ht (make-hash-table-eqv)) (H e.H) (dst e.tap-mh-f16-bid) (mrows e.tap-max-rows) (p-sc e.p-tap-sc))
        (do ((m 0 (fx+ m 1))) ((fx>= m M))
          (let ((lid (vector-ref tids m)))
            (when (and (fx>= lid 0) (fx< lid nL))
              (let ((pr (vector-ref lops lid))) (hash-put! op-ht (car pr) (cons m (cdr pr)))))))
        (c4-register-post-tap-hook! tenc (list 'dflash-mtap M dst)
          (lambda (op-i op B emit-tg! mark-nd!)
            (let ((hit (hash-get op-ht op-i)))
              (when hit
                (let* ((m-idx (car hit)) (src-b (cdr hit))
                       (eff-mr (dflash-effective-tap-cap mrows (:- (current-oopp-active-tail-cap) :fixnum)))
                       (rows (dflash-tap-grid-rows B eff-mr))
                       (gx (%cdiv (fx* rows H) 256)))
                  (if (fx= m-idx 0)
                    (begin (set! e.tap-rows-min rows) (set! e.tap-rows-max rows))
                    (begin (set! e.tap-rows-min (fxmin e.tap-rows-min rows))
                           (set! e.tap-rows-max (fxmax e.tap-rows-max rows))))
                  (if (and (fx= eff-mr mrows) (fx<= B mrows))
                    (emit-tg! p-sc gx 1 1 256 1 1 `((0 ,(%h-dev src-b)) (1 ,(%h-dev dst))) `((2 ,H) (3 ,B) (4 ,eff-mr) (5 ,M) (6 ,m-idx)) H 256 (dflash-tap-scatter-b-imm-offset))
                    (begin (mark-nd!)
                           (emit-tg! p-sc gx 1 1 256 1 1 `((0 ,(%h-dev src-b)) (1 ,(%h-dev dst))) `((2 ,H) (3 ,B) (4 ,eff-mr) (5 ,M) (6 ,m-idx))))))))))
        (graph-tape-invalidate-tapes! tenc))
      (using (tp e.taps :- eagle-hidden-taps)
        (when (and tp.supported? (fx>= e.p-tap 0))
          (let ((H tp.hidden-dim) (p-tap e.p-tap) (lo-i tp.tap-lo-op) (mid-i tp.tap-mid-op) (hi-i tp.tap-hi-op)
                (lo-b tp.tap-lo-bid) (mid-b tp.tap-mid-bid) (hi-b tp.tap-hi-bid)
                (dst-lo e.tap-lo-bid) (dst-mid e.tap-mid-bid) (dst-hi e.tap-hi-bid))
            (c4-register-post-tap-hook! tenc (list 'dflash-taps lo-i mid-i hi-i dst-lo dst-mid dst-hi)
              (lambda (op-i op B emit-tg! mark-nd!)
                (let ((pair (cond ((fx= op-i lo-i) (cons lo-b dst-lo)) ((fx= op-i mid-i) (cons mid-b dst-mid)) ((fx= op-i hi-i) (cons hi-b dst-hi)) (else #f))))
                  (when pair
                    (mark-nd!)
                    (let* ((rows (dflash-tap-grid-rows B +dflash-tap-max-rows+)) (gx (%cdiv (fx* rows H) 256)))
                      (emit-tg! p-tap gx 1 1 256 1 1 `((0 ,(%h-dev (car pair))) (1 ,(%h-dev (cdr pair)))) `((2 ,H) (3 ,B) (4 ,+dflash-tap-max-rows+)))))))))))))
  (void))

;; Emit linear projection for `g` rows (`g in 1..64`) using 2D `Q4_0_GPU` MMA (`gy = ceil(g/BM)`!) or scalar `Q4_0`.
(def (%emit-dflash-lin! (e : dflash-block-engine) tape (ci : :fixnum) (w-bid : :fixnum) (x-bid : :fixnum) (y-bid : :fixnum)
                        (N : :fixnum) (K : :fixnum) (g : :fixnum) (add-y : :fixnum) (pk? : :boolean)) => :fixnum
  (let ((p-ql (if (fx<= g 8) e.p-q4-lin-m8 e.p-q4-lin-m16)) (bm (if (fx<= g 8) 8 16)))
    (if (and pk? (fx>= p-ql 0))
      (%pack2d! tape ci p-ql (%cdiv N 64) (%cdiv g bm) 256
                `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le (list add-y))) (7 ,(u32s->u8v-le '(0)))))
      (%pack2d! tape ci e.p-lin (%cdiv N 4) g 128
                `((0 ,(%h-dev w-bid)) (1 ,(%h-dev x-bid)) (2 ,(%h-dev y-bid)))
                `((3 ,(u32s->u8v-le (list N))) (4 ,(u32s->u8v-le (list K))) (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le (list add-y)))))))
  (fx+ ci 1))

;; Ground `n-rows` target hidden states into per-layer FP16 `ctx_k/v` (real-ckpt) or shared FP32 `ctx_k/v` (legacy), with RoPE rebase.
;; When `wait? = #f` and the entire ground fits in a single chunk (`tot <= +dflash-ground-chunk-rows+`),
;; submits asynchronously onto the serial FIFO Metal command queue without stalling the host
;; (caller immediately follows with a waited barrier CB on the exact same queue!).
(def (dflash-engine-ground-context-rows! (eng : dflash-block-engine) (acc-nodes #f) (n-rows : :fixnum := 1) (row-start : :fixnum := 0) wait?: (wait? : :boolean := #t)) => :boolean
  (using (e eng :- dflash-block-engine)
    (if (not e.real-mtap?) (dflash-engine-ground-context-span! eng row-start n-rows)
      (let* ((buf-lim (if acc-nodes e.tap-max-rows +dflash-tap-buf-rows+))
             (want0 (fxmin (fxmax 0 n-rows) (fx- buf-lim (if acc-nodes 0 (fxmax 0 row-start)))))
             (kvp (:- (gpu-prog-pos e.prog) :fixnum)))
        (when (and e.has-weights? (fx> want0 0) (dflash-ground-rebase-needed? e.ctx-len want0 e.block-size e.max-ctx))
          (set! e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp want0)))
          (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
        (let* ((avail (fx- (fx- e.max-ctx e.block-size) e.ctx-len)) (tot (fxmin want0 (fxmax 0 avail))))
          (if (or (not e.has-weights?) (fx<= tot 0)) #f
            (let* ((H e.H) (MH (fx* e.fc-in-mult H)) (kvdim (fx* e.n-kv e.hd)) (tape e.tape-u8))
              (when (fx= e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp tot))))
              (let lp ((off 0))
                (if (fx>= off tot)
                  (begin (set! e.tap-valid? #t) (set! e.tap-write-epoch (fx+ e.tap-write-epoch 1)) #t)
                  (let* ((g (fxmin +dflash-ground-chunk-rows+ (fx- tot off)))
                         (is-u32? (and (u32vector? acc-nodes) (fx>= (u32vector-length acc-nodes) (fx+ off g))))
                         (is-s32? (and (not is-u32?) (s32vector? acc-nodes) (fx>= (s32vector-length acc-nodes) (fx+ off g))))
                         (use-i? (or is-u32? is-s32?)) (ci 0))
                    (when use-i?
                      (%dflash-drain-pending-ground! e)
                      (do ((r 0 (fx+ r 1))) ((fx>= r g))
                        (let ((idx (if is-u32? (u32vector-ref acc-nodes (fx+ off r)) (s32vector-ref acc-nodes (fx+ off r)))))
                          (u32vector-set! e.host-acc-idx r (fxmax 0 (fxmin (fx- e.tap-max-rows 1) idx)))))
                      (gpu-prog-write-u32! e.prog e.acc-idx-bid 0 e.host-acc-idx g))
                    (%pack2d! tape ci e.p-gather (%cdiv MH 256) g 256
                              `((0 ,(%h-dev e.tap-mh-f16-bid)) (1 ,(%h-dev e.acc-idx-bid)) (2 ,(%h-dev e.ctx-3h-bid)))
                              `((3 ,(u32s->u8v-le (list MH))) (4 ,(u32s->u8v-le (list (fx+ row-start off)))) (5 ,(u32s->u8v-le (list g))) (6 ,(u32s->u8v-le (list (if use-i? 1 0))))))
                    (set! ci (%emit-dflash-lin! e tape (fx+ ci 1) e.w-fc-bid e.ctx-3h-bid e.ctx-h-bid H MH g 0 e.fc-packed-q4gpu?))
                    (%pack2d! tape ci e.p-norm g 1 256
                              `((0 ,(%h-dev e.ctx-h-bid)) (1 ,(%h-dev e.ctx-h-bid)) (2 ,(%h-dev e.wn-hid-bid)) (3 ,(%h-dev e.ctx-h-bid)))
                              `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list g))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
                    (set! ci (fx+ ci 1))
                    (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
                      (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
                        (set! ci (%emit-dflash-lin! e tape ci lb.w-kv e.ctx-h-bid e.ctx-kv-tmp-bid (fx* 2 kvdim) H g 0 e.packed-q4gpu?))
                        (when (and (fx>= lb.wn-k 0) (fx>= e.p-qknorm 0))
                          (%pack2d! tape ci e.p-qknorm e.n-kv g 256 `((0 ,(%h-dev e.ctx-kv-tmp-bid)) (1 ,(%h-dev lb.wn-k)))
                                    `((2 ,(u32s->u8v-le (list e.n-kv))) (3 ,(u32s->u8v-le (list e.hd))) (4 ,(u32s->u8v-le (list (fx* 2 kvdim))))
                                      (5 ,(u32s->u8v-le '(0))) (6 ,(u32s->u8v-le (list g))) (7 ,(f32->u8v-le e.eps))))
                          (set! ci (fx+ ci 1)))
                        (%pack2d! tape ci e.p-ckv-f16 e.n-kv g 256
                                  `((0 ,(%h-dev e.ctx-kv-tmp-bid)) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)))
                                  `((3 ,(u32s->u8v-le (list kvdim))) (4 ,(u32s->u8v-le (list e.hd))) (5 ,(u32s->u8v-le (list e.ctx-len)))
                                    (6 ,(u32s->u8v-le (list g))) (7 ,(u32s->u8v-le (list e.max-ctx))) (8 ,(f32->u8v-le e.rope-theta))))
                        (set! ci (fx+ ci 1))))
                    (let ((tk (gpu-prog-submit-tape! e.prog tape ci)))
                      (if (fx< tk 0) #f
                        (begin
                          (if (or wait? (fx< (fx+ off g) tot))
                            (begin
                              (gpu-prog-wait-ticket! e.prog tk)
                              (gpu-prog-release-tickets! e.prog)
                              (set! e.pending-ground-tk -1))
                            (set! e.pending-ground-tk tk))
                          (set! e.ctx-len (fx+ e.ctx-len g))
                          (lp (fx+ off g)))))))))))))))

;; Legacy 3-tap span grounding with RoPE-coherent sliding epoch rebase.
(def (dflash-engine-ground-context-span! (eng : dflash-block-engine) (row-start : :fixnum := 0) (n-rows : :fixnum := 1)) => :boolean
  (using (e eng :- dflash-block-engine)
    (if e.real-mtap? (dflash-engine-ground-context-rows! eng #f n-rows row-start)
      (let* ((want0 (fxmin (fxmax 0 n-rows) (fx- +dflash-tap-max-rows+ (fxmax 0 row-start)))) (kvp (:- (gpu-prog-pos e.prog) :fixnum)))
        (when (and e.has-weights? (fx> want0 0) (dflash-ground-rebase-needed? e.ctx-len want0 e.block-size e.max-ctx))
          (set! e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp want0)))
          (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
        (let ((g (fxmin want0 (fxmax 0 (fx- (fx- e.max-ctx e.block-size) e.ctx-len)))))
          (and e.has-weights? (fx> g 0)
               (dflash-legacy-3tap-ground-slice!
                 e.prog e.tape-u8 e.H e.fc-in-mult e.n-kv e.hd e.ctx-len e.max-ctx row-start g e.eps e.rope-theta
                 e.p-ctx-concat e.p-concat e.p-lin e.p-norm e.p-qknorm e.p-ctx-kv
                 e.tap-lo-bid e.tap-mid-bid e.tap-hi-bid e.ctx-3h-bid e.w-fc-bid e.ctx-h-bid e.wn-hid-bid
                 e.w-ctx-kv-bid e.ctx-kv-tmp-bid e.wn-ctx-k-bid e.ctx-k-bid e.ctx-v-bid)
               (begin (when (fx= e.ctx-len 0) (set! e.base-pos (fxmax 0 (fx- kvp g))))
                      (set! e.ctx-len (fx+ e.ctx-len g)) (set! e.tap-valid? #t) (set! e.tap-write-epoch (fx+ e.tap-write-epoch 1)) #t)))))))

(def (dflash-engine-ground-context! (eng : dflash-block-engine) (row-idx : :fixnum := 0)) => :boolean
  (dflash-engine-ground-context-span! eng row-idx 1))

(def (%dflash-flush-stash! (e : dflash-block-engine) async?: (async? : :boolean := #f)) => :void
  (when (and e.real-mtap? (fx> e.pending-stash 0))
    (let ((n e.pending-stash))
      (set! e.pending-stash 0)
      (dflash-engine-ground-context-rows! e #f n +dflash-stash-base+ wait?: (not async?))))
  (void))

;; Per-chunk multi-chunk prefill grounding hook: grounds aligned trailing prefill chunks
;; immediately before the next chunk overwrites `tap_mh_f16`, refusing misaligned OOPP widths.
(def (dflash-engine-on-prefill-chunk! (eng : dflash-block-engine) (chunk-c0 : :fixnum) (chunk-cb : :fixnum) (total-pf : :fixnum)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not e.has-weights?) 0
      (begin (%dflash-drain-prefetch! e) (%dflash-flush-stash! e)
        (let-values (((eff-tmin eff-tmax)
                      (dflash-effective-chunk-tap-bounds e.tap-rows-min e.tap-rows-max e.last-tap-rows)))
          (let-values (((nb _nc row-start ground-n rebased?)
                        (dflash-chunk-ground-plan e.base-pos e.ctx-len chunk-c0 chunk-cb total-pf eff-tmin eff-tmax e.block-size e.max-ctx)))
            (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
            (if (fx<= ground-n 0) 0
              (begin
                (when rebased? (set! e.ctx-len 0) (set! e.base-pos nb) (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
                (when (fx> ground-n 1) (set! e.consec-blocks 0) (set! e.cooldown-rem 0) (set! e.emp-p-ewma 0.72))
                (if (dflash-engine-ground-context-rows! eng #f ground-n row-start) ground-n 0)))))))))

(def (dflash-engine-sync-prefill-context! (eng : dflash-block-engine)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not e.has-weights?) 0
      (begin (%dflash-drain-prefetch! e) (%dflash-flush-stash! e)
        (let ((kvp (:- (gpu-prog-pos e.prog) :fixnum))
              (tr (if (and (fx> e.tap-rows-min 0) (fx= e.tap-rows-min e.tap-rows-max)) e.tap-rows-min (if (fx> e.tap-rows-max 0) 0 (fxmax 1 e.last-tap-rows)))))
          (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
          (if (fx<= kvp 0) 0
            (let-values (((nb _nc row-start ground-n rebased?) (dflash-prefill-ground-plan e.base-pos e.ctx-len kvp tr e.block-size e.max-ctx)))
              (if (fx<= ground-n 0) 0
                (begin
                  (when rebased? (set! e.ctx-len 0) (set! e.base-pos nb) (set! e.ctx-epoch (fx+ e.ctx-epoch 1)) (set! e.ctx-rebases (fx+ e.ctx-rebases 1)))
                  (when (fx> ground-n 1) (set! e.consec-blocks 0) (set! e.cooldown-rem 0) (set! e.emp-p-ewma 0.72))
                  (if (dflash-engine-ground-context-rows! eng #f ground-n row-start) ground-n 0))))))))))

;; Coordinate-aligned rollback (`ADS-DF-2` + `SB-20`) preserving `base-pos + ctx-len + pending-stash <= target-pos`.
(def (dflash-engine-rollback-ctx! (eng : dflash-block-engine) (target-pos : :fixnum)) => :void
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-pending-ground! e)
    (let* ((tp (fxmax 0 target-pos)) (tot (fx+ e.base-pos (fx+ e.ctx-len e.pending-stash))))
      (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
      (set! e.consec-blocks 0)
      (when (fx> tot tp)
        (let ((drop (fx- tot tp)))
          (if (fx<= drop e.pending-stash) (set! e.pending-stash (fx- e.pending-stash drop))
            (begin
              (set! e.pending-stash 0)
              (let-values (((nb nc keep-tap?) (dflash-coord-rollback-plan e.base-pos e.ctx-len tp)))
                (when (or (not (fx= nb e.base-pos)) (not (fx= nc e.ctx-len))) (set! e.ctx-epoch (fx+ e.ctx-epoch 1)))
                (set! e.base-pos nb) (set! e.ctx-len nc)
                (unless keep-tap? (set! e.tap-valid? #f)))))))))
  (void))

;; Veto periodic limit-cycle speculative amplification without `< 0.65` calibration deadlock
;; (`shannon_syntax_safe_veto_wakeup_l2_floor_and_clean_uma_sound` in Section 12).
(def (dflash-engine-veto-periodic-loop! (eng : dflash-block-engine) (target-pos : :fixnum)
                                        (had-spec-drop? : :boolean := #t)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((vcd (if had-spec-drop? 4 2)))
      (when had-spec-drop?
        (set! e.loop-vetoes (fx+ e.loop-vetoes 1)))
      (set! e.veto-cooldown-rem (fxmax e.veto-cooldown-rem vcd))
      (set! e.cooldown-rem (fxmax e.cooldown-rem vcd))
      (set! e.emp-p-ewma (dflash-veto-next-emp-p e.emp-p-ewma had-spec-drop?))
      (set! e.last-prop-n 0)
      (dflash-engine-rollback-ctx! eng target-pos)))
  (void))

;; Pure Lean-bound Strided Healthy-Wave Tap Observer (`shannon_catastrophic_roi_fast_exit_strided_tap_and_oopp_compile_prime_sound`):
;; ALWAYS samples immediately when `periodic? = #t` (zero-delay recurrence check) or `not ema-init?` (wave-0 EMA init);
;; on healthy waves (`periodic? = #f` and `ema-init? = #t`), strides GPU D2H readbacks by `stride` (default 8 -> -87.5% stalls).
(def (dflash-tap-hamming-sample-admissible?
       (periodic? : :boolean)
       (ema-init? : :boolean)
       (wave-idx : :fixnum)
       (stride : :fixnum := 8)) => :boolean
  (or periodic?
      (not ema-init?)
      (fx< wave-idx 0)
      (fx= (fxmodulo wave-idx (fxmax 1 stride)) 0)))

;; Zero-extra-wave, strided healthy-wave 64-dim centered residual phase-space recurrence observer (`ADS-DF-4b`).
(def (dflash-engine-sample-tap-hamming-dist!
       (eng : dflash-block-engine)
       (freeze-ema? : :boolean := #f)
       wave-idx: (wave-idx : :fixnum := -1)
       stride: (stride : :fixnum := 8)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (if (not (dflash-tap-hamming-sample-admissible? freeze-ema? e.tap-ema-init? wave-idx stride))
      -1
      (begin
        (when (and freeze-ema? (fx>= e.pending-ground-tk 0))
          (%dflash-drain-pending-ground! e))
        (let ((bid (cond ((and e.real-mtap? (fx>= e.ctx-h-bid 0)) e.ctx-h-bid) ((fx>= e.tap-hi-bid 0) e.tap-hi-bid) (else -1))))
          (if (or (not e.has-weights?) (not e.tap-valid?) (fx< bid 0) (fx< e.H 64)
                  (fx>= e.pending-ground-tk 0)
                  (not (dflash-tap-sample-fresh? e.tap-write-epoch e.tap-sampled-epoch)))
            -1
            (let ((d (begin (set! e.tap-sampled-epoch e.tap-write-epoch)
                            (dflash-sample-tap-hamming-64! e.prog bid e.tap-cur64 e.tap-ema64 e.tap-prev-sign64 e.tap-ema-init? freeze-ema?))))
              (unless e.tap-ema-init? (set! e.tap-ema-init? #t))
              d)))))))

;; Shared cached diffusion tape builder/patcher (`dflash_cached_tape_patch_exact_sound`):
;; writes `anchor-tok` into `tok1-bid` and returns `(values sub-tape sub-ci hit?)`.
(def (%dflash-prepare-diffusion-tape! (e : dflash-block-engine) (anchor-tok : :fixnum))
  (using (tp e.taps :- eagle-hidden-taps)
    (let* ((bd e.block-size) (H e.H) (qdim (fx* e.n-q e.hd)) (kvdim (fx* e.n-kv e.hd))
           (qkv-d (fx+ qdim (fx* 2 kvdim))) (use-q4? e.packed-q4gpu?)
           (has-sk? (and (fx>= e.p-bidir-sw-amx-sk 0) (fx>= e.p-bidir-sw-sk-red 0)
                         (fx>= e.split-o-bid 0) (fx>= e.split-ml-bid 0)
                         (fx= e.hd 128) (fx> e.n-kv 0) (fx= (fxmodulo e.n-q e.n-kv) 0) (fx<= bd 16)))
           (reg    (dflash-attn-regime-bucket e.real-mtap? has-sk? e.ctx-len))
           (ckey   (list bd reg use-q4? e.use-full-vocab? e.fr-q4gpu-bid e.K-fr))
           (ht     e.diff-tape-cache)
           (hit    (and (hash-table? ht) (hash-get ht ckey))))
      (u32vector-set! e.host-tok1 0 (fxmax 0 (fxmin (fx- tp.vocab-size 1) anchor-tok)))
      (gpu-prog-write-u32! e.prog e.tok1-bid 0 e.host-tok1 1)
      (if hit
        (let* ((u    (:- (vector-ref hit 0) :u8vector))
               (ci   (:- (vector-ref hit 1) :fixnum))
               (offs (:- (vector-ref hit 2) :vector))
               (ulen (u8vector-length u))
               (n-o  (vector-length offs)))
          (do ((i 0 (fx+ i 1))) ((fx>= i n-o))
            (let ((off (:- (vector-ref offs i) :fixnum)))
              (when (dflash-tape-patch-safe? ulen off)
                (u8-put-u32-le! u off e.ctx-len))))
          (values u ci #t))
        (let ((p-qg (if (fx<= bd 8) e.p-q4-glu-m8 e.p-q4-glu-m16))
              (tape e.tape-u8) (ci 0) (ctx-offs '()))
          (pack-gpu-dispatch-256b! tape ci +dev-disp-threads+ e.p-embed H 1 1 256 1 1
            `((0 ,(%h-w tp.embed-wid)) (1 ,(%h-dev e.emb-tmp-bid)) (2 ,(%h-dev e.tok1-bid)))
            `((3 ,(u32s->u8v-le '(1))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list tp.embed-dtype)))
              (6 ,(u32s->u8v-le '(1))) (7 ,(u32s->u8v-le (list tp.embed-scale)))))
          (set! ci (fx+ ci 1))
          (%pack2d! tape ci e.p-seed bd 1 256
                    `((0 ,(%h-dev e.emb-tmp-bid)) (1 ,(%h-dev e.mask-emb-bid)) (2 ,(%h-dev e.blk-h-bid)))
                    `((3 ,(u32s->u8v-le (list H))) (4 ,(u32s->u8v-le (list bd))) (5 ,(u32s->u8v-le (list e.mask-stride)))))
          (set! ci (fx+ ci 1))
          (do ((l 0 (fx+ l 1))) ((fx>= l e.n-layers))
            (using (lb (vector-ref e.layers l) :- dflash-layer-bufs)
              (%pack2d! tape ci e.p-norm bd 1 256
                        `((0 ,(%h-dev e.blk-h-bid)) (1 ,(%h-dev e.blk-h-bid)) (2 ,(%h-dev lb.wn-attn)) (3 ,(%h-dev e.blk-norm-bid)))
                        `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
              (set! ci (%emit-dflash-lin! e tape (fx+ ci 1) lb.w-qkv e.blk-norm-bid e.blk-qkv-bid qkv-d H bd 0 use-q4?))
              (when (and (fx>= lb.wn-q 0) (fx>= e.p-qknorm 0))
                (%pack2d! tape ci e.p-qknorm e.n-q bd 256 `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.wn-q)))
                          `((2 ,(u32s->u8v-le (list e.n-q))) (3 ,(u32s->u8v-le (list e.hd))) (4 ,(u32s->u8v-le (list qkv-d)))
                            (5 ,(u32s->u8v-le '(0))) (6 ,(u32s->u8v-le (list bd))) (7 ,(f32->u8v-le e.eps))))
                (set! ci (fx+ ci 1)))
              (when (and (fx>= lb.wn-k 0) (fx>= e.p-qknorm 0))
                (%pack2d! tape ci e.p-qknorm e.n-kv bd 256 `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.wn-k)))
                          `((2 ,(u32s->u8v-le (list e.n-kv))) (3 ,(u32s->u8v-le (list e.hd))) (4 ,(u32s->u8v-le (list qkv-d)))
                            (5 ,(u32s->u8v-le (list qdim))) (6 ,(u32s->u8v-le (list bd))) (7 ,(f32->u8v-le e.eps))))
                (set! ci (fx+ ci 1)))
              (set! ctx-offs (cons (fx+ (fx* ci +dev-disp-bytes+) 188) ctx-offs))
              (if e.real-mtap?
                (cond
                  ((and has-sk? (fx> reg 0))
                   (let* ((nsp (if (fx>= reg 2) 4 2)) (ntot (fx* (fxquotient e.n-q e.n-kv) bd)))
                     (%pack2d! tape ci e.p-bidir-sw-amx-sk (fx* e.n-kv nsp) (%cdiv ntot 8) 256
                               `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)) (3 ,(%h-dev e.split-o-bid)) (4 ,(%h-dev e.split-ml-bid)))
                               `((5 ,(u32s->u8v-le (list e.n-q))) (6 ,(u32s->u8v-le (list e.n-kv))) (7 ,(u32s->u8v-le (list e.hd)))
                                 (8 ,(u32s->u8v-le (list e.ctx-len))) (9 ,(u32s->u8v-le (list bd))) (10 ,(u32s->u8v-le (list lb.win-len)))
                                 (11 ,(f32->u8v-le e.rope-theta)) (12 ,(u32s->u8v-le (list nsp)))))
                     (set! ci (fx+ ci 1))
                     (%pack2d! tape ci e.p-bidir-sw-sk-red e.n-kv ntot 128
                               `((0 ,(%h-dev e.split-o-bid)) (1 ,(%h-dev e.split-ml-bid)) (2 ,(%h-dev e.blk-attn-bid)))
                               `((3 ,(u32s->u8v-le (list e.n-q))) (4 ,(u32s->u8v-le (list e.n-kv))) (5 ,(u32s->u8v-le (list bd))) (6 ,(u32s->u8v-le (list nsp)))))))
                  ((and (fx>= e.p-bidir-sw-amx 0) (or (fx= e.hd 128) (fx= e.hd 256)) (fx> e.n-kv 0) (fx= (fxmodulo e.n-q e.n-kv) 0) (fx<= bd 16))
                   (%pack2d! tape ci e.p-bidir-sw-amx e.n-kv (%cdiv (fx* (fxquotient e.n-q e.n-kv) bd) 8) 256
                             `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)) (3 ,(%h-dev e.blk-attn-bid)))
                             `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv))) (6 ,(u32s->u8v-le (list e.hd)))
                               (7 ,(u32s->u8v-le (list e.ctx-len))) (8 ,(u32s->u8v-le (list bd))) (9 ,(u32s->u8v-le (list lb.win-len))) (10 ,(f32->u8v-le e.rope-theta)))))
                  (else
                   (%pack2d! tape ci e.p-bidir-sw (%cdiv e.n-q 4) bd 128
                             `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev lb.ctx-k)) (2 ,(%h-dev lb.ctx-v)) (3 ,(%h-dev e.blk-attn-bid)))
                             `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv))) (6 ,(u32s->u8v-le (list e.hd)))
                               (7 ,(u32s->u8v-le (list e.ctx-len))) (8 ,(u32s->u8v-le (list bd))) (9 ,(u32s->u8v-le (list lb.win-len))) (10 ,(f32->u8v-le e.rope-theta))))))
                (%pack2d! tape ci e.p-bidir e.n-q bd 256
                          `((0 ,(%h-dev e.blk-qkv-bid)) (1 ,(%h-dev e.ctx-k-bid)) (2 ,(%h-dev e.ctx-v-bid)) (3 ,(%h-dev e.blk-attn-bid)))
                          `((4 ,(u32s->u8v-le (list e.n-q))) (5 ,(u32s->u8v-le (list e.n-kv))) (6 ,(u32s->u8v-le (list e.hd)))
                            (7 ,(u32s->u8v-le (list e.ctx-len))) (8 ,(u32s->u8v-le (list bd))) (9 ,(f32->u8v-le e.rope-theta)))))
              (set! ci (%emit-dflash-lin! e tape (fx+ ci 1) lb.w-o e.blk-attn-bid e.blk-proj-bid H qdim bd 0 use-q4?))
              (%pack2d! tape ci e.p-norm bd 1 256
                        `((0 ,(%h-dev e.blk-proj-bid)) (1 ,(%h-dev e.blk-h-bid)) (2 ,(%h-dev lb.wn-ffn)) (3 ,(%h-dev e.blk-norm-bid)))
                        `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(1)))))
              (set! ci (fx+ ci 1))
              (if (and use-q4? (fx>= p-qg 0))
                (%pack2d! tape ci p-qg (%cdiv e.I-d 32) 1 256
                          `((0 ,(%h-dev lb.w-gate)) (1 ,(%h-dev lb.w-up)) (2 ,(%h-dev e.blk-norm-bid)) (3 ,(%h-dev e.blk-ffn-bid)))
                          `((4 ,(u32s->u8v-le (list e.I-d))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list e.act-kind)))))
                (%pack2d! tape ci e.p-glu (%cdiv e.I-d 4) bd 128
                          `((0 ,(%h-dev lb.w-gate)) (1 ,(%h-dev lb.w-up)) (2 ,(%h-dev e.blk-norm-bid)) (3 ,(%h-dev e.blk-ffn-bid)))
                          `((4 ,(u32s->u8v-le (list e.I-d))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd))) (7 ,(u32s->u8v-le (list e.act-kind))))))
              (set! ci (%emit-dflash-lin! e tape (fx+ ci 1) lb.w-down e.blk-ffn-bid e.blk-h-bid H e.I-d bd 1 use-q4?))))
          (%pack2d! tape ci e.p-norm bd 1 256
                    `((0 ,(%h-dev e.blk-h-bid)) (1 ,(%h-dev e.blk-h-bid)) (2 ,(%h-dev e.wn-out-bid)) (3 ,(%h-dev e.blk-norm-bid)))
                    `((4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd))) (6 ,(f32->u8v-le e.eps)) (7 ,(u32s->u8v-le '(0)))))
          (set! ci (fx+ ci 1))
          (let* ((m16? (fx> bd 8)) (p-cbn (if m16? e.p-cbn-m16 e.p-cbn-m8))
                 (cbn-ok? (and e.use-full-vocab? (fx>= e.cbn-val-bid 0) (fx>= p-cbn 0) (fx>= e.p-cbn-red 0))))
            (if cbn-ok?
              (begin
                (%pack2d! tape ci p-cbn e.cbn-n-blks 1 (if m16? 256 128)
                          `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid)) (2 ,(%h-dev e.cbn-val-bid)) (3 ,(%h-dev e.cbn-idx-bid)))
                          `((4 ,(u32s->u8v-le (list tp.vocab-size))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd)))
                            (7 ,(u32s->u8v-le (list tp.lm-softcap))) (8 ,(u32s->u8v-le (list e.cbn-n-blks)))))
                (set! ci (fx+ ci 1))
                (%pack2d! tape ci e.p-cbn-red bd 1 256
                          `((0 ,(%h-dev e.cbn-val-bid)) (1 ,(%h-dev e.cbn-idx-bid)) (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
                          `((4 ,(u32s->u8v-le (list e.cbn-n-blks))) (5 ,(u32s->u8v-le (list bd)))))
                (set! ci (fx+ ci 1)))
              (let* ((p-ql (if (fx<= bd 8) e.p-q4-lin-m8 e.p-q4-lin-m16)) (use-q4l? (and (fx>= e.fr-q4gpu-bid 0) (fx>= p-ql 0))))
                (cond
                  (use-q4l?
                   (%pack2d! tape ci p-ql (%cdiv e.K-fr 64) 1 256
                             `((0 ,(%h-dev e.fr-q4gpu-bid)) (1 ,(%h-dev e.blk-norm-bid)) (2 ,(%h-dev e.logits-bid)))
                             `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list H))) (5 ,(u32s->u8v-le (list bd)))
                               (6 ,(u32s->u8v-le '(0))) (7 ,(u32s->u8v-le '(0))))))
                  ((fx>= e.p-frspec-blk 0)
                   (%pack2d! tape ci e.p-frspec-blk (%cdiv e.K-fr 8) 1 256
                             `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid)) (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
                             `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd)))
                               (7 ,(u32s->u8v-le (list tp.lm-softcap))))))
                  (else
                   (%pack2d! tape ci e.p-frspec (%cdiv e.K-fr 4) bd 128
                             `((0 ,(%h-w tp.lm-wid)) (1 ,(%h-dev e.blk-norm-bid)) (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.logits-bid)))
                             `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list H))) (6 ,(u32s->u8v-le (list bd)))
                               (7 ,(u32s->u8v-le (list tp.lm-softcap)))))))
                (set! ci (fx+ ci 1))
                (let ((n-sk (dflash-topk-splitk-count e.K-fr))
                      (sc-u (if use-q4l? tp.lm-softcap 0)))
                  (if (and (fx> n-sk 1)
                           (fx>= e.p-topk-sk 0) (fx>= e.p-topk-mg 0)
                           (fx>= e.splitk-f32-bid 0) (fx>= e.splitk-u32-bid 0))
                    (begin
                      (%pack2d! tape ci e.p-topk-sk n-sk bd 256
                                `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.splitk-f32-bid)) (2 ,(%h-dev e.splitk-u32-bid)))
                                `((3 ,(u32s->u8v-le (list e.K-fr))) (4 ,(u32s->u8v-le (list bd)))
                                  (5 ,(u32s->u8v-le (list n-sk))) (6 ,(u32s->u8v-le (list sc-u)))))
                      (set! ci (fx+ ci 1))
                      (%pack2d! tape ci e.p-topk-mg bd 1 32
                                `((0 ,(%h-dev e.splitk-f32-bid)) (1 ,(%h-dev e.splitk-u32-bid))
                                  (2 ,(%h-dev e.frspec-ids-bid)) (3 ,(%h-dev e.out-toks-bid)) (4 ,(%h-dev e.out-meta-bid)))
                                `((5 ,(u32s->u8v-le (list e.K-fr))) (6 ,(u32s->u8v-le (list bd)))
                                  (7 ,(u32s->u8v-le (list n-sk)))))
                      (set! ci (fx+ ci 1)))
                    (begin
                      (%pack2d! tape ci e.p-topk bd 1 256
                                `((0 ,(%h-dev e.logits-bid)) (1 ,(%h-dev e.frspec-ids-bid)) (2 ,(%h-dev e.out-toks-bid)) (3 ,(%h-dev e.out-meta-bid)))
                                `((4 ,(u32s->u8v-le (list e.K-fr))) (5 ,(u32s->u8v-le (list bd)))
                                  (6 ,(u32s->u8v-le (list sc-u)))))
                      (set! ci (fx+ ci 1))))))))
          (let* ((nb (fx* ci +dev-disp-bytes+))
                 (cp (make-u8vector nb 0)))
            (subu8vector-move! tape 0 nb cp 0)
            (when (hash-table? ht)
              (hash-put! ht ckey (vector cp ci (list->vector (reverse ctx-offs)))))
            (values cp ci #f)))))))

;; Async post-commit block-diffusion prefetch (`UnifiedDecodeParityAndGovernanceSafety.lean`):
;; queues next-wave block diffusion immediately behind async context grounding on Metal's serial
;; FIFO queue so host CPU stability/SSE/poll work overlaps with GPU diffusion.
(def (%dflash-launch-prefetch-async! (e : dflash-block-engine) (anchor-tok : :fixnum)) => :void
  (%dflash-drain-prefetch! e)
  (when (and e.has-weights? e.real-mtap? (fx>= anchor-tok 0)
             (fx= e.pending-stash 0) (fx= e.veto-cooldown-rem 0)
             (not (speculative-roi-gate-in-cooldown? e.roi-gate))
             (fx<= (fx+ e.ctx-len e.block-size) e.max-ctx))
    (let-values (((sub-tape sub-ci _hit?) (%dflash-prepare-diffusion-tape! e anchor-tok)))
      (let ((tk (gpu-prog-submit-tape! e.prog sub-tape sub-ci)))
        (when (fx>= tk 0)
          (set! e.prefetch-valid? #t)
          (set! e.prefetch-anchor anchor-tok)
          (set! e.prefetch-epoch e.ctx-epoch)
          (set! e.prefetch-tk tk)))))
  (void))

;; Shared single-CB parallel block-diffusion forward pass (`B_d in {4, 8, 16}` -> `<= 256 B` readback).
;; Reuses an in-flight post-commit prefetched diffusion ticket strictly when
;; `dflash-prefetch-reuse-admissible?` holds, otherwise drains stale prefetch and runs fresh.
(def (%dflash-run-block-diffusion! (e : dflash-block-engine) (anchor-tok : :fixnum)) => :flonum
  (let* ((t0 (%now-ms))
         (bd e.block-size)
         (reuse? (dflash-prefetch-reuse-admissible?
                   e.prefetch-valid? e.prefetch-anchor e.prefetch-epoch e.prefetch-tk
                   anchor-tok e.ctx-epoch e.pending-stash (fx> e.veto-cooldown-rem 0) #f)))
    (if reuse?
      (let ((tk e.prefetch-tk))
        (set! e.prefetch-tk -1)
        (set! e.prefetch-valid? #f)
        (set! e.prefetch-anchor -1)
        (set! e.pending-ground-tk -1)
        (set! e.prefetch-hits (fx+ e.prefetch-hits 1))
        (gpu-prog-wait-ticket! e.prog tk)
        (gpu-prog-release-tickets! e.prog)
        (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks (fx* bd 2))
        (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta (fx* bd 4))
        (let* ((waited-ms (flmax 0.01 (fl- (%now-ms) t0)))
               (dt-ms     (dflash-marginal-obs-ms waited-ms e.clean-diff-ms-ewma #t)))
          (set! e.last-draft-ms dt-ms)
          (set! e.total-blocks (fx+ e.total-blocks 1))
          dt-ms))
      (begin
        (%dflash-drain-prefetch! e)
        (let-values (((sub-tape sub-ci hit?) (%dflash-prepare-diffusion-tape! e anchor-tok)))
          (let* ((had-pend? (fx>= e.pending-ground-tk 0))
                 (tk (gpu-prog-submit-tape! e.prog sub-tape sub-ci)))
            (if (fx< tk 0) -1.0
              (begin
                (gpu-prog-wait-ticket! e.prog tk)
                (gpu-prog-release-tickets! e.prog)
                (set! e.pending-ground-tk -1)
                (gpu-prog-read-u32! e.prog e.out-toks-bid 0 e.host-toks (fx* bd 2))
                (gpu-prog-read-f32! e.prog e.out-meta-bid 0 e.host-meta (fx* bd 4))
                (let* ((waited-ms (flmax 0.01 (fl- (%now-ms) t0)))
                       (prev-cl   e.clean-diff-ms-ewma)
                       (jitter?   (and (fl> prev-cl 0.01) (fl> waited-ms (fl* 2.5 prev-cl))))
                       (clean-ms  (if (and (dflash-clean-obs-update-admissible? hit? had-pend?)
                                           (not jitter?))
                                    (let ((nxt (if (fl> prev-cl 0.01)
                                                 (fl+ (fl* 0.75 prev-cl) (fl* 0.25 waited-ms))
                                                 waited-ms)))
                                      (set! e.clean-diff-ms-ewma nxt)
                                      nxt)
                                    prev-cl))
                       (dt-ms     (dflash-marginal-obs-ms waited-ms clean-ms (or had-pend? jitter? (not hit?)))))
                  (set! e.last-draft-ms dt-ms)
                  (set! e.total-blocks (fx+ e.total-blocks 1))
                  dt-ms)))))))))

(def (dflash-engine-propose-block! (eng : dflash-block-engine) (anchor-tok : :fixnum) (out-toks : :s32vector) (max-j : :fixnum) (force-unthrottled? : :boolean := #f)) => :fixnum
  (using (e eng :- dflash-block-engine)
    (%dflash-flush-stash! e)
    (if (or (not e.has-weights?) (fx<= max-j 0) (fx> (+ e.ctx-len e.block-size) e.max-ctx)) 0
      (let ((dt-ms (%dflash-run-block-diffusion! e anchor-tok)))
        (if (fl< dt-ms 0.0) 0
          (let ((ns (fx- e.block-size 1)))
            (do ((s 0 (fx+ s 1))) ((fx>= s ns)) (f32vector-set! e.host-probs s (f32vector-ref e.host-meta (fx* (fx+ s 1) 4))))
            (let-values (((k-star el)
                          (if force-unthrottled? (values (fxmin ns max-j) (exact->inexact (fx+ 1 (fxmin ns max-j))))
                            (dflash-select-entropy-gated-span e.host-probs ns max-j dt-ms (entropy-tree-governor-t1-ms-ewma e.governor) (lambda (B) (entropy-governor-tau-for-width e.governor B)) 0.03 e.max-obs-frac))))
              (set! e.last-el el)
              (if (fx<= k-star 0) (begin (set! e.entropy-blocked (fx+ e.entropy-blocked 1)) 0)
                (begin (do ((s 0 (fx+ s 1))) ((fx>= s k-star)) (s32vector-set! out-toks s (u32vector-ref e.host-toks (fx* (fx+ s 1) 2))))
                       (set! e.total-proposed (fx+ e.total-proposed k-star)) k-star)))))))))

(def (%dflash-active-cert-rank prog) => :fixnum
  (let ((pdrv (and prog (pre-wired-expert-slab-driver-for-prog prog))))
    (if (not (pre-wired-expert-slab-driver? pdrv))
      -1
      (case (pre-wired-expert-slab-driver-cert-kind pdrv)
        ((bounded-kl) 0)
        ((argmax-invariant) 1)
        (else 2)))))

(def (%dflash-sync-tau-regime! (e : dflash-block-engine) (ir? : :boolean) (cr? : :boolean)) => :void
  (when (and ir? cr? (not e.tau-coal-regime?))
    (set! e.tau-inram-regime? #t)
    (set! e.tau-coal-regime? #t)
    (do ((lane 0 (fx+ lane 1))) ((fx>= lane 3))
      (f64vector-set! e.tau-b2-by-cert lane (dflash-init-tau-for-regime #t #t lane 2))
      (f64vector-set! e.tau-b4-by-cert lane (dflash-init-tau-for-regime #t #t lane 4))
      (f64vector-set! e.tau-b8-by-cert lane (dflash-init-tau-for-regime #t #t lane 8))
      (f64vector-set! e.tau-b16-by-cert lane (dflash-init-tau-for-regime #t #t lane 16))))
  (void))

(def (%dflash-tau-for-width (e : dflash-block-engine) (B : :fixnum)) => :flonum
  (let ((rk (%dflash-active-cert-rank e.prog)))
    (if (fx< rk 0)
      (entropy-governor-tau-for-width e.governor B)
      (let* ((ir? (%dflash-inram-strided? e.prog))
             (cr? (%dflash-coal-ready? e.prog))
             (_   (%dflash-sync-tau-regime! e ir? cr?))
             (eff (dflash-unified-asymmetric-tau-lane ir? cr? rk)))
        (let-values (((t2 t4 t8 t16)
                      (dflash-monotone-tau-quad
                        (dflash-cert-stratified-tau-select e.tau-b2-by-cert eff)
                        (dflash-cert-stratified-tau-select e.tau-b4-by-cert eff)
                        (dflash-cert-stratified-tau-select e.tau-b8-by-cert eff)
                        (dflash-cert-stratified-tau-select e.tau-b16-by-cert eff))))
          (cond
            ((fx<= B 1) 1.0)
            ((fx= B 2)  t2)
            ((fx<= B 4) (fl+ t2 (fl* (fl/ (exact->inexact (fx- B 2)) 2.0) (fl- t4 t2))))
            ((fx<= B 8) (fl+ t4 (fl* (fl/ (exact->inexact (fx- B 4)) 4.0) (fl- t8 t4))))
            ((fx<= B 16) (fl+ t8 (fl* (fl/ (exact->inexact (fx- B 8)) 8.0) (fl- t16 t8))))
            (else (fl+ t16 (fl* 0.12 (exact->inexact (fx- B 16)))))))))))

(def (dflash-engine-observe-cert-tau! (eng : dflash-block-engine) (B : :fixnum)
                                      (wave-ms : :flonum) (t1-ms : :flonum)
                                      (cold-tape? : :boolean)) => :void
  (using (e eng :- dflash-block-engine)
    (when (and (not cold-tape?) (fx>= B 2) (fl> wave-ms 0.0) (fl> t1-ms 0.5))
      (let ((rk (%dflash-active-cert-rank e.prog)))
        (when (fx>= rk 0)
          (let* ((ir? (%dflash-inram-strided? e.prog))
                 (cr? (%dflash-coal-ready? e.prog))
                 (_   (%dflash-sync-tau-regime! e ir? cr?))
                 (eff (dflash-unified-asymmetric-tau-lane ir? cr? rk))
                 (idx (cond ((fx<= eff 0) 0) ((fx= eff 1) 1) (else 2)))
                 (r   (fl/ wave-ms (flmax 1.0 t1-ms))))
            (cond
              ((fx<= B 3) (dflash-cert-stratified-tau-update! e.tau-b2-by-cert eff r))
              ((fx<= B 5) (dflash-cert-stratified-tau-update! e.tau-b4-by-cert eff r))
              ((fx<= B 9) (dflash-cert-stratified-tau-update! e.tau-b8-by-cert eff r))
              (else       (dflash-cert-stratified-tau-update! e.tau-b16-by-cert eff r)))
            (let-values (((m2 m4 m8 m16)
                          (dflash-monotone-tau-quad
                            (f64vector-ref e.tau-b2-by-cert idx)
                            (f64vector-ref e.tau-b4-by-cert idx)
                            (f64vector-ref e.tau-b8-by-cert idx)
                            (f64vector-ref e.tau-b16-by-cert idx))))
              (f64vector-set! e.tau-b2-by-cert idx m2)
              (f64vector-set! e.tau-b4-by-cert idx m4)
              (f64vector-set! e.tau-b8-by-cert idx m8)
              (f64vector-set! e.tau-b16-by-cert idx m16)))))))
  (void))

;; Unbiased Renewal-Reward realized cost per token (`E[T] / E[N]`):
;; single source of truth delegating to `speculative-roi-gate-renewal-reward-cost`.
(def (dflash-renewal-reward-ms-per-tok (sum-time-ms : :flonum) (sum-toks : :flonum)) => :flonum
  (speculative-roi-gate-renewal-reward-cost (flmax 0.5 sum-time-ms) sum-toks))

;; Unified POO-parameterized zero-regret online DFlash Renewal-Reward ROI gate
;; (`UnifiedSpeculativeRoiGateSafety` + Jensen's Inequality Refutation):
;; demand-driven admission + unbiased `E[T]/E[N]` accounting + Shannon entropy-drop
;; phase-transition wakeup + 1-wave probation fluke rejection.
(def (dflash-engine-reset-roi-gate! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (speculative-roi-gate-reset! e.roi-gate)
    (set! e.roi-backoff-h-mbits 0)
    (when (fx= e.veto-cooldown-rem 0)
      (set! e.cooldown-rem 0)
      (set! e.consec-blocks 0)
      (set! e.backoff-h-mbits 0)
      (set! e.pre-draft-skips 0)))
  (void))

(def (dflash-engine-roi-admit? (eng : dflash-block-engine)) => :boolean
  (using (e eng :- dflash-block-engine)
    (when (speculative-roi-gate-in-cooldown? e.roi-gate)
      (let* ((ir?    (%dflash-inram-strided? e.prog))
             (lh-ok? (entropy-tree-governor-live-h-valid? e.governor))
             (lh-mb  (if lh-ok? (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0))) 0)))
        (when (dflash-entropy-drop-wakeup? ir? e.veto-cooldown-rem (speculative-roi-gate-skip-rem e.roi-gate) lh-ok? lh-mb e.roi-backoff-h-mbits)
          (speculative-roi-gate-arm-canary! e.roi-gate)
          (set! e.roi-backoff-h-mbits 0))))
    (speculative-roi-gate-admit? e.roi-gate #t)))

(def (dflash-engine-roi-observe!
       (eng : dflash-block-engine)
       (admitted? : :boolean)
       (n-acc : :fixnum)
       (draft-ms : :flonum)
       (verify-ms : :flonum)
       (extra-ms : :flonum)
       (cold-tape? : :boolean := #f)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((t1-ms (entropy-tree-governor-t1-ms-ewma e.governor)))
      (when (fl> t1-ms 1.0)
        (let ((was-cd? (speculative-roi-gate-in-cooldown? e.roi-gate)))
          (speculative-roi-gate-observe!
            e.roi-gate admitted? n-acc draft-ms verify-ms extra-ms t1-ms cold-tape? #t)
          (when (and (not was-cd?) (speculative-roi-gate-in-cooldown? e.roi-gate))
            (set! e.roi-backoff-h-mbits
              (if (entropy-tree-governor-live-h-valid? e.governor)
                (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0)))
                0)))))))
  (void))

(def (dflash-engine-propose-tree! (eng : dflash-block-engine) (anchor-tok : :fixnum) (out-toks : :s32vector) (out-pars : :s32vector) (cap : :fixnum) (allow-branch? : :boolean := #t) (force-unthrottled? : :boolean := #f))
  (using (e eng :- dflash-block-engine)
    (set! e.last-obs-ms (dflash-effective-step-obs-ms #f 0.0))
    (set! e.last-flush-ms 0.0)
    (if (or (not e.has-weights?) (fx<= cap 1) (fx> (+ e.ctx-len e.pending-stash e.block-size) e.max-ctx)) (values 1 0 1.0)
      (let* ((ir?    (%dflash-inram-strided? e.prog))
             (lh-ok? (entropy-tree-governor-live-h-valid? e.governor))
             (lh-mb  (if lh-ok? (inexact->exact (round (fl* (entropy-tree-governor-live-h-ewma e.governor) 1000.0))) 0)))
        (when (and (not force-unthrottled?)
                   (dflash-entropy-drop-wakeup? ir? e.veto-cooldown-rem e.cooldown-rem lh-ok? lh-mb e.backoff-h-mbits))
          (set! e.cooldown-rem 0)
          (set! e.backoff-h-mbits 0)
          (set! e.consec-blocks 0))
        ;; Single-authority governor (`singleAuthorityDflashAdmissible` in
        ;; `PhaseADeterministicLeverageSafety.lean`):
        ;;   - Hard periodic-loop veto (`veto-cooldown-rem > 0`) ALWAYS blocks.
        ;;   - On In-RAM Strided (`ir? = #t`), outer `SpeculativeRoiGate` is the sole
        ;;     throughput authority (stale inner `cooldown-rem` / `pre-draft-skips` overridden!).
        ;;   - On Over-RAM (`ir? = #f`), inner cooldown & pre-draft live-entropy gate stay active.
        (let* ((canary (if ir? 4 8))
               (overram-pre-ok?
                 (or ir?
                     (shannon-dflash-adaptive-pre-draft-admissible? #f lh-ok? lh-mb e.pre-draft-skips canary force-unthrottled?)))
               (adm? (dflash-single-authority-admissible? ir? force-unthrottled? #t e.veto-cooldown-rem e.cooldown-rem overram-pre-ok?)))
          (if (not adm?)
            (begin
              (when (fx> e.veto-cooldown-rem 0)
                (set! e.veto-cooldown-rem (fx- e.veto-cooldown-rem 1)))
              (when (fx> e.cooldown-rem 0)
                (set! e.cooldown-rem (fx- e.cooldown-rem 1)))
              (when (and (not ir?) (fx= e.veto-cooldown-rem 0) (fx= e.cooldown-rem 0) (not overram-pre-ok?))
                (set! e.pre-draft-skips (fx+ e.pre-draft-skips 1)))
              (values 1 0 1.0))
            (begin
              (set! e.pre-draft-skips 0)
              (let ((tf0 (%now-ms)))
                ;; Serial FIFO queue pipelining (`dflashFifoPipelineSafe`):
                ;; submit stash-flush asynchronously right before the waited block-diffusion CB!
                (%dflash-flush-stash! e async?: #t)
                (set! e.last-flush-ms (flmax 0.0 (fl- (%now-ms) tf0))))
              (let ((dt-ms (%dflash-run-block-diffusion! e anchor-tok)))
                (if (fl< dt-ms 0.0) (values 1 0 1.0)
                  (let* ((_obs (set! e.last-obs-ms (dflash-effective-step-obs-ms #t dt-ms)))
                         (em-m (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 e.emp-p-ewma)) 1000.0))))
                         (cal (dflash-effective-cal-scale em-m e.total-blocks))
                         (cold-fn (if (or force-unthrottled? ir?)
                                    #f
                                    (lambda (depth is-fork? prob)
                                      (dflash-tree-node-cold-byte-admissible? #f depth is-fork? prob)))))
                    (let-values (((vn br el)
                                  (dflash-build-entropy-tree! anchor-tok e.host-toks e.host-meta e.block-size out-toks out-pars cap dt-ms
                                    (entropy-tree-governor-t1-ms-ewma e.governor) (lambda (B) (%dflash-tau-for-width e B))
                                    allow-branch? force-unthrottled? 0.02 e.max-obs-frac cal e.diff-cal-q16 cold-fn #t)))
                      (set! e.last-el el)
                      (if (fx<= vn 1)
                        ;; `dflash_unverified_block_no_emp_poisoning` + Single-Authority:
                        ;; NEVER decay `emp-p-ewma` on unverified blocked waves; on In-RAM Strided,
                        ;; report wasted draft ONLY to outer `SpeculativeRoiGate` (no double inner cooldown!).
                        (let ((b-cd (if ir? 4 8))
                              (m-cd (dflash-canary-cooldown-cap ir?)))
                          (set! e.emp-p-ewma (dflash-next-emp-p-ewma e.emp-p-ewma #f 0.0))
                          (set! e.entropy-blocked (fx+ e.entropy-blocked 1))
                          (unless force-unthrottled?
                            (dflash-engine-roi-observe! eng #f 1 dt-ms 0.0 0.0 #f))
                          (if ir?
                            (set! e.consec-blocks 0)
                            (let-values (((nc ncd) (shannon-bpat-dflash-canary-backoff-next #t e.consec-blocks 3 b-cd m-cd)))
                              (set! e.consec-blocks nc)
                              (when (fx> ncd 0)
                                (set! e.cooldown-rem (fxmax e.cooldown-rem ncd))
                                (set! e.backoff-h-mbits (if lh-ok? lh-mb 0)))))
                          (values 1 0 1.0))
                        (let-values (((nc _ncd) (shannon-bpat-dflash-canary-backoff-next #f e.consec-blocks 3 (if ir? 4 8) (dflash-canary-cooldown-cap ir?))))
                          (set! e.consec-blocks nc) (set! e.last-prop-n vn)
                          (set! e.total-proposed (fx+ e.total-proposed (fx- vn 1)))
                          (set! e.total-tree-forks (fx+ e.total-tree-forks br)) (values vn br el))))))))))))))

(def (dflash-engine-commit-wave! (eng : dflash-block-engine) (n-acc : :fixnum)
                                 (acc-nodes #f) (next-anchor : :fixnum := -1)) => :void
  (using (e eng :- dflash-block-engine)
    (when (and e.has-weights? (fx> n-acc 0))
      (when (fx> e.last-prop-n 1)
        (let ((obs (dflash-right-censored-emp-p n-acc e.last-prop-n)))
          (set! e.emp-p-ewma (dflash-next-emp-p-ewma e.emp-p-ewma #t obs))
          (set! e.diff-cal-q16 (dflash-update-diffusion-cal-q16 e.diff-cal-q16 n-acc e.last-el))
          (set! e.last-prop-n 0)))
      ;; `SB-20` lazy `B=1` async blit stash + contiguous KV grounding (`base-pos + ctx-len + stash == kvPos`).
      (cond
        ((and e.real-mtap? (fx= n-acc 1)
              (or (not acc-nodes) (and (s32vector? acc-nodes) (fx= (s32vector-ref acc-nodes 0) 0)))
              (fx< (fx+ e.ctx-len (fx+ e.pending-stash e.block-size)) e.max-ctx))
         (%dflash-drain-prefetch! e)
         (when (dflash-stash-b1-tap-async! e.prog e.tap-mh-f16-bid (fx* e.fc-in-mult e.H) +dflash-stash-base+ e.pending-stash e.tape-u8)
           (set! e.pending-stash (fx+ e.pending-stash 1)) (set! e.tap-valid? #t)
           (when (fx>= e.pending-stash +dflash-stash-cap+) (%dflash-flush-stash! e))))
        ;; Serial FIFO pipelined async context grounding + next-wave diffusion prefetch
        ;; (`UnifiedDecodeParityAndGovernanceSafety.lean`): queues grounding + diffusion
        ;; back-to-back asynchronously on Metal's serial FIFO queue so host CPU stability/SSE/poll
        ;; work executes in parallel with GPU diffusion.
        (e.real-mtap?
         (%dflash-flush-stash! e async?: #t)
         (dflash-engine-ground-context-rows! e acc-nodes n-acc 0 wait?: #f)
         (when (fx>= next-anchor 0)
           (%dflash-launch-prefetch-async! e next-anchor)))
        (else (dflash-engine-ground-context-span! e 0 n-acc))))) (void))
(def (dflash-engine-clear-telemetry! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (set! e.total-blocks 0)
    (set! e.total-proposed 0)
    (set! e.total-tree-forks 0)
    (set! e.entropy-blocked 0)
    (set! e.ctx-rebases 0)
    (set! e.loop-vetoes 0)
    (set! e.pre-draft-skips 0)
    (set! e.prefetch-hits 0)
    (set! e.prefetch-discards 0)
    (set! e.last-draft-ms 0.0)
    (set! e.last-flush-ms 0.0)
    (set! e.last-obs-ms 0.0)
    (set! e.last-el 1.0))
  (void))

(def (dflash-engine-reset! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-pending-ground! e)
    (set! e.base-pos 0) (set! e.ctx-len 0) (set! e.pending-stash 0) (set! e.ctx-epoch (fx+ e.ctx-epoch 1))
    (set! e.tap-valid? #f) (set! e.tap-ema-init? #f) (set! e.last-tap-rows 0) (set! e.tap-rows-min 0) (set! e.tap-rows-max 0)
    (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1) (set! e.tap-sampled-epoch e.tap-write-epoch)
    (set! e.cooldown-rem 0) (set! e.veto-cooldown-rem 0) (set! e.backoff-h-mbits 0) (set! e.consec-blocks 0) (set! e.pre-draft-skips 0) (set! e.last-prop-n 0) (set! e.emp-p-ewma 0.72) (set! e.diff-cal-q16 78643)
    ;; Preserve hardware-calibrated `tau-b{2,4,8}-by-cert` across turn resets whenever the
    ;; residency regime (`inram-strided?`) is unchanged (`dflash_inram_cert_invariant_tau_and_reset_persistence_sound`).
    (let ((ir? (%dflash-inram-strided? e.prog)))
      (unless (eq? ir? e.tau-inram-regime?)
        (set! e.tau-inram-regime? ir?)
        (do ((k 0 (fx+ k 1))) ((fx>= k 3))
          (f64vector-set! e.tau-b2-by-cert k (dflash-init-tau-for-cert ir? k 2))
          (f64vector-set! e.tau-b4-by-cert k (dflash-init-tau-for-cert ir? k 4))
          (f64vector-set! e.tau-b8-by-cert k (dflash-init-tau-for-cert ir? k 8))
          (f64vector-set! e.tau-b16-by-cert k (dflash-init-tau-for-cert ir? k 16)))))
    (set! e.last-flush-ms 0.0) (set! e.last-obs-ms 0.0)
    (speculative-roi-gate-reset! e.roi-gate)
    (set! e.roi-backoff-h-mbits 0)) (void))
(def (dflash-engine-stats (eng : dflash-block-engine)) => :list
  (using (e eng :- dflash-block-engine)
    `((has-weights? . ,e.has-weights?) (real-mtap? . ,e.real-mtap?) (packed-q4gpu? . ,e.packed-q4gpu?)
      (fr-q4gpu? . ,(fx>= e.fr-q4gpu-bid 0)) (k-fr . ,e.K-fr) (use-full-vocab? . ,e.use-full-vocab?)
      (fc-in-mult . ,e.fc-in-mult) (block-size . ,e.block-size) (head-dim . ,e.hd) (n-layers . ,e.n-layers) (ram-mb . ,e.ram-mb)
      (base-pos . ,e.base-pos) (ctx-len . ,e.ctx-len) (pending-stash . ,e.pending-stash) (ctx-epoch . ,e.ctx-epoch)
      (ctx-rebases . ,e.ctx-rebases) (loop-vetoes . ,e.loop-vetoes) (total-blocks . ,e.total-blocks) (total-proposed . ,e.total-proposed)
      (prefetch-hits . ,e.prefetch-hits) (prefetch-discards . ,e.prefetch-discards)
      (total-tree-forks . ,e.total-tree-forks) (entropy-blocked . ,e.entropy-blocked) (roi-skips . ,(speculative-roi-gate-roi-skips e.roi-gate))
      (last-draft-ms . ,e.last-draft-ms) (last-flush-ms . ,e.last-flush-ms) (last-el . ,e.last-el)
      (emp-p-ewma . ,e.emp-p-ewma) (diff-cal-q16 . ,e.diff-cal-q16)
      (tau-b2 . ,(f64vector-ref e.tau-b2-by-cert 0))
      (tau-b4 . ,(f64vector-ref e.tau-b4-by-cert 0))
      (tau-b8 . ,(f64vector-ref e.tau-b8-by-cert 0))
      (tau-b16 . ,(f64vector-ref e.tau-b16-by-cert 0))
      (tau-exact-b2 . ,(f64vector-ref e.tau-b2-by-cert 2))
      (tau-exact-b4 . ,(f64vector-ref e.tau-b4-by-cert 2))
      (tau-exact-b8 . ,(f64vector-ref e.tau-b8-by-cert 2))
      (tau-exact-b16 . ,(f64vector-ref e.tau-b16-by-cert 2))
      (frspec-tail-repacks . ,e.frspec-tail-repacks))))

(def (dflash-engine->sub-ms-draft-slot (eng : dflash-block-engine))
  (make-closure-sub-ms-draft-slot-iface
    (lambda (anchor-tok out-toks max-j) (dflash-engine-propose-block! eng anchor-tok out-toks max-j #f))
    (lambda (_toks n-acc) (dflash-engine-commit-wave! eng n-acc)) (lambda () (dflash-engine-reset! eng))))

(.def (DFlashBlockDrafter. self [AlgorithmEngineBase.])
  feature-name: 'dflash-parallel-draft implementation-name: 'dflash-q4gpu-coalesced-block-diffusion-tree-drafter zero-ulp-exact?: #t
  .create: dflash-engine-create .load-safetensors!: dflash-engine-load-safetensors!
  .propose-block!: dflash-engine-propose-block! .propose-tree!: dflash-engine-propose-tree!
  .rollback-ctx!: dflash-engine-rollback-ctx! .as-sub-ms-slot: dflash-engine->sub-ms-draft-slot .stats: dflash-engine-stats)
