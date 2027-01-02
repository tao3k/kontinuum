;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Ceiling XXXIX First-Class Evidence Confidence Gradients, Conservative
;;; Epistemic Lifting, Bidirectional Round-Trip Grounding & PCC Quarantine Seal
;;; (`reasoning/evidence/confidence-gradient.ss`):
;;;   - Pure-Scheme, ZERO C/FFI, ZERO `Any`.
;;;   - Places Confidence Gradients (`credence-bp`, `gradient-bp`, `margin-bp`,
;;;     `modality`, `origin-trust`, `memory-tier`, `open-defeaters`, upstream
;;;     ASCENT Dusa `evidence-assess-calibration`) directly inside `Reasoning.evidence`
;;;     where they belong (`REQ-LECQC-3..5`, `Lean 4 Thm 3, 4, 5, 12`).
;;;   - Directly couples `Reasoning.evidence` (`store.ss`) with
;;;     `Reasoning.temporal-causality` (`causal-ir-kernel.ss`, `causal-cert-verifier.ss`).

(import :std/format
        (only-in :clan/poo/object .cc .def .mix .o .@ .ref)
        (only-in :clan/poo/mop .defgeneric .defmethod prototype)
        (only-in :clan/poo/type define-type Type. Record Function. Symbol String Bool List Object Exactly element?)
        (only-in :clan/poo/number Integer)
        "store.ss"
        :tao3k/kontinuum/reasoning/temporal-causality/causal-ir-kernel
        :tao3k/kontinuum/reasoning/temporal-causality/causal-dag-planner
        :tao3k/kontinuum/reasoning/temporal-causality/causal-abduction-loop
        :tao3k/kontinuum/reasoning/temporal-causality/causal-cert-verifier)

(export
  +DEFAULT-COLLAPSE-MARGIN-BP+
  (struct-out evidence-confidence-gradient)
  (struct-out conservative-lift-result)
  (struct-out round-trip-grounding-verdict)
  (struct-out pcc-evidence-seal-report)
  (struct-out cli-observation-report)
  (struct-out cli-reverify-discharge-report)
  evidence-gradient-authority-rank
  evidence-gradient-effective-credence-bp
  evidence-make-confidence-gradient
  evidence-update-confidence-gradient
  evidence-attach-defeater
  evidence-apply-gradient-to-world!
  evidence-conservative-lift-slot
  evidence-round-trip-grounding-audit
  evidence-endorse-and-seal-pcc!
  ;; CLOS-MOP Polymorphic Evidence Modality Hierarchy (Calibration 2 & 3!)
  EvidenceModalityBase.
  ExactEmpiricalEvidence.
  StatisticalPerfEvidence.
  NeuralHypothesisEvidence.
  evidence-modality-lcb-margin-bp
  evidence-modality-lcb-margin-bp$clos-generic
  evidence-modality-uncertainty-bp
  evidence-modality-uncertainty-bp$clos-generic
  evidence-modality-needs-remeasure?
  evidence-modality-needs-remeasure?$clos-generic
  evidence-ingest-cli-observation
  evidence-try-cli-reverify-discharge!
  ;; Sealed Zero-`Any` POO Contract & Prototype
  EvidenceGradientType
  EvidenceConfidenceGradientContract
  EvidenceConfidenceGradientEngine.
  derive-evidence-gradient-engine)

(declare (block) (standard-bindings) (extended-bindings))

(def +DEFAULT-COLLAPSE-MARGIN-BP+ 1500) ;; 15% top1-top2 credence margin required for point collapse

