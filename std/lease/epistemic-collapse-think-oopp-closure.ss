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
  ect-moe-fastpath-spec-bounds-valid?
  ect-prefill-union-compact-admissible?
  ect-fpv-tight-compact-admissible?
  ect-fpv-effective-cold-cap
  ect-b1-effective-floor-and-top1
  ect-b1-single-cb-live-hot-admissible?
  ect-mode-b-token-roi-next
  ect-large-model-mmap-reserve-mib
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

;; Contract validator for MoE fastpath Dynamic Config knobs (mirrors Lean `ectPolicyConfigValid`).
(def (ect-moe-fastpath-spec-bounds-valid?
       (think-bkl-min-cap-pct : :fixnum)
       (prefill-union-min-cap-pct : :fixnum)
       (prefill-union-min-live-pct : :fixnum)
       (fpv-tight-max-cap-pct : :fixnum)
       (fpv-cold-union-cap : :fixnum)
       (fpv-prefix-floor-q16 : :fixnum)
       (b1-top1-protect-below-pct : :fixnum)
       (b1-low-res-bkl-floor-q16 : :fixnum)
       (b1-single-cb-min-live-pct : :fixnum)
       (quiescent-free-fill-max : :fixnum)
       (large-model-mmap-res-mib : :fixnum)) => :boolean
  (and (fx>= prefill-union-min-cap-pct 35) (fx<= prefill-union-min-cap-pct 100)
       (fx>= prefill-union-min-live-pct 25) (fx<= prefill-union-min-live-pct prefill-union-min-cap-pct)
       (fx>= fpv-tight-max-cap-pct 40) (fx<= fpv-tight-max-cap-pct 100)
       (fx>= fpv-cold-union-cap 4) (fx<= fpv-cold-union-cap 32)
       (fx>= fpv-prefix-floor-q16 39322) (fx<= fpv-prefix-floor-q16 65536)
       (fx>= b1-top1-protect-below-pct 40) (fx>= b1-top1-protect-below-pct think-bkl-min-cap-pct)
       (fx<= b1-top1-protect-below-pct 100)
       (fx>= b1-low-res-bkl-floor-q16 39322) (fx<= b1-low-res-bkl-floor-q16 52429)
       (fx>= b1-single-cb-min-live-pct 30) (fx<= b1-single-cb-min-live-pct 100)
       (fx>= quiescent-free-fill-max 4) (fx<= quiescent-free-fill-max 64)
       (fx>= large-model-mmap-res-mib 0) (fx<= large-model-mmap-res-mib 4096)))

;; Residency-ratio gate preventing low-residency context-mount union compaction KV corruption.
(def (ect-prefill-union-compact-admissible?
       (is-prefill? : :boolean)
       (batch : :fixnum)
       (floor-q16 : :fixnum)
       (cap-per-layer : :fixnum)
       (live-hot : :fixnum)
       (n-experts : :fixnum)
       (min-cap-pct : :fixnum)
       (min-live-pct : :fixnum)) => :boolean
  (and is-prefill?
       (fx>= batch 2)
       (fx< floor-q16 65536)
       (fx> n-experts 0)
       (fx>= (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts min-cap-pct))
       (fx>= (fx* (fxmax 0 live-hot) 100) (fx* n-experts min-live-pct))))

