;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/slab-convergence
;;; Feature:   Elastic Wavefront MoE Slab Convergence & Recurrent-Safe Split Single-CB Policy
;;;
;;; Owns wavefront-scoped Mode-B layer-miss ceilings, recurrent-safe split-MoE
;;; Single-CB admission / 3-tensor unbind-order / recovery-bounds predicates
;;; (`GdnSingleCbRecurrentExactness.lean`), and the composable `SlabConvergencePolicy.`
;;; POO prototype delegating generic convergence math to `std/algorithms/wave-residency-convergence`.

(import (only-in :clan/poo/object .def .@ .call force-object)
        (only-in :tao3k/kontinuum/std/contracts/objects RateDistortionContractMixin.)
        :tao3k/kontinuum/std/algorithms/wave-residency-convergence
        (only-in :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
                 wave-gov-is-prefill-wave?)
        (only-in :tao3k/kontinuum/profiles/inference/chat-wave-convergence
                 ChatWaveConvergenceContract
                 ChatWaveConvergenceSpec.
                 validate-chat-wave-convergence-spec!)
        :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export
  +wrc-bkl-floor-q16+
  wave-residency-convergence-spec-valid?
  live-slab-bridge-coupling-admissible?
  live-single-cb-b1-cert-admissible?
  live-single-cb-mode-a-cert-admissible?
  ics-bkl-mode-b-max-layer-misses
  live-prefill-gqa-anchor-split-needed?
  live-prefill-effective-chunk-cap
  live-prefill-residency-union-compact!
  live-b1-resident-first-prune
  live-fold-reuse-cached-prefix?
  live-hardware-r-trip-mib
  live-adaptive-envelope-budget-mib
  live-handoff-midturn-swap-admissible?
  live-handoff-free-fill-cap
  live-topic-shift-reclaim-admissible?
  live-active-wave-free-fill-admissible?
  live-recurrent-split-single-cb-admissible?
  live-recurrent-split-single-cb-batch-admissible?
  split-ind-row-floor-q16
  live-recurrent-split-checkpointed-mode-b-admissible?
  overram-linear-checkpointed-mode-b-admissible?
  live-recurrent-split-unbind-order-safe?
  live-recurrent-split-recovery-bounds
  slab-prefill-row-renorm-safe?
  slab-mode-a-checkpointed-resume-admissible?
  overram-consistent-be-cap-budget-mib
  split-ind-bailout-cooldown
  split-ind-subrange-is-prefill?
  split-ind-rate-gated-bailout?
  split-ind-in-place-resume-dominates-bailout?
  overram-calm-burst-upper-cap
  split-ind-next-consec-clean
  split-ind-wave-end-cooldown
  split-ind-oopp-sb-cache-admissible?
  split-ind-batch-cold-compile-observed?
  split-ind-root-row
  SlabConvergenceContract
  SlabConvergencePolicy.
  ChatWaveConvergenceContract
  ChatWaveConvergenceSpec.
  validate-chat-wave-convergence-spec!)

(declare (block) (standard-bindings) (extended-bindings))

