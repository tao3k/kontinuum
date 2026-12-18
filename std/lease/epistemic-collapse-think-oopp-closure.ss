;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/epistemic-collapse-think-oopp-closure
;;;
;;; Pure Workload-Agnostic Tier-1 `Std.Lease` Algebraic Laws for Epistemic
;;; Collapse Phase Certificates, Live-Hot-Gated Short-FPV Single-CB Admission,
;;; Non-Slab Query-Prefill OOPP Admission, Convergence Think->Answer Collapse,
;;; Delta Drafter Seeding, Boilerplate Overlay Suppression, and Headroom-Safe
;;; Pre-Mount Caps.
;;;
;;; Architectural Separation:
;;;   - ZERO hardcoded policy thresholds inside algebraic bodies (every knob is
;;;     explicitly supplied from L1 Dynamic Config / POO prototypes in
;;;     `profiles/inference/epistemic-collapse-think-oopp.ss`).
;;;   - ZERO workload/chat naming coupling, ZERO runtime/models/reasoning/FFI/I/O
;;;     imports (`STD_IMPORTS_HIGHER = 0`).
;;;
;;; Formally verified in:
;;;   - `dev/proofs/lean/InferenceContextSystem/EpistemicCollapseThinkOoppSafety.lean`
;;;   - `dev/proofs/lean/QuintProjection/IcsEpistemicCollapseThinkOoppSpec.lean`

(import (only-in :clan/poo/object .def))

(export
  +ect-cert-rank-bounded-kl+
  +ect-cert-rank-argmax+
  +ect-cert-rank-zero-ulp+
  +ect-think-action-continue+
  +ect-think-action-force-close+
  +ect-think-action-answer+
  ect-spec-bounds-valid?
  ect-phase-effective-cert-rank
  ect-short-fpv-single-cb-admissible?
  ect-query-prefill-oopp-admissible?
  ect-oopp-gdn-moe-peak-tickets
  ect-think-collapse-action
  ect-drafter-delta-seed-admissible?
  ect-detail-overlay-suppressible?
  ect-headroom-safe-premount-fill-cap
  EpistemicCollapseThinkOoppAlgebra.)

(declare (block) (standard-bindings) (extended-bindings))

;; Pure algebraic rank & FSM discriminants (not tunable policy thresholds).
(def +ect-cert-rank-bounded-kl+     0)
(def +ect-cert-rank-argmax+         1)
(def +ect-cert-rank-zero-ulp+       2)
(def +ect-think-action-continue+    0)
(def +ect-think-action-force-close+ 1)
(def +ect-think-action-answer+      2)

;; Contract validator mirroring Lean `ectPolicyConfigValid`.
(def (ect-spec-bounds-valid?
       (bkl-min-cap-pct : :fixnum)
       (exact-min-cap-pct : :fixnum)
       (fpv-min-batch : :fixnum)
       (fpv-max-batch : :fixnum)
       (fpv-min-cap-pct : :fixnum)
       (fpv-min-live-hot-pct : :fixnum)
       (fpv-bkl-floor-q16 : :fixnum)
       (oopp-min-gqa-toks : :fixnum)
       (oopp-min-rec-toks : :fixnum)
       (think-min-floor : :fixnum)
       (think-min-post-ground : :fixnum)
       (think-max-budget : :fixnum)
       (premount-floor-mib : :fixnum)
       (premount-slack-div : :fixnum)
       (premount-tight-max-cap : :fixnum)) => :boolean
  (and (fx>= bkl-min-cap-pct 25) (fx<= bkl-min-cap-pct exact-min-cap-pct)
       (fx<= exact-min-cap-pct 100)
       (fx>= fpv-min-batch 2) (fx<= fpv-min-batch fpv-max-batch)
       (fx<= fpv-max-batch 16)
       (fx>= fpv-min-cap-pct 20) (fx<= fpv-min-cap-pct 100)
       (fx>= fpv-min-live-hot-pct 20) (fx<= fpv-min-live-hot-pct 100)
       (fx>= fpv-bkl-floor-q16 32768) (fx< fpv-bkl-floor-q16 52429)
       (fx>= oopp-min-gqa-toks 32) (fx<= oopp-min-gqa-toks oopp-min-rec-toks)
       (fx>= think-min-floor 4) (fx<= think-min-floor think-max-budget)
       (fx>= think-min-post-ground 1)
       (fx>= premount-floor-mib 1024)
       (fx>= premount-slack-div 2) (fx<= premount-slack-div 16)
       (fx>= premount-tight-max-cap 1)))

;; Pure parameterized phase-stratified certificate law (Lean `ectPhaseEffectiveCertRank`).
(def (ect-phase-effective-cert-rank
       (caller-rank : :fixnum)
       (in-think-phase? : :boolean)
       (allow-think-bkl? : :boolean)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (bkl-min-cap-pct : :fixnum)
       (exact-min-cap-pct : :fixnum)) => :fixnum
  (cond
    ((fx>= caller-rank +ect-cert-rank-zero-ulp+) +ect-cert-rank-zero-ulp+)
    ((fx<= caller-rank +ect-cert-rank-bounded-kl+) +ect-cert-rank-bounded-kl+)
    ((and in-think-phase?
          allow-think-bkl?
          (fx> n-experts 0)
          (fx>= (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts bkl-min-cap-pct))
          (fx<  (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts exact-min-cap-pct)))
     +ect-cert-rank-bounded-kl+)
    (else +ect-cert-rank-argmax+)))

