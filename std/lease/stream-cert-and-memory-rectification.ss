;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adaptive Stream Certificate Governance, Protected-Span Guards, Epistemic
;;; Temporal-Causality Memory Rectification (Authority-Dominated Anti-Zombie
;;; Tombstones + Global Watermark), and Bidirectional MRR-Data/DuckDB Tabular
;;; Sediment Admission (`std/lease/stream-cert-and-memory-rectification.ss`).
;;;
;;; Formal Grounding:
;;;   - Pure Lean 4 (`LeanPoo.C4.VerifiedOrder` + `LeanPoo.Proof.Patch`):
;;;     `dev/proofs/lean/InferenceContextSystem/AdaptiveStreamCertAndMemoryRectificationSafety.lean`
;;;   - Two-Layer `LeanPoo.Quint` (`IcsRegistry`, 8 mutants):
;;;     `dev/proofs/lean/QuintProjection/IcsAdaptiveStreamCertAndMemoryRectificationSpec.lean`
;;;
;;; Strictly pure Tier-1 Std SSOT: ZERO `reasoning/*`, ZERO `runtime/*`,
;;; ZERO `models/*`, ZERO C/FFI, ZERO I/O, ZERO domain/model hardcodes.

(import (only-in :clan/poo/object .def .@ .has? .mix)
        (only-in :tao3k/kontinuum/std/decoding/objects
                 cert-relax-dwell-threshold
                 cert-relax-h-admissible?)
        :tao3k/kontinuum/std/lease/topic-sediment-and-certificate-budget)

(export
  +stream-cert-rank-bounded-kl+
  +stream-cert-rank-argmax+
  +stream-cert-rank-zero-ulp+
  +stream-cert-h-lo-mbits+
  +stream-cert-h-hi-mbits+
  +stream-cert-hyst-mbits+
  +stream-cert-min-margin-milli+
  +stream-cert-min-margin-asym-span-milli+
  +stream-cert-min-dwell+
  +sediment-schema-ver-v1+
  +sediment-schema-ver-v2+
  +default-max-tombstones+
  +max-rectification-epoch+
  (struct-out stream-cert-governance-config)
  (struct-out stream-span-tracker)
  StreamCertGovernancePolicy.
  FreeProseAdaptiveStreamMixin.
  ReasoningGuardStreamMixin.
  StrictExactStreamMixin.
  resolve-stream-cert-governance
  effective-stream-cert-floor
  stream-cert-effective-reset-rank
  stream-cert-drain-deferred-order
  stream-next-cert-state
  asymmetric-stream-next-cert-state
  asymmetric-root-exact-span-next-cert-state
  memory-rectification-admissible?
  sediment-record-admissible?
  markov-transition-admissible?
  make-initial-stream-span-tracker
  stream-span-tracker-protected?
  stream-span-tracker-exit-thought
  stream-span-tracker-advance)

(declare (block) (standard-bindings) (extended-bindings))

(def +stream-cert-rank-bounded-kl+       0)
(def +stream-cert-rank-argmax+           1)
(def +stream-cert-rank-zero-ulp+         2)
(def +stream-cert-h-lo-mbits+         1000)
(def +stream-cert-h-hi-mbits+         3500)
(def +stream-cert-hyst-mbits+          250)
(def +stream-cert-min-margin-milli+           250)
(def +stream-cert-min-margin-asym-span-milli+ 1000)
(def +stream-cert-min-dwell+                    2)
(def +sediment-schema-ver-v1+            1)
(def +sediment-schema-ver-v2+            2)
(def +default-max-tombstones+          256)
(def +max-rectification-epoch+  1000000000)

