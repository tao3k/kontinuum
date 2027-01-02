;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Dual-Timescale Micro Latent-Loop Laws (`Runtime.Edvm`):
;;; coordinate-locked `gdnRoMode` loop & exact-once crystallization, division-free
;;; scale-invariant Bellman gate, spine-preserving MoE sub-depth `0-ULP` firewall,
;;; zero-oscillation hysteresis band (`3/2` vs `3/4`), and bitemporal `L0` crystal
;;; hit admissibility.
;;;
;;; Bound 1-to-1 with `UnifiedLoopGraphEpistemicEvolutionLaw.Core`
;;; (`DomainEquivalenceOracle` laws 172, 173, 174, 177, 179).
;;; Layer 7 pure Gerbil Scheme: ZERO upward imports, ZERO C/FFI, ZERO OS mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def force-object)
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin.)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy
                 ThermodynamicContinuumMixin.))

(export
  UnifiedLatentLoopLawProto.
  +depth-hysteresis-contract+
  +depth-hysteresis-hold+
  +depth-hysteresis-escalate+
  (struct-out latent-coord-state)
  latent-coords-locked?
  latent-micro-step-coords
  latent-micro-loop-coords
  crystallize-coords
  bellman-continue-predicate?
  latent-loop-verdict->code
  decide-latent-loop-verdict
  spine-preserving-moe-layers
  depth-hysteresis-regime
  l0-crystal-hit-admissible?)

(def +depth-hysteresis-contract+ 0)
(def +depth-hysteresis-hold+     1)
(def +depth-hysteresis-escalate+ 2)

;; ── 1. Coordinate-Locked `gdnRoMode` Micro-Loop & Exact-Once Crystallization ─

