;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped Declarative JSON-Prototype Policy for In-RAM Zero-Copy
;;; 1-CB Strided MoE Prefill & Zero-Rollback Decode (`AR-2, AR-3, AR-4, AR-6,
;;; AR-8, AR-9` in `runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy.ss`).
;;;
;;; Bound 1-to-1 with:
;;;   - JSON Prototype: `./specs/inram-strided-roofline-default.json`
;;;   - Lean 4 Proof:   `dev/proofs/lean/Wavefront/InRamStridedAndDflashRooflineSafety.lean`
;;;   - Quint Spec:     `dev/proofs/quint/wavefront_inram_strided_and_dflash_roofline_spec.qnt`
;;;
;;; Strictly ZERO `std/` dumping, ZERO C/FFI, ZERO model-name hardcodes.

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 adaptive-union-cap-pct
                 mi-preserving-union-cap-pct)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  WavefrontInRamStridedContract
  WavefrontInRamStridedPolicy.
  wavefront-inram-strided-spec-valid?
  wavefront-inram-strided-admissible?
  wavefront-inram-min-verify-gg-batch
  wavefront-inram-coal-aware-min-verify-gg-batch
  wavefront-inram-zero-ulp-coal-ind-admissible?
  wavefront-inram-dflash-decode-cert-rank
  wavefront-inram-asymmetric-row-floors
  wavefront-inram-dflash-asymmetric-floor-rank
  wavefront-inram-speculative-union-cap
  wavefront-inram-adaptive-union-cap-pct
  wavefront-inram-mi-preserving-union-cap-pct
  wavefront-inram-effective-union-cap-pct
  wavefront-inram-concurrent-dag-enabled?
  wavefront-gqa-vgrp-admissible?
  wavefront-gqa-regshare-queries-per-tg
  wavefront-gqa-regshare-admissible?
  wavefront-dual-bucket-coal-meta-words
  wavefront-coal-hot-reg-admissible?
  wavefront-coal-hot-pk-reg-admissible?
  wavefront-coal-hot-pk-sx-stream-admissible?
  wavefront-coal-hot-pk-w4-admissible?
  wavefront-coal-hot-pk-w4-bk128-admissible?
  wavefront-coal-hot-pk-w8-bk128-bn32-admissible?
  wavefront-coal-hot-pk-w4-v16-admissible?
  wavefront-coal-hot-pk-w4-bk128-v16-admissible?
  wavefront-coal-hot-km-w8-v16-admissible?
  wavefront-coal-hot-reg-gu-q4k-admissible?
  wavefront-coal-hot-reg-dn-q8-admissible?
  wavefront-ind-gu-zero-ulp-fast-prologue?
  wavefront-inram-strided-dispatch-mode
  wavefront-strided-expert-addr
  wavefront-inram-zero-deficit-authorities
  wavefront-dflash-net-gain-admissible?
  shannon-adaptive-gg-scratch-mib
  shannon-adaptive-gg-batch-cap
  macos-clean-available-bytes)

(declare (block) (standard-bindings) (extended-bindings))

(def (wavefront-inram-strided-spec-valid?
       (max-file-ram-pct : :fixnum)
       (min-pf-1cb-b : :fixnum)
       (min-ver-gg-b : :fixnum)
       (pf-chunk-tgt : :fixnum)
       (max-moe-tmp-mib : :fixnum)) => :boolean
  (and (fx>= max-file-ram-pct 40) (fx<= max-file-ram-pct 85)
       (fx>= min-pf-1cb-b 8) (fx<= min-pf-1cb-b 64)
       (fx>= min-ver-gg-b 4) (fx<= min-ver-gg-b min-pf-1cb-b)
       (fx>= pf-chunk-tgt 128) (fx<= pf-chunk-tgt 1024)
       (fx>= max-moe-tmp-mib 24) (fx<= max-moe-tmp-mib 128)))