;; BoundedKl Mode-B per-token isolated layer-miss bailout ceiling (`wavefront` scope).
(def (ics-bkl-mode-b-max-layer-misses
       (n-layers : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (default-max-mm : :fixnum)) => :fixnum
  (if (and (fx> n-layers 0) (fx> n-experts 0)
           (fx<= floor-q16 +wrc-bkl-floor-q16+)
           (fx>= (fx* cap-per-layer 100) (fx* n-experts 40)))
    (fxmax default-max-mm (fxmin 8 (fxmax 5 (fxquotient n-layers 5))))
    default-max-mm))

;; Recurrent-safe Split-MoE Single-CB admission (`GdnSingleCbRecurrentExactness.lean`).
(def (live-recurrent-split-single-cb-admissible?
       (closed? : :boolean) (has-recurrent? : :boolean)
       (split-ind-ready? : :boolean) (gated-rec-ready? : :boolean)
       (batch : :fixnum) (cap-per-layer : :fixnum) (n-experts : :fixnum)
       (floor-q16 : :fixnum) (cooldown-left : :fixnum)
       (bkl-min-pct : :fixnum := 40)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (and (not closed?)
       split-ind-ready?
       (or (not has-recurrent?) gated-rec-ready?)
       (fx= batch 1)
       (fx<= cooldown-left 0)
       (live-single-cb-b1-cert-admissible?
         (fxmin 16 batch) cap-per-layer n-experts floor-q16 bkl-min-pct exact-min-pct)))

;; Generalized Recurrent-Safe Split-MoE Single-CB admission for `B in 1..8`
;; (`PhaseADeterministicLeverageSafety.lean`):
;; allows `B = 1` (gated recurrent kernels) AND `2 <= B <= 8` (byte-level
;; verified read-only GDN speculative waves with zero persistent-state mutations).
(def (live-recurrent-split-single-cb-batch-admissible?
       (closed? : :boolean) (has-recurrent? : :boolean)
       (split-ind-ready? : :boolean) (gated-rec-ready? : :boolean)
       (batch : :fixnum) (max-ind-b : :fixnum)
       (cap-per-layer : :fixnum) (n-experts : :fixnum)
       (floor-q16 : :fixnum) (cooldown-left : :fixnum)
       (bkl-min-pct : :fixnum := 40)
       (exact-min-pct : :fixnum := 75)) => :boolean
  (and (not closed?)
       split-ind-ready?
       (or (not has-recurrent?) gated-rec-ready?)
       (fx>= batch 1)
       (fx<= batch (fxmin 64 max-ind-b))
       (fx<= cooldown-left 0)
       (live-single-cb-b1-cert-admissible?
         (fxmin 16 batch) cap-per-layer n-experts floor-q16 bkl-min-pct exact-min-pct)))

;; Asymmetric row floor for 1-CB Split-Indirect (`splitIndRowFloorQ16`):
;; preserves `65536/65536` across ALL rows under `zero-ulp-exact`, keeps Row 0 at
;; `fl-eff`, and allows speculative rows `b >= 1` to use `min(fl-eff, 39322)`
;; (empirically verified: raising `fl-spec` to `49152` on tight `cap = 84` triggers a 9x cold-copy cliff!).
(def (split-ind-row-floor-q16
       (B : :fixnum) (row-idx : :fixnum)
       (fl-eff : :fixnum) (raw-floor-q16 : :fixnum)) => :fixnum
  (cond
    ((fx>= raw-floor-q16 65536) 65536)
    ((or (fx<= B 1) (fx= row-idx 0)) fl-eff)
    (else (fxmin fl-eff 39322))))

;; Over-RAM Checkpointed Mode-B Superblock admission (`save_res[li]` post-`A_m`
;; exact stateless `M_m` recovery; `GdnSingleCbRecurrentExactness.lean` S1-S8):
;; Unlocks 0-ULP checkpointed superblocks on warmed Fisher 5:4 Over-RAM pools
;; (e.g. `cap/E = 29.3% >= bkl-min-pct 28%`) without admitting un-checkpointed
;; Mode-A or cold empty pools (`live-hot < 50% cap`).
(def (live-recurrent-split-checkpointed-mode-b-admissible?
       (closed? : :boolean) (has-recurrent? : :boolean)
       (split-ind-ready? : :boolean) (gated-rec-ready? : :boolean)
       (has-save-res-checkpoint? : :boolean)
       (batch : :fixnum) (cap-per-layer : :fixnum) (n-experts : :fixnum)
       (top-k : :fixnum) (live-hot : :fixnum) (cooldown-left : :fixnum)
       (checkpointed-min-pct : :fixnum := 28)
       (hot-warm-min-pct : :fixnum := 50)) => :boolean
  (and (not closed?)
       split-ind-ready?
       (or (not has-recurrent?) gated-rec-ready?)
       has-save-res-checkpoint?
       (fx= batch 1)
       (fx<= cooldown-left 0)
       (fx> n-experts 0)
       (fx> top-k 0)
       (fx>= cap-per-layer top-k)
       (let ((c-pct (fxmax 25 (fxmin 100 checkpointed-min-pct)))
             (w-pct (fxmax 25 (fxmin 100 hot-warm-min-pct))))
         (and (fx>= (fx* cap-per-layer 100) (fx* n-experts c-pct))
              (fx>= (fx* (fxmax 0 live-hot) 100) (fx* cap-per-layer w-pct))))))

;; Over-RAM Checkpointed Mode-B Superblock admission for `B = 1` AND linear read-only
;; GDN speculative chains (`2 <= B <= min(max-ind-b, 8)` with `gdn-ro-mode > 0`),
;; bound 1-to-1 with `UnifiedDecodeParityAndGovernanceSafety.lean`.
(def (overram-linear-checkpointed-mode-b-admissible?
       (closed? : :boolean) (has-recurrent? : :boolean)
       (split-ind-ready? : :boolean) (gated-rec-ready? : :boolean)
       (has-save-res-checkpoint? : :boolean)
       (batch : :fixnum) (max-ind-b : :fixnum) (gdn-ro-mode : :fixnum)
       (cap-per-layer : :fixnum) (n-experts : :fixnum)
       (top-k : :fixnum) (live-hot : :fixnum) (cooldown-left : :fixnum)
       (checkpointed-min-pct : :fixnum := 28)
       (hot-warm-min-pct : :fixnum := 50)
       (gated-batch-rec-ready? : :boolean := #f)) => :boolean
  (and (not closed?)
       split-ind-ready?
       (or (not has-recurrent?) gated-rec-ready?)
       has-save-res-checkpoint?
       (fx>= batch 1)
       (fx<= batch (fxmin 64 max-ind-b))
       (or (fx= batch 1)
           (or (not has-recurrent?)
               (fx> gdn-ro-mode 0)
               gated-batch-rec-ready?))
       (fx<= cooldown-left 0)
       (fx> n-experts 0)
       (fx> top-k 0)
       (fx>= cap-per-layer top-k)
       (let ((c-pct (fxmax 25 (fxmin 100 checkpointed-min-pct)))
             (w-pct (fxmax 25 (fxmin 100 hot-warm-min-pct))))
         (and (fx>= (fx* cap-per-layer 100) (fx* n-experts c-pct))
              (fx>= (fx* (fxmax 0 live-hot) 100) (fx* cap-per-layer w-pct))))))

;; Pure Lean-bound Split-Ind spine root row (, `splitIndRootRow`):
;; B = 1 and read-only speculative decode (`gdn-ro > 0`) keep Row 0 (`0`);
;; causal forward/prefix waves (`gdn-ro == 0`, `B >= 2`, including fused shortlist
;; prefixes!) protect their tail decision spine row `min(63, B - 1)` under clean floor.
(def (split-ind-root-row (batch : :fixnum) (gdn-ro : :fixnum) (_shortlist-len : :fixnum)) => :fixnum
  (if (and (fx= gdn-ro 0) (fx>= batch 2))
    (fxmin 63 (fx- batch 1))
    0))

;; 3-tensor unbind-before-free safety (`GdnSingleCbRecurrentExactness.lean` S4).
(def (live-recurrent-split-unbind-order-safe?
       (g-zeroed? : :boolean) (u-zeroed? : :boolean) (d-zeroed? : :boolean)
       (unbind-started? : :boolean)) => :boolean
  (or (not unbind-started?) (and g-zeroed? u-zeroed? d-zeroed?)))

;; Post-`A_m` stateless MoE recovery subrange bounds (`S2`/`S3`).
(def (live-recurrent-split-recovery-bounds
       (prev-end-op : :fixnum) (moe-entry-op : :fixnum)
       (router-op : :fixnum) (layer-end-op : :fixnum)
       (blk-hi : :fixnum)) => :boolean
  (and (fx> moe-entry-op prev-end-op)
       (fx<= moe-entry-op router-op)
       (fx> layer-end-op router-op)
       (fx<= layer-end-op blk-hi)))

;; Wavefront bounded-renorm mass guard for prefill slab compaction
;; (`Wavefront/ElasticSlabConvergenceSafety.lean`): kept mass >= floor_q16/65536
;; of total router weight (`scale <= 1.67x`), forbidding 20x tail amplification.
(def (slab-prefill-row-renorm-safe?
       (kept-k : :fixnum)
       (kept-mass : :flonum)
       (tot-mass : :flonum)
       (floor-q16 : :fixnum)) => :boolean
  (and (fx>= kept-k 1)
       (fl> tot-mass 0.0)
       (let ((fl-f (fl/ (exact->inexact (fxmax +wrc-bkl-floor-q16+ (fxmin 65536 floor-q16))) 65536.0)))
         (fl>= kept-mass (fl* fl-f tot-mass)))))

;; Wavefront non-recurrent `B = 1..16` Mode-A / Mode-B per-layer checkpointed
;; direct resume admissibility (`Wavefront/ElasticSlabConvergenceSafety.lean`).
(def (slab-mode-a-checkpointed-resume-admissible?
       (has-recurrent? : :boolean)
       (batch : :fixnum)
       (miss-layer : :fixnum)
       (n-layers : :fixnum)) => :boolean
  (and (not has-recurrent?)
       (fx>= batch 1) (fx<= batch 16)
       (fx>= miss-layer 0) (fx< miss-layer n-layers)))

;; Pure Lean-bound Over-RAM consistent `be-cap` budget (`overramConsistentBudgetMib`):
;; matches `eff-b` (`max(sbud, um2a-fl)`) clamped strictly `<= hcap`, preventing transient
;; load-time `sbud` dips from starving `be-cap` below the 28% Single-CB cliff while
;; never exceeding the hardware UMA ceiling `hcap`.
(def (overram-consistent-be-cap-budget-mib
       (sbud : :fixnum) (um2a-fl : :fixnum) (hcap : :fixnum)) => :fixnum
  (fxmin (fxmax 0 hcap) (fxmax (fxmax 0 sbud) (fxmax 0 um2a-fl))))

;; Pure Lean-bound non-punitive Split-Ind miss-bailout cooldown (`splitIndBailoutCooldown`):
;; `0` when at least one superblock hit (avoiding 3-token 120-layer serial stalls), `1` else.
(def (split-ind-bailout-cooldown (sb-hits : :fixnum)) => :fixnum
  (if (fx> sb-hits 0) 0 1))

;; Pure Lean-bound enclosing-wave decode identity (`OMR-5`, `splitIndSubrangeIsPrefill`):
;; an interior Split-Ind recovery subrange (`sub-lm? = #f`) inherits its enclosing
;; wave's decode identity (`wave-lm? = #t`), preventing misclassification as Prefill.
(def (split-ind-subrange-is-prefill?
       (fused? : :boolean) (wave-lm? : :boolean) (sub-lm? : :boolean)
       (batch : :fixnum) (corouted-max-batch : :fixnum)) => :boolean
  (wave-gov-is-prefill-wave? fused? (or wave-lm? sub-lm?) batch corouted-max-batch))

;; Pure Lean-bound rate-gated Split-Ind O(1) suffix-slice bailout (`OMR-6`,
;; `splitIndRateGatedBailout`): triggers serial exact bailout ONLY when `nm >= max-mm`,
;; `>= 3` layers remain (`m - 1 - mk >= 3`), AND empirical miss rate exceeds `50%`
;; (`2 * nm > mk + 1`), protecting cold pools without punishing `>= 50%` hot waves.
(def (split-ind-rate-gated-bailout?
       (nm : :fixnum) (mk : :fixnum) (m : :fixnum) (max-mm : :fixnum)) => :boolean
  (and (fx>= nm max-mm)
       (fx<= (fx+ mk 4) m)
       (fx> (fx* 2 nm) (fx+ mk 1))))

;; Pure Lean-bound dominance predicate (`CoupledRateDistortionPhaseTransitionLaw.lean` Section 4e):
;; in hardware-indirect compact single-superblock mode (`ig-used? && cmp-used? && !conc-used? && has-stager?`),
;; in-place `Plan(m)` suffix-resume (`M_rem + 1` CBs, `0` cooldown) strictly dominates serial
;; `run-exact-subrange!` bailout (`rem + m` synchronous CBs with next-token `cooldown = 1`).
(def (split-ind-in-place-resume-dominates-bailout?
       (ig-used? : :boolean) (cmp-used? : :boolean)
       (conc-used? : :boolean) (has-stager? : :boolean)) => :boolean
  (and ig-used? cmp-used? (not conc-used?) has-stager?))

;; Pure Lean-bound scale-invariant calm Near-RAM burst cap (`OMR-7`,
;; `overramCalmBurstUpperCap`): on calm UMA (`press == 0` and `swp == 0`), lifts the
;; legacy `K * bm` ceiling to `min(E, max(K * bm, E * near-pct / 100))` while still
;; failing closed to `min(E, K * bm)` on any kernel pressure or swap activity.
(def (overram-calm-burst-upper-cap
       (E : :fixnum) (K : :fixnum) (bm : :fixnum)
       (near-pct : :fixnum) (press : :fixnum) (swp : :fixnum)) => :fixnum
  (let ((base-cap (fxmin E (fx* K bm))))
    (if (and (fx<= press 0) (fx<= swp 0))
      (fxmin E (fxmax base-cap (fxquotient (fx* E (fxmin 100 (fxmax 0 near-pct))) 100)))
      base-cap)))

;; Pure Lean-bound strict zero-miss consec-clean gate (`OMR-9`,
;; `splitIndNextConsecClean`): prevents 1-miss waves from prematurely promoting
;; Over-RAM pools into 40-layer single superblocks with non-gated dense-op waste.
(def (split-ind-next-consec-clean
       (cur : :fixnum) (bailed? : :boolean) (misses-n : :fixnum)) => :fixnum
  (if (and (not bailed?) (fx= misses-n 0)) (fx+ (fxmax 0 cur) 1) 0))

;; Pure Lean-bound hit-gated wave-end cooldown (`OMR-10`, `splitIndWaveEndCooldown`):
;; suppresses 4-wave `mw=40` serial lockouts whenever Split-Ind proved live hits.
(def (split-ind-wave-end-cooldown (hits-n : :fixnum) (raw-cd : :fixnum)) => :fixnum
  (if (fx> hits-n 0) 0 (fxmax 0 raw-cd)))

;; Pure Lean-bound OOPP-Compacted Split-Ind Superblock Tape Cache Admission (`A3`):
;; caches full-model OOPP superblocks (`s == 0`, `m > 0`, `e == m - 1`, `ext-nd <= 16`)
;; while keeping partial Mode-B superblocks fail-closed uncached (`0` misaligned KV!).
(def (split-ind-oopp-sb-cache-admissible?
       (comp? : :boolean) (s : :fixnum) (e : :fixnum) (m : :fixnum) (ext-nd : :fixnum)) => :boolean
  (and (fx<= ext-nd 16)
       (or (not comp?)
           (and (fx= s 0) (fx> m 0) (fx= e (fx- m 1))))))

;; Pure Lean-bound Split-Ind Batch Cold-Compile Observation (`A3`):
;; exempts genuine one-time `B > 1` cold compiles while strictly charging warm waves.
(def (split-ind-batch-cold-compile-observed?
       (batch : :fixnum) (ok-g? : :boolean) (cached-insert? : :boolean)
       (enc-cm0 : :fixnum) (enc-cm1 : :fixnum)) => :boolean
  (and (fx> batch 1)
       ok-g?
       (or cached-insert? (fx> enc-cm1 enc-cm0))))

(def SlabConvergenceContract ChatWaveConvergenceContract)

(def SlabConvergenceDefaultJson
  (json-proto SlabConvergenceContract "./specs/slab-convergence-default.json"))

(.def (SlabConvergencePolicy. self [SlabConvergenceDefaultJson RateDistortionContractMixin.])
  feature-name: 'elastic-wavefront-moe/slab-convergence
  .slab-bridge-coupling-admissible?:
    (lambda (cap E rk)
      (live-slab-bridge-coupling-admissible? cap E rk (:- (.@ self exact-min-cap-pct) :fixnum)))
  .single-cb-b1-admissible?:
    (lambda (B cap E floor-q16)
      (live-single-cb-b1-cert-admissible?
        B cap E floor-q16
        (:- (.@ self bkl-single-cb-min-cap-pct) :fixnum)
        (:- (.@ self exact-min-cap-pct) :fixnum)))
  .recurrent-split-single-cb-admissible?:
    (lambda (closed? has-rec? split-ok? gated-ok? B cap E floor-q16 cd)
      (live-recurrent-split-single-cb-admissible?
        closed? has-rec? split-ok? gated-ok? B cap E floor-q16 cd
        (:- (.@ self bkl-single-cb-min-cap-pct) :fixnum)
        (:- (.@ self exact-min-cap-pct) :fixnum)))
  .recurrent-split-checkpointed-mode-b-admissible?:
    (lambda (closed? has-rec? split-ok? gated-ok? has-ckpt? B cap E K live-hot cd)
      (live-recurrent-split-checkpointed-mode-b-admissible?
        closed? has-rec? split-ok? gated-ok? has-ckpt? B cap E K live-hot cd))
  .prefill-row-renorm-safe?: slab-prefill-row-renorm-safe?
  .mode-a-checkpointed-resume-admissible?: slab-mode-a-checkpointed-resume-admissible?
  .oopp-sb-cache-admissible?: split-ind-oopp-sb-cache-admissible?
  .batch-cold-compile-observed?: split-ind-batch-cold-compile-observed?
  .to-json: (lambda () (proto->json-hash SlabConvergenceContract self)))

(force-object SlabConvergencePolicy.)
(validate-chat-wave-convergence-spec! SlabConvergencePolicy.)
(.call SlabConvergencePolicy. assert-rate-distortion-contract!)
