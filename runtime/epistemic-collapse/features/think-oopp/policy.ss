;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-collapse/features/think-oopp/policy
;;;
;;; Epistemic Collapse Feature (`features/think-oopp`): Pure Parameterized Policy
;;; Algebra for Phase-Stratified Certificates (`<think>` -> Answer Snap-Back),
;;; Non-Slab Query-Prefill OOPP Admission, Hybrid `GDN + MoE` Ticket Bounds,
;;; Convergence Think->Answer Collapse, Delta Drafter Seeding, and Boilerplate
;;; `:PROPERTIES:` Detail Overlay Suppression.
;;;
;;; All tunable knobs come strictly from L1 Dynamic Config (`profiles/inference/`).
;;; Strictly pure Gerbil Scheme + POO: ZERO C/FFI, ZERO raw mutexes, ZERO hardcodes.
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
  ect-phase-effective-cert-rank
  ect-query-prefill-oopp-admissible?
  ect-oopp-gdn-moe-peak-tickets
  ect-think-collapse-action
  ect-drafter-delta-seed-admissible?
  ect-detail-overlay-suppressible?
  EpistemicThinkOoppPolicy.)

(declare (block) (standard-bindings) (extended-bindings))

(def +ect-cert-rank-bounded-kl+     0)
(def +ect-cert-rank-argmax+         1)
(def +ect-cert-rank-zero-ulp+       2)
(def +ect-think-action-continue+    0)
(def +ect-think-action-force-close+ 1)
(def +ect-think-action-answer+      2)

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

(.def EpistemicThinkOoppPolicy.
  feature-name:              'epistemic-think-oopp-policy
  implementation-name:       'parameterized-think-phase-cert-oopp-and-drafter-policy
  phase-effective-cert-rank: ect-phase-effective-cert-rank
  query-prefill-oopp?:       ect-query-prefill-oopp-admissible?
  oopp-gdn-moe-tickets:      ect-oopp-gdn-moe-peak-tickets
  think-collapse-action:     ect-think-collapse-action
  drafter-delta-seed?:       ect-drafter-delta-seed-admissible?
  detail-overlay-suppress?:  ect-detail-overlay-suppressible?)
