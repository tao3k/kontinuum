;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/residency-stratum-policy
;;; Feature:   Fail-Closed Wavefront Residency Contract &
;;;            Over-RAM SSD-I/O Roofline Governor
;;;
;;; Declarative L1 JSON-Prototype contract (`specs/residency-stratum-default.json`)
;;; composed on `RateDistortionContractMixin.` and bound 1-to-1 with:
;;;   - Lean 4:  `dev/proofs/lean/Wavefront/FastPathIntegrityAndOverRamRooflineSafety.lean`
;;;   - Quint:   `dev/proofs/quint/wavefront_fastpath_integrity_and_overram_roofline_spec.qnt`
;;;   - Attack:  `dev/proofs/attacks/wavefront-direct path-integrity-and-overram-roofline-attack.json`
;;;
;;; Strictly component-scoped inside `runtime/wavefront/features/elastic-wavefront-moe/`
;;; (ZERO `std/` additions, ZERO `Chat`/`Live` naming pollution, ZERO C/FFI).

(import (only-in :clan/poo/object .def .@ force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects RateDistortionContractMixin.)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  WavefrontResidencyStratumContract
  WavefrontResidencyStratumDefaultJson
  WavefrontResidencyStratumPolicy.
  current-wavefront-strict-residency-contract?
  wavefront-residency-stratum-spec-valid?
  validate-wavefront-residency-stratum-spec!
  wavefront-kmsl-cache-admissible?
  wavefront-residency-contract-verdict
  wavefront-over-ram-regime?
  wavefront-adaptive-inram-ceiling-mib
  wavefront-adaptive-over-ram-regime?
  wavefront-thermodynamic-stratum-inram-working-set-mib
  wavefront-thermodynamic-stratum-over-ram-regime?
  wavefront-inram-clean-mmap-admissible?
  wavefront-inram-staging-cap-clamp
  wavefront-scale-invariant-arena-admissible?
  wavefront-inram-anti-regression-ok?
  wavefront-fisher-boundary-cap
  wavefront-fisher-middle-cap
  wavefront-fisher-layer-caps
  wavefront-over-ram-prefill-cold-cap
  wavefront-over-ram-prefill-batch-cold-cap
  wavefront-over-ram-prefill-compact-safe?
  overram-fused-spine-compact-admissible?
  overram-fused-shortlist-spine-bounded-kl-admissible?
  overram-shortlist-cold-cap
  overram-zero-cov-priority-alloc
  wavefront-over-ram-ssd-read-mib
  wavefront-over-ram-ssd-wall-ms)

(declare (block) (standard-bindings) (extended-bindings))

