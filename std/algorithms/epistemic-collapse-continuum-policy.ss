;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/algorithms/epistemic-collapse-continuum-policy
;;; Feature:   Shannon Rate-Distortion, DPI/Fano Escape, Anti-Hacking Zero-Gain
;;;            Dark-Slot Water-Filling & J/VCA SSOT Policy for Kontinuum's
;;;            5-Tier Epistemic Entropy Collapse Continuum (`ECC-1..8`):
;;;              - Tier 0 (`tier-zero-fwht-tlb`):
;;;                  Zero-forward-pass 5-lane 256-bit FWHT `EpistemicTlbSlab.`
;;;                  & zero-gradient `proposer != endorser` PCC crystallization
;;;                  with O(1) `world_epoch` + DReD `cone_mask` revocation.
;;;              - Tier 1 (`tier-one-oopp-nodecode`):
;;;                  Frozen-weight OOPP sufficient-statistic funnel +
;;;                  `mg_lmhead_shortlist` K=0 closed-set No-Decode governed by
;;;                  DPI Sufficiency (`R^LCB <= 105 milli-nats`, `0` defeaters)
;;;                  and Fano Computational-Deficit Escape (`R^LCB > 105` -> escalate).
;;;              - Tier 2 (`tier-two-mimo-dark-slot`):
;;;                  `+oopp-hybrid-wave` Lagrangian Shannon Water-Filling with
;;;                  Anti-Hacking Zero-Gain Gating (`ΔI_~^LCB / ΔE >= 150 milli-nats/mJ`,
;;;                  4-D Rate-Distortion spine envelope `|Δ ln Z| <= 20 milli-nats`,
;;;                  `power < power_cap`, `slice_us <= 1500` 120Hz VSync safe).
;;;                  Low-gain probes are forced `+0.0f` silent rather than slot-stuffed.
;;;              - Tier 3 (`tier-three-hole-dag-collapse`):
;;;                  `M-Cone Hole-DAG` x `SRFI-226 Think-Trap` hole-granular
;;;                  collapse: CPU deterministic skeleton (`0` GPU waves) +
;;;                  DPI-certified `K=0` closed holes + micro-decode ONLY on
;;;                  Fano-deficit open/trap holes.
;;;              - Tier 4 (`tier-four-plas-wavefront`):
;;;                  Full `PLAS` quotient wavefront / `tree-spec` / `M-Cone W=8`
;;;                  / `star-causal-routed-top-m` fail-closed total fallback.
;;;
;;; Formal Grounding:
;;;   - Lean 4 + LeanPoo `BackwardSearch` & `bind_code_contract`:
;;;       `dev/proofs/lean/EpistemicCollapseContinuumSafety.lean`
;;;   - Quint Spec:
;;;       `dev/proofs/quint/epistemic_collapse_continuum_safety_spec.qnt`
;;;
;;; Strictly ZERO C/FFI, ZERO mutable globals, ZERO upward imports, O(1) pure.

;; Pure deterministic stable merge-sort descending by `shannon-probe-net-density`.
(def (%merge-probes-desc (a : :list) (b : :list)) => :list
  (cond
    ((null? a) b)
    ((null? b) a)
    ((fx>= (shannon-probe-net-density (car a))
           (shannon-probe-net-density (car b)))
     (cons (car a) (%merge-probes-desc (cdr a) b)))
    (else
     (cons (car b) (%merge-probes-desc a (cdr b))))))

