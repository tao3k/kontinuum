;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Six-Law OOPP Prefill Policy, Scale-Free Working-Set Residency Governor
;;; & `OrgContext` Structural Spine Projection
;;; (`runtime/oopp-prefill/six-law-prefill.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs: `SixLawPrefillOoppAttentionSafety.lean` (Theorems SL-2, SL-3,
;;; SL-4, SL-5, SL-7 & `[RED-NEG-SL-1..3]`) +
;;; `ics_six_law_prefill_oopp_attention_spec.qnt`.
;;;
;;; Replaces hardcoded flat-context window caps (`131072`) and ASCII-only spine
;;; heuristics with:
;;;   - Law 1 (`BPAT`): exact prefill `BPAT` bytes/logical-token & reduction factor
;;;   - Law 3 (Track Separation): fail-closed exact geometry on `flat-strict-zero-ulp`
;;;   - Law 3 / Law 6 (`EMUU-KV` Slab Geometry Safety): fail-closed uniform per-layer
;;;     KV geometry whenever `capturing-emmu-slab?` is `#t` (`[RED-NEG-SL-2]`)
;;;   - Law 4 (Maxwell's Demon Observer Gate): `observer-cost < saved-compute`
;;;   - Law 5 (Scale-Free Active Residency): bounded `k_active <= k_cap` decoupled
;;;     from unbounded lossless `OrgContext` corpus size `|V_Org|`
;;;   - Law 5 / Law 6 (Structural Spine Immunity): unconditional pinning of
;;;     `OrgContext` Stratum-0 Anchor & ISO GQL awakened Stratum-1 spans.
;;;
;;; Strictly pure Gerbil-POO: ZERO C/FFI, ZERO raw mutexes, ZERO mutable globals.

(import :clan/poo/object
        (only-in :clan/poo/type Type. define-type)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ZeroUlpExactCert.
                 coerce-information-certificate
                 cert-admit-lossy-oopp-drop?)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+
                 six-law-strict-track?))

(export
  (struct-out six-law-oopp-decision)
  (struct-out six-law-residency-plan)
  (struct-out six-law-prefill-bpat-receipt)
  SixLawOoppDecisionType
  SixLawOoppPrefillPolicy.
  ScaleFreeResidencyPrefillGovernor.
  six-law-oopp-admit-compaction?
  six-law-evaluate-oopp-prefill
  six-law-pos-in-spine-spans?
  six-law-project-org-spine-spans!
  six-law-scale-free-residency-plan
  six-law-compute-prefill-bpat)

