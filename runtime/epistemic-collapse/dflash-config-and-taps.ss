;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/dflash-config-and-taps
;;;
;;; Declarative `DFlashDrafterPolicy.` JSON Prototype, HuggingFace `config.json`
;;; Reader (`dflash_config.target_layer_ids` / `mask_token_id` / `block_size`),
;;; Multi-Layer Residual Tap Discovery, Column-Sliced `fc.weight` Uploader, and
;;; Target `embed_tokens[mask_token_id]` Gatherer (`DF-1..DF-4`).
;;;
;;; Strictly ZERO C/FFI, ZERO `std/` additions, ZERO `Chat`/`Live` naming.

(import (only-in :std/encoding/json string->json JSONReadOptions)
        (only-in :clan/poo/object .def .@ .+)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 host-os-detailed-memory-telemetry host-memory-telemetry-total-ram-mib)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-read-file-u8vector host-storage-write-file-u8vector)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-op-count gpu-prog-read-op gpu-prog-alloc-raw-buf!
                 gpu-prog-write-u8! gpu-prog-write-u32! gpu-prog-submit-tape!
                 gpu-prog-wait-ticket! gpu-prog-release-tickets!
                 +mg-op-embed+ +mg-op-rmsnorm-add+ +mg-op-merge-norm-scale+
                 +mg-op-residual-add+ +mg-op-hc-post-inject+
                 +dev-disp-threads+ +dev-buf-device+ +dev-buf-weight+)
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss"
        "dflash-tree-builder.ss")

(export
  DFlashDrafterContract
  DFlashDrafterPolicy.
  dflash-adaptive-max-ram-mb
  dflash-effective-max-ram-mb
  dflash-ram-budget-admissible?
  dflash-net-gain-admissible?
  dflash-novelty-filtered-net-gain-admissible?
  dflash-coord-rollback-plan
  dflash-ground-rebase-needed?
  dflash-prefer-frspec-over-full-amx?
  dflash-frspec-q4gpu-pack-admissible?
  dflash-fc-bf16-extra-mb
  dflash-fc-bf16-admissible?
  dflash-bf16-m8-chunk-plan
  dflash-tap-layer-index-aligned?
  dflash-frspec-shortlist-complete?
  dflash-tap-grid-rows
  dflash-effective-tap-cap
  dflash-tail-aligned-tap-source-row
  dflash-prefill-ground-plan
  dflash-effective-chunk-tap-bounds
  dflash-chunk-ground-plan
  dflash-tap-sample-fresh?
  dflash-aligned-verify-cap
  dflash-single-authority-cooldown
  dflash-kv-hole-size
  dflash-effective-step-obs-ms
  dflash-cooldown-next-state
  stability-loop-evidence-sound?
  (struct-out dflash-checkpoint-config)
  dflash-read-sibling-config
  discover-dflash-layer-taps
  dflash-upload-fc-slices!
  dflash-build-mask-embedding!
  dflash-upload-layers!
  dflash-kdfl-try-load
  dflash-kdfl-save!)

(declare (block) (standard-bindings) (extended-bindings))