;; First-class Confidence Gradient owned by `Reasoning.evidence`.
(defstruct evidence-confidence-gradient
  ((slot-id             : :symbol)
   (subject             : :symbol)
   (pred                : :symbol)
   (top-val             : :t)
   (alt-val             : :t)
   (modality            : :symbol)   ;; `'observed | 'declared | 'inferred | 'estimated | 'unknown`
   (origin-trust        : :symbol)   ;; `'trusted-internal | 'untrusted-ingest`
   (memory-tier         : :symbol)   ;; `'recallable | 'quarantined`
   (raw-credence-bp     : :fixnum)   ;; 0..10000
   (prev-credence-bp    : :fixnum)   ;; 0..10000
   (gradient-bp         : :fixnum)   ;; `effective - prev` (positive = converging, negative = decaying)
   (margin-bp           : :fixnum)   ;; top1 - top2 credence gap in bp
   (open-defeaters      : :list)     ;; list of defeater strings
   (calibration-verdict : :symbol)   ;; `'promote | 'quarantine | 'reject`
   (authority-rank      : :fixnum)   ;; derived `0..3` (`Lean 4 Thm 3`)
   (effective-cred-bp   : :fixnum)   ;; clamped credence (`10000` if rank-3, `<= 7499` if defeated/uncalibrated)
   (provenance-digest   : :string))
  final: #t)

;; Outcome of Conservative Epistemic Lifting (`Lean 4 Thm 4`).
(defstruct conservative-lift-result
  ((mode            : :symbol)  ;; `'collapsed-point | 'lifted-multi-world | 'lifted-unknown`
   (slot-id         : :symbol)
   (point-val       : :t)
   (belief-branches : :list)    ;; list of `belief-branch` specs when lifted to multi-world
   (reason          : :string)
   (gradient        : evidence-confidence-gradient))
  final: #t)

;; Bidirectional Round-Trip Semantic Grounding Audit (`Lean 4 Thm 12`).
(defstruct round-trip-grounding-verdict
  ((grounded?         : :boolean)
   (mismatches        : :list)
   (escalate-to-lift? : :boolean)
   (cnl-back-translation : :string))
  final: #t)

;; Independent PCC Endorsement + EvidenceStore Seal + Quarantine Promotion Report (`Lean 4 Thm 5`).
(defstruct pcc-evidence-seal-report
  ((sealed?             : :boolean)
   (promoted?           : :boolean)
   (proposer            : :string)
   (endorser            : :string)
   (reason              : :string)
   (verdict             : pcc-verdict)
   (provenance-seal     : :t)
   (calibration-receipt : :t)
   (quarantine-decision : :t))
  final: #t)

(def (%clamp-bp (x : :fixnum)) => :fixnum
  (fxmax 0 (fxmin 10000 x)))

;; Canonical Evidence -> Authority Rank projection (`Lean 4 Thm 3`).
;; Defeated or uncalibrated evidence ALWAYS drops immediately to rank 0.
(def (evidence-gradient-authority-rank (modality : :symbol)
                                       (origin-trust : :symbol)
                                       (memory-tier : :symbol)
                                       (open-defeaters : :list)
                                       (calibration-verdict : :symbol)) => :fixnum
  (if (and (null? open-defeaters) (eq? calibration-verdict 'promote))
    (cond
      ((and (eq? modality 'observed)
            (eq? origin-trust 'trusted-internal)
            (eq? memory-tier 'recallable))
       +AUTHORITY-SYSTEM-TELEMETRY+)
      ((and (eq? modality 'declared) (eq? memory-tier 'recallable))
       +AUTHORITY-SIGNED-POLICY+)
      ((eq? modality 'inferred)
       +AUTHORITY-DISTILLED-RULE+)
      (else +AUTHORITY-NL-LIFTER+))
    +AUTHORITY-NL-LIFTER+))

(def (evidence-gradient-effective-credence-bp (rank : :fixnum)
                                              (raw-bp : :fixnum)
                                              (open-defeaters : :list)
                                              (calibration-verdict : :symbol)) => :fixnum
  (let ((clamped (%clamp-bp raw-bp)))
    (cond
      ((fx= rank +AUTHORITY-SYSTEM-TELEMETRY+) 10000)
      ((or (pair? open-defeaters) (not (eq? calibration-verdict 'promote)))
       (fxmin clamped 7499))
      (else (fxmin clamped 9500)))))

;; Construct an Evidence-backed Confidence Gradient, optionally running live upstream
;; `:gerbil-ascent` Dusa `evidence-assess-calibration` when `cal-input` is provided.
(def (evidence-make-confidence-gradient (slot-id : :symbol)
                                        (subject : :symbol)
                                        (pred : :symbol)
                                        top-val
                                        (alt-val : :t := #f)
                                        (modality : :symbol := 'estimated)
                                        (origin-trust : :symbol := 'untrusted-ingest)
                                        (memory-tier : :symbol := 'quarantined)
                                        (raw-credence-bp : :fixnum := 5500)
                                        (margin-bp : :fixnum := 1000)
                                        (open-defeaters : :list := '())
                                        (calibration-verdict : :symbol := 'promote)
                                        (provenance-digest : :string := "")
                                        (cal-input : :t := #f))
  (let* ((cal-rcpt (and (hash-table? cal-input)
                        (evidence-assess-calibration
                          (symbol->string slot-id) cal-input
                          (null? open-defeaters)
                          (eq? origin-trust 'trusted-internal)
                          "1:0:1:16")))
         (eff-cal (if cal-rcpt
                    (let ((v (hash-get cal-rcpt "verdict")))
                      (cond ((and (string? v) (string=? v "promote")) 'promote)
                            ((and (string? v) (string=? v "quarantine")) 'quarantine)
                            (else 'reject)))
                    calibration-verdict))
         (eff-dig (if (and cal-rcpt (string? (hash-get cal-rcpt "semantic_digest")))
                    (hash-get cal-rcpt "semantic_digest")
                    provenance-digest))
         (rank (evidence-gradient-authority-rank
                 modality origin-trust memory-tier open-defeaters eff-cal))
         (eff-bp (evidence-gradient-effective-credence-bp
                   rank raw-credence-bp open-defeaters eff-cal)))
    (make-evidence-confidence-gradient
      slot-id subject pred top-val alt-val
      modality origin-trust memory-tier
      (%clamp-bp raw-credence-bp) eff-bp 0
      (%clamp-bp margin-bp) open-defeaters eff-cal
      rank eff-bp eff-dig)))

;; Update an existing Confidence Gradient with fresh observation/probe evidence,
;; computing exact credence velocity `gradient-bp = new-eff - prev-eff`.
(def (evidence-update-confidence-gradient (g : evidence-confidence-gradient)
                                          new-top-val
                                          (new-raw-bp : :fixnum)
                                          (new-margin-bp : :fixnum)
                                          (new-modality : :t := #f)
                                          (new-trust : :t := #f)
                                          (new-tier : :t := #f)
                                          (new-defeaters : :t := 'keep)
                                          (new-cal : :t := #f))
  (let* ((mod (or new-modality (evidence-confidence-gradient-modality g)))
         (tr  (or new-trust (evidence-confidence-gradient-origin-trust g)))
         (tir (or new-tier (evidence-confidence-gradient-memory-tier g)))
         (dfs (if (eq? new-defeaters 'keep)
                (evidence-confidence-gradient-open-defeaters g)
                new-defeaters))
         (cal (or new-cal (evidence-confidence-gradient-calibration-verdict g)))
         (prev (evidence-confidence-gradient-effective-cred-bp g))
         (rank (evidence-gradient-authority-rank mod tr tir dfs cal))
         (eff  (evidence-gradient-effective-credence-bp rank new-raw-bp dfs cal))
         (grad (fx- eff prev)))
    (make-evidence-confidence-gradient
      (evidence-confidence-gradient-slot-id g)
      (evidence-confidence-gradient-subject g)
      (evidence-confidence-gradient-pred g)
      new-top-val
      (evidence-confidence-gradient-alt-val g)
      mod tr tir
      (%clamp-bp new-raw-bp) prev grad
      (%clamp-bp new-margin-bp) dfs cal
      rank eff
      (evidence-confidence-gradient-provenance-digest g))))

;; Immediately attach a defeater -> forces immediate demotion to rank 0 & credence <= 7499
;; (matches the Quint invariant discovered during formal model checking!).
(def (evidence-attach-defeater (g : evidence-confidence-gradient) (defeater : :string))
  (evidence-update-confidence-gradient
    g
    (evidence-confidence-gradient-top-val g)
    (evidence-confidence-gradient-raw-credence-bp g)
    (fxmin (evidence-confidence-gradient-margin-bp g) 500)
    #f #f 'quarantined
    (cons defeater (evidence-confidence-gradient-open-defeaters g))
    'quarantine))

(def (%rank->authority-sym (rank : :fixnum)) => :symbol
  (cond
    ((fx>= rank +AUTHORITY-SYSTEM-TELEMETRY+) 'system-telemetry)
    ((fx= rank +AUTHORITY-SIGNED-POLICY+)     'signed-policy)
    ((fx= rank +AUTHORITY-DISTILLED-RULE+)    'distilled-rule)
    (else                                     'nl-lifter-hypothesis)))

;; Project an Evidence Confidence Gradient directly into `causal-world` at its derived rank!
(def (evidence-apply-gradient-to-world! (w : causal-world)
                                        (g : evidence-confidence-gradient)
                                        (vt-start : :fixnum)
                                        (vt-end : :fixnum))
  (let ((auth-sym (%rank->authority-sym (evidence-confidence-gradient-authority-rank g)))
        (subj (evidence-confidence-gradient-subject g))
        (pred (evidence-confidence-gradient-pred g))
        (val  (evidence-confidence-gradient-top-val g))
        (prov (list 'evidence-gradient
                    (evidence-confidence-gradient-slot-id g)
                    (evidence-confidence-gradient-effective-cred-bp g)
                    (evidence-confidence-gradient-gradient-bp g))))
    (if (real? val)
      (causal-world-set-resource! w pred val auth-sym)
      (causal-world-assert-fact! w subj pred val vt-start vt-end auth-sym prov))))

;; Conservative Epistemic Lifting Gate (`Lean 4 Thm 4`):
;; Forbids argmax collapse whenever `margin-bp < collapse-threshold-bp`, OR
;; `open-defeaters` is non-empty, OR `calibration-verdict != 'promote`.
(def (evidence-conservative-lift-slot (g : evidence-confidence-gradient)
                                      (vt-start : :fixnum)
                                      (vt-end : :fixnum)
                                      (collapse-threshold-bp : :fixnum := +DEFAULT-COLLAPSE-MARGIN-BP+))
  (let* ((mod (evidence-confidence-gradient-modality g))
         (defs (evidence-confidence-gradient-open-defeaters g))
         (cal (evidence-confidence-gradient-calibration-verdict g))
         (mgn (evidence-confidence-gradient-margin-bp g))
         (eff (evidence-confidence-gradient-effective-cred-bp g))
         (subj (evidence-confidence-gradient-subject g))
         (pred (evidence-confidence-gradient-pred g))
         (v1 (evidence-confidence-gradient-top-val g))
         (v2 (evidence-confidence-gradient-alt-val g)))
    (cond
      ((eq? mod 'unknown)
       (make-conservative-lift-result
         'lifted-unknown (evidence-confidence-gradient-slot-id g) 'unknown '()
         "modality-unknown-forbids-point-collapse" g))
      ((or (pair? defs) (not (eq? cal 'promote)) (fx< mgn collapse-threshold-bp))
       (let* ((p1 (/ (exact->inexact (fxmax 1000 (fxmin 9000 eff))) 10000.0))
              (p2 (max 0.05 (- 1.0 p1)))
              (alt (if (not (eq? v2 #f)) v2 (if (eq? v1 'true) 'false 'true)))
              (mk-b (lambda (bid prob val)
                      (if (real? val)
                        (make-belief-branch bid prob '() (list (cons pred val)))
                        (make-belief-branch bid prob (list (list subj pred val vt-start vt-end)) '())))))
         (make-conservative-lift-result
           'lifted-multi-world
           (evidence-confidence-gradient-slot-id g)
           #f
           (list (mk-b 'w-primary p1 v1) (mk-b 'w-alt p2 alt))
           (format "conservative-lift: margin=%abp<%abp defeaters=%a cal=%a"
                   mgn collapse-threshold-bp (length defs) cal)
           g)))
      (else
       (make-conservative-lift-result
         'collapsed-point (evidence-confidence-gradient-slot-id g) v1 '()
         (format "collapsed-high-margin: margin=%abp rank=%a"
                 mgn (evidence-confidence-gradient-authority-rank g))
         g)))))

;; Bidirectional Round-Trip Semantic Grounding Gate (`Lean 4 Thm 12`):
;; Checks lifted IR facts/numbers against authoritative `rank-3` Evidence gradients AND
;; deterministic numeric/polarity anchors extracted from source NL.
;; `lifted-facts`: alist `((key . val) ...)` (e.g. `((wal_intact . true) (hsm_quorum . 1))`)
;; `anchors`:      alist `((key . expected-val) ...)` from deterministic NL/telemetry extractors
(def (evidence-round-trip-grounding-audit (lifted-facts : :list)
                                          (anchors : :list)
                                          (evidence-gradients : :list := '()))
  (let ((mismatches '())
        (cnl-parts '()))
    ;; 1. Check against deterministic NL/telemetry anchors
    (for-each
      (lambda (anc)
        (let* ((k (car anc))
               (want (cdr anc))
               (gotp (assq k lifted-facts)))
          (set! cnl-parts (cons (format "%a=%a" k want) cnl-parts))
          (cond
            ((not gotp)
             (set! mismatches (cons (format "round-trip-dropped-anchor: %a want=%a" k want) mismatches)))
            ((not (equal? (cdr gotp) want))
             (set! mismatches (cons (format "round-trip-polarity-or-numeric-flip: %a lifted=%a anchor=%a"
                                            k (cdr gotp) want)
                                    mismatches))))))
      anchors)
    ;; 2. Check against authoritative rank-3 Evidence gradients
    (for-each
      (lambda (g)
        (when (fx= (evidence-confidence-gradient-authority-rank g) +AUTHORITY-SYSTEM-TELEMETRY+)
          (let* ((k (evidence-confidence-gradient-pred g))
                 (want (evidence-confidence-gradient-top-val g))
                 (gotp (assq k lifted-facts)))
            (when (and gotp (not (equal? (cdr gotp) want)))
              (set! mismatches
                (cons (format "round-trip-rank3-evidence-contradiction: %a lifted=%a evidence=%a"
                              k (cdr gotp) want)
                      mismatches))))))
      evidence-gradients)
    (let ((ok? (null? mismatches)))
      (make-round-trip-grounding-verdict
        ok?
        (reverse mismatches)
        (not ok?)
        (if (null? cnl-parts)
          "CNL-GROUNDED: (no anchors)"
          (call-with-output-string
            (lambda (p)
              (display "CNL-GROUNDED:" p)
              (for-each (lambda (s) (display " " p) (display s p)) (reverse cnl-parts)))))))))

;; Independent PCC Endorsement + EvidenceStore Seal + Slice 51 Quarantine Promotion
;; (`Lean 4 Thm 5`: `proposer != endorser` enforced by real upstream `evidence-admit-quarantine-promotion`!).
(def (evidence-endorse-and-seal-pcc! (es : evidence-store)
                                     (w : causal-world)
                                     (actions : :list)
                                     (cert : proof-certificate)
                                     (qdig : :fixnum)
                                     (proposer : :string)
                                     (endorser : :string := +PCC-INDEPENDENT-ENDORSER-ID+)
                                     (open-defeaters : :list := '())
                                     (model-id : :string := "OpenJEV-4B-Q4_0"))
  (let* ((verdict (causal-verify-proof-certificate w actions cert))
         (pcc-ok? (pcc-verdict-valid? verdict))
         (vt (proof-certificate-vt cert))
         (ep (proof-certificate-world-epoch cert))
         (live-cut (format "valid-clock:%a|knowledge-clock:%a" vt ep))
         (prov-seal (evidence-store-build-provenance-seal
                      model-id "causal-ir-pcc-v1" "kontinuum-scheme-0ffi" ep))
         (prod (make-producer-digest 1 0 1 16))
         (cal-in (hash ("candidate_identity" (proof-certificate-cert-digest cert))
                       ("expected_artifact_digest" (proof-certificate-cert-digest cert))
                       ("receipt_artifact_digest" (proof-certificate-cert-digest cert))
                       ("command_receipt_verified" pcc-ok?)
                       ("hardware_receipt_verified" #t)
                       ("specification_verified" (pcc-verdict-complete-quotient? verdict))
                       ("bitemporal_cone_clean" (pcc-verdict-sound-waves? verdict))
                       ("taint_clean" (null? open-defeaters))
                       ("llm_claimed_pass" #t)
                       ("raw_score" (if pcc-ok? 100 0))))
         (cal-rcpt (evidence-assess-calibration
                     (format "pcc-cal-%a" qdig) cal-in
                     (pcc-verdict-sound-waves? verdict) (null? open-defeaters)
                     (producer-digest->string prod))))
    (cond
      ((not pcc-ok?)
       (make-pcc-evidence-seal-report
         #f #f proposer endorser "pcc-verification-failed" verdict prov-seal cal-rcpt #f))
      ((string=? proposer endorser)
       ;; Explicitly run real upstream Quarantine self-endorsement rejection!
       (let* ((_seal (evidence-store-seal!
                       es qdig prod vt ep (list "causal-ir-pcc") #t #t #t 1
                       (proof-certificate-cert-digest cert)
                       "causal-pcc" "valid-clock" "knowledge-clock" 'observed
                       'untrusted-ingest proposer open-defeaters
                       (hash-get cal-rcpt "semantic_digest") #t))
              (entry (evidence-store-get es qdig "causal-pcc")))
         (let-values (((_cand qdec)
                       (evidence-admit-quarantine-promotion
                         entry live-cut
                         (hash ("proposer" proposer)
                               ("endorser" endorser)
                               ("bound_cut" live-cut)))))
           (make-pcc-evidence-seal-report
             #t #f proposer endorser
             (or (hash-get qdec "reason") "self-endorsement-forbidden")
             verdict prov-seal cal-rcpt qdec))))
      (else
       ;; Seal into real EvidenceStore as untrusted-ingest candidate, then promote via
       ;; independent PCC endorser (`proposer != endorser`) through real Slice 51 gate!
       (let* ((_seal (evidence-store-seal!
                       es qdig prod vt ep (list "causal-ir-pcc") #t #t #t 1
                       (proof-certificate-cert-digest cert)
                       "causal-pcc" "valid-clock" "knowledge-clock" 'observed
                       'untrusted-ingest proposer open-defeaters
                       (hash-get cal-rcpt "semantic_digest") #f))
              (entry (evidence-store-get es qdig "causal-pcc")))
         (let-values (((_cand qdec)
                       (evidence-admit-quarantine-promotion
                         entry live-cut
                         (hash ("proposer" proposer)
                               ("endorser" endorser)
                               ("bound_cut" live-cut)))))
           (let ((prom? (eq? (hash-get qdec "promoted") #t)))
             (make-pcc-evidence-seal-report
               #t prom? proposer endorser
               (or (hash-get qdec "reason") (if prom? "promoted" "quarantined"))
               verdict prov-seal cal-rcpt qdec))))))))

;; ============================================================================
;; CLOS-MOP Polymorphic Evidence Modalities (Calibrations 2 & 3)
;; ============================================================================

(defstruct cli-observation-report
  ((modality-id      : :symbol)
   (gradient         : evidence-confidence-gradient)
   (lcb-margin-bp    : :fixnum)
   (uncertainty-bp   : :fixnum)
   (needs-remeasure? : :boolean)
   (probe-spec       : :t)
   (pareto-ev-info   : :list))
  final: #t)

(defstruct cli-reverify-discharge-report
  ((discharged?     : :boolean)
   (gpu-invoked?    : :boolean)
   (updated-gradient : evidence-confidence-gradient)
   (reason          : :string))
  final: #t)

(.def EvidenceModalityBase.
  modality-id:           'base-evidence
  collapse-threshold-bp: +DEFAULT-COLLAPSE-MARGIN-BP+)

(.def (ExactEmpiricalEvidence. self [EvidenceModalityBase.])
  modality-id: 'observed-exact)

(.def (StatisticalPerfEvidence. self [EvidenceModalityBase.])
  modality-id: 'observed-statistical)

(.def (NeuralHypothesisEvidence. self [EvidenceModalityBase.])
  modality-id: 'neural-hypothesis)

(.defgeneric evidence-modality-lcb-margin-bp (mod-proto obs))
(.defgeneric evidence-modality-uncertainty-bp (mod-proto obs))
(.defgeneric evidence-modality-needs-remeasure? (mod-proto obs))

(def (%obs-num obs key def-v)
  (let ((p (assq key obs)))
    (if (and p (real? (cdr p))) (cdr p) def-v)))

(def (%obs-bool obs key def-v)
  (let ((p (assq key obs)))
    (if p (eq? (cdr p) #t) def-v)))

;; Exact deterministic CLI evidence (exit=0, 0-ULP, CBMC pass): 1-shot authoritative!
(.defmethod (evidence-modality-lcb-margin-bp (mod-proto (prototype ExactEmpiricalEvidence.)) obs)
  (if (and (%obs-bool obs 'exit-ok? #f) (%obs-bool obs 'zero-ulp? #t)) 10000 0))

(.defmethod (evidence-modality-uncertainty-bp (mod-proto (prototype ExactEmpiricalEvidence.)) obs)
  0)

(.defmethod (evidence-modality-needs-remeasure? (mod-proto (prototype ExactEmpiricalEvidence.)) obs)
  #f)

;; Statistical performance CLI evidence (Calibration 2, `Lean 4 Thm 14`):
;; Computes conservative Lower-Confidence-Bound net speedup vs parent baseline:
;;   `baseline_lcb = baseline - half_ci`, `cand_ucb = cand + half_ci`
;;   `lcb_net_gain_bp = floor(((baseline_lcb - cand_ucb) / baseline) * 10000)`.
;; If net gain falls inside thermal noise band (`< collapse-threshold-bp`), blocks
;; premature promotion and requests a cheap CLI re-measure probe (`VoI > 0`)!
(.defmethod (evidence-modality-lcb-margin-bp (mod-proto (prototype StatisticalPerfEvidence.)) obs)
  (let* ((base (%obs-num obs 'baseline-ns 0.0))
         (cand (%obs-num obs 'cand-ns base))
         (ci   (%obs-num obs 'half-ci-ns 0.0)))
    (if (<= base 0.0)
      0
      (let* ((base-lcb (- base ci))
             (cand-ucb (+ cand ci))
             (net-gain (- base-lcb cand-ucb))
             (bp (inexact->exact (floor (* (/ net-gain base) 10000.0)))))
        (fxmax 0 (fxmin 10000 bp))))))

(.defmethod (evidence-modality-uncertainty-bp (mod-proto (prototype StatisticalPerfEvidence.)) obs)
  (let* ((base (%obs-num obs 'baseline-ns 0.0))
         (ci   (%obs-num obs 'half-ci-ns 0.0)))
    (if (<= base 0.0)
      10000
      (fxmax 0 (fxmin 10000 (inexact->exact (floor (* (/ (* 2.0 ci) base) 10000.0))))))))

(.defmethod (evidence-modality-needs-remeasure? (mod-proto (prototype StatisticalPerfEvidence.)) obs)
  (let ((mgn (evidence-modality-lcb-margin-bp mod-proto obs))
        (thr (.@ mod-proto collapse-threshold-bp)))
    (fx< mgn thr)))

;; Neural hypothesis modality (LLM proposer): quarantined rank-0!
(.defmethod (evidence-modality-lcb-margin-bp (mod-proto (prototype NeuralHypothesisEvidence.)) obs)
  (inexact->exact (floor (%obs-num obs 'margin-bp 0.0))))

(.defmethod (evidence-modality-uncertainty-bp (mod-proto (prototype NeuralHypothesisEvidence.)) obs)
  (fxmax 0 (fx- 10000 (inexact->exact (floor (%obs-num obs 'margin-bp 0.0))))))

(.defmethod (evidence-modality-needs-remeasure? (mod-proto (prototype NeuralHypothesisEvidence.)) obs)
  (fx< (evidence-modality-lcb-margin-bp mod-proto obs) (.@ mod-proto collapse-threshold-bp)))

;; Ingest a CLI / sandbox observation via CLOS-MOP `mod-proto`, producing an
;; Evidence Confidence Gradient + Empirical Defeater (on regression/failure) +
;; `pareto-ev-info` ready for `LexicographicLCBParetoPolicy.`!
(def (evidence-ingest-cli-observation mod-proto
                                      (slot-id : :symbol)
                                      (subject : :symbol)
                                      (pred : :symbol)
                                      (obs : :list)
                                      (prev-grad : :t := #f))
  (let* ((lcb-mgn  (evidence-modality-lcb-margin-bp mod-proto obs))
         (unc-bp   (evidence-modality-uncertainty-bp mod-proto obs))
         (remeas?  (evidence-modality-needs-remeasure? mod-proto obs))
         (mod-id   (.@ mod-proto modality-id))
         (exit-ok? (%obs-bool obs 'exit-ok? #t))
         (ulp-ok?  (%obs-bool obs 'zero-ulp? #t))
         (base-ns  (%obs-num obs 'baseline-ns 100.0))
         (cand-ns  (%obs-num obs 'cand-ns base-ns))
         (speedup-bp (if (> base-ns 0.0)
                       (inexact->exact (floor (* (/ (- base-ns cand-ns) base-ns) 10000.0)))
                       0))
         (failed?  (or (not exit-ok?) (not ulp-ok?)
                       (and (eq? mod-id 'observed-statistical) (fx< speedup-bp 0))))
         (defs     (cond
                     ((not exit-ok?) (list "cli-exit-nonzero-defeater"))
                     ((not ulp-ok?)  (list "cli-ulp-drift-defeater"))
                     ((and (eq? mod-id 'observed-statistical) (fx< speedup-bp 0))
                      (list "cli-perf-regression-defeater"))
                     (else '())))
         (promoted? (and (null? defs)
                         (not remeas?)
                         (or (eq? mod-id 'observed-exact) (eq? mod-id 'observed-statistical))))
         (grad
          (if (evidence-confidence-gradient? prev-grad)
            (evidence-update-confidence-gradient
              prev-grad (if failed? 'false 'true)
              (if promoted? 10000 (fxmax 2000 lcb-mgn))
              lcb-mgn
              (if (eq? mod-id 'neural-hypothesis) 'estimated 'observed)
              (if (eq? mod-id 'neural-hypothesis) 'untrusted-ingest 'trusted-internal)
              (if promoted? 'recallable 'quarantined)
              defs
              (if promoted? 'promote 'quarantine))
            (evidence-make-confidence-gradient
              slot-id subject pred (if failed? 'false 'true) (if failed? 'true 'false)
              (if (eq? mod-id 'neural-hypothesis) 'estimated 'observed)
              (if (eq? mod-id 'neural-hypothesis) 'untrusted-ingest 'trusted-internal)
              (if promoted? 'recallable 'quarantined)
              (if promoted? 10000 (fxmax 2000 lcb-mgn))
              lcb-mgn defs (if promoted? 'promote 'quarantine))))
         (eff-grad-bp (if (eq? mod-id 'observed-statistical)
                        speedup-bp
                        (evidence-confidence-gradient-gradient-bp grad)))
         (p-info (list (cons 'recallable? promoted?)
                       (cons 'defeaters (length defs))
                       (cons 'credence-bp (evidence-confidence-gradient-effective-cred-bp grad))
                       (cons 'gradient-bp eff-grad-bp)
                       (cons 'uncertainty-bp unc-bp))))
    (make-cli-observation-report
      mod-id grad lcb-mgn unc-bp remeas?
      (and remeas? (format "CLI-REMEASURE-PROBE: rerun %a (lcb_margin=%abp < %abp, unc=%abp)"
                           slot-id lcb-mgn (.@ mod-proto collapse-threshold-bp) unc-bp))
      p-info)))

;; Calibration 3 (`Lean 4 Thm 15`): Zero-LLM CLI Re-Verification Short-Circuit!
;; When an upstream edit attaches `open-defeaters` to a sealed Evidence gradient,
;; run its deterministic CLI verifier FIRST (`gpu-invoked? = #f`). If it still
;; passes, discharge all defeaters in-place without waking the LLM!
(def (evidence-try-cli-reverify-discharge! (g : evidence-confidence-gradient)
                                           (reverify-cli-fn : :procedure))
  (if (null? (evidence-confidence-gradient-open-defeaters g))
    (make-cli-reverify-discharge-report #t #f g "no-open-defeaters")
    (let* ((err-msg #f)
           (ok? (with-catch
                  (lambda (e)
                    (set! err-msg (if (error? e) (error-message e) "cli-reverify-exception"))
                    #f)
                  (lambda () (eq? (reverify-cli-fn) #t)))))
      (if ok?
        (let ((restored (evidence-update-confidence-gradient
                          g (evidence-confidence-gradient-top-val g)
                          10000 10000 'observed 'trusted-internal 'recallable '() 'promote)))
          (make-cli-reverify-discharge-report
            #t #f restored "cli-reverify-passed-defeater-discharged-zero-llm"))
        (make-cli-reverify-discharge-report
          #f #f g (if (string? err-msg)
                    (string-append "cli-reverify-error: " err-msg)
                    "cli-reverify-failed-escalate-to-abduction"))))))

;; ============================================================================
;; Sealed Zero-`Any` `:clan/poo/type` Contract & Composable Prototype
;; ============================================================================

(define-type (EvidenceGradientType @ Type.)
  .element?: evidence-confidence-gradient?)

(define-type EvidenceConfidenceGradientContract
  (.cc (Record engine-id: [Symbol]
               zero-ffi?: [(Exactly #t)]
               default-collapse-margin-bp: [Integer]
               exact-modality: [Object]
               stat-modality: [Object]
               neural-modality: [Object]
               make-gradient: [(.cc Function. inputs: [Symbol Symbol Symbol Object] outputs: [EvidenceGradientType])]
               conservative-lift: [(.cc Function. inputs: [EvidenceGradientType Integer Integer] optional: [Integer] outputs: [Object])]
               round-trip-audit: [(.cc Function. inputs: [List List] optional: [List] outputs: [Object])]
               ingest-cli: [(.cc Function. inputs: [Object Symbol Symbol Symbol List] optional: [Object] outputs: [Object])]
               cli-reverify-discharge!: [(.cc Function. inputs: [EvidenceGradientType Object] outputs: [Object])])
       identity: 'reasoning/evidence/confidence-gradient-contract
       sealed: #t))

(.def EvidenceConfidenceGradientEngine.
  engine-id: 'evidence-confidence-gradient-and-quarantine-engine
  zero-ffi?: #t
  default-collapse-margin-bp: +DEFAULT-COLLAPSE-MARGIN-BP+
  exact-modality: ExactEmpiricalEvidence.
  stat-modality: StatisticalPerfEvidence.
  neural-modality: NeuralHypothesisEvidence.
  make-gradient: evidence-make-confidence-gradient
  conservative-lift: evidence-conservative-lift-slot
  round-trip-audit: evidence-round-trip-grounding-audit
  ingest-cli: evidence-ingest-cli-observation
  cli-reverify-discharge!: evidence-try-cli-reverify-discharge!)

(def (derive-evidence-gradient-engine (overlay :~ (lambda (x) (element? Object x))))
  (let ((derived (.mix overlay EvidenceConfidenceGradientEngine.)))
    (unless (element? EvidenceConfidenceGradientContract derived)
      (error "derive-evidence-gradient-engine: violates EvidenceConfidenceGradientContract" derived))
    derived))