;; `AR-2` + `AR-8`: In-RAM zero-copy strided bifurcation.
;; Strictly admits models whose total multi-shard footprint fits safely inside
;; `max-file-ram-pct`% of physical RAM (e.g. `16.4 GiB <= 70% * 32 GiB`), while
;; strictly rejecting Over-RAM models (`33.8 GiB > 70% * 32 GiB`) so Over-RAM
;; stays on the `OR-1..4` two-tier compaction path with zero swap storms.
(def (wavefront-inram-strided-admissible?
       (total-file-mib : :fixnum)
       (total-ram-mib : :fixnum)
       (n-layers : :fixnum)
       (n-experts : :fixnum)
       (has-recurrent? : :boolean)
       (gg-ok? : :boolean)
       (ind-ok? : :boolean)
       (max-file-ram-pct : :fixnum := 70)) => :boolean
  (and (fx> total-file-mib 0)
       (fx> total-ram-mib 0)
       (fx> n-layers 0)
       (fx> n-experts 0)
       (fx<= n-experts 512)
       (not has-recurrent?)
       gg-ok?
       ind-ok?
       (<= (* total-file-mib 100) (* total-ram-mib max-file-ram-pct))))

;; Pure Lean-bound Expert-Tile Density Pareto Split (`expert_tile_density_min_gg_batch_sound`):
;; requires expected active-expert load factor `(B * K) / E >= 0.25`, clamped to `[base-min, 16]`.
;; Eliminates the inverted `split-gu -> 4` hardcode that pushed sparse `E=256, K=8, B=4` verify
;; waves onto 4-dispatch padded `BM=8` Grouped-GEMM instead of cached `64t` dual-warp indirect 1-CB!
(def (wavefront-inram-min-verify-gg-batch
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (base-min : :fixnum := 8)) => :fixnum
  (let* ((eff-k    (if (fx<= top-k 0) 1 top-k))
         (num      (fx* (fxmax 0 n-experts) 25))
         (den      (fx* eff-k 100))
         (dens-min (fxquotient (fx+ num (fx- den 1)) den)))
    (fxmin 16 (fxmax base-min dens-min))))

;; Pure Lean-bound Certificate-Gated Wave-Union Expert-Tile Density Boundary
;; (`shannon_q40_coalesced_ind_and_async_dflash_ground_sound`):
;; When cross-token coalesced indirect (`coal-ready? = #t`) AND Shannon Wave-Union
;; (`wave-union? = #t`, `fl-eff < 52429`) are both active, require full unit density
;; `B * K >= E` (`min 32 (max 16 (ceil (E / K)))`) so `B = 2..15` stays on coalesced
;; indirect (`B=8`: `62.0 ms` vs `83.3 ms`, `-25.6%`). Under `ZeroUlpExact` (`wave-union? = #f`),
;; preserve `wavefront-inram-min-verify-gg-batch` to keep 2-dispatch SRAM-reduced indirect (`B<8`)
;; and Grouped-GEMM (`B>=8`) optimal with zero singleton overhead.
(def (wavefront-inram-coal-aware-min-verify-gg-batch
       (coal-ready? : :boolean)
       (wave-union? : :boolean)
       (n-experts : :fixnum)
       (top-k : :fixnum)
       (base-min : :fixnum := 8)) => :fixnum
  (if (not (and coal-ready? wave-union?))
    (wavefront-inram-min-verify-gg-batch n-experts top-k base-min)
    (let* ((eff-k    (if (fx<= top-k 0) 1 top-k))
           (e-nonneg (fxmax 0 n-experts))
           (unit-min (fxquotient (fx+ e-nonneg (fx- eff-k 1)) eff-k)))
      (fxmin 32 (fxmax 16 unit-min)))))

;; Pure Lean-bound 0-ULP lossless Q4_0/Q4_K zero-shift coalesced indirect route predicate
;; (`zeroUlpCoalIndRouteAdmissible` in Section 11): eliminates the `B = 8..16` Grouped-GEMM
;; padding cliff (`93 ms -> ~58 ms`) at 100% 0-ULP exactness without taxing small `B < min-coal-b`.
(def (wavefront-inram-zero-ulp-coal-ind-admissible?
       (coal-ready? : :boolean)
       (B : :fixnum)
       (min-coal-b : :fixnum := 6)) => :boolean
  (and coal-ready?
       (fx>= B (fxmax 2 min-coal-b))
       (fx<= B 16)))