(def (%sort-probes-desc (xs : :list)) => :list
  (if (or (null? xs) (null? (cdr xs)))
    xs
    (let split ((cur xs) (left '()) (right '()) (flip? #f)) => :list
      (if (null? cur)
        (%merge-probes-desc (%sort-probes-desc (reverse left))
                            (%sort-probes-desc (reverse right)))
        (if flip?
          (split (cdr cur) left (cons (car cur) right) #f)
          (split (cdr cur) (cons (car cur) left) right #t))))))

(export
  +ecc-tier-zero-fwht-tlb+
  +ecc-tier-one-oopp-nodecode+
  +ecc-tier-two-mimo-dark-slot+
  +ecc-tier-three-hole-dag-collapse+
  +ecc-tier-four-plas-wavefront+
  +ecc-max-closed-options+
  +ecc-max-mimo-tile-rows+
  +ecc-max-vsync-slice-us+
  +ecc-max-hole-dag-holes+
  +ecc-max-l0-seal-bytes+
  +ecc-min-probation-hits+
  +max-partition-log-z-drift-milli+
  +max-risk-lcb-milli-nats+
  +min-epistemic-milli-nats-per-mj+
  +ecc-default-min-confidence-bp+
  +ecc-default-min-margin-bp+
  (struct-out shannon-probe-envelope)
  shannon-probe-net-density
  shannon-moe-distortion-admissible?
  solve-shannon-waterfill-hybrid-wave
  ecc-tier-valid?
  ecc-collapse-tier-select
  ecc-prob-bp->risk-lcb-mnats
  ecc-dpi-sufficiency-satisfied?
  ecc-fano-deficit-escape-required?
  ecc-fwht-tlb-l0-admissible?
  ecc-fwht-tlb-crystallize-admissible?
  ecc-fwht-tlb-graduation-admissible?
  ecc-closed-set-nodecode-admissible?
  ecc-closed-set-dpi-certified?
  ecc-mimo-waterfill-probe-admissible?
  ecc-hole-dag-partition-valid?
  ecc-hole-dag-wave-savings-valid?
  ecc-shortlist-stride-padded-len
  ecc-telemetry-conservation-valid?
  ecc-tier->wire-string)

(def +ecc-tier-zero-fwht-tlb+           'tier-zero-fwht-tlb)
(def +ecc-tier-one-oopp-nodecode+        'tier-one-oopp-nodecode)
(def +ecc-tier-two-mimo-dark-slot+       'tier-two-mimo-dark-slot)
(def +ecc-tier-three-hole-dag-collapse+  'tier-three-hole-dag-collapse)
(def +ecc-tier-four-plas-wavefront+      'tier-four-plas-wavefront)

(def +ecc-max-closed-options+            64)
(def +ecc-max-mimo-tile-rows+             8)
(def +ecc-max-vsync-slice-us+          1500)
(def +ecc-max-hole-dag-holes+             8)
(def +ecc-max-l0-seal-bytes+          65536)
(def +ecc-min-probation-hits+             2)

;; 4-D Shannon Rate-Distortion & Anti-Hacking J/VCA Constitutional Constants:
(def +max-partition-log-z-drift-milli+   20)  ;; |Δ ln Z| <= 0.020 nats (20 milli-nats)
(def +max-risk-lcb-milli-nats+          105)  ;; R^LCB <= 105 milli-nats (DPI stop envelope)
(def +min-epistemic-milli-nats-per-mj+  150)  ;; Anti-Hacking floor: reject low-gain slot stuffing!
(def +ecc-default-min-confidence-bp+   9004)  ;; exp(-0.105) = 0.90032 -> >= 9004 bp satisfies R^LCB <= 105
(def +ecc-default-min-margin-bp+        500)

(defstruct shannon-probe-envelope
  ((probe-id                   : :symbol)
   (current-layer              : :fixnum)
   (posterior-risk-lcb-mnats   : :fixnum)   ;; Current R^LCB(Y/~ | E_t); <= 105 means DPI DONE!
   (open-defeaters             : :fixnum)
   (expected-info-gain-mnats   : :fixnum)   ;; Certified ΔI_~^LCB(p) in milli-nats
   (marginal-energy-uj         : :fixnum)   ;; Marginal switching + SLC energy in micro-Joules
   (marginal-latency-us        : :flonum)
   (spine-log-z-drift-mnats    : :fixnum)   ;; Upper bound |Δ ln Z| on active MoE spine
   (spine-risk-inflation-mnats : :fixnum))  ;; Extra risk ΔR induced by off-spine expert omission
  transparent: #t
  final: #t
  id: tao3k/kontinuum#shannon-probe-envelope)

(def (ecc-tier-valid? tier) => :boolean
  (or (eq? tier +ecc-tier-zero-fwht-tlb+)
      (eq? tier +ecc-tier-one-oopp-nodecode+)
      (eq? tier +ecc-tier-two-mimo-dark-slot+)
      (eq? tier +ecc-tier-three-hole-dag-collapse+)
      (eq? tier +ecc-tier-four-plas-wavefront+)))

(def (ecc-tier->wire-string tier) => :string
  (cond
    ((eq? tier +ecc-tier-zero-fwht-tlb+)          "tier0-fwht-tlb")
    ((eq? tier +ecc-tier-one-oopp-nodecode+)       "tier1-oopp-nodecode")
    ((eq? tier +ecc-tier-two-mimo-dark-slot+)      "tier2-mimo-dark-slot")
    ((eq? tier +ecc-tier-three-hole-dag-collapse+) "tier3-hole-dag-collapse")
    (else                                          "tier4-plas-wavefront")))

;; Exact Shannon posterior risk R^LCB = ceil(-ln(p) * 1000) in milli-nats from
;; probability in basis points `prob-bp in [0..10000]`. Fail-closed to 10000 mnats at 0.
(def (ecc-prob-bp->risk-lcb-mnats (prob-bp : :fixnum)) => :fixnum
  (cond
    ((fx>= prob-bp 10000) 0)
    ((fx<= prob-bp 0)     10000)
    (else
     (let ((p (/ (exact->inexact prob-bp) 10000.0)))
       (fxmax 0 (inexact->exact (ceiling (* (- (log p)) 1000.0))))))))

;; Law 1a (DPI Sufficiency Stopping Rule):
;; Immediate collapse is admissible IFF posterior risk is inside the 4-D risk envelope
;; (`R^LCB <= max-risk-mnats <= 105`) AND `open-defeaters == 0`.
(def (ecc-dpi-sufficiency-satisfied? (risk-lcb-mnats : :fixnum)
                                     (open-defeaters : :fixnum)
                                     (max-risk-mnats : :fixnum := +max-risk-lcb-milli-nats+)) => :boolean
  (and (fx>= risk-lcb-mnats 0)
       (fx>= max-risk-mnats 0)
       (fx<= max-risk-mnats +max-risk-lcb-milli-nats+)
       (fx<= risk-lcb-mnats max-risk-mnats)
       (fx= open-defeaters 0)))

;; Law 1b (Fano Computational-Deficit Escape Rule):
;; Whenever `R^LCB > max-risk-mnats` OR `open-defeaters > 0`, hard-truncation No-Decode
;; violates Fano's inequality; the engine MUST escape to M-Cone / Tier 3-4 decode.
(def (ecc-fano-deficit-escape-required? (risk-lcb-mnats : :fixnum)
                                        (open-defeaters : :fixnum)
                                        (max-risk-mnats : :fixnum := +max-risk-lcb-milli-nats+)) => :boolean
  (not (ecc-dpi-sufficiency-satisfied? risk-lcb-mnats open-defeaters max-risk-mnats)))

;; Certified epistemic information efficiency: `milli-nats per milli-Joule`
;; (`1 mJ = 1000 uJ` -> `(gain_mnats * 1000) / energy_uj`). Fail-closed to 0 on non-positive inputs.
(def (shannon-probe-net-density (p : shannon-probe-envelope)) => :fixnum
  (let ((gain (shannon-probe-envelope-expected-info-gain-mnats p))
        (e-uj (shannon-probe-envelope-marginal-energy-uj p)))
    (if (or (fx<= gain 0) (fx<= e-uj 0))
      0
      (fxquotient (fx* gain 1000) e-uj))))

;; 4-D Shannon Rate-Distortion Spine Envelope Gate:
;; On-spine execution is legal IFF partition-function drift `|Δ ln Z| <= 20 milli-nats`
;; AND spine risk inflation is strictly smaller than certified information gain.
(def (shannon-moe-distortion-admissible? (p : shannon-probe-envelope)) => :boolean
  (let ((drift (shannon-probe-envelope-spine-log-z-drift-mnats p))
        (infl  (shannon-probe-envelope-spine-risk-inflation-mnats p))
        (gain  (shannon-probe-envelope-expected-info-gain-mnats p)))
    (and (fx>= drift 0)
         (fx<= drift +max-partition-log-z-drift-milli+)
         (fx>= infl 0)
         (fx> gain 0)
         (fx< infl gain))))

;; Pure scalar predicate for single dark-slot water-filling probe admission (`ECC-4`).
;; Enforces:
;;   1. Not already DPI-done (`risk > 105` or `open-defeaters > 0`),
;;   2. Anti-Hacking Zero-Gain Gating (`net-density >= 150 milli-nats/mJ`, `power < power-cap`),
;;   3. 4-D Rate-Distortion Spine Envelope (`|Δ ln Z| <= 20`, `spine-infl < gain`),
;;   4. Hardware dark-slot & 120Hz VSync envelope (`1 <= B_pri`, `B_pri + B_dark <= 8`, `slice_us <= 1500`).
(def (ecc-mimo-waterfill-probe-admissible? (b-primary : :fixnum)
                                           (b-dark : :fixnum)
                                           (risk-lcb-mnats : :fixnum)
                                           (open-defeaters : :fixnum)
                                           (info-gain-mnats : :fixnum)
                                           (energy-uj : :fixnum)
                                           (spine-log-z-drift-mnats : :fixnum)
                                           (spine-risk-infl-mnats : :fixnum)
                                           (active-power-mw : :fixnum)
                                           (power-cap-mw : :fixnum)
                                           (slice-us : :fixnum)) => :boolean
  (let ((density (if (or (fx<= info-gain-mnats 0) (fx<= energy-uj 0))
                   0
                   (fxquotient (fx* info-gain-mnats 1000) energy-uj))))
    (and (ecc-fano-deficit-escape-required? risk-lcb-mnats open-defeaters)
         (fx>= b-primary 1)
         (fx>= b-dark 1)
         (fx<= (fx+ b-primary b-dark) +ecc-max-mimo-tile-rows+)
         (fx>= density +min-epistemic-milli-nats-per-mj+)
         (fx>= active-power-mw 0)
         (fx< active-power-mw power-cap-mw)
         (fx>= spine-log-z-drift-mnats 0)
         (fx<= spine-log-z-drift-mnats +max-partition-log-z-drift-milli+)
         (fx>= spine-risk-infl-mnats 0)
         (fx< spine-risk-infl-mnats info-gain-mnats)
         (fx> slice-us 0)
         (fx<= slice-us +ecc-max-vsync-slice-us+))))

;; Lagrangian Epistemic Water-Filling Solver for `+oopp-hybrid-wave`:
;; Ranks candidate probes strictly by `ΔI_~^LCB / ΔE` (`milli-nats / mJ`),
;; collapses DPI-sufficient probes immediately (`K = 0`), silences low-gain
;; probes (`+0.0f` dark slots rather than slot-stuffing), parks Rate-Distortion
;; spine violators (`SRFI-226`), and admits only net-positive probes within VSync.
(def (solve-shannon-waterfill-hybrid-wave
       (b-decode : :fixnum)
       (active-layer : :fixnum)
       (decode-est-us : :flonum)
       (active-power-mw : :fixnum)
       (power-cap-mw : :fixnum)
       (probes : :list)
       fixed-overhead-us: (fixed-us : :flonum := 60.0)
       vsync-cap-us: (cap-us : :flonum := 1500.0))
  (let* ((eff-cap (min (exact->inexact +ecc-max-vsync-slice-us+) cap-us))
         (ranked  (%sort-probes-desc probes)))
    (let lp ((rem ranked)
             (admitted '())
             (dpi-collapsed '())
             (parked-distortion '())
             (gated-silent '())
             (cur-us (+ fixed-us decode-est-us))
             (slots-left (if (and (fx>= b-decode 1) (fx< b-decode +ecc-max-mimo-tile-rows+))
                           (fx- +ecc-max-mimo-tile-rows+ b-decode)
                           0)))
      (if (null? rem)
        `((admitted-waterfill . ,(reverse admitted))
          (dpi-collapsed-now  . ,(reverse dpi-collapsed))
          (parked-rd-envelope . ,(reverse parked-distortion))
          (silent-zero-gated  . ,(reverse gated-silent))
          (silent-dark-slots  . ,slots-left)
          (predicted-slice-us . ,cur-us))
        (let ((p (car rem)))
          (cond
            ;; Law 1 (DPI Sufficiency): Already inside R^LCB <= 105 with 0 defeaters -> STOP!
            ((ecc-dpi-sufficiency-satisfied?
               (shannon-probe-envelope-posterior-risk-lcb-mnats p)
               (shannon-probe-envelope-open-defeaters p))
             (lp (cdr rem) admitted (cons p dpi-collapsed) parked-distortion gated-silent cur-us slots-left))
            ;; Anti-Hacking Energy Law: Reject low/zero-gain slot stuffing even with free slots!
            ((or (fx< (shannon-probe-net-density p) +min-epistemic-milli-nats-per-mj+)
                 (fx>= active-power-mw power-cap-mw))
             (lp (cdr rem) admitted dpi-collapsed parked-distortion (cons p gated-silent) cur-us slots-left))
            ;; Law 2 (4-D Rate-Distortion Spine Envelope): Park rather than corrupting |Δ ln Z|!
            ((not (shannon-moe-distortion-admissible? p))
             (lp (cdr rem) admitted dpi-collapsed (cons p parked-distortion) gated-silent cur-us slots-left))
            ;; Water-fill highest `ΔI_~^LCB / ΔE` probes within layer, slot & VSync bounds
            (else
             (let* ((mlat (shannon-probe-envelope-marginal-latency-us p))
                    (nxt-us (+ cur-us mlat)))
               (if (and (fx= (shannon-probe-envelope-current-layer p) active-layer)
                        (fx> slots-left 0)
                        (>= mlat 0.0)
                        (<= nxt-us eff-cap))
                 (lp (cdr rem) (cons p admitted) dpi-collapsed parked-distortion gated-silent
                     nxt-us (fx- slots-left 1))
                 (lp (cdr rem) admitted dpi-collapsed parked-distortion (cons p gated-silent)
                     cur-us slots-left))))))))))

;; ECC-2a: Fail-closed Tier 0 FWHT L0 Epistemic TLB read admission (`l* = 0` DPI stop).
(def (ecc-fwht-tlb-l0-admissible? (spec-complete? : :boolean)
                                  (temp-milli : :fixnum)
                                  (n-choices : :fixnum)
                                  (has-stop-or-ban? : :boolean)
                                  (opt-out? : :boolean)
                                  (req-world-epoch : :fixnum)
                                  (entry-world-epoch : :fixnum)
                                  (req-slot : :fixnum)
                                  (entry-slot : :fixnum)
                                  (thinking-match? : :boolean)
                                  (entry-cone-mask : :fixnum)
                                  (revoked-cone-mask : :fixnum)
                                  (graduated? : :boolean)
                                  (has-defeaters? : :boolean)
                                  (answer-len : :fixnum)) => :boolean
  (and spec-complete?
       (fx= temp-milli 0)
       (fx= n-choices 1)
       (not has-stop-or-ban?)
       (not opt-out?)
       (fx> req-world-epoch 0)
       (fx= req-world-epoch entry-world-epoch)
       (fx> req-slot 0)
       (fx= req-slot entry-slot)
       thinking-match?
       (fx= (fxand entry-cone-mask revoked-cone-mask) 0)
       graduated?
       (not has-defeaters?)
       (fx> answer-len 0)))

;; ECC-2b: Zero-gradient background crystallization admission (post-GPU turn).
(def (ecc-fwht-tlb-crystallize-admissible? (spec-complete? : :boolean)
                                           (temp-milli : :fixnum)
                                           (n-choices : :fixnum)
                                           (has-stop-or-ban? : :boolean)
                                           (opt-out? : :boolean)
                                           (nan-count : :fixnum)
                                           (finish-stop? : :boolean)
                                           (has-defeaters? : :boolean)
                                           (answer-len : :fixnum)) => :boolean
  (and spec-complete?
       (fx= temp-milli 0)
       (fx= n-choices 1)
       (not has-stop-or-ban?)
       (not opt-out?)
       (fx= nan-count 0)
       finish-stop?
       (not has-defeaters?)
       (fx> answer-len 0)
       (fx<= answer-len +ecc-max-l0-seal-bytes+)))

;; ECC-2c: Proposer != Endorser zero-gradient graduation gate.
(def (ecc-fwht-tlb-graduation-admissible? (obs-count : :fixnum)
                                          (proposer-id : :fixnum)
                                          (endorser-id : :fixnum)
                                          (digest-parity? : :boolean)
                                          (nan-count : :fixnum)) => :boolean
  (and (fx>= obs-count +ecc-min-probation-hits+)
       (fx> proposer-id 0)
       (fx> endorser-id 0)
       (not (fx= proposer-id endorser-id))
       digest-parity?
       (fx= nan-count 0)))

;; ECC-3a: Tier 1 frozen-weight K=0 closed-set No-Decode admission.
(def (ecc-closed-set-nodecode-admissible? (n-options : :fixnum)
                                          (temp-milli : :fixnum)
                                          (all-nonempty? : :boolean)
                                          (all-distinct-first-toks? : :boolean)
                                          (vocab-size : :fixnum)) => :boolean
  (and (fx>= n-options 2)
       (fx<= n-options +ecc-max-closed-options+)
       (fx= temp-milli 0)
       all-nonempty?
       all-distinct-first-toks?
       (fx> vocab-size 0)))

;; ECC-3b: Certified closed-set DPI Sufficiency gate (`R^LCB <= max-risk-mnats <= 105`,
;; `open-defeaters == 0`, in-bounds winner, and top1-top2 margin >= min-margin-bp).
;; Fails closed (`#f` -> Fano Escape!) whenever residual risk exceeds the 4-D risk envelope.
(def (ecc-closed-set-dpi-certified? (winner-idx : :fixnum)
                                    (n-options : :fixnum)
                                    (winner-prob-bp : :fixnum)
                                    (runner-up-prob-bp : :fixnum)
                                    (risk-lcb-mnats : :fixnum)
                                    (open-defeaters : :fixnum)
                                    (max-risk-mnats : :fixnum := +max-risk-lcb-milli-nats+)
                                    (min-margin-bp : :fixnum := +ecc-default-min-margin-bp+)) => :boolean
  (and (fx>= n-options 2)
       (fx<= n-options +ecc-max-closed-options+)
       (fx>= winner-idx 0)
       (fx< winner-idx n-options)
       (fx>= winner-prob-bp 0)
       (fx<= winner-prob-bp 10000)
       (fx>= runner-up-prob-bp 0)
       (fx<= runner-up-prob-bp winner-prob-bp)
       (fx>= min-margin-bp 0)
       (fx<= min-margin-bp 10000)
       (fx>= (fx- winner-prob-bp runner-up-prob-bp) min-margin-bp)
       (ecc-dpi-sufficiency-satisfied? risk-lcb-mnats open-defeaters max-risk-mnats)))

;; ECC-5a: Tier 3 `M-Cone Hole-DAG` x `SRFI-226 Think-Trap` segment partition law.
(def (ecc-hole-dag-partition-valid? (n-segments : :fixnum)
                                    (n-skeleton : :fixnum)
                                    (n-closed-holes : :fixnum)
                                    (n-open-holes : :fixnum)
                                    (n-trap-holes : :fixnum)) => :boolean
  (let ((n-holes (fx+ n-closed-holes (fx+ n-open-holes n-trap-holes))))
    (and (fx>= n-skeleton 0)
         (fx>= n-closed-holes 0)
         (fx>= n-open-holes 0)
         (fx>= n-trap-holes 0)
         (fx= n-segments (fx+ n-skeleton n-holes))
         (fx> n-segments 0)
         (fx<= n-holes +ecc-max-hole-dag-holes+))))

;; ECC-5b: Hole-DAG decode wave conservation & monotonic reduction check.
(def (ecc-hole-dag-wave-savings-valid? (skeleton-waves : :fixnum)
                                       (closed-decode-waves : :fixnum)
                                       (open-decode-waves : :fixnum)
                                       (trap-decode-waves : :fixnum)
                                       (monolithic-baseline-waves : :fixnum)) => :boolean
  (let ((actual-decode (fx+ open-decode-waves trap-decode-waves)))
    (and (fx= skeleton-waves 0)
         (fx= closed-decode-waves 0)
         (fx>= open-decode-waves 0)
         (fx>= trap-decode-waves 0)
         (fx>= monolithic-baseline-waves actual-decode))))

;; ECC-6: Stride-16 shortlist buffer sizing for exact per-option `mg_lmhead_shortlist`
;; frozen-weight logit extraction (`blk_val[j]` holds exact logit of option `j`).
(def (ecc-shortlist-stride-padded-len (n-options : :fixnum) (vocab-size : :fixnum)) => :fixnum
  (if (and (fx>= n-options 2)
           (fx<= n-options +ecc-max-closed-options+)
           (fx<= (fx* n-options 16) vocab-size))
    (fx* n-options 16)
    0))

;; ECC-1: Total deterministic 5-Tier Shannon Epistemic Entropy Collapse Continuum Router.
(def (ecc-collapse-tier-select (spec-complete? : :boolean)
                               (temp-milli : :fixnum)
                               (l0-admitted? : :boolean)
                               (has-hole-template? : :boolean)
                               (has-thought-graph? : :boolean)
                               (closed-options-count : :fixnum)
                               (mimo-waterfill-admitted? : :boolean)
                               (has-defeaters? : :boolean)) => :symbol
  (cond
    ;; Tier 0: Zero-forward-pass FWHT L0 Epistemic TLB (`l* = 0` DPI stop)
    ((and l0-admitted? spec-complete? (fx= temp-milli 0) (not has-defeaters?))
     +ecc-tier-zero-fwht-tlb+)
    ;; Tier 3: Hole-DAG (CPU skeleton + DPI closed holes + Fano open/trap holes) or ThoughtGraphAST
    ((and (fx= temp-milli 0) (or has-hole-template? has-thought-graph?))
     +ecc-tier-three-hole-dag-collapse+)
    ;; Tier 2: Lagrangian Shannon Water-Filling Dark-Slot No-Decode (anti-hacking gated)
    ((and (fx= temp-milli 0)
          (fx>= closed-options-count 2)
          (fx<= closed-options-count +ecc-max-closed-options+)
          mimo-waterfill-admitted?)
     +ecc-tier-two-mimo-dark-slot+)
    ;; Tier 1: Frozen-Weight OOPP + `mg_lmhead_shortlist` K=0 DPI/Fano No-Decode
    ((and (fx= temp-milli 0)
          (fx>= closed-options-count 2)
          (fx<= closed-options-count +ecc-max-closed-options+))
     +ecc-tier-one-oopp-nodecode+)
    ;; Tier 4: Fail-closed total fallback to PLAS Quotient Wavefront / M-Cone W=8 / tree-spec
    (else
     +ecc-tier-four-plas-wavefront+)))

;; ECC-7: Conservation invariant for 5-tier continuum & anti-hacking J/VCA telemetry.
(def (ecc-telemetry-conservation-valid? (t0 : :fixnum) (t1 : :fixnum) (t2 : :fixnum)
                                        (t3 : :fixnum) (t4 : :fixnum) (tot : :fixnum)
                                        (l0-stale-bleed : :fixnum)
                                        (proposer-self-grads : :fixnum)
                                        (zero-gain-admits : :fixnum := 0)) => :boolean
  (and (fx>= t0 0) (fx>= t1 0) (fx>= t2 0) (fx>= t3 0) (fx>= t4 0)
       (fx= tot (fx+ t0 (fx+ t1 (fx+ t2 (fx+ t3 t4)))))
       (fx= l0-stale-bleed 0)
       (fx= proposer-self-grads 0)
       (fx= zero-gain-admits 0)))