(def %df-cfg-json-opts
  (JSONReadOptions key-as-symbol: #f array-as-vector: #f object-as-hash: #t))

(def DFlashDrafterContract
  (ProtoRecord
    (list (list 'max-ram-mb-high-mem   ProtoInteger 512)
          (list 'max-ram-mb-low-mem    ProtoInteger 128)
          (list 'high-mem-host-ram-mib ProtoInteger 0)
          (list 'ram-budget-bps        ProtoInteger 157)
          (list 'default-block-size    ProtoInteger 16)
          (list 'default-max-ctx       ProtoInteger 1024)
          (list 'default-frspec-k      ProtoInteger 16384)
          (list 'max-draft-layers      ProtoInteger 12)
          (list 'max-tap-count         ProtoInteger 12)
          (list 'layer-id-offset       ProtoInteger 0)
          (list 'min-net-gain-bps      ProtoInteger 10300)
          (list 'max-obs-frac-bps      ProtoInteger 3500))))

(def DFlashDrafterPolicy.
  (json-proto DFlashDrafterContract "./features/jacobi-lookahead/specs/dflash-drafter-default.json"))

;; Pure continuous proportional adaptive DFlash RAM budget (`dflashAdaptiveMaxRamMb`):
;; eliminates hardcoded 24 GiB binary cliffs by scaling smoothly across arbitrary hosts
;; (`clamp(floor(host_ram_mib * budget_bps / 10000), min_mb, max_mb)`).
(def (dflash-adaptive-max-ram-mb (host-ram-mib : :fixnum)
                                 (min-mb : :fixnum := 128)
                                 (max-mb : :fixnum := 512)
                                 (budget-bps : :fixnum := 157)) => :fixnum
  (let* ((lo  (fxmax 1 min-mb))
         (hi  (fxmax lo max-mb))
         (rm  (fxmax 0 host-ram-mib))
         (raw (quotient (* rm (fxmax 1 budget-bps)) 10000)))
    (fxmax lo (fxmin hi raw))))

;; Pure policy predicate (`DF-1`): host-RAM-aware draft budget cap.
;; When `high-mem-host-ram-mib == 0` (adaptive default), scales continuously via
;; `dflash-adaptive-max-ram-mb`; positive explicit overrides remain honored verbatim.
(def (dflash-effective-max-ram-mb (host-ram-mib : :fixnum := -1)) => :fixnum
  (let* ((pol  DFlashDrafterPolicy.)
         (rmib (if (fx>= host-ram-mib 0)
                 host-ram-mib
                 (host-memory-telemetry-total-ram-mib (host-os-detailed-memory-telemetry))))
         (hi   (:- (.@ pol max-ram-mb-high-mem) :fixnum))
         (lo   (:- (.@ pol max-ram-mb-low-mem) :fixnum))
         (thr  (:- (.@ pol high-mem-host-ram-mib) :fixnum))
         (bps  (:- (.@ pol ram-budget-bps) :fixnum)))
    (if (fx> thr 0)
      (if (fx>= rmib thr) hi lo)
      (dflash-adaptive-max-ram-mb rmib lo hi bps))))

(def (dflash-ram-budget-admissible? (ram-mb : :fixnum) (host-ram-mib : :fixnum)
                                    (high-mem-mib : :fixnum) (cap-hi : :fixnum) (cap-lo : :fixnum)) => :boolean
  (let ((cap (if (fx> high-mem-mib 0)
               (if (fx>= host-ram-mib high-mem-mib) cap-hi cap-lo)
               (dflash-adaptive-max-ram-mb host-ram-mib cap-lo cap-hi))))
    (and (fx> ram-mb 0) (fx<= ram-mb cap))))

;; Pure AR-7 / DF-4 net-gain guard (bps arithmetic matching Lean 4 proof).
;; Admits DFlash draft wave iff `el_bps * 10000 > min_gain_bps * (tau_bps + obs_bps)`
;; AND `obs_bps <= max_obs_frac_bps`.
(def (dflash-net-gain-admissible? (el-bps : :fixnum) (tau-bps : :fixnum) (obs-bps : :fixnum)
                                  (min-gain-bps : :fixnum) (max-obs-bps : :fixnum)) => :boolean
  (and (fx> tau-bps 0) (fx>= obs-bps 0) (fx<= obs-bps max-obs-bps)
       (> (* el-bps 10000) (* min-gain-bps (+ tau-bps obs-bps)))))

;; Pure `ADS-DF-1` novelty-filtered effective net-gain guard (bound 1-to-1 with
;; `DFlashDynamicalStabilityAndAtomicitySafety.lean`: `noveltyFilteredDflashNetGain`).
;; Any periodic loop wave clamps effective acceptance to `<= 10000 bps` (1 anchor token),
;; strictly refuting 16x abliterated limit-cycle speculative amplification.
(def (dflash-novelty-filtered-net-gain-admissible?
       (raw-el-bps : :fixnum) (non-periodic-el-bps : :fixnum)
       (tau-bps : :fixnum) (obs-bps : :fixnum)
       (min-gain-bps : :fixnum) (max-obs-bps : :fixnum)
       (periodic-loop? : :boolean)) => :boolean
  (let ((eff-el (if periodic-loop?
                  (fxmin non-periodic-el-bps 10000)
                  (fxmin raw-el-bps non-periodic-el-bps))))
    (and (fx> tau-bps 0) (fx>= obs-bps 0) (fx<= obs-bps max-obs-bps)
         (> (* eff-el 10000) (* min-gain-bps (+ tau-bps obs-bps))))))

;; Pure `ADS-DF-2` coordinate-aligned rollback planner (bound 1-to-1 with
;; `dflashCoordRollback`): maps `(base-pos, ctx-len, target-pos)` to
;; `(values new-base new-ctx keep-tap?)` preserving `new-base + new-ctx <= target-pos`.
(def (dflash-coord-rollback-plan (base-pos : :fixnum) (ctx-len : :fixnum) (target-pos : :fixnum))
  (let ((tp (fxmax 0 target-pos))
        (bp (fxmax 0 base-pos))
        (cl (fxmax 0 ctx-len)))
    (cond
      ((fx< tp bp)            (values tp 0 #f))
      ((fx< tp (fx+ bp cl))   (values bp (fx- tp bp) (fx> tp 0)))
      (else                   (values bp cl (fx> tp 0))))))

;; Pure `DF-5` RoPE-coherent sliding epoch rebase trigger (bound 1-to-1 with
;; `dflashGroundWithRebase`): triggers clean rebase before `ctx + g + block > max-ctx`.
(def (dflash-ground-rebase-needed? (ctx-len : :fixnum) (g : :fixnum)
                                   (block-size : :fixnum) (max-ctx : :fixnum)) => :boolean
  (and (fx> block-size 0)
       (fx<= (fx* 2 block-size) max-ctx)
       (fx> (fx+ (fx+ (fxmax 0 ctx-len) (fxmax 0 g)) block-size) max-ctx)))

;; Pure `DF-6` vocab-ratio roofline selection law (bound 1-to-1 with
;; `dflashPreferFrspecOverFullAmx`): when `has-frspec-blk?` and `vocab > 2 * k-fr`
;; (e.g. Gemma-4 `262144 > 32768`, 16x LM-head weight ratio), select coalesced `FR-Spec`
;; instead of full-vocab `mg_lmhead_amx`.
(def (dflash-prefer-frspec-over-full-amx? (vocab-size : :fixnum) (k-fr : :fixnum)
                                          (has-frspec-blk? : :boolean)) => :boolean
  (and has-frspec-blk? (fx> k-fr 0) (fx> vocab-size (fx* 2 k-fr))))

;; Pure `DF-7` multi-dtype `FR-Spec -> Q4_0_GPU` MMA packing guard (bound 1-to-1 with
;; `dflashFrSpecQ4GpuPackAdmissible`): admits both `Q4_0 (2)` and `Q6_K (14)` LM-heads
;; regardless of `softcap` (`softcap` is applied losslessly inside `mg_dflash_block_topk_entropy_b`).
(def (dflash-frspec-q4gpu-pack-admissible? (lm-dtype : :fixnum) (hidden-dim : :fixnum)
                                           (k-fr : :fixnum) (has-packer? : :boolean)
                                           (has-mma? : :boolean)) => :boolean
  (and (or (fx= lm-dtype 2) (fx= lm-dtype 14))
       (fx> hidden-dim 0)
       (fx= (fxmodulo hidden-dim 64) 0)
       (fx> k-fr 0)
       has-packer?
       has-mma?))

;; Pure `DF-9` target layer tap offset coherence (bound 1-to-1 with `dflashTapLayerIndexAligned`):
;; HF `hidden_states[tid + 1]` is 0-indexed layer `tid`, so `tid - 1 + id-offset == tid` iff `id-offset == 1`.
(def (dflash-tap-layer-index-aligned? (tid : :fixnum) (id-offset : :fixnum) (num-layers : :fixnum)) => :boolean
  (and (fx> tid 0) (fx< tid num-layers)
       (fx= (fx+ (fx- tid 1) id-offset) tid)))

;; Pure `DF-10` byte-complete ranked bilingual `FR-Spec` shortlist admission (bound 1-to-1 with
;; `dflashFrSpecShortlistComplete`): ensures all 256 single-byte ASCII/punctuation tokens are
;; covered (even when SentencePiece puts them at `236700+`) and packed BEFORE `DF-8b` warmup.
(def (dflash-frspec-shortlist-complete?
       (k-fr : :fixnum) (byte-slots : :fixnum) (ascii-slots : :fixnum)
       (cjk-slots : :fixnum) (pinned-slots : :fixnum) (packed-before-warmup? : :boolean)) => :boolean
  (and (fx>= byte-slots 256)
       (fx> ascii-slots 0)
       (fx> cjk-slots 0)
       (fx<= (fx+ (fx+ byte-slots ascii-slots) (fx+ cjk-slots pinned-slots)) k-fr)
       packed-before-warmup?))

;; Pure `DF-11a` tap capture grid-kernel row parity (bound 1-to-1 with `dflashTapGridRows`):
;; launch `min(B, tap-max-rows)` rows matching `mg_eagle_tap_copy_b` `copy_rows = min(B, max_rows)`.
(def (dflash-tap-grid-rows (B : :fixnum) (tap-max-rows : :fixnum)) => :fixnum
  (fxmin (fxmax 0 B) (fxmax 0 tap-max-rows)))

;; Lean-bound OOPP tail-aligned tap cap: under compacted OOPP waves (`oopp-tail-cap > 0`),
;; bounds every tap layer's `max_rows` to `min(max-tap-rows, oopp-tail-cap)` so all `M`
;; tap layers capture the exact identical contiguous trailing suffix `[kvPos - cap .. kvPos - 1]`.
(def (dflash-effective-tap-cap (max-tap-rows : :fixnum) (oopp-tail-cap : :fixnum)) => :fixnum
  (let ((mr (fxmax 0 max-tap-rows)))
    (if (fx> oopp-tail-cap 0)
      (fxmin mr oopp-tail-cap)
      mr)))

;; Lean-bound tail-aligned source row index (`mg_dflash_tap_scatter_f16_b`):
;; maps destination row `r in [0 .. min(B, cap)-1]` to `(B - min(B, cap)) + r`,
;; eliminating the prefix-capture misalignment bug when `B > cap`.
(def (dflash-tail-aligned-tap-source-row (B : :fixnum) (cap : :fixnum) (r : :fixnum)) => :fixnum
  (let ((rows (dflash-tap-grid-rows B cap)))
    (fx+ (fx- (fxmax 0 B) rows) (fxmax 0 r))))

;; Pure `DF-11b` prefill multi-row tail grounding planner (bound 1-to-1 with `dflashPrefillGroundPlan`):
;; returns `(values new-base new-ctx row-start ground-n rebased?)` restoring `new-base + new-ctx == kv-pos`.
(def (dflash-prefill-ground-plan
       (base-pos : :fixnum) (ctx-len : :fixnum) (kv-pos : :fixnum)
       (last-tap-rows : :fixnum) (block-size : :fixnum) (max-ctx : :fixnum))
  (let* ((bp (fxmax 0 base-pos))
         (cl (fxmax 0 ctx-len))
         (kp (fxmax 0 kv-pos))
         (tr (fxmax 0 last-tap-rows))
         (abs-end (fx+ bp cl)))
    (if (or (fx<= kp abs-end) (fx<= tr 0) (fx<= max-ctx block-size))
      (values bp cl 0 0 #f)
      (let ((gap (fx- kp abs-end))
            (max-span (fx- max-ctx block-size)))
        (if (and (fx<= gap tr) (fx<= (fx+ cl gap) max-span))
          (values (if (fx= cl 0) (fx- kp gap) bp)
                  (fx+ cl gap)
                  (fx- tr gap)
                  gap
                  #f)
          (let ((g (fxmin tr (fxmin kp max-span))))
            (values (fx- kp g) g (fx- tr g) g #t)))))))

;; Pure Warm-Tape Chunk Tap Bounds resolver (`dflashEffectiveChunkTapBounds` in Lean 4 Section 17):
;; On warm `ind-cache` tape hits, the compile-time post-tap hook does not re-execute so
;; `(tap-min, tap-max) == (0, 0)` while every tap layer executed the cached dyadic `rows = last-tap`
;; kernel; resolve `(0, 0)` to `(last-tap, last-tap)` while keeping misaligned `tap-min != tap-max`
;; strictly fail-closed `(0, 0)`.
(def (dflash-effective-chunk-tap-bounds (tap-min : :fixnum) (tap-max : :fixnum) (last-tap : :fixnum))
  (cond
    ((and (fx= tap-min 0) (fx= tap-max 0))
     (let ((lt (fxmax 0 last-tap))) (values lt lt)))
    ((and (fx> tap-min 0) (fx= tap-min tap-max))
     (values tap-min tap-max))
    (else (values 0 0))))

;; Pure Multi-Chunk Prefill Continuity planner (bound 1-to-1 with `dflashChunkGroundPlan`):
;; Given a completed prefill chunk `[chunk-c0, chunk-c0 + chunk-cb)` within `total-pf`,
;; `tap-rows-min` and `tap-rows-max` across all captured tap layers:
;;   1. Refuses misaligned compacted OOPP chunks (`tap-rows-min != tap-rows-max` or `<= 0`).
;;   2. Skips early bulk chunks strictly before `win-lo = max(0, total-pf - (max-ctx - block-size))`.
;;   3. Grounds the exact trailing overlap `[chunk-end - ground-n, chunk-end)` immediately before
;;      the next chunk overwrites `tap_mh_f16`, restoring `new-base + new-ctx == chunk-end`!
(def (dflash-chunk-ground-plan
       (base-pos : :fixnum) (ctx-len : :fixnum)
       (chunk-c0 : :fixnum) (chunk-cb : :fixnum) (total-pf : :fixnum)
       (tap-rows-min : :fixnum) (tap-rows-max : :fixnum)
       (block-size : :fixnum) (max-ctx : :fixnum))
  (let* ((bp   (fxmax 0 base-pos))
         (cl   (fxmax 0 ctx-len))
         (c0   (fxmax 0 chunk-c0))
         (cb   (fxmax 0 chunk-cb))
         (cend (fx+ c0 cb))
         (span (fx- max-ctx block-size))
         (win-lo (fxmax 0 (fx- total-pf span))))
    (if (or (fx<= cb 0) (fx<= span 0)
            (fx<= tap-rows-min 0) (not (fx= tap-rows-min tap-rows-max))
            (fx<= cend win-lo))
      (values bp cl 0 0 #f)
      (let* ((need-lo (fxmax c0 win-lo))
             (want    (fxmin tap-rows-min (fxmax 0 (fx- cend need-lo)))))
        (if (fx<= want 0)
          (values bp cl 0 0 #f)
          (let ((abs-end (fx+ bp cl)))
            ;; `dflashChunkContiguousRebase` (Section 11): cold initial chunk `bp = 0, cl = 0, c0 = 0`
            ;; appends contiguously (`abs-end == c0`) with `rebased? = #f` (eliminating spurious `reb = 1`).
            (if (and (fx= abs-end c0) (fx<= (fx+ cl want) span) (fx= want cb))
              (values bp (fx+ cl want) (fx- tap-rows-min want) want #f)
              (values (fx- cend want) want (fx- tap-rows-min want) want #t))))))))

;; Pure `ADS-DF-4b` tap freshness guard (bound 1-to-1 with `tapSampleFresh`):
;; prevents counterfeit `d_obs = 0` from reading an unchanged cached tap buffer.
(def (dflash-tap-sample-fresh? (tap-write-epoch : :fixnum) (last-sampled-epoch : :fixnum)) => :boolean
  (fx> tap-write-epoch last-sampled-epoch))

;; Pure Draft-Verify Cap Parity law (bound 1-to-1 with `alignedVerifyCap`):
;; ensures `effCap >= draftLen` whenever `draftLen <= min(hwLim, room)` so DFlash trees
;; drafted up to `dflash-verify-cap` (e.g. 12) are never silently truncated to 8.
(def (dflash-aligned-verify-cap (wave-cap : :fixnum) (draft-len : :fixnum)
                                (hw-lim : :fixnum) (room : :fixnum)) => :fixnum
  (fxmin (fxmax 1 hw-lim) (fxmin (fxmax 1 room) (fxmax wave-cap draft-len))))

;; Pure Single-Authority Cooldown law (bound 1-to-1 with `singleAuthorityCooldownWaves`):
;; strictly bounds stall waves to `<= max-cd` (refuting 104-wave dual-cooldown amplification).
(def (dflash-single-authority-cooldown (inner-cd : :fixnum) (max-cd : :fixnum)) => :fixnum
  (fxmax 0 (fxmin inner-cd max-cd)))

;; Pure All-Regime KV Contiguity metric (bound 1-to-1 with `dflashKvHole`):
;; returns 0 iff `base-pos + ctx-len >= kv-pos` across R0/R1/B=1/Tree transitions.
(def (dflash-kv-hole-size (kv-pos : :fixnum) (base-pos : :fixnum) (ctx-len : :fixnum)) => :fixnum
  (fxmax 0 (fx- kv-pos (fx+ base-pos ctx-len))))

;; Pure Cooldown Zero-Phantom-Observer-Cost law (bound 1-to-1 with `effectiveStepObsMs`):
;; strictly returns `0.0` whenever GPU diffusion was skipped (e.g. cooldown), preventing
;; stale `last-draft-ms` from deflating `t1-ms-ewma` and inflating `tau(B)` / `c_obs`.
(def (dflash-effective-step-obs-ms (did-run? : :boolean) (measured-ms : :flonum)) => :flonum
  (if did-run? (flmax 0.0 measured-ms) 0.0))

;; Pure Bounded Cooldown & Hysteresis Reset law (bound 1-to-1 with `cooldownNextState`):
;; resets `consec` to `0` once cooldown engages (`nc >= max-consec`) so post-cooldown
;; probes receive a clean `max-consec` window instead of permanent 1-strike re-locking.
(def (dflash-cooldown-next-state (blocked? : :boolean) (consec : :fixnum)
                                 (max-consec : :fixnum) (cd-waves : :fixnum))
  (if (not blocked?)
    (values 0 0)
    (let ((nc (fx+ (fxmax 0 consec) 1))
          (mc (fxmax 1 max-consec))
          (cw (fxmax 0 cd-waves)))
      (if (fx>= nc mc)
        (values 0 cw)
        (values nc 0)))))

;; Pure `ADS-SPEC-1` specificity / non-interference guard (bound 1-to-1 with
;; `stabilityLoopEvidenceSound`): healthy non-periodic diverse token windows NEVER
;; fire false rollbacks/stops solely from 1-step residual closeness.
(def (stability-loop-evidence-sound?
       (periodic-surface? : :boolean)
       (tap-fresh? : :boolean)
       (info-exhausted? : :boolean)
       (tap-dist : :fixnum)
       (max-tap-rec-dist : :fixnum)
       (unique-window-tokens : :fixnum)
       (min-unique-for-healthy : :fixnum)) => :boolean
  (or periodic-surface?
      (and tap-fresh?
           (fx<= tap-dist max-tap-rec-dist)
           info-exhausted?
           (fx< unique-window-tokens min-unique-for-healthy))))

(defstruct dflash-checkpoint-config
  ((target-layer-ids : :list)
   (mask-token-id    : :fixnum)
   (block-size       : :fixnum)
   (rms-norm-eps     : :flonum)
   (rope-theta       : :flonum)
   (hidden-act       : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#dflash-checkpoint-config)

(def (%num->fl x defv)
  (cond ((flonum? x) x) ((fixnum? x) (exact->inexact x)) ((number? x) (exact->inexact x)) (else defv)))

(def (%num->fx x defv)
  (cond ((fixnum? x) x) ((integer? x) (inexact->exact x)) (else defv)))

;; Read sibling HuggingFace `config.json` next to `model.safetensors` (`DF-2`).
;; Returns `dflash-checkpoint-config` or `#f` when unavailable.
(def (dflash-read-sibling-config path-or-u8)
  (if (not (string? path-or-u8))
    #f
    (let* ((dir  (path-directory path-or-u8))
           (cpath (path-expand "config.json" dir)))
      (if (not (host-storage-file-exists? cpath))
        #f
        (with-catch
          (lambda (_e) #f)
          (lambda ()
            (let* ((raw (host-storage-read-file-u8vector cpath))
                   (obj (and (u8vector? raw) (string->json (utf8->string raw) %df-cfg-json-opts))))
              (if (not (hash-table? obj))
                #f
                (let* ((dcfg  (hash-get obj "dflash_config"))
                       (tids0 (and (hash-table? dcfg) (hash-get dcfg "target_layer_ids")))
                       (tids  (if (list? tids0)
                                (let lp ((xs tids0) (acc '()))
                                  (if (null? xs) (reverse acc)
                                    (lp (cdr xs) (cons (%num->fx (car xs) 0) acc))))
                                '()))
                       (mtok  (if (hash-table? dcfg) (%num->fx (hash-get dcfg "mask_token_id") -1) -1))
                       (bsz   (let ((b1 (and (hash-table? dcfg) (hash-get dcfg "block_size")))
                                    (b2 (hash-get obj "block_size")))
                                (%num->fx (or b1 b2) (:- (.@ DFlashDrafterPolicy. default-block-size) :fixnum))))
                       (eps   (%num->fl (hash-get obj "rms_norm_eps") 1e-6))
                       (rpar  (hash-get obj "rope_parameters"))
                       (rth   (%num->fl (or (hash-get obj "rope_theta")
                                            (and (hash-table? rpar) (hash-get rpar "rope_theta")))
                                        1000000.0))
                       (hact0 (hash-get obj "hidden_act"))
                       (hact  (if (string? hact0) (string->symbol hact0) 'silu)))
                  (make-dflash-checkpoint-config tids mtok bsz eps rth hact))))))))))

;; Model-blind discovery of exact transformer layer output `(op-idx . buf-id)` for EVERY layer `0..L-1`.
;; - Gemma-4 parallel MoE: each layer ends with `+mg-op-merge-norm-scale+` (`out-b = op[3]`).
;; - Standard dense / hybrid Qwen3.5: each layer has 2 residual adds (attn + MLP); the 2nd ends layer `l`.
;; Returns `(values tap-ops-s32 tap-bids-s32)` matching `target-layer-ids`, or `(values #f #f)`.
(def (discover-dflash-layer-taps prog (target-layer-ids : :list) (id-offset : :fixnum := 0))
  (let* ((nops (gpu-prog-op-count prog))
         (v    (make-u32vector 40 0))
         (emb-pair #f)
         (mns-ops  '())
         (res-ops  '()))
    (do ((i 0 (fx+ i 1))) ((fx>= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)))
        (cond
          ((fx= k +mg-op-embed+)
           (set! emb-pair (cons i (u32vector-ref v 1))))
          ((fx= k +mg-op-merge-norm-scale+)
           (let ((ob (u32vector-ref v 3)))
             (when (and (fx>= ob 0) (fx< ob #x80000000))
               (set! mns-ops (cons (cons i ob) mns-ops)))))
          ((or (fx= k +mg-op-rmsnorm-add+)
               (fx= k +mg-op-residual-add+)
               (fx= k +mg-op-hc-post-inject+))
           (let ((ob (if (fx= k +mg-op-rmsnorm-add+) (u32vector-ref v 2) (u32vector-ref v 1))))
             (when (and (fx>= ob 0) (fx< ob #x80000000))
               (set! res-ops (cons (cons i ob) res-ops))))))))
    ;; Build `layer-ends` vector of length `L` where `layer-ends[l]` = output of layer `l` (0-indexed).
    (let* ((layer-ends
             (if (pair? mns-ops)
               (list->vector (reverse mns-ops))
               (let* ((ord (reverse res-ops))
                      (nr  (length ord))
                      (nl  (fxquotient nr 2))
                      (vec (make-vector nl #f)))
                 (do ((l 0 (fx+ l 1))) ((fx>= l nl) vec)
                   (vector-set! vec l (list-ref ord (fx+ (fx* l 2) 1)))))))
           (nl (vector-length layer-ends))
           (kt (length target-layer-ids)))
      (if (or (fx<= nl 0) (fx<= kt 0) (fx> kt (:- (.@ DFlashDrafterPolicy. max-tap-count) :fixnum)))
        (values #f #f)
        (let ((ops-v  (make-s32vector kt -1))
              (bids-v (make-s32vector kt -1))
              (ok?    #t))
          (let lp ((xs target-layer-ids) (idx 0))
            (when (and ok? (pair? xs))
              ;; HF `hidden_states[tid]`: `tid = 0` is embed, `tid >= 1` is layer `(tid - 1) + id-offset`.
              (let* ((tid (:- (car xs) :fixnum))
                     (li  (fx+ (fx- tid 1) id-offset))
                     (pr  (cond
                            ((and (fx= tid 0) (fx= id-offset 0) emb-pair) emb-pair)
                            ((and (fx>= li 0) (fx< li nl)) (vector-ref layer-ends li))
                            ((fx>= nl 1) (vector-ref layer-ends (fxmax 0 (fxmin (fx- nl 1) li))))
                            (else #f))))
                (if (not (pair? pr))
                  (set! ok? #f)
                  (begin
                    (s32vector-set! ops-v  idx (car pr))
                    (s32vector-set! bids-v idx (cdr pr))
                    (lp (cdr xs) (fx+ idx 1)))))))
          (if ok? (values ops-v bids-v) (values #f #f)))))))

;; Zero-shader column-sliced `fc.weight` `[H, K_tap * H]` -> `K_tap` separate `[H, H]` Q4_0 GPU buffers!
;; Exploits exact linearity `W_fc * [h_0; ...; h_{K-1}] = sum_t W_fc^(t) * h_t` (`DF-2`).
(def (dflash-upload-fc-slices! prog u8 (e-fc : safetensors-tensor-entry) (K-tap : :fixnum) (H : :fixnum) (kdfl #f))
  (let* ((full-cols (:- (cadr (safetensors-tensor-entry-shape e-fc)) :fixnum))
         (row-b-all (eagle-qrow-bytes full-cols +eagle-dt-q4-0+))
         (row-b-h   (eagle-qrow-bytes H +eagle-dt-q4-0+))
         (cached    (and (hash-table? kdfl) (hash-get kdfl "fc.q4")))
         (full-q4   (if (u8vector? cached) cached
                      (let ((b (make-u8vector (* H row-b-all) 0)))
                        (safetensors-quantize-matrix-q4! u8 e-fc b 0)
                        (when (hash-table? kdfl) (hash-put! kdfl "fc.q4" b))
                        b)))
         (slice-q4  (make-u8vector (* H row-b-h) 0))
         (out-bids  (make-s32vector K-tap -1)))
    (if (not (fx= full-cols (fx* K-tap H)))
      #f
      (let ((ok? #t))
        (do ((t 0 (fx+ t 1))) ((or (not ok?) (fx>= t K-tap)))
          (let ((col-off (fx* t row-b-h)))
            (do ((r 0 (fx+ r 1))) ((fx>= r H))
              (let ((src-o (+ (* r row-b-all) col-off))
                    (dst-o (* r row-b-h)))
                (subu8vector-move! full-q4 src-o (+ src-o row-b-h) slice-q4 dst-o)))
            (let ((bid (dflash-alloc-u8! prog slice-q4)))
              (if (fx< bid 0)
                (set! ok? #f)
                (s32vector-set! out-bids t bid)))))
        (and ok? out-bids)))))

;; Gather target `embed_tokens[mask_token_id]` into a GPU f32 buffer `[H]` ONCE at load time (`DF-2`).
(def (dflash-build-mask-embedding! prog (tp : eagle-hidden-taps) (p-embed : :fixnum)
                                   (tok1-bid : :fixnum) (mask-tok-id : :fixnum) (tape : :u8vector)) => :fixnum
  (let* ((H   (eagle-hidden-taps-hidden-dim tp))
         (V   (eagle-hidden-taps-vocab-size tp))
         (mid (gpu-prog-alloc-raw-buf! prog (fxmax 16 (fx* H 4)) 0)))
    (if (or (fx< mid 0) (fx< p-embed 0) (fx< mask-tok-id 0) (fx>= mask-tok-id V))
      -1
      (let ((t1 (make-u32vector 1 mask-tok-id)))
        (gpu-prog-write-u32! prog tok1-bid 0 t1 1)
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-threads+ p-embed H 1 1 256 1 1
          `((0 ,(bitwise-ior +dev-buf-weight+ (eagle-hidden-taps-embed-wid tp)))
            (1 ,(bitwise-ior +dev-buf-device+ mid))
            (2 ,(bitwise-ior +dev-buf-device+ tok1-bid)))
          `((3 ,(u32s->u8v-le '(1)))
            (4 ,(u32s->u8v-le (list H)))
            (5 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-dtype tp))))
            (6 ,(u32s->u8v-le '(1)))
            (7 ,(u32s->u8v-le (list (eagle-hidden-taps-embed-scale tp))))))
        (let ((tk (gpu-prog-submit-tape! prog tape 1)))
          (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
          (gpu-prog-release-tickets! prog)
          (if (fx>= tk 0) mid -1))))))

;; Compact binary `.kdfl` Q4_0 disk cache beside `model.safetensors` (`0.25s` warm load vs cold quant).
(def +kdfl-magic+ #x4C46444B) ;; "KDFL" LE
(def (%kdfl-path path-or-u8)
  (and (string? path-or-u8) (path-expand "dflash-q4_0.kdfl" (path-directory path-or-u8))))
(def (%kdfl-put32! u off v)
  (u8vector-set! u off (fxand v #xFF)) (u8vector-set! u (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! u (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! u (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF)))

(def (dflash-kdfl-try-load path-or-u8 (src-len : :integer))
  (let ((kp (%kdfl-path path-or-u8)))
    (if (not (and kp (host-storage-file-exists? kp)))
      #f
      (with-catch
        (lambda (_e) #f)
        (lambda ()
          (let ((raw (host-storage-read-file-u8vector kp)))
            (if (or (not (u8vector? raw)) (< (u8vector-length raw) 20)
                    (not (fx= (eagle-read-u32-le raw 0) +kdfl-magic+))
                    (not (fx= (eagle-read-u32-le raw 4) 1))
                    (not (= (+ (eagle-read-u32-le raw 8) (* (eagle-read-u32-le raw 12) 4294967296)) src-len)))
              #f
              (let ((n (eagle-read-u32-le raw 16)) (ht (make-hash-table)) (pos 20) (rlen (u8vector-length raw)) (ok? #t))
                (do ((i 0 (fx+ i 1))) ((or (not ok?) (fx>= i n)))
                  (if (> (+ pos 8) rlen) (set! ok? #f)
                    (let* ((nl (eagle-read-u32-le raw pos)) (bl (eagle-read-u32-le raw (fx+ pos 4))))
                      (if (> (+ pos 8 nl bl) rlen) (set! ok? #f)
                        (let ((nu (make-u8vector nl 0)) (bu (make-u8vector bl 0)))
                          (subu8vector-move! raw (fx+ pos 8) (fx+ pos 8 nl) nu 0)
                          (subu8vector-move! raw (fx+ pos 8 nl) (fx+ pos 8 nl bl) bu 0)
                          (hash-put! ht (utf8->string nu) bu)
                          (set! pos (+ pos 8 nl bl)))))))
                (and ok? ht)))))))))

(def (dflash-kdfl-save! path-or-u8 (src-len : :integer) ht) => :boolean
  (let ((kp (%kdfl-path path-or-u8)))
    (if (not (and kp (hash-table? ht) (fx> (hash-length ht) 0)))
      #f
      (with-catch
        (lambda (_e) #f)
        (lambda ()
          (let ((items '()) (tot 20))
            (hash-for-each
              (lambda (k v)
                (when (and (string? k) (u8vector? v))
                  (let ((ku (string->utf8 k)))
                    (set! items (cons (cons ku v) items))
                    (set! tot (+ tot 8 (u8vector-length ku) (u8vector-length v))))))
              ht)
            (let ((out (make-u8vector tot 0)) (pos 20))
              (%kdfl-put32! out 0 +kdfl-magic+)
              (%kdfl-put32! out 4 1)
              (%kdfl-put32! out 8 (bitwise-and src-len #xFFFFFFFF))
              (%kdfl-put32! out 12 (bitwise-and (arithmetic-shift src-len -32) #xFFFFFFFF))
              (%kdfl-put32! out 16 (length items))
              (for-each
                (lambda (pr)
                  (let* ((ku (car pr)) (vu (cdr pr)) (nl (u8vector-length ku)) (bl (u8vector-length vu)))
                    (%kdfl-put32! out pos nl)
                    (%kdfl-put32! out (fx+ pos 4) bl)
                    (subu8vector-move! ku 0 nl out (fx+ pos 8))
                    (subu8vector-move! vu 0 bl out (fx+ pos 8 nl))
                    (set! pos (+ pos 8 nl bl))))
                items)
              (host-storage-write-file-u8vector kp out)
              #t)))))))

(def (%kdfl-mat-u8 u8 ent (key : :string) kdfl)
  (let ((hit (and (hash-table? kdfl) (hash-get kdfl key))))
    (if (u8vector? hit)
      hit
      (let* ((sh   (safetensors-tensor-entry-shape ent))
             (rows (:- (car sh) :fixnum)) (cols (:- (cadr sh) :fixnum))
             (buf  (make-u8vector (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)) 0)))
        (safetensors-quantize-matrix-q4! u8 ent buf 0)
        (when (hash-table? kdfl) (hash-put! kdfl key buf))
        buf))))

(def (%kdfl-concat-u8 u8 ents (key : :string) kdfl)
  (let ((hit (and (hash-table? kdfl) (hash-get kdfl key))))
    (if (u8vector? hit)
      hit
      (let* ((rows (let lp ((xs ents) (a 0)) (if (null? xs) a (lp (cdr xs) (+ a (:- (car (safetensors-tensor-entry-shape (car xs))) :fixnum))))))
             (cols (:- (cadr (safetensors-tensor-entry-shape (car ents))) :fixnum))
             (buf  (make-u8vector (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)) 0)))
        (let lp ((xs ents) (off 0))
          (when (pair? xs) (lp (cdr xs) (safetensors-quantize-matrix-q4! u8 (car xs) buf off))))
        (when (hash-table? kdfl) (hash-put! kdfl key buf))
        buf))))

;; Upload all `n-lay` DFlash transformer layers (`Q4_0_GPU` MMA when `pk?`) + optional per-layer KV.
;; Slices `w-kv` directly out of quantized `w-qkv` (`0` redundant quantization!) and supports `.kdfl` cache.
(def (dflash-upload-layers! prog u8 idx (pfx : :string) (n-lay : :fixnum)
                            (H : :fixnum) (hd : :fixnum) (kvdim : :fixnum) (max-ctx : :fixnum)
                            (pk? : :boolean) (pl-kv? : :boolean)
                            (p-pack : :fixnum) (raw-tmp : :fixnum) (tape : :u8vector)
                            (make-lay-fn : :procedure) (kdfl #f))
  (let ((lays (make-vector n-lay #f)) (ok? #t))
    (do ((l 0 (fx+ l 1))) ((or (not ok?) (fx>= l n-lay)))
      (let* ((ls (number->string l))
             (lk (lambda (suf) (safetensors-lookup idx (list (string-append pfx "layers." ls "." suf)))))
             (eq (lk "self_attn.q_proj.weight")) (ek (lk "self_attn.k_proj.weight"))
             (ev (lk "self_attn.v_proj.weight")) (eo (lk "self_attn.o_proj.weight"))
             (eg (lk "mlp.gate_proj.weight")) (eu (lk "mlp.up_proj.weight")) (ed (lk "mlp.down_proj.weight"))
             (na (lk "input_layernorm.weight")) (nf (lk "post_attention_layernorm.weight"))
             (nqw (lk "self_attn.q_norm.weight")) (nkw (lk "self_attn.k_norm.weight")))
        (if (not (and eq ek ev eo eg eu ed))
          (set! ok? #f)
          (let* ((qdim  (:- (car (safetensors-tensor-entry-shape eq)) :fixnum))
                 (qkv-d (+ qdim (* 2 kvdim)))
                 (Id    (:- (car (safetensors-tensor-entry-shape eg)) :fixnum))
                 (qkv-u (%kdfl-concat-u8 u8 (list eq ek ev) (string-append "l" ls ".qkv") kdfl))
                 (kv-u  (and pl-kv?
                             (let* ((qoff (* qdim (eagle-qrow-bytes H +eagle-dt-q4-0+)))
                                    (klen (- (u8vector-length qkv-u) qoff))
                                    (sub  (make-u8vector klen 0)))
                               (subu8vector-move! qkv-u qoff (u8vector-length qkv-u) sub 0)
                               sub)))
                 (o-u   (%kdfl-mat-u8 u8 eo (string-append "l" ls ".o") kdfl))
                 (g-u   (%kdfl-mat-u8 u8 eg (string-append "l" ls ".g") kdfl))
                 (u-u   (%kdfl-mat-u8 u8 eu (string-append "l" ls ".u") kdfl))
                 (d-u   (%kdfl-mat-u8 u8 ed (string-append "l" ls ".d") kdfl)))
            (vector-set! lays l
              (make-lay-fn
                (dflash-alloc-f32v! prog (safetensors-read-f32-vector u8 na H))
                (dflash-pack-q4gpu-u8! prog qkv-u qkv-d H pk? p-pack raw-tmp tape)
                (if pl-kv? (dflash-alloc-u8! prog kv-u) -1)
                (if nqw (dflash-alloc-f32v! prog (safetensors-read-f32-vector u8 nqw hd)) -1)
                (if nkw (dflash-alloc-f32v! prog (safetensors-read-f32-vector u8 nkw hd)) -1)
                (dflash-pack-q4gpu-u8! prog o-u H qdim pk? p-pack raw-tmp tape)
                (dflash-alloc-f32v! prog (safetensors-read-f32-vector u8 nf H))
                (dflash-pack-q4gpu-u8! prog g-u Id H pk? p-pack raw-tmp tape)
                (dflash-pack-q4gpu-u8! prog u-u Id H pk? p-pack raw-tmp tape)
                (dflash-pack-q4gpu-u8! prog d-u H Id pk? p-pack raw-tmp tape)
                (if pl-kv? (gpu-prog-alloc-raw-buf! prog (* max-ctx kvdim 4) 0) -1)
                (if pl-kv? (gpu-prog-alloc-raw-buf! prog (* max-ctx kvdim 4) 0) -1)))))))
    (and ok? lays)))

;; Pure Lean-bound Zero-Decode-Cost Native BF16 `w-fc` Grounding Precision Law
;; (`DF-FC-BF16`, `DflashFcBf16GroundingPrecisionLaw.lean`):
;; Keeps `fc.weight` (`M*H -> H`) in native BF16 strictly during context grounding
;; when remaining RAM headroom after `FR-Spec` fits `extra-mb` (0 shortlist loss,
;; 0 decode-loop cost), failing closed to `Q4_0_GPU` otherwise.
(def (dflash-fc-bf16-extra-mb (H : :fixnum) (fc-c : :fixnum)) => :fixnum
  (if (or (fx<= H 0) (fx<= fc-c 0))
    0
    (let* ((b16 (* H fc-c 2))
           (bq4 (* H (fxquotient fc-c 32) 18))
           (ex  (- b16 bq4)))
      (if (<= ex 0) 0 (quotient (+ ex 1048575) 1048576)))))

(def (dflash-fc-bf16-admissible?
       (real-mtap? : :boolean)
       (dtype-bf16? : :boolean)
       (p-bf16-m8 : :fixnum)
       (H : :fixnum)
       (fc-c : :fixnum)
       (ram-mb-with-fr : :fixnum)
       (ram-lim-mb : :fixnum)) => :boolean
  (and real-mtap?
       dtype-bf16?
       (fx>= p-bf16-m8 0)
       (fx> H 0)
       (fx> fc-c 0)
       (fx= (fxmodulo fc-c 32) 0)
       (fx<= (fx+ ram-mb-with-fr (dflash-fc-bf16-extra-mb H fc-c)) ram-lim-mb)))

;; Exact `M=8` chunk striping plan for `mg_qmm_spec_bf16_m8`:
;; returns list of `(row0 chunk-m x-byte-off y-byte-off)` covering `[0, g)`
;; contiguously with `1 <= chunk-m <= 8` and strictly in-bounds byte offsets.
(def (dflash-bf16-m8-chunk-plan (g : :fixnum) (H : :fixnum) (K : :fixnum)) => :list
  (if (or (fx<= g 0) (fx<= H 0) (fx<= K 0))
    '()
    (let lp ((r0 0) (acc '()))
      (if (fx>= r0 g)
        (reverse acc)
        (let ((cm (fxmin 8 (fx- g r0))))
          (lp (fx+ r0 cm)
              (cons (list r0 cm (* r0 K 4) (* r0 H 4)) acc)))))))