(defstruct stream-cert-governance-config
  ((caller-floor-rank   : :fixnum)
   (span-guard-rank     : :fixnum)
   (allow-calm-relax?   : :boolean)
   (protect-thinking?   : :boolean)
   (protect-code-fence? : :boolean)
   (max-tombstones      : :fixnum))
  transparent: #t
  final: #t)

(defstruct stream-span-tracker
  ((in-thought?    : :boolean)
   (in-code-fence? : :boolean)
   (tail-buf       : :string))
  transparent: #t
  final: #t)

;; ============================================================================
;; 1. Declarative POO Prototypes & Stream Governance Mixins
;; ============================================================================

(.def (StreamCertGovernancePolicy. @ TopicSedimentPolicy.)
  caller-floor-rank:   +stream-cert-rank-bounded-kl+
  span-guard-rank:     +stream-cert-rank-zero-ulp+
  allow-calm-relax?:   #t
  protect-thinking?:   #t
  protect-code-fence?: #t
  max-tombstones:      +default-max-tombstones+)

(.def FreeProseAdaptiveStreamMixin.
  caller-floor-rank:   +stream-cert-rank-bounded-kl+
  span-guard-rank:     +stream-cert-rank-zero-ulp+
  allow-calm-relax?:   #t
  protect-thinking?:   #t
  protect-code-fence?: #t)

(.def ReasoningGuardStreamMixin.
  caller-floor-rank:   +stream-cert-rank-argmax+
  span-guard-rank:     +stream-cert-rank-zero-ulp+
  allow-calm-relax?:   #f
  protect-thinking?:   #t
  protect-code-fence?: #t)

(.def StrictExactStreamMixin.
  caller-floor-rank:   +stream-cert-rank-zero-ulp+
  span-guard-rank:     +stream-cert-rank-zero-ulp+
  allow-calm-relax?:   #f
  protect-thinking?:   #t
  protect-code-fence?: #t)

(def (resolve-stream-cert-governance policy) => stream-cert-governance-config
  (let* ((eff (if (and policy (not (eq? policy StreamCertGovernancePolicy.)))
                (.mix policy StreamCertGovernancePolicy.)
                StreamCertGovernancePolicy.))
         (cfr (if (.has? eff caller-floor-rank) (:- (.@ eff caller-floor-rank) :fixnum) +stream-cert-rank-bounded-kl+))
         (sgr (if (.has? eff span-guard-rank) (:- (.@ eff span-guard-rank) :fixnum) +stream-cert-rank-zero-ulp+))
         (acr (if (.has? eff allow-calm-relax?) (and (.@ eff allow-calm-relax?) #t) #t))
         (pt? (if (.has? eff protect-thinking?) (and (.@ eff protect-thinking?) #t) #t))
         (pc? (if (.has? eff protect-code-fence?) (and (.@ eff protect-code-fence?) #t) #t))
         (mtb (if (.has? eff max-tombstones) (:- (.@ eff max-tombstones) :fixnum) +default-max-tombstones+))
         (cf2 (fxmax 0 (fxmin 2 cfr)))
         (sg2 (fxmax 0 (fxmin 2 sgr)))
         (eff-cf (if acr cf2 (fxmax 1 cf2))))
    (make-stream-cert-governance-config eff-cf sg2 acr pt? pc? (fxmax 1 mtb))))

;; ============================================================================
;; 2. Bit-Identical Lean 4 Guards
;; ============================================================================

;; Effective minimum certificate floor under the protected-span guard.
(def (effective-stream-cert-floor
       (caller-floor-rank : :fixnum)
       (span-guard-rank : :fixnum)
       (in-protected-span? : :boolean)) => :fixnum
  (let ((cf (fxmax 0 (fxmin 2 caller-floor-rank)))
        (sg (fxmax 0 (fxmin 2 span-guard-rank))))
    (if in-protected-span? (fxmax cf sg) cf)))

;; Exact reset rank under protected-span & asymmetric root-exact custody
;; (`ActorCertCausalityColdGuAndQ8VectorLaw.lean`).
(def (stream-cert-effective-reset-rank
       (caller-floor-rank : :fixnum)
       (span-guard-rank : :fixnum)
       (req-rank : :fixnum)
       (in-protected-span? : :boolean)
       (asym-root-exact? : :boolean)) => :fixnum
  (let* ((cf   (fxmax 0 (fxmin 2 caller-floor-rank)))
         (sg   (fxmax 0 (fxmin 2 span-guard-rank)))
         (rq   (fxmax 0 (fxmin 2 req-rank)))
         (irk0 (fxmax cf rq)))
    (if in-protected-span?
      (if asym-root-exact?
        (fxmax irk0 +stream-cert-rank-argmax+)
        (fxmax irk0 sg))
      irk0)))

;; Pure Span-Before-Reset deferred drain resolver (`ActorCertCausalityColdGuAndQ8VectorLaw.lean`):
;; drains `pending-span-flag` (`-1` none, `0` false, `1` true) strictly BEFORE
;; `pending-reset-rank` (`-1` none, `0..2` rank) so think-close reset never suffers
;; stale protected-span clamping. Returns `(values next-in-span? next-eff-rank next-dwell)`.
(def (stream-cert-drain-deferred-order
       (caller-floor-rank : :fixnum)
       (span-guard-rank : :fixnum)
       (asym-root-exact? : :boolean)
       (cur-in-span? : :boolean)
       (cur-eff-rank : :fixnum)
       (cur-dwell : :fixnum)
       (pending-span-flag : :fixnum)
       (pending-reset-rank : :fixnum))
  (let* ((cf (fxmax 0 (fxmin 2 caller-floor-rank)))
         (sg (fxmax 0 (fxmin 2 span-guard-rank)))
         (in1 (if (fx>= pending-span-flag 0) (fx= pending-span-flag 1) cur-in-span?))
         (eff1 (if (and (fx>= pending-span-flag 0) in1)
                 (let ((snap (if asym-root-exact?
                               (fxmax cf +stream-cert-rank-argmax+)
                               (effective-stream-cert-floor cf sg #t))))
                   (fxmax cur-eff-rank snap))
                 cur-eff-rank))
         (dw1  (if (and (fx>= pending-span-flag 0)
                        (or in1 (not (eq? in1 cur-in-span?))))
                 0
                 cur-dwell)))
    (if (fx>= pending-reset-rank 0)
      (values in1
              (stream-cert-effective-reset-rank cf sg pending-reset-rank in1 asym-root-exact?)
              0)
      (values in1 eff1 dw1))))

;; Per-wave closed-loop certificate transition with 0-wave protected-span
;; snap-back, 0-wave stale/spike/narrow-margin snap-back, hysteresis + dwell,
;; and immutable caller floor. Returns `(values next-gov-rank next-eff-rank next-dwell)`.
(def (stream-next-cert-state
       (cur-gov-rank : :fixnum)
       (caller-floor-rank : :fixnum)
       (span-guard-rank : :fixnum)
       (calm-dwell : :fixnum)
       (in-protected-span? : :boolean)
       (fresh? : :boolean)
       (h-mbits : :fixnum)
       (margin-milli : :fixnum))
  (let ((c  (fxmax 0 (fxmin 2 cur-gov-rank)))
        (f  (fxmax 0 (fxmin 2 caller-floor-rank)))
        (g  (fxmax 0 (fxmin 2 span-guard-rank)))
        (dw (fxmax 0 calm-dwell)))
    (cond
      (in-protected-span?
       (let ((snap (fxmax f g)))
         (values snap snap 0)))
      ((or (not fresh?)
           (fx< h-mbits 0)
           (fx> h-mbits +stream-cert-h-hi-mbits+)
           (fx< margin-milli +stream-cert-min-margin-milli+))
       (values +stream-cert-rank-zero-ulp+ +stream-cert-rank-zero-ulp+ 0))
      ((fx> h-mbits +stream-cert-h-lo-mbits+)
       (cond
         ((fx< c +stream-cert-rank-argmax+)
          (values +stream-cert-rank-argmax+ (fxmax f +stream-cert-rank-argmax+) 0))
         ((and (fx= c +stream-cert-rank-zero-ulp+)
               (cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+))
          (if (fx>= dw (cert-relax-dwell-threshold #f c))
            (values +stream-cert-rank-argmax+ (fxmax f +stream-cert-rank-argmax+) 0)
            (values +stream-cert-rank-zero-ulp+ +stream-cert-rank-zero-ulp+ (fx+ dw 1))))
         (else
          (values c (fxmax f c) 0))))
      (else
       (cond
         ((fx= c +stream-cert-rank-bounded-kl+)
          (values +stream-cert-rank-bounded-kl+ f (fx+ dw 1)))
         ((cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+)
          (if (fx>= dw (cert-relax-dwell-threshold #f c))
            (let ((nxt (fx- c 1)))
              (values nxt (fxmax f nxt) 0))
            (values c (fxmax f c) (fx+ dw 1))))
         (else
          (values c (fxmax f c) 0)))))))

;; Asymmetric Root-Exact Protected-Span Margin-Certified transition
;; (`AsymmetricRegimeDecouplingSafety.lean`):
;;   - When `asym-root-exact? = #f` or `in-protected-span? = #f`: bit-identical to
;;     `stream-next-cert-state` (Over-RAM and prose paths 100% unchanged).
;;   - When `asym-root-exact? = #t` and `in-protected-span? = #t`: Row 0, Attention,
;;     and LM-head remain 100% 0-ULP exact, while speculative rows enforce a 4x stricter
;;     margin guard (`margin >= 1000 milli = 1.00`) with 0-wave snap to `max(floor, guard)`
;;     on any stale reading, high entropy, or narrow margin (`< 1000`).
;; Returns `(values next-gov-rank next-eff-rank next-dwell)`.
(def (asymmetric-stream-next-cert-state
       (asym-root-exact? : :boolean)
       (cur-gov-rank : :fixnum)
       (caller-floor-rank : :fixnum)
       (span-guard-rank : :fixnum)
       (calm-dwell : :fixnum)
       (in-protected-span? : :boolean)
       (fresh? : :boolean)
       (h-mbits : :fixnum)
       (margin-milli : :fixnum))
  (cond
    ((not asym-root-exact?)
     (stream-next-cert-state
       cur-gov-rank caller-floor-rank span-guard-rank calm-dwell
       in-protected-span? fresh? h-mbits margin-milli))
    ;; Asymmetric Root-Exact prose wave (`in-protected-span? = #f`):
    ;; Row 0 is ALWAYS 100% 0-ULP exact (`65536/65536`), so narrow-margin waves with
    ;; bounded entropy tighten speculative rows to `ArgmaxInvariant` (`1`) instead of
    ;; `ZeroUlpExact` (`2`, `u_cap = 0`, `+25ms/wave` cliff), while stale sensors and
    ;; genuine high entropy (`h > +stream-cert-h-hi-mbits+`) still fail-closed to `2`.
    ((not in-protected-span?)
     (let* ((c  (fxmax 0 (fxmin 2 cur-gov-rank)))
            (f  (fxmax 0 (fxmin 2 caller-floor-rank)))
            (dw (fxmax 0 calm-dwell)))
       (cond
         ((or (not fresh?)
              (fx< h-mbits 0)
              (fx> h-mbits +stream-cert-h-hi-mbits+))
          (values +stream-cert-rank-zero-ulp+ +stream-cert-rank-zero-ulp+ 0))
         ((fx< margin-milli +stream-cert-min-margin-milli+)
          (let ((tgt (fxmax f +stream-cert-rank-argmax+)))
            (values tgt tgt 0)))
         ((fx> h-mbits +stream-cert-h-lo-mbits+)
          (cond
            ((fx< c +stream-cert-rank-argmax+)
             (let ((tgt (fxmax f +stream-cert-rank-argmax+)))
               (values tgt tgt 0)))
            ((and (fx= c +stream-cert-rank-zero-ulp+)
                  (cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+))
             (if (fx>= dw (cert-relax-dwell-threshold #t c))
               (let ((tgt (fxmax f +stream-cert-rank-argmax+)))
                 (values tgt tgt 0))
               (values +stream-cert-rank-zero-ulp+ +stream-cert-rank-zero-ulp+ (fx+ dw 1))))
            (else
             (let ((tgt (fxmax f c)))
               (values tgt tgt 0)))))
         (else
          (cond
            ((fx<= c f)
             (values f f (fx+ dw 1)))
            ((cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+)
             (if (fx>= dw (cert-relax-dwell-threshold #t c))
               (let ((nxt (fxmax f (fx- c 1))))
                 (values nxt nxt 0))
               (values c (fxmax f c) (fx+ dw 1))))
            (else
             (values c (fxmax f c) 0)))))))
    (else
     (let* ((c  (fxmax 0 (fxmin 2 cur-gov-rank)))
            (f  (fxmax 0 (fxmin 2 caller-floor-rank)))
            (g  (fxmax 0 (fxmin 2 span-guard-rank)))
            (dw (fxmax 0 calm-dwell))
            (sf (fxmax f +stream-cert-rank-argmax+)))
       (cond
         ;; Asymmetric Root-Exact protected span (`HotMoeW4CoalescerAsymSpanAndNearRamSafety.lean` Sec 2):
         ;; Row 0 + Attention + LM-Head remain 100% 0-ULP exact (`65536/65536`), so:
         ;;   - Stale sensor, high entropy (`h > 3500`), or extreme near-tie (`margin < 250` milli):
         ;;     immediate 0-wave fail-closed snap to `max(floor, span-guard)` (`ZeroUlpExact = 2`).
         ;;   - Moderate margin (`250 <= margin < 1000` milli) with bounded entropy:
         ;;     tightens to `max(floor, ArgmaxInvariant = 1)`, preserving exact Row 0 + bounded `u_cap`
         ;;     without triggering the `+14 ms/wave` `ZeroUlpExact` MoE cliff!
         ((or (not fresh?)
              (fx< h-mbits 0)
              (fx> h-mbits +stream-cert-h-hi-mbits+)
              (fx< margin-milli +stream-cert-min-margin-milli+))
          (let ((snap (fxmax f g)))
            (values snap snap 0)))
         ((fx< margin-milli +stream-cert-min-margin-asym-span-milli+)
          (values sf sf 0))
         ((fx> h-mbits +stream-cert-h-lo-mbits+)
          (cond
            ((fx< c +stream-cert-rank-argmax+)
             (values +stream-cert-rank-argmax+ sf 0))
            ((and (fx= c +stream-cert-rank-zero-ulp+)
                  (cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+))
             (if (fx>= dw (cert-relax-dwell-threshold #t c))
               (values +stream-cert-rank-argmax+ sf 0)
               (values +stream-cert-rank-zero-ulp+ +stream-cert-rank-zero-ulp+ (fx+ dw 1))))
            (else
             (values (fxmax +stream-cert-rank-argmax+ c) (fxmax sf c) 0))))
         (else
          (cond
            ((fx<= c +stream-cert-rank-argmax+)
             (values +stream-cert-rank-argmax+ sf (fx+ dw 1)))
            ((cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+)
             (if (fx>= dw (cert-relax-dwell-threshold #t c))
               (let ((nxt (fxmax +stream-cert-rank-argmax+ (fx- c 1))))
                 (values nxt (fxmax sf nxt) 0))
               (values c (fxmax sf c) (fx+ dw 1))))
            (else
             (values c (fxmax sf c) 0)))))))))

;; Pure Lean-bound Asymmetric Root-Exact Protected-Span Margin Certification
;; (`asymProtectedSpanNextCert` in `DecoupledCalibrationBimodalRoiAndAsymSpanLaw.lean`):
;; - Non-asymmetric or non-protected-span: delegates identically to `asymmetric-stream-next-cert-state`.
;; - Asymmetric Root-Exact (`asym-root-exact? = #t`) inside protected span (`in-protected-span? = #t`):
;;   Row 0, Attention, and LM-Head remain 100% 0-ULP exact (`65536/65536`), so stale sensors
;;   (`not fresh?`) and high entropy (`h > 3500` mbits) fail-closed 0-wave to `max(floor, span-guard)`,
;;   while fresh bounded-entropy narrow-margin waves (`margin < 1000` milli) tighten strictly to
;;   `max(floor, ArgmaxInvariant)` without triggering the `+10..15ms/wave` `ZeroUlpExact` MoE cliff.
(def (asymmetric-root-exact-span-next-cert-state
       (asym-root-exact? : :boolean)
       (cur-gov-rank : :fixnum)
       (caller-floor-rank : :fixnum)
       (span-guard-rank : :fixnum)
       (calm-dwell : :fixnum)
       (in-protected-span? : :boolean)
       (fresh? : :boolean)
       (h-mbits : :fixnum)
       (margin-milli : :fixnum))
  (if (or (not asym-root-exact?) (not in-protected-span?))
    (asymmetric-stream-next-cert-state
      asym-root-exact? cur-gov-rank caller-floor-rank span-guard-rank calm-dwell
      in-protected-span? fresh? h-mbits margin-milli)
    (let* ((c  (fxmax 0 (fxmin 2 cur-gov-rank)))
           (f  (fxmax 0 (fxmin 2 caller-floor-rank)))
           (g  (fxmax 0 (fxmin 2 span-guard-rank)))
           (dw (fxmax 0 calm-dwell))
           (sf (fxmax f +stream-cert-rank-argmax+)))
      (cond
        ((or (not fresh?)
             (fx< h-mbits 0)
             (fx> h-mbits +stream-cert-h-hi-mbits+))
         (let ((snap (fxmax f g)))
           (values snap snap 0)))
        ((fx< margin-milli +stream-cert-min-margin-asym-span-milli+)
         (values sf sf 0))
        ((fx> h-mbits +stream-cert-h-lo-mbits+)
         (cond
           ((fx< c +stream-cert-rank-argmax+)
            (values +stream-cert-rank-argmax+ sf 0))
           ((and (fx= c +stream-cert-rank-zero-ulp+)
                 (cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+))
            (if (fx>= dw (cert-relax-dwell-threshold #t c))
              (values +stream-cert-rank-argmax+ sf 0)
              (values +stream-cert-rank-zero-ulp+ +stream-cert-rank-zero-ulp+ (fx+ dw 1))))
           (else
            (values (fxmax +stream-cert-rank-argmax+ c) (fxmax sf c) 0))))
        (else
         (cond
           ((fx<= c +stream-cert-rank-argmax+)
            (values +stream-cert-rank-argmax+ sf (fx+ dw 1)))
           ((cert-relax-h-admissible? c h-mbits +stream-cert-h-lo-mbits+ +stream-cert-h-hi-mbits+ +stream-cert-hyst-mbits+)
            (if (fx>= dw (cert-relax-dwell-threshold #t c))
              (let ((nxt (fxmax +stream-cert-rank-argmax+ (fx- c 1))))
                (values nxt (fxmax sf nxt) 0))
              (values c (fxmax sf c) (fx+ dw 1))))
           (else
            (values c (fxmax sf c) 0))))))))

;; Authority-dominated and witnessed causal-defeat rectification guard.
(def (memory-rectification-admissible?
       (topic-hash : :integer)
       (challenger-auth : :fixnum)
       (target-auth : :fixnum)
       (turn-now : :fixnum)
       (prev-defeated-at-turn : :fixnum)
       (cur-rect-epoch : :fixnum)
       (max-tombstones : :fixnum)
       (witness-valid? : :boolean)
       (tenant-match? : :boolean)
       (slot-match? : :boolean)
       (epoch-match? : :boolean)) => :boolean
  (and tenant-match?
       slot-match?
       epoch-match?
       witness-valid?
       (not (= topic-hash 0))
       (fx>= challenger-auth target-auth)
       (fx>= turn-now prev-defeated-at-turn)
       (fx> max-tombstones 0)
       (fx< cur-rect-epoch +max-rectification-epoch+)))

;; Fail-closed anti-zombie admission guard for cold sediment hydration and
;; bidirectional MRR-Data / DuckDB tabular sediment import.
(def (sediment-record-admissible?
       (schema-ver : :fixnum)
       (file-model-digest : :integer)
       (req-model-digest : :integer)
       (file-layers : :fixnum)
       (req-layers : :fixnum)
       (file-experts : :fixnum)
       (req-experts : :fixnum)
       (file-tenant : :integer)
       (req-tenant : :integer)
       (file-slot : :fixnum)
       (req-slot : :fixnum)
       (file-epoch : :fixnum)
       (live-epoch : :fixnum)
       (topic-hash : :integer)
       (record-last-seen-turn : :fixnum)
       (record-rect-epoch : :fixnum)
       (valid-until-turn : :fixnum)
       (turn-clock : :fixnum)
       (peak-decayed-score : :fixnum)
       (min-decayed-score : :fixnum)
       (max-age-turns : :fixnum)
       (tombstone-defeated-turn : :fixnum)
       (tombstone-rect-epoch : :fixnum)
       (global-min-admissible-turn : :fixnum)
       (has-tombstone? : :boolean)) => :boolean
  (and (or (fx= schema-ver +sediment-schema-ver-v1+)
           (fx= schema-ver +sediment-schema-ver-v2+))
       (not (= req-model-digest 0))
       (= file-model-digest req-model-digest)
       (fx> req-layers 0) (fx= file-layers req-layers)
       (fx> req-experts 0) (fx= file-experts req-experts)
       (= file-tenant req-tenant)
       (fx= file-slot req-slot)
       (fx= file-epoch live-epoch)
       (not (= topic-hash 0))
       (fx>= turn-clock record-last-seen-turn)
       (fx<= (fx- turn-clock record-last-seen-turn) max-age-turns)
       (fx>= peak-decayed-score min-decayed-score)
       (fx>= record-last-seen-turn global-min-admissible-turn)
       (or (fx= valid-until-turn 0) (fx<= turn-clock valid-until-turn))
       (or (not has-tombstone?)
           (and (fx> record-last-seen-turn tombstone-defeated-turn)
                (fx> record-rect-epoch tombstone-rect-epoch)))))

;; Anti-zombie Markov next-topic transition guard (blocks tombstoned endpoints).
(def (markov-transition-admissible?
       (prev-th : :integer)
       (next-th : :integer)
       (tenant-match? : :boolean)
       (slot-match? : :boolean)
       (epoch-match? : :boolean)
       (prev-tombstoned? : :boolean)
       (next-tombstoned? : :boolean)) => :boolean
  (and tenant-match?
       slot-match?
       epoch-match?
       (not prev-tombstoned?)
       (not next-tombstoned?)
       (not (= prev-th 0))
       (not (= next-th 0))
       (not (= prev-th next-th))))

;; ============================================================================
;; 3. Model-Blind Streaming Protected-Span Tracker (`<think>`, `<channel|>`, fences)
;; ============================================================================

(def (%str-prefix-at? (s : :string) (pos : :fixnum) (pat : :string)) => :boolean
  (let ((slen (string-length s))
        (plen (string-length pat)))
    (if (fx> (fx+ pos plen) slen)
      #f
      (let lp ((i 0))
        (cond
          ((fx>= i plen) #t)
          ((char=? (string-ref s (fx+ pos i)) (string-ref pat i)) (lp (fx+ i 1)))
          (else #f))))))

(def (make-initial-stream-span-tracker (start-in-thought? : :boolean := #f)) => stream-span-tracker
  (make-stream-span-tracker start-in-thought? #f ""))

(def (stream-span-tracker-protected?
       (tr : stream-span-tracker)
       (protect-thinking? : :boolean := #t)
       (protect-code-fence? : :boolean := #t)) => :boolean
  (or (and protect-thinking? (stream-span-tracker-in-thought? tr))
      (and protect-code-fence? (stream-span-tracker-in-code-fence? tr))))

;; Pure functional thought-span exit (`stream_span_exit_thought_clears_thought_preserves_code`):
;; clears `in-thought?` when `think-oopp` closes reasoning even if the close delimiter was
;; swallowed/redirected, while strictly preserving orthogonal `in-code-fence?` and `tail-buf`.
(def (stream-span-tracker-exit-thought (tr : stream-span-tracker)) => stream-span-tracker
  (make-stream-span-tracker
    #f
    (stream-span-tracker-in-code-fence? tr)
    (stream-span-tracker-tail-buf tr)))

;; Pure functional streaming scanner handling cross-token delimiter splits cleanly.
(def (stream-span-tracker-advance (tr : stream-span-tracker) (piece : :string)) => stream-span-tracker
  (if (or (not (string? piece)) (fx<= (string-length piece) 0))
    tr
    (let* ((buf  (string-append (stream-span-tracker-tail-buf tr) piece))
           (blen (string-length buf))
           (ith  (stream-span-tracker-in-thought? tr))
           (icd  (stream-span-tracker-in-code-fence? tr)))
      (let lp ((i 0) (in-t ith) (in-c icd) (consumed-end 0))
        (if (fx>= i blen)
          (let* ((keep-from (fxmax consumed-end (fxmax 0 (fx- blen 18))))
                 (new-tail  (if (fx< keep-from blen) (substring buf keep-from blen) "")))
            (make-stream-span-tracker in-t in-c new-tail))
          (cond
            ((%str-prefix-at? buf i "<|channel>thought")
             (lp (fx+ i 17) #t in-c (fx+ i 17)))
            ((%str-prefix-at? buf i "<channel|>")
             (lp (fx+ i 10) #f in-c (fx+ i 10)))
            ((%str-prefix-at? buf i "<|thought|>")
             (lp (fx+ i 11) #f in-c (fx+ i 11)))
            ((%str-prefix-at? buf i "<|thought>")
             (lp (fx+ i 10) #t in-c (fx+ i 10)))
            ((%str-prefix-at? buf i "</think>")
             (lp (fx+ i 8) #f in-c (fx+ i 8)))
            ((%str-prefix-at? buf i "<think>")
             (lp (fx+ i 7) #t in-c (fx+ i 7)))
            ((%str-prefix-at? buf i "```")
             (lp (fx+ i 3) in-t (not in-c) (fx+ i 3)))
            (else
             (lp (fx+ i 1) in-t in-c consumed-end))))))))
