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
  +ect-min-explicit-think-budget+
  +ect-max-explicit-think-budget+
  ect-encode-effort-wire
  ect-decode-effort-wire
  ect-answer-headroom-reserve
  ect-clamp-think-budgets-for-max-tokens
  ect-think-grammar-two-phase-admissible?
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
(def +ect-min-explicit-think-budget+ 16)
(def +ect-max-explicit-think-budget+ 16384)

;; Disjoint wire encoding (`DelimitedThinkToGrammarHandoffSafety.lean` TG-4):
;; `0..3` encode symbolic reasoning effort; `16..16384` encode explicit `max_thinking_tokens`.
(def (ect-encode-effort-wire (symbolic-effort : :fixnum) (explicit-budget : :fixnum)) => :fixnum
  (if (fx>= explicit-budget +ect-min-explicit-think-budget+)
    (fxmin explicit-budget +ect-max-explicit-think-budget+)
    (fxmax 0 (fxmin 3 symbolic-effort))))

(def (ect-decode-effort-wire (effort-wire : :fixnum))
  (if (fx>= effort-wire +ect-min-explicit-think-budget+)
    (values 0 (fxmin effort-wire +ect-max-explicit-think-budget+))
    (values (fxmax 0 effort-wire) 0)))

;; Reserved answer headroom (`DelimitedThinkToGrammarHandoffSafety.lean` TG-1):
;; guarantees every bounded-thinking turn retains dedicated answer / Phase-2 grammar tokens.
(def (ect-answer-headroom-reserve (max-tokens : :fixnum)) => :fixnum
  (if (fx>= max-tokens 24)
    (fxmin (fxmax 16 (fxquotient max-tokens 3)) 64)
    (fxmax 1 (fxquotient max-tokens 2))))

;; Clamp `(min-floor, soft-budget, hard-budget)` against `max-tokens - reserve - close-len`.
(def (ect-clamp-think-budgets-for-max-tokens
       (raw-floor : :fixnum)
       (raw-soft : :fixnum)
       (raw-hard : :fixnum)
       (max-tokens : :fixnum)
       (close-len : :fixnum))
  (if (or (fx<= max-tokens 0) (fx<= close-len 0))
    (values raw-floor raw-soft raw-hard)
    (let* ((reserve (ect-answer-headroom-reserve max-tokens))
           (need    (fx+ reserve close-len))
           (avail   (fx- max-tokens need))
           (eff-hard
             (cond
               ((fx<= max-tokens need) 1)
               ((fx= raw-hard 0) (fxmax 1 avail))
               (else (fxmax 1 (fxmin raw-hard avail)))))
           (eff-soft (if (fx= raw-soft 0) eff-hard (fxmin raw-soft eff-hard)))
           (eff-floor (fxmin raw-floor eff-soft)))
      (values eff-floor eff-soft eff-hard))))

;; Pure two-phase `Think -> </think> -> R1 Grammar` dispatch gate (`TG-2`).
(def (ect-think-grammar-two-phase-admissible?
       (think-val : :boolean)
       (use-ecc? : :boolean)
       (structured-grammar? : :boolean)
       (has-close-toks? : :boolean)) => :boolean
  (and think-val use-ecc? structured-grammar? has-close-toks?))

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