(defstruct six-law-oopp-decision
  ((routing-track         : :symbol)
   (capturing-emmu-slab?  : :boolean)
   (compaction-admitted?  : :boolean)
   (uniform-kv-geometry?  : :boolean)
   (observer-cost-units   : :fixnum)
   (saved-compute-units   : :fixnum)
   (reason                : :symbol))
  id: tao3k/kontinuum#six-law-oopp-decision
  transparent: #t
  final: #t)

(defstruct six-law-residency-plan
  ((corpus-tokens         : :integer)
   (active-token-cap      : :fixnum)
   (materialized-tokens   : :fixnum)
   (offloaded-lossless    : :integer)
   (survival-bps          : :fixnum)
   (exec-regime           : :symbol)
   (audit-exact?          : :boolean))
  id: tao3k/kontinuum#six-law-residency-plan
  transparent: #t
  final: #t)

(defstruct six-law-prefill-bpat-receipt
  ((logical-prompt-tokens : :fixnum)
   (prefilled-tokens      : :fixnum)
   (skipped-emmu-tokens   : :fixnum)
   (active-prefill-bytes  : :integer)
   (emmu-blit-bytes       : :integer)
   (observer-bytes        : :integer)
   (flat-cold-bytes       : :integer)
   (bpat-bytes-per-token  : :flonum)
   (bpat-reduction-x      : :flonum))
  id: tao3k/kontinuum#six-law-prefill-bpat-receipt
  transparent: #t
  final: #t)

(define-type (SixLawOoppDecisionType @ Type.)
  .element?: six-law-oopp-decision?)

;; Formal Theorems SL-2, SL-3, SL-5 & `[RED-NEG-SL-1..2]`:
;; OOPP pyramidal token compaction is strictly rejected unless ALL guards pass:
;;   1. `routing-track == 'star-causal-routed-top-m` (NEVER on `flat-strict-zero-ulp`)
;;   2. `capturing-emmu-slab? == #f` (uniform per-layer KV geometry for slab capture!)
;;   3. `chunk-tokens >= 64` & `protected-tokens < chunk-tokens` & `layer-count >= 4`
;;   4. Maxwell's Demon Observer Cost Guard: `observer-cost-units < saved-compute-units`.
(def (six-law-oopp-admit-compaction?
       routing-track
       (capturing-emmu-slab? : :boolean)
       (chunk-tokens : :fixnum)
       (protected-tokens : :fixnum)
       (layer-count : :fixnum)
       (observer-cost-units : :fixnum)
       (saved-compute-units : :fixnum)) => :boolean
  (and (cert-admit-lossy-oopp-drop? routing-track)
       (not capturing-emmu-slab?)
       (fx>= chunk-tokens 64)
       (fx< protected-tokens chunk-tokens)
       (fx>= layer-count 4)
       (fx< observer-cost-units saved-compute-units)))

(.def SixLawOoppPrefillPolicy.
  min-chunk-tokens: 64
  min-layer-count: 4
  stage-observer-cost-per-layer: 8
  .admit-compaction?: six-law-oopp-admit-compaction?
  .estimate-observer-cost-units:
    (lambda (chunk-tokens layer-count)
      ;; Cost of staging MgOoppState (64 KiB) + radix-256 rank + row compact/copy
      (+ 16 (* (fxmax 1 layer-count) 2) (fxquotient (fxmax 0 chunk-tokens) 32)))
  .estimate-saved-compute-units:
    (lambda (chunk-tokens protected-tokens layer-count warmup-layers)
      (let ((prunable-layers (fxmax 0 (fx- layer-count warmup-layers)))
            (droppable-toks  (fxmax 0 (fx- chunk-tokens protected-tokens))))
        (* prunable-layers (fxquotient droppable-toks 2))))
  .evaluate:
    (lambda (routing-track capturing-emmu-slab? chunk-tokens protected-tokens
                           layer-count observer-cost-units saved-compute-units)
      (let* ((admit? (six-law-oopp-admit-compaction?
                       routing-track capturing-emmu-slab? chunk-tokens protected-tokens
                       layer-count observer-cost-units saved-compute-units))
             (reason (cond
                       (admit? 'oopp-compaction-admitted)
                       ((six-law-strict-track? routing-track) 'flat-strict-zero-ulp-locked)
                       (capturing-emmu-slab? 'emmu-slab-capture-uniform-kv-required)
                       ((or (fx< chunk-tokens 64) (fx< layer-count 4)) 'chunk-or-depth-below-floor)
                       ((fx>= protected-tokens chunk-tokens) 'all-tokens-spine-protected)
                       (else 'maxwell-observer-cost-exceeds-savings))))
        (make-six-law-oopp-decision
          (if (symbol? routing-track) routing-track (.@ (coerce-information-certificate routing-track) kind))
          capturing-emmu-slab? admit? (not admit?)
          observer-cost-units saved-compute-units reason))))

(def (six-law-evaluate-oopp-prefill
       routing-track
       (capturing-emmu-slab? : :boolean)
       (chunk-tokens : :fixnum)
       (protected-tokens : :fixnum)
       (layer-count : :fixnum)
       (observer-cost-units : :fixnum)
       (saved-compute-units : :fixnum)) => six-law-oopp-decision
  (.call SixLawOoppPrefillPolicy. .evaluate
         routing-track capturing-emmu-slab? chunk-tokens protected-tokens
         layer-count observer-cost-units saved-compute-units))

;; Formal Theorem SL-4 & `[RED-NEG-SL-3]`:
;; Exact half-open interval membership check over `OrgContext` Stratum-0 Anchor
;; and ISO GQL awakened Stratum-1 spans (`(lo . hi)` pairs in prompt token coords).
(def (six-law-pos-in-spine-spans? (pos : :fixnum) (org-spine-spans : :list)) => :boolean
  (let lp ((xs org-spine-spans))
    (if (null? xs)
      #f
      (let ((sp (car xs)))
        (if (and (pair? sp)
                 (fixnum? (car sp))
                 (fixnum? (cdr sp))
                 (fx>= pos (car sp))
                 (fx< pos (cdr sp)))
          #t
          (lp (cdr xs)))))))

;; Stamps `1` into `spine-u32[b]` for every token `pos = c0 + b` covered by
;; `org-spine-spans`, returning the count of newly pinned tokens.
(def (six-law-project-org-spine-spans!
       (spine-u32 : :u32vector)
       (c0 : :fixnum)
       (cb : :fixnum)
       (org-spine-spans : :list)) => :fixnum
  (if (or (null? org-spine-spans) (fx<= cb 0))
    0
    (let ((added 0))
      (do ((b 0 (fx+ b 1))) ((fx>= b cb))
        (when (and (fx= (u32vector-ref spine-u32 b) 0)
                   (six-law-pos-in-spine-spans? (fx+ c0 b) org-spine-spans))
          (u32vector-set! spine-u32 b 1)
          (set! added (fx+ added 1))))
      added)))

;; Formal Theorem SL-7 (Law 5 — Scale-Free Working-Set Residency Governor):
;; Decouples active GPU residency `k_active <= k_cap` from arbitrarily large
;; lossless `OrgContext` / `PackStore` corpus size `corpus-tokens` (ZERO
;; hardcoded `131072` / `1M` / `3M` context ceiling!).
(.def ScaleFreeResidencyPrefillGovernor.
  bps-scale: 10000
  min-survival-bps: 2500
  default-active-token-cap: 8192
  warn-avail-mib: 8192
  critical-pressure-level: 2
  .active-token-cap:
    (lambda (gov base-cap live-avail-mib pressure-level)
      (let ((cap (fxmax 256 base-cap)))
        (cond
          ((fx>= pressure-level (.@ gov critical-pressure-level))
           (fxmax 256 (fxquotient cap 4)))
          ((or (fx= pressure-level 1) (fx< live-avail-mib (.@ gov warn-avail-mib)))
           (fxmax 256 (fxquotient cap 2)))
          (else cap))))
  .plan:
    (lambda (gov corpus-tokens base-cap wave-surprisal-bps live-avail-mib pressure-level routing-track)
      (unless (and (>= corpus-tokens 0) (fx> base-cap 0)
                   (fx>= wave-surprisal-bps 0) (fx<= wave-surprisal-bps 10000)
                   (fx>= live-avail-mib 0) (fx>= pressure-level 0))
        (error "ScaleFreeResidencyPrefillGovernor.: invalid bounds"
               corpus-tokens base-cap wave-surprisal-bps live-avail-mib pressure-level))
      (let* ((cap     (.call ScaleFreeResidencyPrefillGovernor. .active-token-cap
                             gov base-cap live-avail-mib pressure-level))
             (mat     (if (> corpus-tokens cap) cap corpus-tokens))
             (offload (max 0 (- corpus-tokens mat)))
             (strict? (six-law-strict-track? routing-track))
             (regime  (cond
                        ((fx>= pressure-level 2) 'uma-critical-paged-residency)
                        ((> offload 0) 'scale-free-dual-channel-residency)
                        (else 'resident-direct)))
             (surv    (if strict?
                        10000
                        (let ((lo (.@ gov min-survival-bps)))
                          (fxmin 10000 (fxmax lo (+ lo (fxquotient (* (- 10000 lo) wave-surprisal-bps) 10000))))))))
        (make-six-law-residency-plan
          corpus-tokens cap mat offload surv regime strict?))))

(def (six-law-scale-free-residency-plan
       (corpus-tokens : :integer)
       (wave-surprisal-bps : :fixnum)
       (live-avail-mib : :fixnum)
       (pressure-level : :fixnum)
       (routing-track ZeroUlpExactCert.)
       base-cap: (base-cap : :fixnum := 8192)
       gov: (gov ScaleFreeResidencyPrefillGovernor.)) => six-law-residency-plan
  (.call ScaleFreeResidencyPrefillGovernor. .plan
         gov corpus-tokens base-cap wave-surprisal-bps live-avail-mib pressure-level routing-track))

;; Law 1 (`BPAT`) Exact Prefill Accounting:
;;   `bpat = (active_prefill_bytes + emmu_blit_bytes + observer_bytes) / max(1, logical_tokens)`
;;   `reduction_x = flat_cold_bytes / max(1, active_prefill_bytes + emmu_blit_bytes + observer_bytes)`
(def (six-law-compute-prefill-bpat
       (logical-prompt-tokens : :fixnum)
       (prefilled-tokens : :fixnum)
       (skipped-emmu-tokens : :fixnum)
       (model-weight-bytes : :integer)
       (kv-bytes-per-token : :fixnum)
       (emmu-blit-bytes : :integer)
       (observer-bytes : :integer)) => six-law-prefill-bpat-receipt
  (let* ((ltoks    (fxmax 1 logical-prompt-tokens))
         (pf-toks  (fxmax 0 prefilled-tokens))
         (sk-toks  (fxmax 0 skipped-emmu-tokens))
         ;; Cold flat prefill moves full model weights once per wave + full KV write
         (cold-b   (+ (max 1 model-weight-bytes) (* ltoks (fxmax 0 kv-bytes-per-token))))
         ;; Active prefill moves weights only when `pf-toks > 0` + KV for newly prefilled tokens
         (act-b    (if (fx> pf-toks 0)
                     (+ (max 0 model-weight-bytes) (* pf-toks (fxmax 0 kv-bytes-per-token)))
                     0))
         (tot-b    (+ act-b (max 0 emmu-blit-bytes) (max 0 observer-bytes)))
         (bpat     (fl/ (exact->inexact tot-b) (exact->inexact ltoks)))
         (red-x    (if (> tot-b 0)
                     (fl/ (exact->inexact cold-b) (exact->inexact tot-b))
                     1.0)))
    (make-six-law-prefill-bpat-receipt
      logical-prompt-tokens pf-toks sk-toks
      act-b (max 0 emmu-blit-bytes) (max 0 observer-bytes) cold-b bpat red-x)))
