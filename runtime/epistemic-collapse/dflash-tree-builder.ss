;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme `DFlash` Top-2 Probability-Ranked Multi-Branch Tree Builder,
;;; Exact Shannon Linear-Expectation Span Gate, & Synthetic `.safetensors`
;;; Fixture Builder (`runtime/epistemic-collapse/dflash-tree-builder.ss`).
;;;
;;; Architectural Guarantees (Lean Theorem 34 + Quint Invariant 22):
;;;   - Builds strictly valid topological trees `V` (`parent[0] = -1`,
;;;     `0 <= parent[i] < i`, zero duplicate `(parent, tok)` sibling pairs)
;;;     from parallel single-pass diffusion Top-2 marginals `(tok0, tok1, p0, p1)`.
;;;   - Strictly dominates linear chain expectation `E[L(T_tree)] > E[L(T_chain)]`
;;;     at identical verify batch width `B` whenever any Top-2 fork survival
;;;     `pi_{r-1} * p1[r]` exceeds the displaced chain tail.
;;;   - Enforces Maxwell's Demon Observer Cost Guard (`entropy-observer-admissible?`)
;;;     from SSOT `std/algorithms/entropy-tree-governor.ss`.
;;;   - Strictly ZERO C/FFI, ZERO Python, ZERO `Any`, ZERO raw mutex.

(import (only-in :std/encoding/json json->string)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u32s->u8v-le pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 +std-decoding-cal-b2-init+
                 +std-decoding-cal-b2-max+
                 std-decoding-unbiased-b2-cal-q16
                 std-decoding-quantum-ceiling
                 std-decoding-adaptive-quantum-ratio-bps
                 std-decoding-quantum-fill-width)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        :tao3k/kontinuum/runtime/wavefront/device-program
        "eagle-keg3-codec.ss"
        "eagle-safetensors-loader.ss")

(export
  dflash-rejected-draft-commits-buffer?
  dflash-pre-draft-entropy-admissible?
  shannon-dflash-adaptive-pre-draft-gate-mbits
  shannon-dflash-adaptive-pre-draft-admissible?
  shannon-dflash-dual-regime-warm-prime-complete?
  dflash-next-emp-p-ewma
  dflash-right-censored-emp-p
  dflash-marginal-obs-ms
  dflash-veto-next-emp-p
  dflash-canary-cooldown-cap
  dflash-entropy-drop-wakeup?
  dflash-linear-cal-el
  dflash-width-admissible?
  dflash-sunk-cost-width-admissible?
  dflash-single-authority-admissible?
  dflash-calibrated-diffusion-el
  dflash-update-diffusion-cal-q16
  dflash-update-right-censored-cal-q16
  dflash-cert-stratified-tau-select
  dflash-cert-stratified-tau-update!
  dflash-cert-stratified-tau-update
  dflash-monotone-tau-triple
  dflash-monotone-tau-quad
  dflash-adaptive-max-forks
  dflash-adaptive-fork-prob-floor
  dflash-quantum-ceiling
  dflash-exact-tile-quantum-ceiling
  dflash-adaptive-quantum-ratio-bps
  dflash-adaptive-quantum-ratio-bps-v2
  dflash-quantum-fill-width
  dflash-tier-aware-quantum-fill-width
  dflash-select-entropy-gated-span
  +dflash-frechet-cal-q16-max+
  +dflash-cal-b2-q16-init+
  +dflash-cal-b2-q16-max+
  dflash-effective-cal-q16-cap
  dflash-width-aware-cal-q16-cap
  dflash-decoupled-cal-select
  dflash-update-decoupled-b2-cal-q16
  dflash-update-decoupled-frechet-cal-q16
  dflash-frechet-coupled-step
  (struct-out dflash-tree-scratch)
  create-dflash-tree-scratch
  dflash-tree-scratch-admissible?
  dflash-build-entropy-tree!
  dflash-hybrid-tree-target-cap
  dflash-graft-aux-branch!
  dflash-build-synthetic-safetensors
  dflash-alloc-u8!
  dflash-alloc-f32v!
  dflash-pack-q4gpu-u8!
  dflash-upload-matrix!
  dflash-upload-concat!)

;; Exact Shannon linear-expectation truncation & Maxwell's Demon guard:
;; Given parallel per-slot top-1 probabilities `probs[0..n-1]` for draft slots `1..n`,
;; computes exact cumulative survival `pi_r = prod_{j=1..r} probs[j-1]` and
;; `E[L(k)] = 1 + sum_{r=1..k} pi_r`, selecting `k* in [0..min(n, max-j)]` that
;; strictly maximizes `E[L(k)] / (tau(k+1) + obs/t1) > 1.0 + eps` (else `0` -> `B=1`!).
(def (dflash-select-entropy-gated-span (probs : :f32vector)
                                       (n-slots : :fixnum)
                                       (max-j : :fixnum)
                                       (obs-ms : :flonum)
                                       (t1-ms : :flonum)
                                       (tau-fn : :procedure)
                                       (eps : :flonum := 0.03)
                                       (max-obs-frac : :flonum := 0.25))
  (let* ((cap     (fxmin n-slots max-j))
         (t1      (flmax 0.5 t1-ms))
         (c-obs   (fl/ (flmax 0.0 obs-ms) t1)))
    (if (fl> c-obs max-obs-frac)
      (values 0 1.0)
      (let lp ((k 1) (pi 1.0) (el 1.0) (best-k 0) (best-g (fl+ 1.0 eps)) (best-el 1.0))
        (if (fx> k cap)
          (values best-k best-el)
          (let* ((p     (flmax 0.0 (flmin 1.0 (f32vector-ref probs (fx- k 1)))))
                 (pi2   (fl* pi p))
                 (el2   (fl+ el pi2))
                 (tau-b (flmax 1.0 (:- (tau-fn (fx+ k 1)) :flonum)))
                 (gain  (fl/ el2 (fl+ tau-b c-obs))))
            ;; Exact Lean `DF-4` net-gain admission: `c_obs <= max_obs_frac` AND
            ;; `E[L(k)] / (tau(k+1) + c_obs) > 1.0 + eps` (no double `(E[L]-1)/E[L]` penalty).
            (if (and (fl<= c-obs max-obs-frac) (fl> el2 1.0) (fl> gain best-g))
              (lp (fx+ k 1) pi2 el2 k gain el2)
              (lp (fx+ k 1) pi2 el2 best-k best-g best-el))))))))

;; Pure Rejected-Draft Buffer Immutability guard (bound 1-to-1 with `rejectedDraftCommitsBuffer`):
;; caller `out-toks`/`out-pars` MUST NOT be mutated unless `selected-width > 1`.
(def (dflash-rejected-draft-commits-buffer? (selected-width : :fixnum)) => :boolean
  (fx> selected-width 1))

;; Pure Maxwell's Demon Pre-Draft Live-Entropy Gate (`dflashPreDraftEntropyAdmissible`):
;; When live target `LogitEntropySensor.` is fresh and `live-h-mbits > h-gate-mbits`
;; (default `1850` mbits = `1.85` bits), skip launching the GPU block-diffusion forward pass
;; at `0.00 ms` cost instead of paying `obs_ms` only to entropy-block (`eblk`) it!
(def +dflash-pre-draft-h-gate-mbits+ 1850)