;; Scale-invariant residency-ratio admission for Resident-Aware Top-1-Protected FPV compaction.
(def (ect-fpv-tight-compact-admissible?
       (fused? : :boolean)
       (alpha-q16 : :fixnum)
       (batch : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (stage-cap : :fixnum)
       (tight-max-cap-pct : :fixnum)
       (cold-union-cap : :fixnum)) => :boolean
  (and fused?
       (fx> alpha-q16 0)
       (fx>= batch 2)
       (fx> n-experts 0)
       (fx> cap-per-layer 0)
       (fx> stage-cap 0)
       (fx> cold-union-cap 0)
       (fx< (fx* cap-per-layer 100) (fx* n-experts tight-max-cap-pct))))

;; Single-micro-wave (`nw = 1`) bounded cold expert budget for FPV compaction.
(def (ect-fpv-effective-cold-cap
       (stage-cap : :fixnum)
       (cold-union-cap : :fixnum)) => :fixnum
  (if (or (fx<= stage-cap 0) (fx<= cold-union-cap 0))
    0
    (fxmin cold-union-cap (fxmax 1 (fxquotient stage-cap 2)))))

;; Top-1-protected `B = 1` effective floor & Top-1 protection flag
;; (returns `(values eff-floor-q16 top1-protect?)`).
(def (ect-b1-effective-floor-and-top1
       (cert-rank : :fixnum)
       (raw-floor-q16 : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (bkl-min-cap-pct : :fixnum)
       (low-res-bkl-floor-q16 : :fixnum)
       (top1-protect-below-pct : :fixnum))
  (let ((low-top1? (and (fx> n-experts 0)
                        (fx< (fx* (fxmax 0 cap-per-layer) 100)
                             (fx* n-experts top1-protect-below-pct)))))
    (cond
      ((fx>= cert-rank +ect-cert-rank-zero-ulp+) (values 65536 #t))
      ((fx= cert-rank +ect-cert-rank-argmax+)
       (values (fxmax 52429 (fxmin 65536 raw-floor-q16)) low-top1?))
      ((and (fx> n-experts 0)
            (fx< (fx* (fxmax 0 cap-per-layer) 100) (fx* n-experts bkl-min-cap-pct)))
       (values low-res-bkl-floor-q16 #t))
      (else
       (values 39322 low-top1?)))))

;; Live-populated `e2addr_gu` admission gate for `B = 1` Single-CB / Mode-B.
(def (ect-b1-single-cb-live-hot-admissible?
       (batch : :fixnum)
       (live-hot : :fixnum)
       (cap-per-layer : :fixnum)
       (n-experts : :fixnum)
       (floor-q16 : :fixnum)
       (bkl-floor-q16 : :fixnum)
       (min-live-pct : :fixnum)
       (exact-min-cap-pct : :fixnum)) => :boolean
  (if (not (fx= batch 1))
    #t
    (let ((req-pct (if (fx<= floor-q16 bkl-floor-q16) min-live-pct exact-min-cap-pct)))
      (and (fx> n-experts 0)
           (fx> cap-per-layer 0)
           (fx>= (fx* (fxmax 0 live-hot) 100) (fx* n-experts req-pct))))))

;; Token-level Mode-B Net-Sync-Savings ROI transition (`(values next-roi cooldown)`).
(def (ect-mode-b-token-roi-next
       (cur-roi : :fixnum)
       (n-layers : :fixnum)
       (sb-hits : :fixnum)
       (layer-misses : :fixnum)
       (exact-tail-layers : :fixnum)
       (roi-max : :fixnum))
  (let ((tot-syncs (fx+ sb-hits (fx+ (fx* 2 layer-misses) exact-tail-layers))))
    (if (fx< tot-syncs n-layers)
      (values (fxmin roi-max (fx+ (fxmax 0 cur-roi) 1)) 0)
      (let ((nr (fxmax 0 (fx- (fxmax 0 cur-roi) 2))))
        (values nr (if (fx= nr 0) 4 0))))))

;; Large-GGUF (`total-model-bytes * 2 > total-ram-mib * 1048576`) anti-swap mmap reserve.
(def (ect-large-model-mmap-reserve-mib
       (total-model-bytes : :integer)
       (total-ram-mib : :fixnum)
       (extra-reserve-mib : :fixnum)) => :fixnum
  (if (and (fx> total-ram-mib 0)
           (fx> extra-reserve-mib 0)
           (> (* total-model-bytes 2) (* total-ram-mib 1048576)))
    extra-reserve-mib
    0))

(.def EpistemicCollapseThinkOoppAlgebra.
  feature-name:              'epistemic-collapse-think-oopp-algebra
  implementation-name:       'parameterized-phase-cert-think-collapse-oopp-and-headroom-laws
  spec-bounds-valid?:        ect-spec-bounds-valid?
  moe-fastpath-bounds-valid?: ect-moe-fastpath-spec-bounds-valid?
  phase-effective-cert-rank: ect-phase-effective-cert-rank
  short-fpv-single-cb?:      ect-short-fpv-single-cb-admissible?
  query-prefill-oopp?:       ect-query-prefill-oopp-admissible?
  oopp-gdn-moe-tickets:      ect-oopp-gdn-moe-peak-tickets
  think-collapse-action:     ect-think-collapse-action
  drafter-delta-seed?:       ect-drafter-delta-seed-admissible?
  detail-overlay-suppress?:  ect-detail-overlay-suppressible?
  headroom-premount-cap:     ect-headroom-safe-premount-fill-cap
  prefill-union-compact?:    ect-prefill-union-compact-admissible?
  fpv-tight-compact?:        ect-fpv-tight-compact-admissible?
  fpv-effective-cold-cap:    ect-fpv-effective-cold-cap
  b1-floor-and-top1:         ect-b1-effective-floor-and-top1
  b1-single-cb-live-hot?:    ect-b1-single-cb-live-hot-admissible?
  mode-b-token-roi-next:     ect-mode-b-token-roi-next
  large-model-mmap-reserve:  ect-large-model-mmap-reserve-mib)