(def WavefrontResidencyStratumContract
  (ProtoRecord
    (list
      (list 'policy-id                              ProtoSymbol  'wavefront-residency-stratum)
      (list 'require-residency-contract             ProtoBool    #t)
      (list 'require-kmsl-manifest-closure          ProtoBool    #t)
      (list 'require-kmsl-symbol-seal               ProtoBool    #t)
      (list 'over-ram-trigger-pct                   ProtoInteger 95)
      (list 'over-ram-prefill-warm-cold-cap         ProtoInteger 32)
      (list 'over-ram-prefill-cold-boot-cap         ProtoInteger 48)
      (list 'over-ram-prefill-cold-boot-live-pct    ProtoInteger 25)
      (list 'over-ram-prefill-min-mass-floor-q16    ProtoInteger 39322)
      (list 'over-ram-require-cold-madvise-dontneed ProtoBool    #t)
      ;; Adaptive `0` sentinel: probe/calibrate live host SSD & UMA bandwidth dynamically
      ;; (ZERO hardcoded machine-specific bandwidth literals!).
      (list 'over-ram-ssd-bw-mib-s                  ProtoInteger 0)
      (list 'over-ram-ram-bw-mib-s                  ProtoInteger 0))))

;; Runtime fail-closed parameter: defaults to `#t` so missing certified
;; residency PSOs (`split-ind`, `fused-ind`, `gated-rec`, `grouped-gemm`) raise immediately
;; instead of silently falling back to 10x slower 40-sync execution.
(def current-wavefront-strict-residency-contract? (make-parameter #t))

;; Bit-identical to Lean 4 `kmslCacheAdmissible`:
;; Requires 100% generator manifest closure (`tracked-deps == total-deps`),
;; matching source digest, and `0` missing required kernel symbols.
(def (wavefront-kmsl-cache-admissible?
       (total-deps : :fixnum)
       (tracked-deps : :fixnum)
       (src-digest-match? : :boolean)
       (missing-sym-count : :fixnum)) => :boolean
  (and (fx> total-deps 0)
       (fx= tracked-deps total-deps)
       src-digest-match?
       (fx= missing-sym-count 0)))

;; Bit-identical to Lean 4 `fastpathContractVerdict`:
;; Returns `'certified`, `'degraded-warn`, or `'rejected-fail-closed`.
(def (wavefront-residency-contract-verdict
       (strict? : :boolean)
       (ind-req? : :boolean) (ind-ok? : :boolean)
       (gg-req? : :boolean)  (gg-ok? : :boolean)
       (gated-rec-req? : :boolean) (gated-rec-ok? : :boolean)
       (missing-sym-count : :fixnum := 0)) => :symbol
  (let ((all-ok? (and (or (not ind-req?) ind-ok?)
                      (or (not gg-req?) gg-ok?)
                      (or (not gated-rec-req?) gated-rec-ok?)
                      (fx= missing-sym-count 0))))
    (cond
      (all-ok? 'certified)
      (strict? 'rejected-fail-closed)
      (else    'degraded-warn))))

;; Bit-identical to Lean 4 `overRamRegime` (`OR-1`):
;; Classifies a model as Over-RAM (`>= trigger-pct%` of physical host RAM) using
;; the TRUE multi-shard + host-PLE disk footprint (`model-file-mib`).
(def (wavefront-over-ram-regime?
       (model-file-mib : :fixnum)
       (host-ram-mib : :fixnum)
       (trigger-pct : :fixnum := 95)) => :boolean
  (and (fx> host-ram-mib 0)
       (fx> model-file-mib 0)
       (fx>= trigger-pct 75)
       (fx<= trigger-pct 100)
       (>= (* model-file-mib 100) (* host-ram-mib trigger-pct))))

;; Bit-identical to Lean 4 `adaptiveInRamCeilingMib` & `adaptiveOverRamRegime`:
;; Scale-invariant Four-Stratum Belady-Safe classification across ALL hosts (`>= 2 GiB`)
;; respecting both proportional OS floor (`18.75%`, refined by live `gpu-cap-mib`, capped at `50%`)
;; and proportional EMUU-KV cap (`0.75%`, floor `16 MiB`). ZERO hardcoded machine constants!
(def (wavefront-adaptive-inram-ceiling-mib
       (host-ram-mib : :fixnum)
       (gpu-cap-mib : :fixnum := 0)
       (os-floor-bps : :fixnum := 1875)
       (emuu-cap-bps : :fixnum := 75)) => :fixnum
  (if (fx<= host-ram-mib 0)
    0
    (let* ((prop  (fxmax 1 (:- (quotient (* host-ram-mib (fxmax 1 os-floor-bps)) 10000) :fixnum)))
           (half  (fxquotient host-ram-mib 2))
           (os-fl (if (and (fx> gpu-cap-mib 0) (fx< gpu-cap-mib host-ram-mib))
                    (fxmin half (fxmax prop (fx- host-ram-mib gpu-cap-mib)))
                    (fxmin half prop)))
           (emuu  (fxmax 16 (:- (quotient (* host-ram-mib (fxmax 1 emuu-cap-bps)) 10000) :fixnum)))
           (ram-u (fxmax 0 (fx- host-ram-mib os-fl)))
           (hcap  (if (fx> gpu-cap-mib 0) (fxmin ram-u gpu-cap-mib) ram-u)))
      (fxmax 0 (fx- hcap emuu)))))

(def (wavefront-adaptive-over-ram-regime?
       (model-file-mib : :fixnum)
       (host-ram-mib : :fixnum)
       (gpu-cap-mib : :fixnum := 0)
       (os-floor-bps : :fixnum := 1875)
       (emuu-cap-bps : :fixnum := 75)) => :boolean
  (and (fx> host-ram-mib 0)
       (fx> model-file-mib 0)
       (fx> model-file-mib
            (wavefront-adaptive-inram-ceiling-mib host-ram-mib gpu-cap-mib os-floor-bps emuu-cap-bps))))

;; Pure Lean-bound Full Four-Stratum In-RAM Working-Set Accounting:
;; includes Stratum-0 spine + Stratum-2 routed experts + companion overlay weights (e.g. MTP)
;; + live KV/GDN/staging footprint (`ZERO` omitted overlay/KV blindspot!).
(def (wavefront-thermodynamic-stratum-inram-working-set-mib
       (compute-mib : :fixnum)
       (routed-mib : :fixnum)
       (spine-mib : :fixnum)
       (overlay-mib : :fixnum := 0)
       (kv-stage-mib : :fixnum := 0)) => :fixnum
  (fx+ (fxmax (fxmax 0 compute-mib)
              (fx+ (fxmax 0 routed-mib) (fxmax 0 spine-mib)))
       (fx+ (fxmax 0 overlay-mib) (fxmax 0 kv-stage-mib))))

;; Pure Lean-bound Scale-Invariant Four-Stratum CBF Over-RAM Classification:
;; enters Four-Stratum Elastic Over-RAM (`#t`) whenever:
;;   1. `ws-mib` exceeds the hardware UMA/GPU ceiling (`wavefront-adaptive-inram-ceiling-mib`), OR
;;   2. Live available RAM telemetry is present (`avail-ram-mib > 0`) AND
;;      `ws-mib > avail-ram-mib + already-wired-mib` (proactively avoiding swap/compression
;;      thrashing on shared desktop Macs even before `pressure-lvl` escalates to `>= 1`,
;;      matching `live_avail_ram_guard_fail_closed`!), OR
;;   3. Host is under active kernel pressure (`pressure-lvl >= 1` or `swapout-pps > 0`) AND
;;      `ws-mib > live-cap`.
;; Strictly scale-invariant across ALL hosts (`16 GiB`, `24 GiB`, `32 GiB`, `64 GiB+`), ZERO hardcodes!
(def (wavefront-thermodynamic-stratum-over-ram-regime?
       (ws-mib : :fixnum)
       (host-ram-mib : :fixnum)
       (gpu-cap-mib : :fixnum := 0)
       (avail-ram-mib : :fixnum := 0)
       (already-wired-mib : :fixnum := 0)
       (pressure-lvl : :fixnum := 0)
       (swapout-pps : :fixnum := 0)
       (os-floor-bps : :fixnum := 1875)
       (emuu-cap-bps : :fixnum := 75)) => :boolean
  (and (fx> host-ram-mib 0)
       (fx> ws-mib 0)
       (let ((hw-ceil (wavefront-adaptive-inram-ceiling-mib host-ram-mib gpu-cap-mib os-floor-bps emuu-cap-bps))
             (live-cap (fx+ (fxmax 0 avail-ram-mib) (fxmax 0 already-wired-mib))))
         (or (fx> ws-mib hw-ceil)
             (and (or (fx> avail-ram-mib 0) (fx>= pressure-lvl 1) (fx> swapout-pps 0))
                  (fx> ws-mib live-cap))))))

;; Pure Lean-bound Scale-Invariant Clean-File Read-Only `In-RAM Strided` Admission
;; (`PhysicalRooflineAndInRamCleanMmapSafety.lean` `PB-1`):
;; Excludes unused Over-RAM staging buffers from `inram-ws-mib`, accounts exact
;; `already-wired = dense-kv-mib + stage-mib`, requires `inram-ws-mib <= hw-ceil`,
;; `pressure-lvl == 0`, `swapout-pps == 0`, and live headroom covering active clean
;; working set (`active-clean-pct%` of `inram-ws-mib`, default `45%`, floor `dense-kv-mib`).
(def (wavefront-inram-clean-mmap-admissible?
       (compute-mib : :fixnum)
       (overlay-mib : :fixnum)
       (kv-mib : :fixnum)
       (dense-kv-mib : :fixnum)
       (stage-mib : :fixnum)
       (host-ram-mib : :fixnum)
       (gpu-cap-mib : :fixnum := 0)
       (avail-ram-mib : :fixnum := 0)
       (pressure-lvl : :fixnum := 0)
       (swapout-pps : :fixnum := 0)
       (active-clean-pct : :fixnum := 45)) => :boolean
  (let* ((inram-ws (fx+ (fxmax 0 compute-mib) (fx+ (fxmax 0 overlay-mib) (fxmax 0 kv-mib))))
         (hw-ceil  (wavefront-adaptive-inram-ceiling-mib host-ram-mib gpu-cap-mib 1875 75))
         (dkv      (fxmax 0 dense-kv-mib))
         (live-cap (fx+ (fxmax 0 avail-ram-mib) (fx+ dkv (fxmax 0 stage-mib))))
         (act-pct  (:- (quotient (+ (* inram-ws (fxmax 0 active-clean-pct)) 99) 100) :fixnum))
         (act-need (fxmax dkv act-pct)))
    (and (fx> host-ram-mib 0)
         (fx> inram-ws 0)
         (fx>= active-clean-pct 30)
         (fx<= active-clean-pct 60)
         (fx= pressure-lvl 0)
         (fx= swapout-pps 0)
         (fx<= inram-ws hw-ceil)
         (or (fx<= avail-ram-mib 0)
             (fx<= act-need live-cap)))))

;; Pure Lean-bound Zero-Staging-Bloat Clamp (`PB-1b`):
;; When clean-file `inram-strided` is admitted (`0` staging copies needed), clamps
;; Over-RAM staging slot allocation to `sc-min`, saving multi-hundred-MiB dirty RAM.
(def (wavefront-inram-staging-cap-clamp
       (inram-admitted? : :boolean)
       (sc-req : :fixnum)
       (sc-min : :fixnum)) => :fixnum
  (if inram-admitted? sc-min (fxmax sc-min sc-req)))

;; Pure Lean-bound Lagrangian Fisher Cross-Layer Non-Uniform Hot-Core Waterfilling
;; (`four_stratum_fisher_waterfill_caps_sound`):
;; assigns `5:4` (`1.25x`) sensitivity weight to high-sensitivity boundary layers
;; while guaranteeing `topK <= middleCap <= boundaryCap <= nExperts` and
;; `nB * boundaryCap + nM * middleCap <= hotCoreSlots` (`CBF h(x_t) >= 0`, `top1Dropped == 0`).
(def (wavefront-fisher-boundary-cap
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (hot-core-slots : :fixnum) (boundary-layers : :fixnum := 4)) => :fixnum
  (cond
    ((or (fx<= n-layers 0) (fx<= n-experts 0)) 0)
    ((fx>= hot-core-slots (fx* n-layers n-experts)) n-experts)
    ((fx< hot-core-slots (fx* n-layers top-k))
     (fxmin n-experts (fxquotient (fxmax 0 hot-core-slots) n-layers)))
    (else
     (let* ((n-b   (fxmin n-layers (fx* 2 (fxmax 0 boundary-layers))))
            (n-m   (fx- n-layers n-b))
            (extra (fx- hot-core-slots (fx* n-layers top-k)))
            (denom (fx+ (fx* 5 n-b) (fx* 4 n-m)))
            (d-b   (fxmin (fx- n-experts top-k) (fxquotient (fx* 5 extra) denom))))
       (fx+ top-k d-b)))))

(def (wavefront-fisher-middle-cap
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (hot-core-slots : :fixnum) (boundary-layers : :fixnum := 4)) => :fixnum
  (cond
    ((or (fx<= n-layers 0) (fx<= n-experts 0)) 0)
    ((fx>= hot-core-slots (fx* n-layers n-experts)) n-experts)
    ((fx< hot-core-slots (fx* n-layers top-k))
     (fxmin n-experts (fxquotient (fxmax 0 hot-core-slots) n-layers)))
    (else
     (let* ((n-b   (fxmin n-layers (fx* 2 (fxmax 0 boundary-layers))))
            (n-m   (fx- n-layers n-b))
            (extra (fx- hot-core-slots (fx* n-layers top-k)))
            (denom (fx+ (fx* 5 n-b) (fx* 4 n-m)))
            (d-b   (fxmin (fx- n-experts top-k) (fxquotient (fx* 5 extra) denom)))
            (rem   (fx- extra (fx* n-b d-b)))
            (d-m   (if (fx= n-m 0)
                     d-b
                     (fxmin d-b (fxmin (fx- n-experts top-k) (fxquotient rem n-m))))))
       (fx+ top-k d-m)))))

(def (wavefront-fisher-layer-caps
       (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)
       (hot-core-slots : :fixnum) (boundary-layers : :fixnum := 4)) => :vector
  (let* ((nl (fxmax 0 n-layers))
         (bl (fxmax 0 boundary-layers))
         (bc (wavefront-fisher-boundary-cap nl n-experts top-k hot-core-slots bl))
         (mc (wavefront-fisher-middle-cap nl n-experts top-k hot-core-slots bl))
         (v  (make-vector nl mc)))
    (do ((l 0 (fx+ l 1))) ((fx>= l nl) v)
      (when (or (fx< l bl) (fx>= l (fx- nl bl)))
        (vector-set! v l bc)))))

;; Bit-identical to Lean 4 `overRamPrefillColdCap` (`OR-2`):
;; Strictly caps per-layer prefill cold-expert union `<= stage-cap` so `nw = 1`
;; (single micro-wave, ZERO multi-wave stalls) while allowing a wider cold-boot
;; window (`cold-boot-cap`) before Tier-1 Hot-Core reaches `cold-boot-live-pct%`.
(def (wavefront-over-ram-prefill-cold-cap
       (over-ram? : :boolean)
       (stage-cap : :fixnum)
       (live-hot : :fixnum)
       (n-experts : :fixnum)
       (warm-cap : :fixnum := 32)
       (cold-boot-cap : :fixnum := 48)
       (cold-boot-live-pct : :fixnum := 25)) => :fixnum
  (if (or (not over-ram?) (fx<= stage-cap 0) (fx<= n-experts 0))
    0
    (let* ((cold-boot? (fx< (fx* (fxmax 0 live-hot) 100) (fx* n-experts (fxmax 1 cold-boot-live-pct))))
           (raw-cap    (if cold-boot? cold-boot-cap warm-cap)))
      (fxmin stage-cap (fxmax 8 raw-cap)))))

;; Scale-invariant batch-proportional Over-RAM prefill cold-expert cap
;; (`overRamSafePrefillBatchColdCap` in `OverRamCbfEnvelopeAndSingleWavePrefillLaw.lean`):
;; bounds per-layer cold SSD copies proportionally to chunk batch `max(top-k, ceil(batch / 2))`
;; within `[min(stage-cap, top-k), base-cap]`, preserving `100%` exact Spine Row `B - 1`,
;; `nw == 1`, AND strictly positive bulk-row cold reserve for recurrent GDN transitions
;; (refuting `ceil(batch / 4)` bulk-row starvation `rem = 0` on `B = 27` `Qwen4-35B`!).
(def (wavefront-over-ram-prefill-batch-cold-cap
       (over-ram? : :boolean)
       (batch : :fixnum)
       (top-k : :fixnum)
       (stage-cap : :fixnum)
       (live-hot : :fixnum)
       (n-experts : :fixnum)
       (warm-cap : :fixnum := 32)
       (cold-boot-cap : :fixnum := 48)
       (cold-boot-live-pct : :fixnum := 25)) => :fixnum
  (let ((base (wavefront-over-ram-prefill-cold-cap
                over-ram? stage-cap live-hot n-experts warm-cap cold-boot-cap cold-boot-live-pct)))
    (if (or (fx<= base 0) (fx<= batch 0))
      0
      (let* ((k-fl  (fxmax 1 top-k))
             (b-cap (fxmax k-fl (fxquotient (fx+ batch 1) 2))))
        (fxmin base b-cap)))))

;; Bit-identical to Lean 4 `overRamPrefillCompactSafe` (`OR-3`):
;; Over-RAM prefill compaction is admissible ONLY when:
;;   1. `over-ram?` is `#t` (In-RAM models are untouched),
;;   2. `batch >= 2` and `floor-q16 < 65536` (`zero-ulp-exact` strictly fails closed with `0` pruning),
;;   3. `cold-cap` is bounded `1 <= cold-cap <= stage-cap` (`nw = 1`),
;;   4. `spine-exact?` is `#t` (spine row `sp-r` is 100% exact),
;;   5. `evict-cold-mmap?` is `#t` (`MADV_DONTNEED` enforced after staging -> `dSwap = 0`).
(def (wavefront-over-ram-prefill-compact-safe?
       (over-ram? : :boolean)
       (batch : :fixnum)
       (floor-q16 : :fixnum)
       (cold-cap : :fixnum)
       (stage-cap : :fixnum)
       (spine-exact? : :boolean)
       (evict-cold-mmap? : :boolean)) => :boolean
  (and over-ram?
       (fx>= batch 2)
       (fx>= floor-q16 39322)
       (fx< floor-q16 65536)
       (fx> cold-cap 0)
       (fx<= cold-cap stage-cap)
       spine-exact?
       evict-cold-mmap?))

;; Pure Lean-bound Over-RAM Fused Spine-At-Tail `nw = 1` Compaction Admission (`SMH-3a`,
;; `OverramFusedSpineCollapseAndHandoffRoiLaw.lean`):
;; Admits `pre-wired-overram-prefill-compact!` on pure Over-RAM fused forced-prefix +
;; spine decision hops (`sp-row == batch - 1`, `batch >= 2`) such as `STRUCT-JSON`
;; shortlist hops and short fused prompts, strictly leaving In-RAM (`over-ram? = #f`),
;; `zero-ulp-exact` (`floor-q16 >= 65536`), and fused verify-suffix waves (`sp-row < batch - 1`)
;; completely untouched.
(def (overram-fused-spine-compact-admissible?
       (over-ram? : :boolean)
       (fused? : :boolean)
       (batch : :fixnum)
       (sp-row : :fixnum)
       (floor-q16 : :fixnum)
       (stage-cap : :fixnum)
       (evict-cold-mmap? : :boolean)) => :boolean
  (and over-ram?
       fused?
       (fx>= batch 2)
       (fx= sp-row (fx- batch 1))
       (fx>= floor-q16 39322)
       (fx< floor-q16 65536)
       (fx> stage-cap 0)
       evict-cold-mmap?))

;; Pure Lean-bound Over-RAM Fused Closed-Set Shortlist Resident-First `BoundedKl`
;; Spine Admission (`SMH-4a`, `OverramShortlistSpineBoundedKlAndKvRegimeRecalLaw.lean`):
;; Admits resident-first `BoundedKl` + Top-1 protection on `sp-row = batch - 1` ONLY
;; on Over-RAM fused grammar closed-set shortlist hops (`0 < shortlist-len <= 1024`,
;; i.e., <= 64 warp-16 enum candidates under `BoundedKl`), strictly leaving In-RAM,
;; `zero-ulp-exact`, open-vocab prompt prefill (`shortlist-len == 0`), and wide FR-Spec
;; vocab shortlists (`shortlist-len > 1024`) completely untouched.
(def (overram-fused-shortlist-spine-bounded-kl-admissible?
       (over-ram? : :boolean)
       (fused? : :boolean)
       (batch : :fixnum)
       (sp-row : :fixnum)
       (floor-q16 : :fixnum)
       (stage-cap : :fixnum)
       (evict-cold-mmap? : :boolean)
       (shortlist-buf-id : :fixnum)
       (shortlist-len : :fixnum)) => :boolean
  (and (overram-fused-spine-compact-admissible?
         over-ram? fused? batch sp-row floor-q16 stage-cap evict-cold-mmap?)
       (fx>= shortlist-buf-id 0)
       (fx> shortlist-len 0)
       (fx<= shortlist-len 1024)))

;; Pure Lean-bound Shortlist Single-Micro-Wave Cold Cap (`SMH-4a`):
;; Tightens per-layer cold SSD copies on closed-set shortlist hops within
;; `[min(sc-lim, sp-used + 1), min(base-ccap, stage-cap)]`, cutting cold SSD I/O by ~2x
;; while strictly preserving `nw = 1`, `sp-row` BoundedKl admission, and >= 1 `SMH-3b`
;; zero-coverage bulk slot.
(def (overram-shortlist-cold-cap
       (base-ccap : :fixnum)
       (stage-cap : :fixnum)
       (batch : :fixnum)
       (k-min : :fixnum)
       (sp-used : :fixnum)) => :fixnum
  (let* ((sc-lim (fxmin (fxmax 0 base-ccap) (fxmax 0 stage-cap)))
         (b-lim  (fxmax (fxmax 1 k-min) (fxquotient (fx+ (fxmax 1 batch) 3) 4)))
         (sp-res (fx+ (fxmax 0 sp-used) 1)))
    (fxmin sc-lim (fxmax b-lim sp-res))))

;; Pure Lean-bound Shannon Infinite-Distortion-First Zero-Coverage Priority Budget (`SMH-3b`):
;; Allocates remaining `cold-cap - sp-used` single-micro-wave slots to zero-coverage bulk rows
;; (`kn == 0`) strictly before partial-coverage deficit rows (`kn >= 1`).
;; Returns `(values zc-admit def-admit)`.
(def (overram-zero-cov-priority-alloc
       (cold-cap : :fixnum)
       (sp-used : :fixnum)
       (zc-need : :fixnum)
       (def-need : :fixnum))
  (let* ((rem0   (fxmax 0 (fx- (fxmax 0 cold-cap) (fxmax 0 sp-used))))
         (zc-adm (fxmin rem0 (fxmax 0 zc-need)))
         (rem1   (fxmax 0 (fx- rem0 zc-adm)))
         (df-adm (fxmin rem1 (fxmax 0 def-need))))
    (values zc-adm df-adm)))

;; Roofline SSD read volume (MiB) across `n-layers` for `cold-per-layer` experts of `slice-kib` KiB.
(def (wavefront-over-ram-ssd-read-mib
       (n-layers : :fixnum) (cold-per-layer : :fixnum) (slice-kib : :fixnum)) => :fixnum
  (if (or (fx<= n-layers 0) (fx<= cold-per-layer 0) (fx<= slice-kib 0))
    0
    (:- (quotient (+ (* n-layers cold-per-layer slice-kib) 1023) 1024) :fixnum)))

;; Roofline SSD I/O wall floor (ms) for `read-mib` at `ssd-bw-mib-s` MiB/s (`OR-4`).
(def (wavefront-over-ram-ssd-wall-ms
       (read-mib : :fixnum) (ssd-bw-mib-s : :fixnum := 4000)) => :fixnum
  (if (or (fx<= read-mib 0) (fx<= ssd-bw-mib-s 0))
    0
    (:- (quotient (* read-mib 1000) ssd-bw-mib-s) :fixnum)))

(def (wavefront-scale-invariant-arena-admissible?
       (has-moe? : :boolean)
       (inram-strided? : :boolean)
       (arena-attached? : :boolean)
       (allow-sync-pack? : :boolean)
       (active-turns : :fixnum)
       (total-ram-mib : :fixnum)
       (avail-ram-mib : :fixnum)
       (est-pack-mib : :fixnum)
       (caller-floor-mib : :fixnum := 4096)
       (pressure-level : :fixnum := 0)
       (swapout-pps : :fixnum := 0)
       (max-moe-pack-mib : :fixnum := 2048)) => :boolean
  (let* ((cap-flr (fxmin (fxmax 0 caller-floor-mib) 8192))
         (prop-fl (fxquotient (fx* (fxmax 0 total-ram-mib) 10) 100))
         (flr     (fxmax 2048 (fxmin cap-flr prop-fl)))
         (moe-cap (fxmin (fxmax 0 max-moe-pack-mib) prop-fl))
         (base?   (and (not arena-attached?)
                       allow-sync-pack?
                       (fx= active-turns 0)
                       (fx> est-pack-mib 0)
                       (fx> total-ram-mib 0)
                       (fx= pressure-level 0)
                       (fx= swapout-pps 0)
                       (fx>= avail-ram-mib (fx+ est-pack-mib flr)))))
    (if has-moe?
      (and base? inram-strided? (fx<= est-pack-mib moe-cap))
      base?)))

(def (wavefront-inram-anti-regression-ok?
       (clean-mmap-admissible? : :boolean)
       (inram-strided? : :boolean)
       (cap : :fixnum)
       (n-experts : :fixnum)
       (staging-slots : :fixnum)
       (sc-min : :fixnum)
       (stage-copies : :fixnum)
       (slice-binds : :fixnum)
       (micro-waves : :fixnum)) => :boolean
  (or (not clean-mmap-admissible?)
      (and inram-strided?
           (fx> n-experts 0)
           (fx= cap n-experts)
           (fx<= staging-slots (fx* 2 (fxmax 1 sc-min)))
           (fx= stage-copies 0)
           (fx= slice-binds 0)
           (fx= micro-waves 0))))

(def (wavefront-residency-stratum-spec-valid? spec) => :boolean
  (and (boolean? (.@ spec require-residency-contract))
       (.@ spec require-residency-contract)
       (boolean? (.@ spec require-kmsl-manifest-closure))
       (.@ spec require-kmsl-manifest-closure)
       (boolean? (.@ spec require-kmsl-symbol-seal))
       (.@ spec require-kmsl-symbol-seal)
       (let ((trig   (:- (.@ spec over-ram-trigger-pct) :fixnum))
             (wcap   (:- (.@ spec over-ram-prefill-warm-cold-cap) :fixnum))
             (cbcap  (:- (.@ spec over-ram-prefill-cold-boot-cap) :fixnum))
             (cblive (:- (.@ spec over-ram-prefill-cold-boot-live-pct) :fixnum))
             (flr    (:- (.@ spec over-ram-prefill-min-mass-floor-q16) :fixnum))
             (ev?    (.@ spec over-ram-require-cold-madvise-dontneed))
             (ssdbw  (:- (.@ spec over-ram-ssd-bw-mib-s) :fixnum))
             (rambw  (:- (.@ spec over-ram-ram-bw-mib-s) :fixnum)))
         (and (fx>= trig 75) (fx<= trig 100)
              (fx>= wcap 8) (fx<= wcap 48)
              (fx>= cbcap wcap) (fx<= cbcap 64)
              (fx>= cblive 10) (fx<= cblive 50)
              (fx>= flr 39322) (fx<= flr 65535)
              (boolean? ev?) ev?
              (or (and (fx= ssdbw 0) (fx= rambw 0))
                  (and (fx> ssdbw 0) (fx> rambw ssdbw)))))))

(def (validate-wavefront-residency-stratum-spec! spec)
  (unless (wavefront-residency-stratum-spec-valid? spec)
    (error "WavefrontResidencyStratumPolicy.: invalid JSON prototype contract"
           (.@ spec policy-id)
           (.@ spec require-residency-contract)
           (.@ spec over-ram-trigger-pct)
           (.@ spec over-ram-prefill-warm-cold-cap)
           (.@ spec over-ram-prefill-cold-boot-cap)))
  spec)

(def WavefrontResidencyStratumDefaultJson
  (let ((p (json-proto WavefrontResidencyStratumContract
                       "./specs/residency-stratum-default.json")))
    (force-object p)
    (validate-wavefront-residency-stratum-spec! p)))

(.def (WavefrontResidencyStratumPolicy. self [RateDistortionContractMixin. WavefrontResidencyStratumDefaultJson])
  feature-name:                    'wavefront-residency-stratum
  spec-valid?:                     wavefront-residency-stratum-spec-valid?
  kmsl-cache-admissible?:          wavefront-kmsl-cache-admissible?
  residency-contract-verdict:      wavefront-residency-contract-verdict
  over-ram-regime?:                wavefront-over-ram-regime?
  adaptive-inram-ceiling-mib:      wavefront-adaptive-inram-ceiling-mib
  adaptive-over-ram-regime?:       wavefront-adaptive-over-ram-regime?
  thermodynamic-stratum-working-set-mib:    wavefront-thermodynamic-stratum-inram-working-set-mib
  thermodynamic-stratum-over-ram-regime?:   wavefront-thermodynamic-stratum-over-ram-regime?
  inram-clean-mmap-admissible?:             wavefront-inram-clean-mmap-admissible?
  inram-staging-cap-clamp:                  wavefront-inram-staging-cap-clamp
  scale-invariant-arena-admissible?:        wavefront-scale-invariant-arena-admissible?
  inram-anti-regression-ok?:                wavefront-inram-anti-regression-ok?
  fisher-layer-caps:               wavefront-fisher-layer-caps
  over-ram-prefill-cold-cap:       wavefront-over-ram-prefill-cold-cap
  over-ram-prefill-batch-cold-cap: wavefront-over-ram-prefill-batch-cold-cap
  over-ram-prefill-compact-safe?:  wavefront-over-ram-prefill-compact-safe?
  fused-spine-compact-admissible?:          overram-fused-spine-compact-admissible?
  fused-shortlist-spine-bounded-kl?:        overram-fused-shortlist-spine-bounded-kl-admissible?
  shortlist-cold-cap:                       overram-shortlist-cold-cap
  zero-cov-priority-alloc:                  overram-zero-cov-priority-alloc
  over-ram-ssd-read-mib:           wavefront-over-ram-ssd-read-mib
  over-ram-ssd-wall-ms:            wavefront-over-ram-ssd-wall-ms)