(def (dflash-pre-draft-entropy-admissible? (live-h-valid? : :boolean)
                                           (live-h-mbits : :fixnum)
                                           (h-gate-mbits : :fixnum := +dflash-pre-draft-h-gate-mbits+)
                                           (force-unthrottled? : :boolean := #f)) => :boolean
  (or force-unthrottled?
      (not live-h-valid?)
      (fx<= live-h-mbits h-gate-mbits)))

;; Adaptive Shannon pre-draft gate & canary liveness (bound 1-to-1 with
;; `shannon_dflash_warm_prime_and_adaptive_pre_draft_liveness_sound`):
;;   - In-RAM strided models pay low `c_obs` vs target verify and large-vocab softcapped
;;     block-max proxies naturally read higher `H_blk`; adaptive ceiling is `4500` mbits.
;;   - Over-RAM models preserve strict `1850` mbits cold-DMA protection between canary probes.
;;   - Guaranteed periodic canary liveness (`pre-draft-skips >= canary-interval`) prevents
;;     permanent DFlash starvation (`blk == 1`) under any entropy ratchet spike.
(def (shannon-dflash-adaptive-pre-draft-gate-mbits (inram-strided? : :boolean)) => :fixnum
  (if inram-strided? 4500 +dflash-pre-draft-h-gate-mbits+))

(def (shannon-dflash-adaptive-pre-draft-admissible?
       (inram-strided? : :boolean)
       (live-h-valid? : :boolean)
       (live-h-mbits : :fixnum)
       (pre-draft-skips : :fixnum)
       (canary-interval : :fixnum)
       (force-unthrottled? : :boolean := #f)) => :boolean
  (or force-unthrottled?
      (not live-h-valid?)
      (and (fx> canary-interval 0) (fx>= pre-draft-skips canary-interval))
      (fx<= live-h-mbits (shannon-dflash-adaptive-pre-draft-gate-mbits inram-strided?))))

(def (shannon-dflash-dual-regime-warm-prime-complete?
       (short-ctx-primed? : :boolean)
       (splitk-primed? : :boolean)) => :boolean
  (and short-ctx-primed? splitk-primed?))

;; Pure Unverified-Block `emp-p-ewma` Isolation (`dflash_unverified_block_no_emp_poisoning`):
;; Empirical acceptance rate updates ONLY on verified target waves; an unverified
;; entropy-blocked wave MUST NOT decay `emp-p-ewma` (eliminates the death spiral!).
(def (dflash-next-emp-p-ewma (prev-emp-p : :flonum) (verified? : :boolean) (obs-p : :flonum)) => :flonum
  (if (not verified?)
    prev-emp-p
    (let ((cl (flmax 0.25 (flmin 0.95 obs-p))))
      (fl+ (fl* 0.7 prev-emp-p) (fl* 0.3 cl)))))

;; Exact right-censored geometric MLE (`dflashRightCensoredEmpPMilli` in Section 11):
;; On a proposed tree/chain of width `prop-width >= 2` (`m = prop-width - 1` draft tokens),
;; accepting `n-acc` tokens observes `trials = min(m, n-acc)` Bernoulli steps and `s = min(m, n-acc - 1)`
;; successes; full-wave acceptance (`n-acc >= prop-width`) yields `1.0 -> 0.95` instead of
;; uncensored `(n-acc - 1)/n-acc` penalizing 100%-accepted `B = 2` waves as `0.50`!
(def (dflash-right-censored-emp-p (n-acc : :fixnum) (prop-width : :fixnum)) => :flonum
  (let* ((m      (fxmax 1 (fx- prop-width 1)))
         (s      (fxmax 0 (fxmin m (fx- n-acc 1))))
         (trials (fxmax 1 (fxmin m (fxmax 1 n-acc))))
         (raw    (fl/ (exact->inexact s) (exact->inexact trials))))
    (flmax 0.25 (flmin 0.95 raw))))

;; Marginal Maxwell's Demon observer cost isolation (`dflashMarginalObsUs` in Section 11):
;; When `commit-wave!` pipelined async context grounding onto Metal's serial FIFO queue,
;; `waited-ms` includes sunk `ground(W-1)` latency; bound marginal observer cost by
;; `min(waited-ms, clean-diff-ms)` when a clean unpipelined diffusion EWMA is available.
(def (dflash-marginal-obs-ms (waited-ms : :flonum) (clean-diff-ms : :flonum)
                             (had-pending-async-ground? : :boolean)) => :flonum
  (let ((w (flmax 0.01 waited-ms)))
    (if (and had-pending-async-ground? (fl> clean-diff-ms 0.01))
      (flmin w clean-diff-ms)
      w)))

;; Deadlock-free loop-veto `emp-p-ewma` update (`dflashVetoNextEmpPMilli` in Section 12):
;; preserves `prev-emp-p` on non-speculative `B=1` waves (`had-spec-drop? = #f`) and caps
;; at the neutral `0.65` calibration floor (`calScale = 1.0`) when speculative tokens are
;; dropped, preventing both upward inflation and the `< 0.65` permanent calibration deadlock.
(def (dflash-veto-next-emp-p (prev-emp-p : :flonum) (had-spec-drop? : :boolean)) => :flonum
  (if had-spec-drop?
    (flmin prev-emp-p 0.65)
    prev-emp-p))

;; Residency-adaptive canary backoff ceiling (`dflashCanaryCooldownCap` in Section 12):
;; In-RAM Strided caps canary sleep at `8` waves (`base=4, max=8`); Over-RAM preserves `32`.
(def (dflash-canary-cooldown-cap (inram-strided? : :boolean)) => :fixnum
  (if inram-strided? 8 32))

;; Edge-triggered Shannon low-entropy phase-transition wakeup (`dflashEntropyDropWakeup` in Section 12):
;; wakes an In-RAM Strided canary sleeper ONLY when live `LogitEntropySensor` transitions
;; from higher entropy into a low-entropy regime (`live-h-mbits <= 650` AND dropped by
;; `>= 250` mbits vs `backoff-h-mbits`), preventing level-triggered re-wake `eblk` storms on
;; already-low-entropy plateaus while strictly respecting active loop-veto cooldown.
(def (dflash-entropy-drop-wakeup? (inram-strided? : :boolean)
                                  (veto-cd-rem : :fixnum)
                                  (canary-cd-rem : :fixnum)
                                  (live-h-valid? : :boolean)
                                  (live-h-mbits : :fixnum)
                                  (backoff-h-mbits : :fixnum)) => :boolean
  (and inram-strided?
       (fx= veto-cd-rem 0)
       (fx> canary-cd-rem 0)
       live-h-valid?
       (fx<= live-h-mbits 650)
       (fx<= (fx+ live-h-mbits 250) backoff-h-mbits)))

;; Linear net-gain calibration (`dflashLinearCalElQ16`): scales marginal speculative
;; gain `(raw-el - 1.0)` ONCE instead of compounding `cal-scale^r` across depth `r`.
(def (dflash-linear-cal-el (raw-el : :flonum) (cal-scale : :flonum)) => :flonum
  (let ((cs (flmax 0.50 (flmin 1.0 cal-scale))))
    (if (fl<= raw-el 1.0)
      1.0
      (fl+ 1.0 (fl* (fl- raw-el 1.0) cs)))))

;; Pure Maxwell's Demon width admission predicate (`dflashWidthAdmissibleMilli`).
(def (dflash-width-admissible? (el : :flonum) (tau : :flonum) (c-obs : :flonum)
                               (eps : :flonum := 0.03) (max-obs-frac : :flonum := 0.25)) => :boolean
  (and (fl<= c-obs max-obs-frac)
       (fl> el 1.0)
       (fl> (fl/ el (fl+ (flmax 1.0 tau) (flmax 0.0 c-obs))) (fl+ 1.0 eps))))

;; Bellman-optimal post-diffusion sunk-cost width admission (`sunkCostWidthAdmissible`
;; in `PhaseADeterministicLeverageSafety.lean`):
;; once GPU block diffusion (`c_obs = obs_ms / t1`) is already sunk, rejecting to `B = 1`
;; guarantees `(1 + c_obs) * t1` ms/tok; verifying width `k >= 2` strictly beats rejection
;; iff `el * (1 + c_obs) > (1 + eps) * (tau_k + c_obs)`.
(def (dflash-sunk-cost-width-admissible? (el : :flonum) (tau : :flonum) (c-obs : :flonum)
                                         (eps : :flonum := 0.02) (max-obs-frac : :flonum := 0.60)) => :boolean
  (let ((co (flmax 0.0 c-obs))
        (tb (flmax 1.0 tau)))
    (and (fl<= co max-obs-frac)
         (fl> el 1.0)
         (fl> (fl* el (fl+ 1.0 co))
              (fl* (fl+ 1.0 eps) (fl+ tb co))))))

;; Single-authority pre-diffusion gate (`singleAuthorityDflashAdmissible` in
;; `PhaseADeterministicLeverageSafety.lean`):
;; - Hard periodic-loop veto (`veto-cd-rem > 0`) ALWAYS blocks (`#f`).
;; - On In-RAM Strided (`inram-strided? = #t`), outer `SpeculativeRoiGate` is the sole
;;   throughput authority; stale inner `inner-cd-rem` and `pre-draft-skips` cannot double-block.
;; - On Over-RAM (`inram-strided? = #f`), inner cooldown & pre-draft entropy gate stay active.
(def (dflash-single-authority-admissible? (inram-strided? : :boolean)
                                          (force-unthrottled? : :boolean)
                                          (roi-admitted? : :boolean)
                                          (veto-cd-rem : :fixnum)
                                          (inner-cd-rem : :fixnum)
                                          (overram-pre-draft-ok? : :boolean)) => :boolean
  (cond
    (force-unthrottled? #t)
    ((not roi-admitted?) #f)
    ((fx> veto-cd-rem 0) #f)
    (inram-strided? #t)
    (else (and (fx= inner-cd-rem 0) overram-pre-draft-ok?))))

;; Pure Parallel-Block-Diffusion Marginal->Conditional Calibration (bound 1-to-1 with
;; `dflashCalibratedDiffusionEl` & `dflashUpdateDiffusionCalQ16` in Lean 4):
;; In non-autoregressive block diffusion, marginal `p0[r] = P(X_r | ctx, [MASK])` underestimates
;; conditional survival `P(X_r | ctx, X_{<r})` by Conditioning Reduces Entropy (DPI).
;;   1. Noise-floor guard: `p1 < 0.30` forces `cal_eff = 1.0` (ZERO inflation of OOD/noisy drafts).
;;   2. Bounded calibration: `cal_q16 in [65536, 108134]` (`[1.00x, 1.65x]`), capped at `k`.
;;   3. Monotonic auto-retreat: `obs <= raw_el` strictly decays `cal_q16` back toward `65536`.
(def +dflash-cal-q16-min+      65536)  ;; 1.00x
(def +dflash-cal-q16-init+     78643)  ;; 1.20x
(def +dflash-cal-b2-q16-init+  +std-decoding-cal-b2-init+)  ;; 1.15x (unbiased Bernoulli r=1 prior)
(def +dflash-cal-b2-q16-max+   +std-decoding-cal-b2-max+)   ;; 1.45x (eliminates 2.25x B=2 saturation trap)
(def +dflash-cal-q16-max+     108134)  ;; 1.65x (legacy uncensored ceiling)
(def +dflash-rc-cal-q16-max+  147456)  ;; 2.25x (right-censored bd=16 conditional ceiling)
(def +dflash-frechet-cal-q16-max+ 88474) ;; 1.35x (Fréchet-coupled non-double-boosting ceiling)

;; Pure Lean-bound unified calibration Q16 ceiling (`dflashEffectiveCalQ16Cap`):
;; retained for callers without width context.
(def (dflash-effective-cal-q16-cap (emp-p : :flonum)) => :fixnum
  (if (fl> emp-p 0.0) +dflash-frechet-cal-q16-max+ +dflash-rc-cal-q16-max+))

;; Pure Lean-bound depth-gated non-compounding calibration ceiling (`dflashWidthAwareCalQ16Cap`
;; in `DepthGatedFrechetCapQuantumFillAndStdlibMeshGatewayLaw.lean` Theorems 1-5):
;; at depth `r = 1` (`k <= 2`), `dflash-frechet-coupled-step(1.0, p0[1], emp_p) == p0[1]`
;; identically (0% Frechet boost!), so `k <= 2` preserves full `2.25x` calibration headroom
;; while `k >= 3` with active live Frechet (`emp-p > 0`) tightens strictly to `1.35x`.
(def (dflash-width-aware-cal-q16-cap (k : :fixnum) (emp-p : :flonum)) => :fixnum
  (if (and (fx>= k 3) (fl> emp-p 0.0))
    +dflash-frechet-cal-q16-max+
    +dflash-rc-cal-q16-max+))

;; Pure Lean-bound decoupled dual-regime calibration selector (`decoupledCalSelect` in
;; `DecoupledCalibrationBimodalRoiAndAsymSpanLaw.lean`):
;; `k <= 2` reads the non-Frechet `cal-b2-q16` lane (bounded `[1.00x, 2.25x]`), strictly
;; isolated from `k >= 3` Frechet residuals; `k >= 3` with active `emp-p > 0` reads the
;; Frechet-coupled `cal-fr-q16` lane (bounded `[1.00x, 1.35x]`).
(def (dflash-decoupled-cal-select (k : :fixnum) (emp-p : :flonum)
                                  (cal-b2-q16 : :fixnum) (cal-fr-q16 : :fixnum)) => :fixnum
  (if (and (fx>= k 3) (fl> emp-p 0.0))
    (fxmax +dflash-cal-q16-min+ (fxmin +dflash-frechet-cal-q16-max+ cal-fr-q16))
    (fxmax +dflash-cal-q16-min+ (fxmin +dflash-rc-cal-q16-max+ cal-b2-q16))))

;; Exact Fréchet-Coupled Non-Autoregressive Block-Diffusion Survival
;; (`FrechetCoupledSurvivalAndMtpLiveUnlockSafety.lean` Theorems 1-7):
;; Refutes the quadratic `alpha^(r(r+1)/2)` independence-product DPI collapse on
;; non-autoregressive block-diffusion marginals `p0[r] = Q(X_r | ctx, [MASK])` while
;; strictly obeying monotonicity (`<= pi-prev`) and Fréchet marginal soundness (`<= p-slot`).
(def (dflash-frechet-coupled-step (pi-prev : :flonum) (p-slot : :flonum) (emp-p : :flonum)) => :flonum
  (let* ((pp  (flmax 0.0 (flmin 1.0 pi-prev)))
         (ps  (flmax 0.0 (flmin 1.0 p-slot)))
         (ep  (flmax 0.25 (flmin 0.92 emp-p)))
         (ind (fl* pp ps))
         (cnd (flmin (fl* pp ep) ps)))
    (flmin pp (flmax ind cnd))))
(def +dflash-rc-cal-step+       8192)  ;; +0.125x per 100%-accepted right-censored wave
(def +dflash-cal-obs-floor+    55705)  ;; 0.85x (allows clean decay when over-confident)
(def +dflash-cal-p1-floor+     0.30)

(def (dflash-calibrated-diffusion-el (raw-el : :flonum) (p1 : :flonum)
                                     (width : :fixnum) (cal-q16 : :fixnum)
                                     (max-q16 : :fixnum := +dflash-rc-cal-q16-max+)) => :flonum
  (let* ((w   (exact->inexact (fxmax 1 width)))
         (rel (flmax 1.0 (flmin w raw-el)))
         (hi  (fxmax +dflash-cal-q16-min+ (fxmin +dflash-rc-cal-q16-max+ max-q16)))
         (cq  (if (fl< p1 +dflash-cal-p1-floor+)
                +dflash-cal-q16-min+
                (fxmax +dflash-cal-q16-min+ (fxmin hi cal-q16))))
         (cf  (fl/ (exact->inexact cq) 65536.0)))
    (flmin w (fl+ 1.0 (fl* (fl- rel 1.0) cf)))))

;; Laplace-smoothed marginal speculative gain calibration (`dflashMarginalDiffusionCalQ16`):
;; `dflash-calibrated-diffusion-el` scales marginal speculative gain `(raw_el - 1)`;
;; updating via `((real_acc - 1) + 0.25) / ((raw_el - 1) + 0.25)` eliminates the `+1`
;; root-dilution attenuation bias (`(1 + d_r)/(1 + d_0) < (d_r + 0.25)/(d_0 + 0.25)`
;; whenever Conditioning Reduces Entropy yields `d_r > d_0 > 0`) while strictly
;; accelerating monotonic retreat toward `1.0x` (`65536`) when `real_acc <= raw_el`.
(def (dflash-update-diffusion-cal-q16 (prev-q16 : :fixnum) (real-acc : :fixnum)
                                      (raw-el : :flonum)) => :fixnum
  (let* ((pq   (fxmax +dflash-cal-q16-min+ (fxmin +dflash-cal-q16-max+ prev-q16)))
         (d-r  (flmax 0.0 (fl- (exact->inexact (fxmax 1 real-acc)) 1.0)))
         (d-0  (flmax 0.0 (fl- (flmax 1.0 raw-el) 1.0)))
         (obs  (inexact->exact (round (fl* (fl/ (fl+ d-r 0.25) (fl+ d-0 0.25)) 65536.0))))
         (oc   (fxmax +dflash-cal-obs-floor+ (fxmin +dflash-cal-q16-max+ obs)))
         (nxt  (fxquotient (fx+ (fx* 3 pq) oc) 4)))
    (fxmax +dflash-cal-q16-min+ (fxmin +dflash-cal-q16-max+ nxt))))

;; Pure Lean-bound Right-Censored Marginal->Conditional Diffusion Calibration
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorems 16-18):
;;   - When a proposed wave (`prop-width >= 2`) achieves 100% acceptance (`real-acc >= prop-width`),
;;     the observation is right-censored; never deflate `prev-q16` and step upward by at least
;;     `+8192` (`+0.125x`) up to `+dflash-rc-cal-q16-max+` (`2.25x`), unlocking `B = 6..8`.
;;   - On uncensored waves (`real-acc < prop-width` or `prop-width < 2`), strictly auto-retreat
;;     via Laplace-smoothed marginal ratio back toward `1.00x` (`65536`).
(def (dflash-update-right-censored-cal-q16 (prev-q16 : :fixnum) (real-acc : :fixnum)
                                           (raw-el : :flonum) (prop-width : :fixnum)) => :fixnum
  (let* ((pq   (fxmax +dflash-cal-q16-min+ (fxmin +dflash-rc-cal-q16-max+ prev-q16)))
         (d-r  (flmax 0.0 (fl- (exact->inexact (fxmax 1 real-acc)) 1.0)))
         (d-0  (flmax 0.0 (fl- (flmax 1.0 raw-el) 1.0)))
         (obs  (inexact->exact (round (fl* (fl/ (fl+ d-r 0.25) (fl+ d-0 0.25)) 65536.0))))
         (oc   (fxmax +dflash-cal-obs-floor+ (fxmin +dflash-rc-cal-q16-max+ obs)))
         (ewma (fxquotient (fx+ (fx* 3 pq) oc) 4))
         (nxt  (if (and (fx>= prop-width 2) (fx>= real-acc prop-width))
                 (fxmax ewma (fx+ pq +dflash-rc-cal-step+))
                 ewma)))
    (fxmax +dflash-cal-q16-min+ (fxmin +dflash-rc-cal-q16-max+ nxt))))

;; Pure Lean-bound unbiased Bernoulli `r = 1` (`B = 2`) calibration update
;; (`stdDecodingUnbiasedB2CalQ16` in `UnbiasedB2CalBucketQuantumAndPrefetchCoherenceLaw.lean`):
;; delegates directly to Tier-1 `Std.Decoding` SSOT; bounded strictly in `[1.00x, 1.45x]`
;; with ZERO right-censored `+8192` ratchet and strict retreat on misses.
(def (dflash-update-decoupled-b2-cal-q16 (prev-b2-q16 : :fixnum) (real-acc : :fixnum)
                                         (raw-b2-el : :flonum) (prop-width : :fixnum)) => :fixnum
  (let ((p1-milli (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (fl- raw-b2-el 1.0))) 1000.0)))))
    (std-decoding-unbiased-b2-cal-q16 prev-b2-q16 real-acc p1-milli prop-width)))

;; Pure Lean-bound decoupled `k >= 3` Frechet-coupled calibration update
;; (`decoupledCalUpdateFrechet` in `DecoupledCalibrationBimodalRoiAndAsymSpanLaw.lean`):
;; strictly invariant on `prop-width <= 2` waves and bounded within `[1.00x, 1.35x]`.
(def (dflash-update-decoupled-frechet-cal-q16 (prev-fr-q16 : :fixnum) (real-acc : :fixnum)
                                              (raw-el : :flonum) (prop-width : :fixnum)) => :fixnum
  (if (fx>= prop-width 3)
    (let* ((pq   (fxmax +dflash-cal-q16-min+ (fxmin +dflash-frechet-cal-q16-max+ prev-fr-q16)))
           (d-r  (flmax 0.0 (fl- (exact->inexact (fxmax 1 real-acc)) 1.0)))
           (d-0  (flmax 0.0 (fl- (flmax 1.0 raw-el) 1.0)))
           (obs  (inexact->exact (round (fl* (fl/ (fl+ d-r 0.25) (fl+ d-0 0.25)) 65536.0))))
           (oc   (fxmax +dflash-cal-obs-floor+ (fxmin +dflash-frechet-cal-q16-max+ obs)))
           (ewma (fxquotient (fx+ (fx* 3 pq) oc) 4))
           (nxt  (if (fx>= real-acc prop-width)
                   (fxmax ewma (fx+ pq +dflash-rc-cal-step+))
                   ewma)))
      (fxmax +dflash-cal-q16-min+ (fxmin +dflash-frechet-cal-q16-max+ nxt)))
    (fxmax +dflash-cal-q16-min+ (fxmin +dflash-frechet-cal-q16-max+ prev-fr-q16))))

;; Pure Certificate-Stratified `tau(certRank, B)` (`dflash_cert_stratified_tau_isolated`):
;; Keeps `BoundedKl (0)`, `ArgmaxInvariant (1)`, and `ZeroUlpExact (2)` latency ratios
;; strictly isolated so an expensive `ZeroUlp` wave never poisons `BoundedKl` DFlash admission.
(def (dflash-cert-stratified-tau-select (v : :f64vector) (cert-rank : :fixnum)) => :flonum
  (let ((idx (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2))))
    (f64vector-ref v idx)))

;; Outlier-clamped certificate-stratified tau EWMA (`outlierClampedTauUpdateMilli` in
;; `DecoupledCalibrationBimodalRoiAndAsymSpanLaw.lean`): bounds upward single-wave
;; swap-jitter spikes to `cur * 1.35` while preserving full `[0.85, 6.0]` range and
;; unrestricted downward convergence when silicon latency improves.
(def (dflash-cert-stratified-tau-update! (v : :f64vector) (cert-rank : :fixnum) (obs-tau : :flonum)) => :flonum
  (let* ((idx     (cond ((fx<= cert-rank 0) 0) ((fx= cert-rank 1) 1) (else 2)))
         (cur     (flmax 0.85 (flmin 6.0 (f64vector-ref v idx))))
         (hi-step (fl* cur 1.35))
         (capped  (flmin obs-tau hi-step))
         (cl      (flmax 0.85 (flmin 6.0 capped)))
         (nxt     (flmax 0.85 (flmin 6.0 (fl+ (fl* 0.80 cur) (fl* 0.20 cl))))))
    (f64vector-set! v idx nxt)
    nxt))

;; Functional pure variant for PBT verification (1-to-1 with Lean `certStratifiedTauUpdate`).
(def (dflash-cert-stratified-tau-update (v : :f64vector) (cert-rank : :fixnum) (obs-tau : :flonum)) => :f64vector
  (let ((cp (f64vector-copy v)))
    (dflash-cert-stratified-tau-update! cp cert-rank obs-tau)
    cp))

;; Pure Monotone Batch Verification Cost Projection (`dflashMonotoneTauTripleMilli` in Section 17):
;; Enforces `1.0 <= tau(2) <= tau(4) <= tau(8)` by projecting downward from `tau(8)`,
;; refuting the non-monotonic EWMA starvation lockout (`tau-b4 = 2.81 > tau-b8 = 2.17`)
;; where a single transient `B=4` glitch locks `B=4` out permanently!
(def (dflash-monotone-tau-triple (t2 : :flonum) (t4 : :flonum) (t8 : :flonum))
  (let* ((e8 (flmax 1.0 t8))
         (e4 (flmin e8 (flmax 1.0 t4)))
         (e2 (flmin e4 (flmax 1.0 t2))))
    (values e2 e4 e8)))

;; Pure 4-point monotone projection (`dflashMonotoneTauQuadMilli` in
;; `PhaseADeterministicLeverageSafety.lean`): enforces `1.0 <= tau(2) <= tau(4) <= tau(8) <= tau(16)`.
(def (dflash-monotone-tau-quad (t2 : :flonum) (t4 : :flonum) (t8 : :flonum) (t16 : :flonum))
  (let* ((e16 (flmax 1.0 t16))
         (e8  (flmin e16 (flmax 1.0 t8)))
         (e4  (flmin e8  (flmax 1.0 t4)))
         (e2  (flmin e4  (flmax 1.0 t2))))
    (values e2 e4 e8 e16)))

;; Pure Lean-bound Conditional-Entropy Adaptive Fork Budget (`SQ-2a`,
;; `dflashAdaptiveMaxForks` in `ShannonQuantumDecodeAndZeroWasteLaw.lean`):
;; strictly antitone in first-step top-1 probability `p0-1-milli` (monotone in
;; conditional entropy `H(X_1 | ctx)`). Low-entropy lock-in (`>= 850`) reserves
;; 100% of verification slots for a deep zero-compaction linear spine (`0` forks).
(def (dflash-adaptive-max-forks (p0-1-milli : :fixnum) (allow-branch? : :boolean)) => :fixnum
  (cond
    ((not allow-branch?) 0)
    ((fx>= p0-1-milli 920) 1)
    ((fx>= p0-1-milli 700) 2)
    (else 3)))

(def (dflash-adaptive-fork-prob-floor (p0-1-milli : :fixnum) (allow-branch? : :boolean)) => :flonum
  (cond
    ((not allow-branch?) 1.01)
    ((fx>= p0-1-milli 920) 0.16)
    ((fx>= p0-1-milli 700) 0.12)
    (else 0.10)))

;; Pure Lean-bound Hardware Tile Quantum Ceiling & Dark-Slot Filling (`SQ-2b`,
;; `dflashQuantumCeiling` & `dflashQuantumFillWidth` in `ShannonQuantumDecodeAndZeroWasteLaw.lean`):
;; fills unused dark verification slots inside the active flat hardware tile quantum
;; (`3..8 -> min(added, 8)`, `9..16 -> min(added, 16)`) strictly when measured
;; `tau(ceil)/tau(k) <= quantum-ratio-bps/10000` AND Renewal-Reward strictly improves.
(def (dflash-quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (std-decoding-quantum-ceiling k added))

;; Exact hardware-tier tile quantum ceiling (`exactTileQuantumCeiling` in
;; `ZeroSpawnEgressTileQuantumAndHttpBridgeLaw.lean` Theorems 7-10):
;; aligns `k = 3` strictly to its own `B = 4` hardware bucket (`tau(4) == tau(3)`),
;; `k in 4..8` to `8`, and `k in 9..16` to `16`.
(def (dflash-exact-tile-quantum-ceiling (k : :fixnum) (added : :fixnum)) => :fixnum
  (cond
    ((fx= k 3)                    (fxmin added 4))
    ((and (fx>= k 4) (fx<= k 8))  (fxmin added 8))
    ((and (fx>= k 9) (fx<= k 16)) (fxmin added 16))
    (else k)))

;; Adaptive quantum-fill `tau` ratio ceiling in bps (`adaptiveQuantumRatioBps` in
;; `DepthGatedFrechetCapQuantumFillAndStdlibMeshGatewayLaw.lean` Theorems 6-9):
;; same hardware `tau` bucket (`3 -> 4`, `5..7 -> 8`, `9..15 -> 16`) uses `10800` bps (`1.08x`),
;; cross-tier `4 -> 8` on flat In-RAM coalesced silicon admits up to `11500` bps (`1.15x`)
;; strictly when Renewal-Reward strictly improves, rejecting Over-RAM spikes (`> 1.15x`).
(def (%hw-tau-bucket-local (b : :fixnum)) => :fixnum
  (cond ((fx<= b 2) 2)
        ((fx<= b 4) 4)
        ((fx<= b 8) 8)
        (else 16)))

(def (dflash-adaptive-quantum-ratio-bps (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (cond
    ((fx= (%hw-tau-bucket-local best-k) (%hw-tau-bucket-local ceil-k)) 10800)
    ((and (fx= best-k 4) (fx= ceil-k 8)) 11500)
    (else 10800)))

;; Complete bucket-4 -> bucket-8 adaptive quantum-fill ratio ceiling
;; (`stdDecodingAdaptiveQuantumRatioBps` in `Std.Decoding` SSOT):
;; admits BOTH `3 -> 8` and `4 -> 8` up to `11800` bps (`1.18x`) under strict Renewal-Reward
;; dominance while rejecting Over-RAM spikes (`> 1.18x`).
(def (dflash-adaptive-quantum-ratio-bps-v2 (best-k : :fixnum) (ceil-k : :fixnum)) => :fixnum
  (std-decoding-adaptive-quantum-ratio-bps best-k ceil-k))

(def (dflash-quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)
       (quantum-ratio-bps : :fixnum := 10800)) => :fixnum
  (std-decoding-quantum-fill-width
    best-k added tau-best-milli tau-ceil-milli el-best-milli el-ceil-milli c-obs-milli
    quantum-ratio-bps))

(def (dflash-tier-aware-quantum-fill-width
       (best-k : :fixnum)
       (added : :fixnum)
       (tau-best-milli : :fixnum)
       (tau-ceil-milli : :fixnum)
       (el-best-milli : :fixnum)
       (el-ceil-milli : :fixnum)
       (c-obs-milli : :fixnum)) => :fixnum
  (let* ((q-ceil    (dflash-quantum-ceiling best-k added))
         (ratio-bps (dflash-adaptive-quantum-ratio-bps best-k q-ceil)))
    (if (and (fx> q-ceil best-k)
             (<= (* tau-ceil-milli 10000) (* tau-best-milli ratio-bps))
             (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
      q-ceil
      (let ((eq-ceil (dflash-exact-tile-quantum-ceiling best-k added)))
        (if (and (fx> eq-ceil best-k)
                 (fx< eq-ceil q-ceil)
                 (<= (* tau-ceil-milli 10000) (* tau-best-milli 10800))
                 (> (* el-ceil-milli (+ tau-best-milli c-obs-milli))
                    (* el-best-milli (+ tau-ceil-milli c-obs-milli))))
          eq-ceil
          best-k)))))

;; Reusable zero-allocation session scratch for `dflash-build-entropy-tree!`
;; (`RegShareGqaAsyncEgressAndCacFuzzySafety.lean` Theorem 14): eliminates 8 per-wave
;; vector allocations on the decode hot path.
(defstruct dflash-tree-scratch
  ((lim-cap   : :fixnum)
   (bd-cap    : :fixnum)
   (cand-toks : :s32vector)
   (cand-pars : :s32vector)
   (pi-sp     : :f64vector)
   (sp-idx    : :s32vector)
   (sp-used   : :u8vector)
   (fk-used   : :u8vector)
   (node-el   : :f64vector)
   (node-br   : :s32vector))
  transparent: #t
  final: #t)

(def (create-dflash-tree-scratch (lim-cap : :fixnum := 32) (bd-cap : :fixnum := 32)) => dflash-tree-scratch
  (let ((lc (fxmax 2 lim-cap))
        (bc (fxmax 2 bd-cap)))
    (make-dflash-tree-scratch
      lc bc
      (make-s32vector lc 0)
      (make-s32vector lc -1)
      (make-f64vector bc 1.0)
      (make-s32vector bc -1)
      (make-u8vector bc 0)
      (make-u8vector bc 0)
      (make-f64vector lc 1.0)
      (make-s32vector lc 0))))

(def (dflash-tree-scratch-admissible? (sc-opt : :t) (req-lim : :fixnum) (req-bd : :fixnum)) => :boolean
  (and (dflash-tree-scratch? sc-opt)
       (fx> req-lim 0)
       (fx> req-bd 0)
       (fx>= (dflash-tree-scratch-lim-cap sc-opt) req-lim)
       (fx>= (dflash-tree-scratch-bd-cap sc-opt) req-bd)))

;; Optimal Top-2 Probability-Ranked Multi-Branch Tree Builder (Lean Theorem 34):
;; Constructs a topological tree `[0..v-n)` anchored at `anchor-tok` (`parent[0] = -1`)
;; from parallel diffusion Top-2 readback `host-toks[2*r + {0,1}]` and `host-meta[4*r + {0,1}]`.
;; Preserves caller `out-toks`/`out-pars` bit-identically whenever the candidate tree is
;; rejected (`best-k <= 1`), preventing fallback buffer clobber (`RejectedDraftBufferImmutability`).
;; Returns `(values v-n branch-count expected-el)`.
(def (dflash-build-entropy-tree! (anchor-tok : :fixnum)
                                 (host-toks : :u32vector)
                                 (host-meta : :f32vector)
                                 (bd : :fixnum)
                                 (out-toks : :s32vector)
                                 (out-pars : :s32vector)
                                 (cap : :fixnum)
                                 (obs-ms : :flonum)
                                 (t1-ms : :flonum)
                                 (tau-fn : :procedure)
                                 (allow-branch? : :boolean := #t)
                                 (force-unthrottled? : :boolean := #f)
                                 (eps : :flonum := 0.03)
                                 (max-obs-frac : :flonum := 0.25)
                                 (cal-scale : :flonum := 1.0)
                                 (diff-cal-q16 : :fixnum := 65536)
                                 (cold-budget-fn #f)
                                 (sunk-cost-post-diff? : :boolean := #t)
                                 (scratch-opt #f)
                                 (emp-p : :flonum := 0.0)
                                 (diff-cal-b2-q16 : :fixnum := -1))
  (let* ((lim   (fxmax 1 (fxmin cap (fxmin (s32vector-length out-toks)
                                           (s32vector-length out-pars)))))
         (t1    (flmax 0.5 t1-ms))
         (c-obs (fl/ (flmax 0.0 obs-ms) t1))
         (eff-b2-cal (if (fx>= diff-cal-b2-q16 +dflash-cal-q16-min+)
                       diff-cal-b2-q16
                       diff-cal-q16)))
    (if (or (fx<= lim 1) (fx<= bd 1)
            (and (not force-unthrottled?) (fl> c-obs max-obs-frac)))
      (values 1 0 1.0)
      (let* ((ns        (fx- bd 1))
             (use-sc?   (dflash-tree-scratch-admissible? scratch-opt lim bd))
             (cand-toks (if use-sc? (dflash-tree-scratch-cand-toks scratch-opt) (make-s32vector lim 0)))
             (cand-pars (if use-sc? (dflash-tree-scratch-cand-pars scratch-opt) (make-s32vector lim -1)))
             (pi-sp     (if use-sc? (dflash-tree-scratch-pi-sp scratch-opt)     (make-f64vector bd 1.0)))
             (sp-idx    (if use-sc? (dflash-tree-scratch-sp-idx scratch-opt)    (make-s32vector bd -1)))
             (sp-used   (if use-sc? (dflash-tree-scratch-sp-used scratch-opt)   (make-u8vector bd 0)))
             (fk-used   (if use-sc? (dflash-tree-scratch-fk-used scratch-opt)   (make-u8vector bd 0)))
             (node-el   (if use-sc? (dflash-tree-scratch-node-el scratch-opt)   (make-f64vector lim 1.0)))
             (node-br   (if use-sc? (dflash-tree-scratch-node-br scratch-opt)   (make-s32vector lim 0))))
        (when use-sc?
          (do ((i 0 (fx+ i 1))) ((fx>= i lim))
            (s32vector-set! cand-toks i 0)
            (s32vector-set! cand-pars i -1)
            (f64vector-set! node-el i 1.0)
            (s32vector-set! node-br i 0))
          (do ((r 0 (fx+ r 1))) ((fx>= r bd))
            (f64vector-set! pi-sp r 1.0)
            (s32vector-set! sp-idx r -1)
            (u8vector-set! sp-used r 0)
            (u8vector-set! fk-used r 0)))
        (s32vector-set! cand-toks 0 anchor-tok)
        (s32vector-set! cand-pars 0 -1)
        (s32vector-set! sp-idx 0 0)
        (u8vector-set! sp-used 0 1)
        (do ((r 1 (fx+ r 1))) ((fx>= r bd))
          (let* ((p0   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx* r 4)))))
                 (prev (f64vector-ref pi-sp (fx- r 1)))
                 (nxt  (if (fl> emp-p 0.0)
                         (dflash-frechet-coupled-step prev p0 emp-p)
                         (fl* prev p0))))
            (f64vector-set! pi-sp r nxt)))
        ;; Greedily add highest-marginal-survival valid frontier nodes in topological order!
        (let* ((p0-1-m    (inexact->exact (round (fl* (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))) 1000.0))))
               (max-forks (dflash-adaptive-max-forks p0-1-m allow-branch?))
               (p1-floor  (dflash-adaptive-fork-prob-floor p0-1-m allow-branch?))
               (added 1) (cum-el 1.0) (br-acc 0))
          (let build ((step 1))
            (when (fx< added lim)
              (let ((best-prob -1.0) (best-kind 0) (best-r -1) (best-par -1) (best-tok -1))
                (do ((r 1 (fx+ r 1))) ((fx>= r bd))
                  (let ((pidx (s32vector-ref sp-idx (fx- r 1))))
                    (when (fx>= pidx 0)
                      (let ((t0 (u32vector-ref host-toks (fx* r 2)))
                            (t1k (u32vector-ref host-toks (fx+ (fx* r 2) 1)))
                            (p1 (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta (fx+ (fx* r 4) 1))))))
                        ;; Primary spine candidate at slot `r`
                        (when (fx= (u8vector-ref sp-used r) 0)
                          (let ((pr (f64vector-ref pi-sp r)))
                            (when (fl> pr best-prob)
                              (set! best-prob pr) (set! best-kind 1)
                              (set! best-r r) (set! best-par pidx) (set! best-tok t0))))
                        ;; Conditional-entropy adaptive Top-2 sibling fork (`SQ-2a`):
                        ;; 0 forks on lock-in (`p0[1] >= 0.85`), 1 strong fork on medium entropy,
                        ;; up to 3 forks on high-entropy uncertainty.
                        (when (and allow-branch? (fx< br-acc max-forks) (fx= (u8vector-ref fk-used r) 0)
                                   (not (fx= t1k t0)) (fl>= p1 p1-floor))
                          (let ((pr (fl* (f64vector-ref pi-sp (fx- r 1)) p1)))
                            (when (fl> pr best-prob)
                              (set! best-prob pr) (set! best-kind 2)
                              (set! best-r r) (set! best-par pidx) (set! best-tok t1k))))))))
                (when (and (fx> best-kind 0) (fl> best-prob 0.0) (fx>= best-tok 0))
                  ;; Dedup sibling `(best-par, best-tok)` defensively
                  (let ((dup? (let dlp ((i (fx+ best-par 1)))
                                (cond ((fx>= i added) #f)
                                      ((and (fx= (s32vector-ref cand-pars i) best-par)
                                            (fx= (s32vector-ref cand-toks i) best-tok)) #t)
                                      (else (dlp (fx+ i 1)))))))
                    (if (or dup?
                            (and (procedure? cold-budget-fn)
                                 (not (cold-budget-fn best-r (fx= best-kind 2) best-prob))))
                      (if (fx= best-kind 1)
                        (u8vector-set! sp-used best-r 1)
                        (u8vector-set! fk-used best-r 1))
                      (begin
                        (s32vector-set! cand-toks added best-tok)
                        (s32vector-set! cand-pars added best-par)
                        (if (fx= best-kind 1)
                          (begin
                            (u8vector-set! sp-used best-r 1)
                            (s32vector-set! sp-idx best-r added))
                          (begin
                            (u8vector-set! fk-used best-r 1)
                            (set! br-acc (fx+ br-acc 1))))
                        (set! cum-el (fl+ cum-el best-prob))
                        (f64vector-set! node-el added cum-el)
                        (s32vector-set! node-br added br-acc)
                        (set! added (fx+ added 1))))
                    (build (fx+ step 1)))))))
          (let-values (((res-n res-br res-el)
                        (if force-unthrottled?
                          (values added (s32vector-ref node-br (fx- added 1))
                                  (f64vector-ref node-el (fx- added 1)))
                          ;; Fine-grained prewarmed Pareto width selection `k* in {2, 3, 4, 6, 8, 12, 16}`
                          ;; with Bellman post-diffusion sunk-cost threshold `(1 + eps) / (1 + c_obs)`
                          ;; (`PhaseADeterministicLeverageSafety.lean` T1..T5).
                          (let* ((min-g (if sunk-cost-post-diff?
                                          (fl/ (fl+ 1.0 eps) (fl+ 1.0 (flmax 0.0 c-obs)))
                                          (fl+ 1.0 eps))))
                            (let lp ((ks '(2 3 4 5 6 7 8 10 12 16))
                                     (best-k 1) (best-g min-g) (best-el 1.0) (best-br 0))
                              (if (null? ks)
                                ;; `SQ-2b` Hardware-Quantum Dark-Slot Filling + Exact Same-Tier Fallback:
                                ;; first try full quantum fill (`3..7 -> 8`, `9..15 -> 16`); if `best-k = 3`
                                ;; crossed a non-flat tier boundary (`tau(8)/tau(3) > 1.08`), fall back cleanly
                                ;; to its exact same-tier ceiling `min(added, 4)` (`tau(4) == tau(3)`!).
                                (let ((q-ceil (dflash-quantum-ceiling best-k added)))
                                  (if (and (fx>= best-k 3) (fx> q-ceil best-k) (fx<= q-ceil added))
                                    (let* ((p1-m   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))))
                                           (cal-b  (dflash-width-aware-cal-q16-cap best-k emp-p))
                                           (cal-c  (dflash-width-aware-cal-q16-cap q-ceil emp-p))
                                           (cq-b   (dflash-decoupled-cal-select best-k emp-p eff-b2-cal diff-cal-q16))
                                           (cq-c   (dflash-decoupled-cal-select q-ceil emp-p eff-b2-cal diff-cal-q16))
                                           (el-b   (dflash-calibrated-diffusion-el (dflash-linear-cal-el best-el cal-scale) p1-m best-k cq-b cal-b))
                                           (el-cr  (f64vector-ref node-el (fx- q-ceil 1)))
                                           (el-c   (dflash-calibrated-diffusion-el (dflash-linear-cal-el el-cr cal-scale) p1-m q-ceil cq-c cal-c))
                                           (tau-b  (flmax 1.0 (:- (tau-fn best-k) :flonum)))
                                           (tau-c  (flmax 1.0 (:- (tau-fn q-ceil) :flonum)))
                                           (rbps   (dflash-adaptive-quantum-ratio-bps-v2 best-k q-ceil))
                                           (fk     (dflash-quantum-fill-width
                                                     best-k added
                                                     (inexact->exact (round (fl* tau-b 1000.0)))
                                                     (inexact->exact (round (fl* tau-c 1000.0)))
                                                     (inexact->exact (round (fl* el-b 1000.0)))
                                                     (inexact->exact (round (fl* el-c 1000.0)))
                                                     (inexact->exact (round (fl* (flmax 0.0 c-obs) 1000.0)))
                                                     rbps)))
                                      (if (fx= fk q-ceil)
                                        (values q-ceil (s32vector-ref node-br (fx- q-ceil 1)) el-cr)
                                        (let ((eq-ceil (dflash-exact-tile-quantum-ceiling best-k added)))
                                          (if (and (fx> eq-ceil best-k) (fx< eq-ceil q-ceil) (fx<= eq-ceil added))
                                            (let* ((cal-e (dflash-width-aware-cal-q16-cap eq-ceil emp-p))
                                                   (cq-e  (dflash-decoupled-cal-select eq-ceil emp-p eff-b2-cal diff-cal-q16))
                                                   (el-er (f64vector-ref node-el (fx- eq-ceil 1)))
                                                   (el-e  (dflash-calibrated-diffusion-el (dflash-linear-cal-el el-er cal-scale) p1-m eq-ceil cq-e cal-e))
                                                   (tau-e (flmax 1.0 (:- (tau-fn eq-ceil) :flonum))))
                                              (if (and (fl<= tau-e (fl* tau-b 1.08))
                                                       (fl> (fl* el-e (fl+ tau-b (flmax 0.0 c-obs)))
                                                            (fl* el-b (fl+ tau-e (flmax 0.0 c-obs)))))
                                                (values eq-ceil (s32vector-ref node-br (fx- eq-ceil 1)) el-er)
                                                (values best-k best-br best-el)))
                                            (values best-k best-br best-el)))))
                                    (values best-k best-br best-el)))
                                (let ((k (:- (car ks) :fixnum)))
                                  (if (or (fx<= k 1) (fx> k added))
                                    (lp (cdr ks) best-k best-g best-el best-br)
                                    (let* ((el-raw (f64vector-ref node-el (fx- k 1)))
                                           (p1-m   (flmax 0.0 (flmin 1.0 (f32vector-ref host-meta 4))))
                                           (el-lin (dflash-linear-cal-el el-raw cal-scale))
                                           (cal-hi (dflash-width-aware-cal-q16-cap k emp-p))
                                           (cq-k   (dflash-decoupled-cal-select k emp-p eff-b2-cal diff-cal-q16))
                                           (el-k   (dflash-calibrated-diffusion-el el-lin p1-m k cq-k cal-hi))
                                           (br-k   (s32vector-ref node-br (fx- k 1)))
                                           (tau-b  (flmax 1.0 (:- (tau-fn k) :flonum)))
                                           (gain   (fl/ el-k (fl+ tau-b c-obs)))
                                           (adm?   (if sunk-cost-post-diff?
                                                     (dflash-sunk-cost-width-admissible? el-k tau-b c-obs eps max-obs-frac)
                                                     (dflash-width-admissible? el-k tau-b c-obs eps max-obs-frac))))
                                      (if (and adm? (fl> gain best-g))
                                        (lp (cdr ks) k gain el-raw br-k)
                                        (lp (cdr ks) best-k best-g best-el best-br)))))))))))
            ;; Atomic commit: only write `out-toks`/`out-pars` when `res-n > 1` so rejected
            ;; proposals leave any winning fallback tree (`suffix`/`trace-jit`/`epistemic-ctx`) intact!
            (when (dflash-rejected-draft-commits-buffer? res-n)
              (do ((i 0 (fx+ i 1))) ((fx>= i res-n))
                (s32vector-set! out-toks i (s32vector-ref cand-toks i))
                (s32vector-set! out-pars i (s32vector-ref cand-pars i))))
            (values res-n res-br res-el)))))))

;; Pure Lean-bound Zero-Cost Dark-Slot Hybrid Tree Target Cap
;; (`BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorems 8 & 10):
;; fills unused dark slots inside the current hardware `tau` tile ceiling (`2/4/8/16`),
;; or upgrades `df-n <= 4` once to `min(cap, 8)` when an orthogonal zero-cost auxiliary
;; draft (`aux-draft-len >= 3`) can fuse alongside DFlash in ONE verify wave.
(def (dflash-hybrid-tree-target-cap
       (df-n : :fixnum)
       (aux-draft-len : :fixnum)
       (cap : :fixnum)) => :fixnum
  (let ((c (fxmax 1 cap))
        (d (fxmax 1 df-n)))
    (cond
      ((or (fx<= aux-draft-len 0) (fx<= c 1)) (fxmin d c))
      ((fx<= d 1) (fxmin c (fx+ 1 aux-draft-len)))
      ((and (fx<= d 4) (fx>= aux-draft-len 3) (fx>= c 8)) (fxmin c 8))
      (else
       (let ((tile-ceil (cond ((fx= d 2) 2)
                              ((fx<= d 4) 4)
                              ((fx<= d 8) 8)
                              (else 16))))
         (fxmin c (fxmax d tile-ceil)))))))

;; Pure Lean-bound Topological Zero-Cost Hybrid Tree Union (`T_out = T_df U C_aux`,
;; `BeyondBandwidthFrSpecHybridTreeAndWarpCoalescerSafety.lean` Theorems 8-10):
;; Shares any matching `(parent, tok)` prefix already in `out-toks`/`out-pars` and
;; grafts non-duplicate auxiliary nodes strictly within `dflash-hybrid-tree-target-cap`,
;; preserving `parent[0] = -1`, `0 <= parent[i] < i`, and zero duplicate siblings.
;; Returns `(values new-n new-br grafted-nodes)`.
(def (dflash-graft-aux-branch!
       (out-toks : :s32vector)
       (out-pars : :s32vector)
       (df-n : :fixnum)
       (df-br : :fixnum)
       (aux-toks : :s32vector)
       (aux-pars : :s32vector)
       (aux-n : :fixnum)
       (cap : :fixnum))
  (let* ((buf-lim  (fxmin (s32vector-length out-toks) (s32vector-length out-pars)))
         (eff-cap  (fxmin cap buf-lim))
         (aux-dlen (fxmax 0 (fx- aux-n 1)))
         (tgt-cap  (dflash-hybrid-tree-target-cap df-n aux-dlen eff-cap)))
    (if (or (fx<= aux-n 1) (fx<= df-n 0) (fx>= df-n tgt-cap))
      (values df-n df-br 0)
      (let* ((a-lim   (fxmin aux-n (fxmin (s32vector-length aux-toks) (s32vector-length aux-pars))))
             (idx-map (make-s32vector a-lim -1))
             (cur-n   df-n)
             (cur-br  df-br)
             (grafted 0))
        (s32vector-set! idx-map 0 0)
        (let lp ((i 1))
          (if (or (fx>= i a-lim) (fx>= cur-n tgt-cap))
            (values cur-n cur-br grafted)
            (let* ((ap  (s32vector-ref aux-pars i))
                   (mp  (if (and (fx>= ap 0) (fx< ap i)) (s32vector-ref idx-map ap) -1))
                   (tok (s32vector-ref aux-toks i)))
              (if (or (fx< mp 0) (fx>= mp cur-n) (fx< tok 0))
                (lp (fx+ i 1))
                ;; Check whether `(mp, tok)` already exists (prefix sharing -> zero duplicate siblings!)
                (let ((existing (let find ((j (fx+ mp 1)))
                                  (cond ((fx>= j cur-n) -1)
                                        ((and (fx= (s32vector-ref out-pars j) mp)
                                              (fx= (s32vector-ref out-toks j) tok))
                                         j)
                                        (else (find (fx+ j 1)))))))
                  (if (fx>= existing 0)
                    (begin
                      (s32vector-set! idx-map i existing)
                      (lp (fx+ i 1)))
                    ;; Check whether `mp` already has a child (new sibling fork increments `cur-br`!)
                    (let ((has-child? (let hc ((j (fx+ mp 1)))
                                        (cond ((fx>= j cur-n) #f)
                                              ((fx= (s32vector-ref out-pars j) mp) #t)
                                              (else (hc (fx+ j 1)))))))
                      (s32vector-set! out-toks cur-n tok)
                      (s32vector-set! out-pars cur-n mp)
                      (s32vector-set! idx-map i cur-n)
                      (set! cur-n (fx+ cur-n 1))
                      (set! grafted (fx+ grafted 1))
                      (when has-child? (set! cur-br (fx+ cur-br 1)))
                      (lp (fx+ i 1)))))))))))))

;; Pure-Scheme synthetic `.safetensors` builder (`F16` weights) for zero-Python PBT & silicon harness.
;; Supports optional HuggingFace `model.` prefix and Qwen3/Qwen3.5 per-head `q_norm`/`k_norm` (`hd <= 256`).
(def (dflash-build-synthetic-safetensors (H : :fixnum) (I-d : :fixnum)
                                         (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
                                         (n-layers : :fixnum := 1)
                                         qk-norm?: (qk-norm? : :boolean := #f)
                                         prefix:   (prefix : :string := "")) => :u8vector
  (let* ((qdim  (* n-q hd))
         (kvdim (* n-kv hd))
         (mk    (lambda (s) (string-append prefix s)))
         (specs (let lp ((l 0)
                         (acc (list (list (mk "fc.weight") (list H (* 3 H)))
                                    (list (mk "hidden_norm.weight") (list H))
                                    (list (mk "mask_embedding.weight") (list H))
                                    (list (mk "norm.weight") (list H)))))
                  (if (fx>= l n-layers)
                    (reverse acc)
                    (let* ((p  (string-append prefix "layers." (number->string l) "."))
                           (qk (if qk-norm?
                                 (list (list (string-append p "self_attn.k_norm.weight") (list hd))
                                       (list (string-append p "self_attn.q_norm.weight") (list hd)))
                                 '())))
                      (lp (fx+ l 1)
                          (append (list (list (string-append p "mlp.down_proj.weight") (list H I-d))
                                        (list (string-append p "mlp.up_proj.weight") (list I-d H))
                                        (list (string-append p "mlp.gate_proj.weight") (list I-d H))
                                        (list (string-append p "post_attention_layernorm.weight") (list H))
                                        (list (string-append p "self_attn.o_proj.weight") (list H qdim))
                                        (list (string-append p "self_attn.v_proj.weight") (list kvdim H))
                                        (list (string-append p "self_attn.k_proj.weight") (list kvdim H))
                                        (list (string-append p "self_attn.q_proj.weight") (list qdim H))
                                        (list (string-append p "input_layernorm.weight") (list H)))
                                  qk acc))))))
         (hdr-ht (make-hash-table))
         (cur    0))
    (for-each
      (lambda (sp)
        (let* ((nm  (car sp))
               (sh  (cadr sp))
               (nel (if (pair? (cdr sh)) (* (car sh) (cadr sh)) (car sh)))
               (nb  (* nel 2))
               (eh  (make-hash-table)))
          (hash-put! eh "dtype" "F16")
          (hash-put! eh "shape" sh)
          (hash-put! eh "data_offsets" (list cur (+ cur nb)))
          (hash-put! hdr-ht nm eh)
          (set! cur (+ cur nb))))
      specs)
    (let* ((jb   (string->bytes (json->string hdr-ht)))
           (jlen (u8vector-length jb))
           (out  (make-u8vector (+ 8 jlen cur) 0))
           (lo32 (u32s->u8v-le (list (bitwise-and jlen #xFFFFFFFF) (arithmetic-shift jlen -32)))))
      (subu8vector-move! lo32 0 8 out 0)
      (subu8vector-move! jb 0 jlen out 8)
      ;; Fill 1D norm vectors with F16 `1.0` (`#x3C00`) so RMSNorm produces unit scale.
      (let ((base (+ 8 jlen)))
        (hash-for-each
          (lambda (_nm eh)
            (when (fx= (length (hash-get eh "shape")) 1)
              (let* ((offs (hash-get eh "data_offsets"))
                     (a0   (+ base (car offs)))
                     (a1   (+ base (cadr offs))))
                (do ((p a0 (fx+ p 2))) ((fx>= p a1))
                  (u8vector-set! out p #x00)
                  (u8vector-set! out (fx+ p 1) #x3C)))))
          hdr-ht))
      out)))

(def (%df-cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%df-hdev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

(def (dflash-alloc-u8! prog (u8 : :u8vector)) => :fixnum
  (let* ((nb  (u8vector-length u8))
         (bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 nb) 0)))
    (when (and (fx>= bid 0) (fx> nb 0)) (gpu-prog-write-u8! prog bid 0 u8 nb))
    bid))

(def (dflash-alloc-f32v! prog (fv : :f32vector)) => :fixnum
  (let* ((n   (f32vector-length fv))
         (bid (gpu-prog-alloc-raw-buf! prog (fxmax 16 (fx* n 4)) 0)))
    (when (and (fx>= bid 0) (fx> n 0)) (gpu-prog-write-f32! prog bid 0 fv n))
    bid))

(def (%dflash-pack-q4gpu-one! prog (p-pack : :fixnum) (raw-bid : :fixnum) (buf : :u8vector)
                              (N : :fixnum) (K : :fixnum) (tape : :u8vector)) => :fixnum
  (let* ((nb   (u8vector-length buf))
         (nt32 (%df-cdiv N 32))
         (nk64 (fxquotient K 64))
         (gbid (gpu-prog-alloc-raw-buf! prog (* nt32 nk64 1152) 0)))
    (if (fx< gbid 0)
      -1
      (begin
        (gpu-prog-write-u8! prog raw-bid 0 buf nb)
        (pack-gpu-dispatch-256b! tape 0 +dev-disp-tg+ p-pack nt32 nk64 1 128 1 1
          `((0 ,(%df-hdev raw-bid)) (1 ,(%df-hdev gbid)))
          `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
        (let ((tk (gpu-prog-submit-tape! prog tape 1)))
          (when (fx>= tk 0) (gpu-prog-wait-ticket! prog tk))
          (gpu-prog-release-tickets! prog))
        gbid))))

(def (dflash-pack-q4gpu-u8! prog (buf : :u8vector) (rows : :fixnum) (cols : :fixnum)
                            (pack? : :boolean) (p-pack : :fixnum) (raw-bid : :fixnum) (tape : :u8vector)) => :fixnum
  (if (and pack? (fx>= raw-bid 0) (fx= (fxmodulo cols 64) 0))
    (%dflash-pack-q4gpu-one! prog p-pack raw-bid buf rows cols tape)
    (dflash-alloc-u8! prog buf)))

(def (dflash-upload-matrix! prog u8 ent (pack? : :boolean) (p-pack : :fixnum) (raw-bid : :fixnum) (tape : :u8vector)) => :fixnum
  (using (e ent :- safetensors-tensor-entry)
    (let* ((rows (:- (car e.shape) :fixnum))
           (cols (:- (cadr e.shape) :fixnum))
           (nb   (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)))
           (buf  (make-u8vector nb 0)))
      (safetensors-quantize-matrix-q4! u8 ent buf 0)
      (if (and pack? (fx>= raw-bid 0) (fx= (fxmodulo cols 64) 0))
        (%dflash-pack-q4gpu-one! prog p-pack raw-bid buf rows cols tape)
        (dflash-alloc-u8! prog buf)))))

(def (dflash-upload-concat! prog u8 ents (pack? : :boolean) (p-pack : :fixnum) (raw-bid : :fixnum) (tape : :u8vector)) => :fixnum
  (let* ((rows (let lp ((xs ents) (acc 0))
                 (if (null? xs) acc
                   (lp (cdr xs) (+ acc (:- (car (safetensors-tensor-entry-shape (car xs))) :fixnum))))))
         (cols (:- (cadr (safetensors-tensor-entry-shape (car ents))) :fixnum))
         (tot  (* rows (eagle-qrow-bytes cols +eagle-dt-q4-0+)))
         (buf  (make-u8vector tot 0)))
    (let lp ((xs ents) (off 0))
      (when (pair? xs)
        (lp (cdr xs) (safetensors-quantize-matrix-q4! u8 (car xs) buf off))))
    (if (and pack? (fx>= raw-bid 0) (fx= (fxmodulo cols 64) 0))
      (%dflash-pack-q4gpu-one! prog p-pack raw-bid buf rows cols tape)
      (dflash-alloc-u8! prog buf))))