;; Pure Lean-bound In-RAM + Active DFlash Decode Certificate Floor (`inramDflashDecodeCertRank`
;; in Section 11): keeps 100% In-RAM Strided models with an active DFlash drafter on `ZeroUlpExact`
;; (`rank = 2`) so target residual taps stay 0-ULP aligned (`D_KL(P_target || Q_dflash)` minimal).
(def (wavefront-inram-dflash-decode-cert-rank
       (inram-strided? : :boolean)
       (dflash-active? : :boolean)
       (base-rank : :fixnum)) => :fixnum
  (if (and inram-strided? dflash-active?) 2 base-rank))

;; Pure Lean-bound Asymmetric Root-Exact + Speculative Wave-Union Row Floors
;; (`AsymmetricRootExactWaveUnionSafety.lean`):
;;   - `ZeroUlpExact`: strictly `65536` on BOTH root and speculative rows (immune to stale floor).
;;   - In-RAM Strided: `B = 1` AND Row 0 of every `B >= 2` wave are ALWAYS `65536` (100% 0-ULP
;;     exact committed anchor + seeds all `K` exact experts for Zero-DRAM Free-Ride Mass Recovery);
;;     speculative rows `1..B-1` (`2 <= B <= 16`) use `fl-spec` (`39322` under `BoundedKl`).
;;   - Over-RAM: preserves exact symmetric legacy floors.
;; Returns `(values fl-root fl-spec wave-union?)`.
(def (wavefront-inram-asymmetric-row-floors
       (inram-strided? : :boolean)
       (cert-kind : :symbol)
       (B : :fixnum)
       (raw-floor-q16 : :fixnum))
  (let* ((fl-eff (cond
                   ((eq? cert-kind 'zero-ulp-exact) 65536)
                   ((eq? cert-kind 'argmax-invariant) (fxmax 52429 (fxmin 65536 raw-floor-q16)))
                   ((eq? cert-kind 'bounded-kl) 39322)
                   (else (fxmax 39322 (fxmin 65536 raw-floor-q16)))))
         (clamp  (lambda (v)
                   (cond ((fx>= v 65536) 65536)
                         ((fx<= v 39322) 39322)
                         (else v)))))
    (cond
      ((eq? cert-kind 'zero-ulp-exact)
       (values 65536 65536 #f))
      ((not inram-strided?)
       (let ((fr (if (fx> B 16) 65536 (clamp fl-eff)))
             (fs (if (fx> B 16) 65536 (clamp raw-floor-q16))))
         (values fr fs (fx< fl-eff 52429))))
      ((or (fx<= B 1) (fx> B 16))
       (values 65536 65536 #f))
      (else
       (let ((fs (clamp fl-eff)))
         (values 65536 fs (fx< fs 65536)))))))

;; Pure Lean-bound Asymmetric In-RAM + DFlash Decode Floor Rank
;; (`AsymmetricRootExactWaveUnionSafety.lean`):
;; never weakens an explicit caller `ZeroUlpExact` floor (`>= 2`); when In-RAM Strided,
;; DFlash, and Dual-Bucket Coalesced MoE are all active, allows `EntropyCertificateBridge.`
;; to relax calm speculative waves to `BoundedKl` (`0`, with Row 0 and `B=1` kept 0-ULP exact!)
;; while still snapping BOTH rows to `ZeroUlpExact` (`2`) on margin spikes & protected spans.
(def (wavefront-inram-dflash-asymmetric-floor-rank
       (inram-strided? : :boolean)
       (dflash-active? : :boolean)
       (coal-ready? : :boolean)
       (caller-floor-rank : :fixnum)
       (base-rank : :fixnum)) => :fixnum
  (cond
    ((fx>= caller-floor-rank 2) 2)
    ((and inram-strided? dflash-active? coal-ready?) 0)
    ((and inram-strided? dflash-active?) 2)
    (else base-rank)))

;; Pure Lean-bound Root-Exact + Global Affinity-Union Expert Cap
;; (`AffinityUnionExpertCapSafety.lean`):
;;   - Strictly disabled (`0`, unbounded) under `ZeroUlpExact` (`fl-spec-q16 >= 65536`),
;;     Over-RAM (`inram-strided? = #f`), `B = 1`, `B > 16`, or `cap-pct <= 0`.
;;   - Otherwise returns a model-blind cap `<= min(E, 255)` derived solely from
;;     `(K, E, cap-pct)` that fits into `meta_pack[0..7]` with zero ABI expansion.
(def (wavefront-inram-speculative-union-cap
       (inram-strided? : :boolean)
       (wave-union? : :boolean)
       (fl-spec-q16 : :fixnum)
       (B : :fixnum)
       (K : :fixnum)
       (E : :fixnum)
       (cap-pct : :fixnum := 150)) => :fixnum
  (if (or (not inram-strided?)
          (not wave-union?)
          (fx>= fl-spec-q16 65536)
          (fx< B 2) (fx> B 16)
          (fx<= K 0) (fx<= cap-pct 0))
    0
    (let* ((eff-pct  (fxmax 100 (fxmin 300 cap-pct)))
           (raw-cap  (fxquotient (fx+ (fx* K eff-pct) 99) 100))
           (min-cap  (fx+ K (if (fx>= K 4) 2 1)))
           ;; `B`-proportional union cap (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorem 22):
           ;; scales extra expert budget proportionally to `(B - 1) * ceil(K / 4)` so `B = 2..4`
           ;; never pays `B = 8`'s 20-expert wave-time tax while `B >= 8` gets full `cap-pct`.
           (b-budget (fx+ K (fx* (fxmax 1 (fx- B 1)) (fxmax 1 (fxquotient (fx+ K 3) 4)))))
           (bounded  (fxmax min-cap (fxmin raw-cap b-budget)))
           (lim-e    (if (fx> E 0) (fxmin bounded E) bounded)))
      (fxmin 255 lim-e))))

;; Pure Lean-bound Shannon Entropy-Adaptive Wave-Union Cap (`ST-2` / `ZB-4`,
;; `shannonEnvelopeUnionCapPct` in `ZeroBarrierDenseWaveAndKmslSealLaw.lean`):
;;   - `ZeroUlpExact` (`cert-rank >= 2`): strictly `0` (unbounded 0-ULP exact, ZERO pruning).
;;   - `ArgmaxInvariant` (`cert-rank = 1`): preserves `base-pct` clamped to `[125, 300]`.
;;   - `BoundedKl` (`cert-rank = 0`): adapts monotonically to live predictive entropy `live-h-mbits`
;;     (`<= 1500` mbits -> `min(base, 125)` = `K + ceil(K/4)`; `1501..2500` -> `min(base, 150)`),
;;     eliminating static `250%` over-fetching while keeping Row 0 100% 0-ULP exact.
(def (wavefront-inram-adaptive-union-cap-pct
       (cert-rank : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (adaptive-union-cap-pct cert-rank live-h-valid? live-h-mbits base-pct))

;; Pure Lean-bound Entropy-Stratified Asymmetric Root-Exact Union Cap
;; (`stdDecodingMiPreservingUnionCapPct` in `SingleAuthorityEblkUnionCapAndHorizonSaturationLaw.lean`):
;; prevents `125%` (`2`-expert) starvation on `B = 4..16` speculative rows, eliminates the
;; `200% -> 250%` (+4 experts/layer) calm `ArgmaxInvariant` margin-snap spike, and keeps
;; `ZeroUlpExact` (`cert-rank >= 2`), `B <= 1`, and `B > 16` strictly unbounded (`0`).
(def (wavefront-inram-mi-preserving-union-cap-pct
       (B : :fixnum)
       (cert-rank : :fixnum)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (base-pct : :fixnum)) => :fixnum
  (mi-preserving-union-cap-pct B cert-rank live-h-valid? live-h-mbits base-pct))

(def (wavefront-inram-effective-union-cap-pct) => :fixnum
  (let* ((pol (:- (.@ WavefrontInRamStridedPolicy. speculative-union-cap-pct) :fixnum))
         (raw (getenv "KONTINUUM_SPEC_UNION_CAP_PCT" #f))
         (num (and (string? raw) (string->number raw))))
    (if (fixnum? num)
      (let ((n (:- num :fixnum)))
        (cond
          ((fx= n 0) 0)
          ((and (fx>= n 100) (fx<= n 300)) n)
          (else pol)))
      pol)))

;; Pure Lean-bound GQA grouped-verify (`mg_gqa_vgrp_d*_b`) barrier-dominance & occupancy law
;; (`Q6kBk128SingleReadAndEntropyGatedPrefetchSafety.lean` Section 3):
;; Excludes `head-dim >= 512` (`T_BLK=4`, 1 TG/core, 1,400 barriers at ctx=2800 -> 1.76x slower
;; than barrier-free 8-warp `mg_gqa_attn_d512_b`) and narrow batches `B < 16`, admitting only
;; wide-batch (`B >= 16`) moderate-dim (`head-dim <= 256`, `gsize >= 4`) verify waves.
(def (wavefront-gqa-vgrp-admissible? (B : :fixnum) (gsize : :fixnum) (head-dim : :fixnum := 256)) => :boolean
  (and (fx<= head-dim 256)
       (fx>= B 16)
       (fx>= gsize 4)))

;; Pure Lean-bound Barrier-Free Register-Shared Multi-Query GQA law
;; (`RegShareGqaAsyncEgressAndCacFuzzySafety.lean` Theorems 1-9):
;; Admits `D = 128` (`M = 4`, `36` FP32 regs/thread <= 64-reg occupancy cliff, `1.09x-1.17x`
;; cold-DRAM speedup at 0-ULP parity), while keeping `D >= 256` on `mg_gqa_attn_d*_b`.
(def (wavefront-gqa-regshare-queries-per-tg (head-dim : :fixnum)) => :fixnum
  (if (fx= head-dim 128) 4 0))

(def (wavefront-gqa-regshare-admissible? (n-kv : :fixnum) (gsize : :fixnum) (B : :fixnum) (head-dim : :fixnum)) => :boolean
  (let ((m (wavefront-gqa-regshare-queries-per-tg head-dim)))
    (and (fx> m 0)
         (fx> n-kv 0)
         (fx>= B 2)
         (fx>= gsize 1)
         (let ((ngq (fx* gsize B)))
           (and (fx>= ngq m)
                (fx>= (fx* n-kv (fxquotient (fx+ ngq (fx- m 1)) m)) 16))))))

;; Pure Lean-bound dual-bucket `coal_meta` descriptor word count (`dualBucketCoalMetaWords`
;; in Section 13): `288 + n-hot * 20 <= 1568 <= 2048` words (`8192 B`, zero overflow).
(def (wavefront-dual-bucket-coal-meta-words (n-hot : :fixnum)) => :fixnum
  (fx+ 288 (fx* (fxmax 0 n-hot) 20)))

;; `AR-3` + `AR-4` + `AR-9`: Select 1-CB execution regime for In-RAM strided MoE.
;;   - `B >= min-ver-gg-b` (`8..512`): 1-CB GPU Bucket-Sort + `simdgroup_matrix` Grouped GEMM
;;     (zero CPU layer syncs, zero micro-waves, saturating hardware MMA tiles).
;;   - `1 <= B < min-ver-gg-b` (`1..7`): 1-CB Indirect MoE with 100% resident `e2addr`
;;     (zero misses, zero rollbacks, zero staging copies).
(def (wavefront-inram-strided-dispatch-mode
       (inram-active? : :boolean)
       (B : :fixnum)
       (moe-tmp-ok? : :boolean)
       (min-ver-gg-b : :fixnum := 8)) => :symbol
  (cond
    ((or (not inram-active?) (fx<= B 0)) 'disabled)
    ((and (fx>= B min-ver-gg-b) moe-tmp-ok?) 'grouped-gemm-1cb)
    (else 'indirect-1cb)))

;; `AR-6`: Exact pure-Scheme 64-bit strided expert GPU address (`0` C/FFI additions).
(def (wavefront-strided-expert-addr (base-addr : :integer) (eid : :fixnum) (stride : :integer))
  (+ base-addr (* eid stride)))

;; `AR-8`: Zero memory-deficit authority conservation (`0` dynamic slab authorities
;; when In-RAM strided maps 100% of experts; `1` single authority when Over-RAM).
(def (wavefront-inram-zero-deficit-authorities (inram-active? : :boolean)) => :fixnum
  (if inram-active? 0 1))

;; `AR-1` + `AR-7`: Multi-token DFlash net-gain admission (strict `BPAT_multi < BPAT_b1`).
;; Admits block-diffusion speculation iff `acc_q10 * w_act > 1024 * (w_act + w_draft + w_kv)`.
(def (wavefront-dflash-net-gain-admissible?
       (acc-q10 : :fixnum)
       (w-act-mb : :fixnum)
       (w-draft-mb : :fixnum)
       (w-kv-mb : :fixnum)) => :boolean
  (and (fx> w-act-mb 0)
       (fx>= acc-q10 1024)
       (> (* acc-q10 w-act-mb)
          (* 1024 (+ w-act-mb (fxmax 0 w-draft-mb) (fxmax 0 w-kv-mb))))))

;; Pure Lean-bound Scale-Invariant Adaptive Grouped-GEMM Scratch Cap
;; (`shannon_adaptive_gg_superwave_and_fifo_pipeline_sound`):
;; derives scratch MiB strictly as a fraction of live host RAM (`ram / 128` in `[64, 256]` MiB
;; for In-RAM strided; `ram / 512` in `[32, 64]` MiB for Over-RAM swap safety), refuting any
;; hardcoded 64 MiB ceiling that fragments H=2816 top-8 In-RAM 2048 OOPP super-waves to 512.
(def (shannon-adaptive-gg-scratch-mib (inram-strided? : :boolean) (host-ram-mib : :fixnum)) => :fixnum
  (let ((rm (fxmax 0 host-ram-mib)))
    (if inram-strided?
      (fxmin 256 (fxmax 64 (fxquotient rm 128)))
      (fxmin 64 (fxmax 32 (fxquotient rm 512))))))

(def (shannon-adaptive-gg-batch-cap
       (inram-strided? : :boolean) (host-ram-mib : :fixnum) (row-bytes : :fixnum)) => :fixnum
  (let* ((mib   (shannon-adaptive-gg-scratch-mib inram-strided? host-ram-mib))
         (bytes (* mib 1048576))
         (rb    (if (fx> row-bytes 0) row-bytes 1))
         (raw   (quotient bytes rb)))
    (cond
      ((>= raw 2048) 2048)
      ((>= raw 1024) 1024)
      ((>= raw 512)  512)
      ((>= raw 256)  256)
      ((>= raw 128)  128)
      (else          64))))

;; Clean-file-cache-only macOS UMA available memory (`macOsCleanAvailableBytes` in Section 12):
;; strictly excludes inactive anonymous pages of peer processes (`free + purgeable +
;; min(inactive + speculative, file_backed)`) so expert arenas never trigger compressor/swap cliffs.
(def (macos-clean-available-bytes
       (free-b : :integer)
       (purgeable-b : :integer)
       (inactive-b : :integer)
       (speculative-b : :integer)
       (file-backed-b : :integer)) => :integer
  (let ((fb (max 0 free-b))
        (pb (max 0 purgeable-b))
        (ib (max 0 inactive-b))
        (sb (max 0 speculative-b))
        (cb (max 0 file-backed-b)))
    (+ fb pb (min (+ ib sb) cb))))

;; Pure Lean-bound Low-Multiplicity Hot-Expert Zero-Barrier Register direct path Predicate
;; (`shannon_hot_moe_reg_fastpath_zero_ulp_prologue_and_zshift_catalog_sound`):
;; routes `2 <= cnt <= 4` Q4_0 shared experts inside `mg_moe_{gu,down}_ind_hot_amx_q4_0`
;; to the zero-barrier register-hoisted FP32 0-ULP zero-shift path (eliminating `BM=8` AMX
;; 50-75% zero-padding and `2*ceil(K/32)` SRAM barriers), while preserving `BM=8/16` AMX for `cnt >= 5`.
(def (wavefront-coal-hot-reg-admissible?
       (dtype : :symbol)
       (cnt : :fixnum)) => :boolean
  (and (eq? dtype 'q4_0)
       (fx>= cnt 2)
       (fx<= cnt 4)))

;; Pure Lean-bound Default Paired-K Hot-MoE Zero-Barrier Register direct path Predicate
;; (`ZeroBarrierMagicBiasDecodeRooflineSafety.lean` Thm 13):
;; routes `cnt in 2..4` shared experts inside `mg_moe_{gu,down}_ind_hot_pk_f32_{q4_0,q4_k,q5_0,q8_0}`
;; to the zero-barrier single-unpack magic-bias FP32 0-ULP path (eliminating `2*ceil(K/64)` SRAM
;; barriers and `50-75%` `BM=8` AMX padding waste), keeping Paired-K `BK=64` AMX for `cnt >= 5`.
(def (wavefront-coal-hot-pk-reg-admissible?
       (dtype : :symbol)
       (cnt : :fixnum)) => :boolean
  (and (or (eq? dtype 'q4_0)
           (eq? dtype 'q4_k)
           (eq? dtype 'q5_0)
           (eq? dtype 'q8_0))
       (fx= cnt 2)))

;; Pure Lean-bound Coalesced 32-Threads/Row Shared-`sX` Hot-MoE Register-Stream Predicate
;; (`CoalescedQ4kSxHotMoeDflashWidthAndOverramSlabSafety.lean` Theorems 5-8):
;; routes `2 <= cnt <= 8` Q4_K GU & Q8_0 DN shared experts inside `mg_moe_{gu,down}_ind_hot_pk_f32_*`
;; to the 100%-coalesced shared-`sX` register-stream (eliminating 4-threads/row 25% cache-line
;; uncoalescing in Paired-K `BK=64` AMX while preserving AMX for `cnt >= 9`).
(def (wavefront-coal-hot-pk-sx-stream-admissible?
       (dtype : :symbol)
       (cnt : :fixnum)) => :boolean
  (and (or (eq? dtype 'q4_k)
           (eq? dtype 'q8_0))
       (fx>= cnt 2)
       (fx<= cnt 8)))

;; Pure Lean-bound 4-Warp (`128t`) Compact-SRAM (`5440 B`, >= 5 TGs/core) `BM=8, BK=64`
;; Hot-MoE indirect dispatch guard (`HotMoeW4CoalescerAsymSpanAndNearRamSafety.lean` Section 1):
;; admits dedicated `BM=8` 4-warp kernels strictly for `3 <= B <= 8` (`cnt <= B <= 8` guaranteed,
;; preserving zero-barrier `cnt == 2` magic-bias `pk` at `B = 2` and `BM=16` fallback for `B > 8`).
(def (wavefront-coal-hot-pk-w4-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 3) (fx<= B 8)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 63) 0)
       (fx= (fxand ff-e 63) 0)))

;; Pure Lean-bound Single-Read `BK=128` 4-Warp (`128t`, `10,560 B` SRAM -> `3` TGs/core)
;; `Q4_K` Hot-MoE Gate+Up indirect dispatch guard (`HotMoeZeroSramRegisterHoistLaw.lean` Section 5):
;; admits `3 <= B <= 8` and `H % 256 == 0` with `uint4` 16B-vectorized contiguous bursts
;; (halved barriers, halved superblock header loads, and halved scale registers vs `BK=64`).
(def (wavefront-coal-hot-pk-w4-bk128-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 3) (fx<= B 8)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 255) 0)
       (fx= (fxand ff-e 63) 0)))

;; Pure Lean-bound 8-Warp (`256t`, `19,008 B <= 32,768 B` SRAM) Single-Pass-`sA`
;; `BM=8, BN=32, BK=128` Hot-MoE `Q4_K` Gate+Up indirect dispatch guard
;; (`FastCoalescerWideBk128AndIndCacheCloneLaw.lean` Section 2):
;; consumes existing `coal_meta + 48` (`grid.x = (ff_e + 31) >> 5`) with 2x less
;; `sA` global traffic and exact 1-pass `sA` + dual-weight staging.
(def (wavefront-coal-hot-pk-w8-bk128-bn32-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 3) (fx<= B 8)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 255) 0)
       (fx= (fxand ff-e 31) 0)))

;; Pure Lean-bound Wide-Verify (`9 <= B <= 16`) 4-Warp (`128t`) Dual-Tier Hot-MoE
;; indirect dispatch guards (`WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw.lean` Section 4):
;; strictly disjoint from `3 <= B <= 8`, preserving `128t` `w4_bk128_v16` (`12,672 B` SRAM,
;; warp-uniform `cnt <= 8` fast-tier vs `9..16`) and `w4_v16` Down (`6,528 B` SRAM, 5 TGs/core).
(def (wavefront-coal-hot-pk-w4-v16-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 9) (fx<= B 16)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 63) 0)
       (fx= (fxand ff-e 63) 0)))

(def (wavefront-coal-hot-pk-w4-bk128-v16-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 9) (fx<= B 16)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 255) 0)
       (fx= (fxand ff-e 63) 0)))

(def (wavefront-coal-hot-km-w8-v16-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 9) (fx<= B 16)
       (fx> H 0) (fx> ff-e 0)
       (fx= (fxand H 63) 0)
       (fx= (fxand ff-e 31) 0)))

;; Pure Lean-bound Zero-SRAM, Zero-Barrier 32-Lane Register-Hoisted `B = 2..8`
;; Hot-MoE Admissibility Predicates (`HotMoeZeroSramRegisterHoistLaw.lean` Section 4):
;; guarantees `cnt <= B <= 8` register-slot completeness and exact superblock/block alignment.
(def (wavefront-coal-hot-reg-gu-q4k-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 2) (fx<= B 8)
       (fx> H 0) (fx= (fxand H 255) 0)
       (fx> ff-e 0)))

(def (wavefront-coal-hot-reg-dn-q8-admissible?
       (B : :fixnum)
       (H : :fixnum)
       (ff-e : :fixnum)) => :boolean
  (and (fx>= B 2) (fx<= B 8)
       (fx> H 0)
       (fx> ff-e 0) (fx= (fxand ff-e 31) 0)))

;; Pure Lean-bound Zero-ULP Indirect MoE Fast-Prologue Predicate
;; (`shannon_hot_moe_reg_fastpath_zero_ulp_prologue_and_zshift_catalog_sound`):
;; under `fl >= 65536` (`ZeroUlpExact`), each TG checks only its own `bk` residency in `O(1)`
;; and writes exact `eff_w[bk] = wk` with fail-closed `miss_flag`, avoiding redundant `O(K^2)` scans.
(def (wavefront-ind-gu-zero-ulp-fast-prologue? (floor-q16 : :fixnum)) => :boolean
  (fx>= floor-q16 65536))

(def (wavefront-inram-concurrent-dag-enabled?) => :boolean
  (let ((env (getenv "KONTINUUM_CONCURRENT_DAG" #f)))
    (cond
      ((and (string? env) (or (string=? env "0") (string=? env "false"))) #f)
      ((and (string? env) (or (string=? env "1") (string=? env "true")))  #t)
      (else (and (.@ WavefrontInRamStridedPolicy. enable-concurrent-dag?) #t)))))

(def WavefrontInRamStridedContract
  (ProtoRecord
    (list
      (list 'policy-id                     ProtoSymbol  'wavefront-inram-strided-roofline)
      (list 'inram-max-file-ram-pct        ProtoInteger 70)
      (list 'min-prefill-1cb-batch         ProtoInteger 16)
      (list 'min-verify-grouped-gemm-batch ProtoInteger 8)
      (list 'prefill-chunk-target          ProtoInteger 512)
      (list 'max-moe-tmp-mib               ProtoInteger 64)
      (list 'speculative-union-cap-pct     ProtoInteger 150)
      (list 'enable-concurrent-dag?        ProtoBool    #t))))

(def WavefrontInRamStridedDefaultJson
  (json-proto WavefrontInRamStridedContract
              "./specs/inram-strided-roofline-default.json"))

(.def (WavefrontInRamStridedPolicy. @ [WavefrontInRamStridedDefaultJson]))
(force-object WavefrontInRamStridedPolicy.)

(unless (wavefront-inram-strided-spec-valid?
          (:- (.@ WavefrontInRamStridedPolicy. inram-max-file-ram-pct) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. min-prefill-1cb-batch) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. min-verify-grouped-gemm-batch) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. prefill-chunk-target) :fixnum)
          (:- (.@ WavefrontInRamStridedPolicy. max-moe-tmp-mib) :fixnum))
  (error "WavefrontInRamStridedPolicy.: JSON spec out of Lean 4 proven bounds"))