(defstruct latent-coord-state
  ((kv-pos    : :integer)
   (gdn-steps : :integer)
   (rope-pos  : :integer))
  transparent: #t
  final: #t)

(def (latent-coords-locked? (c : latent-coord-state)) => :boolean
  (and (= c.kv-pos c.gdn-steps) (= c.gdn-steps c.rope-pos)))

(def (latent-micro-step-coords (gdn-ro-mode? : :boolean)
                               (c : latent-coord-state)) => latent-coord-state
  (if gdn-ro-mode?
    c
    (make-latent-coord-state (+ c.kv-pos 1) (+ c.gdn-steps 1) (+ c.rope-pos 1))))

(def (latent-micro-loop-coords (gdn-ro-mode? : :boolean)
                               (steps : :integer)
                               (c : latent-coord-state)) => latent-coord-state
  (let lp ((k steps) (cur c))
    (if (<= k 0)
      cur
      (lp (- k 1) (latent-micro-step-coords gdn-ro-mode? cur)))))

(def (crystallize-coords (c : latent-coord-state)) => latent-coord-state
  (make-latent-coord-state (+ c.kv-pos 1) (+ c.gdn-steps 1) (+ c.rope-pos 1)))

;; ── 2. Division-Free Scale-Invariant Bellman Gate (Law 173) ──────────────────

(def (bellman-continue-predicate? (step-cost : :integer)
                                  (total-cost : :integer)
                                  (cur-acc : :integer)
                                  (marg-gain : :integer)
                                  (blk-width : :integer)) => :boolean
  (and (> cur-acc 0)
       (> marg-gain 0)
       (<= (+ cur-acc marg-gain) blk-width)
       (< (* step-cost cur-acc) (* marg-gain total-cost))))

;; ── 3. Unified Latent-Loop Verdict (Law 172) ─────────────────────────────────

(def (latent-loop-verdict->code (verdict : :symbol)) => :fixnum
  (match verdict
    ('continue-latent         0)
    ('crystallize-and-emit    1)
    ('bifurcate-context-trunk 2)
    ('exact-lossless-fallback 3)
    (else (error "unknown latent loop verdict" verdict))))

(def (decide-latent-loop-verdict (cert-rank : :integer)
                                 (trained-adapter? : :boolean)
                                 (sphere-within-envelope? : :boolean)
                                 (step-idx : :integer)
                                 (max-steps : :integer)
                                 (live-h-mbits : :integer)
                                 (calm-floor-mbits : :integer)
                                 (cycle-detected? : :boolean)
                                 (step-cost : :integer)
                                 (total-cost : :integer)
                                 (cur-acc : :integer)
                                 (marg-gain : :integer)
                                 (blk-width : :integer)) => :symbol
  (cond
    ((>= cert-rank 2) 'exact-lossless-fallback)
    ((and (not trained-adapter?) (not sphere-within-envelope?)) 'exact-lossless-fallback)
    ((<= live-h-mbits calm-floor-mbits) 'crystallize-and-emit)
    ((or cycle-detected? (>= (+ step-idx 1) max-steps)) 'bifurcate-context-trunk)
    ((bellman-continue-predicate? step-cost total-cost cur-acc marg-gain blk-width)
     'continue-latent)
    (else 'crystallize-and-emit)))

;; ── 4. Spine-Preserving MoE Sub-Depth Firewall (Law 174) ─────────────────────

(def (spine-preserving-moe-layers (cert-rank : :integer)
                                  (total-layers : :integer)
                                  (exit-layer : :integer)
                                  (live-h-mbits : :integer)
                                  (max-calm-mbits : :integer)
                                  (margin-milli : :integer)
                                  (min-margin-milli : :integer)) => :integer
  (cond
    ((>= cert-rank 2) total-layers)
    ((and (<= live-h-mbits max-calm-mbits)
          (>= margin-milli min-margin-milli)
          (> exit-layer 0)
          (< exit-layer total-layers))
     exit-layer)
    (else total-layers)))

;; ── 5. Zero-Oscillation Depth-Regime Hysteresis Band (Law 177) ───────────────

;; Promote (`2`) when `2 * H >= 3 * F`; contract (`0`) when `4 * H <= 3 * F`;
;; deadband hold (`1`) otherwise (and fail-closed to `1` when `calm-floor = 0`).
(def (depth-hysteresis-regime (live-entropy : :integer)
                              (calm-floor : :integer)) => :fixnum
  (cond
    ((= calm-floor 0) +depth-hysteresis-hold+)
    ((>= (* live-entropy 2) (* calm-floor 3)) +depth-hysteresis-escalate+)
    ((<= (* live-entropy 4) (* calm-floor 3)) +depth-hysteresis-contract+)
    (else +depth-hysteresis-hold+)))

;; ── 6. Bitemporal `L0` Morphism Crystal Hit Admissibility (Law 179) ──────────

(def (l0-crystal-hit-admissible? (crystallized? : :boolean)
                                 (tainted? : :boolean)
                                 (crystal-dred-epoch : :integer)
                                 (live-dred-epoch : :integer)
                                 (crystal-plast-epoch : :integer)
                                 (live-plast-epoch : :integer)
                                 (cert-rank : :integer)) => :boolean
  (and crystallized?
       (not tainted?)
       (= crystal-dred-epoch live-dred-epoch)
       (= crystal-plast-epoch live-plast-epoch)
       (< cert-rank 2)))

;; ── 7. Open `:clan/poo` CLOS-MOP Prototype ───────────────────────────────────

(.def (UnifiedLatentLoopLawProto. self
        [ShannonSourceChannelContractMixin.
         ThermodynamicContinuumMixin.])
  feature-name:              'edvm-unified-latent-loop-laws
  implementation-name:       'gdn-ro-bellman-hysteresis-subdepth-crystal-laws
  zero-ulp-exact?:           #t
  hysteresis-promote-num:    3
  hysteresis-promote-den:    2
  hysteresis-demote-num:     3
  hysteresis-demote-den:     4
  decide-loop-verdict:       decide-latent-loop-verdict
  bellman-continue?:         bellman-continue-predicate?
  spine-moe-layers:          spine-preserving-moe-layers
  hysteresis-regime:         depth-hysteresis-regime
  l0-crystal-admissible?:    l0-crystal-hit-admissible?)

(force-object UnifiedLatentLoopLawProto.)