;; Pure parameterized live-hot-gated short-FPV Single-CB indirect admission
;; (Lean `ectShortFpvSingleCbAdmissible`).
(def (ect-short-fpv-single-cb-admissible?
       (batch : :fixnum)
       (fpl : :fixnum)
       (run-lmhead : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-floor-q16 : :fixnum)
       (live-hot : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (min-batch : :fixnum)
       (max-batch : :fixnum)
       (min-cap-pct : :fixnum)
       (min-live-hot-pct : :fixnum)) => :boolean
  (and (fx>= batch min-batch)
       (fx<= batch max-batch)
       (fx> run-lmhead 0)
       (fx> n-experts 0)
       (fx>= (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts min-cap-pct))
       (fx>= (fx* (fxmax 0 live-hot) 100) (fx* n-experts min-live-hot-pct))
       (or (fx<= fpl 0) (fx<= floor-q16 bkl-floor-q16))))

;; Pure parameterized non-slab query-prefill OOPP admission gate
;; (Lean `ectQueryPrefillOoppAdmissible`).
(def (ect-query-prefill-oopp-admissible?
       (cert-rank : :fixnum)
       (capturing-slab? : :boolean)
       (q-pf-len : :fixnum)
       (has-rec? : :boolean)
       (min-gqa-toks : :fixnum)
       (min-rec-toks : :fixnum)) => :boolean
  (if (or capturing-slab? (fx>= cert-rank +ect-cert-rank-zero-ulp+))
    #f
    (if has-rec? (fx>= q-pf-len min-rec-toks) (fx>= q-pf-len min-gqa-toks))))

;; Mirrors Lean `ectOoppGdnMoePeakTickets`.
(def (ect-oopp-gdn-moe-peak-tickets (has-hook? : :boolean) (has-router-op? : :boolean)) => :fixnum
  (if (and has-hook? has-router-op?) 3 1))

;; Pure parameterized think convergence collapse action (Lean `ectThinkCollapseAction`).
(def (ect-think-collapse-action
       (enable-think? : :boolean)
       (already-closed? : :boolean)
       (grounded-hit? : :boolean)
       (at-boundary? : :boolean)
       (think-toks : :fixnum)
       (post-ground-toks : :fixnum)
       (min-floor : :fixnum)
       (min-post-ground : :fixnum)
       (max-budget : :fixnum)
       (close-len : :fixnum)) => :fixnum
  (cond
    ((or (not enable-think?) already-closed?) +ect-think-action-answer+)
    ((fx<= close-len 0) +ect-think-action-continue+)
    ((and (fx> max-budget 0) (fx>= think-toks max-budget)) +ect-think-action-force-close+)
    ((and grounded-hit?
          (fx>= think-toks min-floor)
          (or at-boundary? (fx>= post-ground-toks min-post-ground)))
     +ect-think-action-force-close+)
    (else +ect-think-action-continue+)))

;; Mirrors Lean `ectDrafterDeltaSeedAdmissible`.
(def (ect-drafter-delta-seed-admissible?
       (same-cut? : :boolean)
       (drafter-seeded? : :boolean)
       (cut-len : :fixnum)
       (query-len : :fixnum)) => :boolean
  (and same-cut? drafter-seeded? (fx> cut-len 0) (fx> query-len 0)))

;; Mirrors Lean `ectDetailOverlaySuppressible`.
(def (ect-detail-overlay-suppressible?
       (subm : :fixnum)
       (query-hits-in-delta : :fixnum)
       (has-non-prop-content? : :boolean)) => :boolean
  (and (fx= subm 0) (fx= query-hits-in-delta 0) (not has-non-prop-content?)))

;; Pure parameterized UMA-headroom-aware pre-mount dynamic fill cap per layer
;; (Lean `ectHeadroomSafePremountFillCap`).
(def (ect-headroom-safe-premount-fill-cap
       (avail-mib : :fixnum)
       (floor-mib : :fixnum)
       (pressure-level : :fixnum)
       (swapout-rate : :fixnum)
       (n-layers : :fixnum)
       (slice-bytes : :integer)
       (default-cap : :fixnum)
       (slack-divisor : :fixnum)
       (tight-round-bytes : :integer)
       (tight-max-cap : :fixnum)) => :fixnum
  (if (or (fx> pressure-level 0)
          (fx> swapout-rate 0)
          (fx<= avail-mib floor-mib)
          (fx<= n-layers 0)
          (<= slice-bytes 0)
          (fx<= default-cap 0)
          (fx<= slack-divisor 0))
    0
    (let* ((slack-mib    (fx- avail-mib floor-mib))
           (budget-bytes (* (fxquotient slack-mib slack-divisor) 1048576))
           (round-bytes  (* n-layers slice-bytes))
           (max-rounds   (:- (quotient budget-bytes round-bytes) :fixnum))
           (tight-cap    (if (> round-bytes tight-round-bytes)
                           (fxmin default-cap tight-max-cap)
                           default-cap)))
      (fxmax 0 (fxmin tight-cap max-rounds)))))

(.def EpistemicCollapseThinkOoppAlgebra.
  feature-name:              'epistemic-collapse-think-oopp-algebra
  implementation-name:       'parameterized-phase-cert-think-collapse-oopp-and-headroom-laws
  spec-bounds-valid?:        ect-spec-bounds-valid?
  phase-effective-cert-rank: ect-phase-effective-cert-rank
  short-fpv-single-cb?:      ect-short-fpv-single-cb-admissible?
  query-prefill-oopp?:       ect-query-prefill-oopp-admissible?
  oopp-gdn-moe-tickets:      ect-oopp-gdn-moe-peak-tickets
  think-collapse-action:     ect-think-collapse-action
  drafter-delta-seed?:       ect-drafter-delta-seed-admissible?
  detail-overlay-suppress?:  ect-detail-overlay-suppressible?
  headroom-premount-cap:     ect-headroom-safe-premount-fill-cap)
