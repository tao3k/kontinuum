;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Dual-layer Gerbil v0.19 final structs & sealed POO scope contract (ADR-0005)
;;; for Kontinuum's four-plane Live Evolution + Marlin-class Bi-Temporal Causal
;;; Thinking-Bypass engine boundary.

(import (only-in :clan/poo/object .cc force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Bool String Symbol List Or Exactly element?)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/time/types
                 AgenticAILabTemporalAxes)
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/evidence/types
                 PooFlowEvidenceUseAudit))

(export (struct-out producer-digest)
        (struct-out candidate-envelope)
        (struct-out kv-root-descriptor)
        (struct-out bitemporal-cut)
        (struct-out temporal-event)
        (struct-out causal-evidence-node)
        (struct-out epoch-handle)
        (struct-out epoch-reply)
        (struct-out marlin-tier-decision)
        (struct-out qualification-receipt)
        (struct-out metal-qualification-result)
        (struct-out context-graph-evidence)
        (struct-out evidence-weights)
        (struct-out candidate-metrics)
        (struct-out calibration-report)
        (struct-out quarantine-promotion-result)
        (struct-out marlin-dispatch-reconciliation)
        ProducerDigestType
        CandidateEnvelopeType
        KvRootDescriptorType
        BiTemporalCutType
        TemporalEventType
        CausalEvidenceNodeType
        EpochHandleType
        EpochReplyType
        MarlinTierDecisionType
        QualificationReceiptType
        MetalQualificationResultType
        ContextGraphEvidenceType
        EvidenceWeightsType
        CandidateMetricsType
        CalibrationReportType
        QuarantinePromotionResultType
        MarlinDispatchReconciliationType
        MaybeStringType
        CanonicalClientRouteType
        ObservabilityRouteType
        AdmittedServerRouteType
        FactUpdateItemType
        ContextGraphEnvelopeType
        CausalContextEnvelopeType
        CanonicalOpenAIGenerateRequestType
        CompilerEvolutionScopeType
        ;; Hardened domain predicates & O(1) envelope validators
        evolution-target-plane?
        evolution-trust-domain?
        marlin-tier-symbol?
        qualification-route-symbol?
        qualification-status-symbol?
        calibration-verdict-symbol?
        quarantine-memory-tier-symbol?
        admitted-server-route?
        context-graph-wire-format?
        producer-digest-valid?
        candidate-envelope-valid?
        kv-root-descriptor-valid?
        bitemporal-cut-valid?
        marlin-tier-decision-valid?
        qualification-receipt-valid?
        calibration-report-valid?
        quarantine-promotion-result-valid?)

(defstruct producer-digest
  ((weights-id   : :fixnum)
   (prefix-layer : :fixnum)
   (numeric-mode : :fixnum)   ; 1 = 0-ULP deterministic, 0 = fast-path non-det
   (kv-layout    : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#producer-digest)

(defstruct candidate-envelope
  ((artifact-sha256       : :string)
   (target-plane          : :symbol)   ; 'grammar | 'policy | 'graph-region | 'native-kernel
   (trust-domain          : :symbol)   ; 'managed-logic | 'native-prod | 'native-eval
   (certified?            : :boolean)
   (parser-rev            : :fixnum)
   (extra-workspace-cells : :fixnum)
   (producer              : producer-digest)
   (affected-keys         : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#candidate-envelope)

(defstruct kv-root-descriptor
  ((root-id     : :fixnum)
   (producer    : producer-digest)
   (token-count : :fixnum)
   (readable?   : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#kv-root-descriptor)

(defstruct bitemporal-cut
  ((valid-time     : :fixnum)
   (knowledge-time : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#bitemporal-cut)

(defstruct temporal-event
  ((subject-key    : :fixnum)
   (valid-time     : :fixnum)
   (knowledge-time : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#temporal-event)

(defstruct causal-evidence-node
  ((evidence-id     : :fixnum)
   (query-digest    : :fixnum)
   (lineage-root-id : :fixnum)
   (producer        : producer-digest)
   (sealed-cut      : bitemporal-cut)
   (dep-keys        : :list)
   (taint-clean?    : :boolean)
   (from-0ulp?      : :boolean)
   payload)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#causal-evidence-node)

(defstruct epoch-handle
  ((epoch-id        : :fixnum)
   (revision-digest : :string)
   (parser-rev      : :fixnum)
   (producer        : producer-digest)
   (trust-domain    : :symbol)
   (certified?      : :boolean)
   (workspace-cells : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epoch-handle)

(defstruct epoch-reply
  ((actor-id      : :fixnum)
   (branch-id     : :fixnum)
   (epoch-id      : :fixnum)
   (parser-rev    : :fixnum)
   payload)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epoch-reply)

(defstruct marlin-tier-decision
  ((selected-tier     : :symbol)   ; 'tier-bypass | 'tier-linear-delta | 'tier-full-cold | 'tier-decline
   (admissible-tiers  : :list)
   (cone-dirty?       : :boolean)
   (thinking-tokens   : :fixnum)
   (tokens-saved      : :fixnum)
   bypass-payload)
  transparent: #t
  final: #t
  id: tao3k/kontinuum#marlin-tier-decision)

(defstruct qualification-receipt
  ((artifact-sha256  : :string)
   (selected-route   : :symbol)    ; 'live-reuse-kv | 'live-recompute-kv | 'quiescent-reuse-kv | 'isolated-eval | 'decline
   (admissible-routes : :list)
   (published-epoch  : :fixnum)
   (kv-reusable?     : :boolean)
   (peer-budget-ok?  : :boolean)
   (worker-healthy?  : :boolean)
   (status           : :symbol))   ; 'published | 'sandboxed | 'declined
  transparent: #t
  final: #t
  id: tao3k/kontinuum#qualification-receipt)

(defstruct metal-qualification-result
  ((status          : :symbol)   ; 'qualified-0ulp | 'diff-mismatch | 'compile-failed | 'worker-broken | 'weight-mutated-fault | 'gpu-fault | 'metal-unavailable
   (exact-0ulp?     : :boolean)
   (weight-intact?  : :boolean)
   (worker-healthy? : :boolean)
   (compile-us      : :integer)
   (baseline-us     : :integer)
   (candidate-us    : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#metal-qualification-result)

(defstruct context-graph-evidence
  ((expected-sha      : :string)
   (receipt-sha       : :string)
   (expected-producer : producer-digest)
   (receipt-producer  : producer-digest)
   (cmd-receipt-ok?   : :boolean)
   (hw-receipt-ok?    : :boolean)
   (user-spec-ok?     : :boolean)
   (bitemporal-clean? : :boolean)
   (taint-clean?      : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#context-graph-evidence)

(defstruct evidence-weights
  ((w-token-saving  : :fixnum)
   (w-latency-gain  : :fixnum)
   (w-kv-reuse      : :fixnum)
   (w-peer-headroom : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#evidence-weights)

(defstruct candidate-metrics
  ((token-saving   : :fixnum)
   (latency-gain   : :fixnum)
   (kv-reuse-bonus : :fixnum)
   (peer-headroom  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#candidate-metrics)

(defstruct calibration-report
  ((verdict               : :symbol)   ; 'promote | 'calibrated-reject | 'decline
   (admissible-verdicts   : :list)
   (hallucination-caught? : :boolean)
   (effective-score       : :integer)
   (broken-edges          : :list)
   (dusa-provenance       : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#calibration-report)

(defstruct quarantine-promotion-result
  ((promoted?      : :boolean)
   (reason         : :symbol)
   (memory-tier    : :symbol)   ; 'quarantined | 'recallable | 'rejected
   (recalled-count : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#quarantine-promotion-result)

(defstruct marlin-dispatch-reconciliation
  ((dispatch-admitted? : :boolean)
   (abi-vector-len     : :fixnum)
   (reconciled?        : :boolean)
   (reason             : :symbol)
   (fencing-epoch      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#marlin-dispatch-reconciliation)

;;; ── O(1) Domain Sets & Fail-Closed Structural Validators ────────────────

(def (%make-symbol-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def (%make-string-set strs)
  (let ((ht (make-hash-table)))
    (for-each (lambda (s) (hash-put! ht s #t)) strs)
    ht))

(def +evolution-target-planes+
  (%make-symbol-set '(grammar policy graph-region native-kernel)))

(def +evolution-trust-domains+
  (%make-symbol-set '(managed-logic native-prod native-eval)))

(def +marlin-tiers+
  (%make-symbol-set '(tier-bypass tier-linear-delta tier-full-cold tier-decline)))

(def +qualification-routes+
  (%make-symbol-set '(live-reuse-kv live-recompute-kv quiescent-reuse-kv isolated-eval decline)))

(def +qualification-statuses+
  (%make-symbol-set '(published sandboxed declined)))

(def +calibration-verdicts+
  (%make-symbol-set '(promote calibrated-reject decline)))

(def +quarantine-memory-tiers+
  (%make-symbol-set '(quarantined recallable rejected)))

(def +context-graph-wire-formats+
  (%make-string-set '("compact-canonical" "sorted-json" "canonical-sexpr")))

(def +admitted-server-routes+
  (%make-string-set '("/v1/chat/completions" "/v1/completions" "/health" "/v1/models" "/metrics")))

;; Private sentinel avoids double hash lookup (hash-key? + hash-get) on optional fields.
(def +evolution-missing-field+ (gensym 'evolution-missing))

(def (evolution-target-plane? v) => :boolean
  (if (and (symbol? v) (hash-get +evolution-target-planes+ v)) #t #f))

(def (evolution-trust-domain? v) => :boolean
  (if (and (symbol? v) (hash-get +evolution-trust-domains+ v)) #t #f))

(def (marlin-tier-symbol? v) => :boolean
  (if (and (symbol? v) (hash-get +marlin-tiers+ v)) #t #f))

(def (qualification-route-symbol? v) => :boolean
  (if (and (symbol? v) (hash-get +qualification-routes+ v)) #t #f))

(def (qualification-status-symbol? v) => :boolean
  (if (and (symbol? v) (hash-get +qualification-statuses+ v)) #t #f))

(def (calibration-verdict-symbol? v) => :boolean
  (if (and (symbol? v) (hash-get +calibration-verdicts+ v)) #t #f))

(def (quarantine-memory-tier-symbol? v) => :boolean
  (if (and (symbol? v) (hash-get +quarantine-memory-tiers+ v)) #t #f))

(def (context-graph-wire-format? v) => :boolean
  (if (and (string? v) (hash-get +context-graph-wire-formats+ v)) #t #f))

(def (admitted-server-route? v) => :boolean
  (if (and (string? v) (hash-get +admitted-server-routes+ v)) #t #f))

(def (%nonempty-string? v) => :boolean
  (and (string? v) (fx> (string-length v) 0)))

(def (%nonneg-fixnum? v) => :boolean
  (and (fixnum? v) (fx>= v 0)))

(def (producer-digest-valid? v) => :boolean
  (and (producer-digest? v)
       (%nonneg-fixnum? (producer-digest-weights-id v))
       (%nonneg-fixnum? (producer-digest-prefix-layer v))
       (let ((nm (producer-digest-numeric-mode v)))
         (and (fixnum? nm) (or (fx= nm 0) (fx= nm 1))))
       (%nonneg-fixnum? (producer-digest-kv-layout v))))

(def (candidate-envelope-valid? v) => :boolean
  (and (candidate-envelope? v)
       (%nonempty-string? (candidate-envelope-artifact-sha256 v))
       (evolution-target-plane? (candidate-envelope-target-plane v))
       (evolution-trust-domain? (candidate-envelope-trust-domain v))
       (boolean? (candidate-envelope-certified? v))
       (%nonneg-fixnum? (candidate-envelope-parser-rev v))
       (%nonneg-fixnum? (candidate-envelope-extra-workspace-cells v))
       (producer-digest-valid? (candidate-envelope-producer v))
       (list? (candidate-envelope-affected-keys v))))

(def (kv-root-descriptor-valid? v) => :boolean
  (and (kv-root-descriptor? v)
       (%nonneg-fixnum? (kv-root-descriptor-root-id v))
       (producer-digest-valid? (kv-root-descriptor-producer v))
       (%nonneg-fixnum? (kv-root-descriptor-token-count v))
       (boolean? (kv-root-descriptor-readable? v))))

(def (bitemporal-cut-valid? v) => :boolean
  (and (bitemporal-cut? v)
       (%nonneg-fixnum? (bitemporal-cut-valid-time v))
       (%nonneg-fixnum? (bitemporal-cut-knowledge-time v))))

(def (marlin-tier-decision-valid? v) => :boolean
  (if (and (marlin-tier-decision? v)
           (marlin-tier-symbol? (marlin-tier-decision-selected-tier v))
           (list? (marlin-tier-decision-admissible-tiers v))
           (boolean? (marlin-tier-decision-cone-dirty? v))
           (%nonneg-fixnum? (marlin-tier-decision-thinking-tokens v))
           (%nonneg-fixnum? (marlin-tier-decision-tokens-saved v))
           (let lp ((xs (marlin-tier-decision-admissible-tiers v)))
             (cond ((null? xs) #t)
                   ((marlin-tier-symbol? (car xs)) (lp (cdr xs)))
                   (else #f))))
    #t #f))

(def (qualification-receipt-valid? v) => :boolean
  (if (and (qualification-receipt? v)
           (%nonempty-string? (qualification-receipt-artifact-sha256 v))
           (qualification-route-symbol? (qualification-receipt-selected-route v))
           (list? (qualification-receipt-admissible-routes v))
           (%nonneg-fixnum? (qualification-receipt-published-epoch v))
           (boolean? (qualification-receipt-kv-reusable? v))
           (boolean? (qualification-receipt-peer-budget-ok? v))
           (boolean? (qualification-receipt-worker-healthy? v))
           (qualification-status-symbol? (qualification-receipt-status v))
           (let lp ((xs (qualification-receipt-admissible-routes v)))
             (cond ((null? xs) #t)
                   ((qualification-route-symbol? (car xs)) (lp (cdr xs)))
                   (else #f))))
    #t #f))

(def (calibration-report-valid? v) => :boolean
  (if (and (calibration-report? v)
           (calibration-verdict-symbol? (calibration-report-verdict v))
           (list? (calibration-report-admissible-verdicts v))
           (boolean? (calibration-report-hallucination-caught? v))
           (exact-integer? (calibration-report-effective-score v))
           (list? (calibration-report-broken-edges v))
           (list? (calibration-report-dusa-provenance v))
           (let lp ((xs (calibration-report-admissible-verdicts v)))
             (cond ((null? xs) #t)
                   ((calibration-verdict-symbol? (car xs)) (lp (cdr xs)))
                   (else #f))))
    #t #f))

(def (quarantine-promotion-result-valid? v) => :boolean
  (and (quarantine-promotion-result? v)
       (boolean? (quarantine-promotion-result-promoted? v))
       (symbol? (quarantine-promotion-result-reason v))
       (quarantine-memory-tier-symbol? (quarantine-promotion-result-memory-tier v))
       (%nonneg-fixnum? (quarantine-promotion-result-recalled-count v))))

(define-type (ProducerDigestType @ Type.) .element?: producer-digest-valid?)
(define-type (CandidateEnvelopeType @ Type.) .element?: candidate-envelope-valid?)
(define-type (KvRootDescriptorType @ Type.) .element?: kv-root-descriptor-valid?)
(define-type (BiTemporalCutType @ Type.) .element?: bitemporal-cut-valid?)
(define-type (TemporalEventType @ Type.) .element?: temporal-event?)
(define-type (CausalEvidenceNodeType @ Type.) .element?: causal-evidence-node?)
(define-type (EpochHandleType @ Type.) .element?: epoch-handle?)
(define-type (EpochReplyType @ Type.) .element?: epoch-reply?)
(define-type (MarlinTierDecisionType @ Type.) .element?: marlin-tier-decision-valid?)
(define-type (QualificationReceiptType @ Type.) .element?: qualification-receipt-valid?)
(define-type (MetalQualificationResultType @ Type.) .element?: metal-qualification-result?)
(define-type (ContextGraphEvidenceType @ Type.) .element?: context-graph-evidence?)
(define-type (EvidenceWeightsType @ Type.) .element?: evidence-weights?)
(define-type (CandidateMetricsType @ Type.) .element?: candidate-metrics?)
(define-type (CalibrationReportType @ Type.) .element?: calibration-report-valid?)
(define-type (QuarantinePromotionResultType @ Type.) .element?: quarantine-promotion-result-valid?)
(define-type (MarlinDispatchReconciliationType @ Type.) .element?: marlin-dispatch-reconciliation?)
(define-type MaybeStringType (Or String (Exactly #f)))

(define-type (EpochStoreRefType @ Type.)
  .element?: (lambda (v) (and (not (null? v)) (not (boolean? v)))))
(define-type (OneshotCellRefType @ Type.)
  .element?: (lambda (v) (and (not (null? v)) (not (boolean? v)))))
(define-type (ActorAdoptResultType @ Type.)
  .element?: (lambda (v)
               (and (pair? v)
                    (let ((tag (car v)))
                      (or (eq? tag 'adopted) (eq? tag 'rejected))))))
(define-type (BypassPayloadType @ Type.)
  .element?: (lambda (v) (or (boolean? v) (string? v) (symbol? v) (pair? v) (hash-table? v))))
(define-type (CandidatePoolEntryType @ Type.)
  .element?: (lambda (v)
               (and (list? v)
                    (= (length v) 4)
                    (symbol? (car v))
                    (boolean? (cadr v))
                    (context-graph-evidence? (caddr v))
                    (candidate-metrics? (cadddr v)))))
(define-type (RankedCandidateType @ Type.)
  .element?: (lambda (v) (and (pair? v) (symbol? (car v)) (exact-integer? (cdr v)))))
(define-type (DusaProvenanceEntryType @ Type.)
  .element?: (lambda (v) (or (pair? v) (symbol? v) (vector? v))))
(define-type (VoidOrBoolType @ Type.)
  .element?: (lambda (v) (or (void? v) (boolean? v))))

;;; ── Sealed Canonical OpenAI Entrypoint Type Contract (Zero `Any`) ───────
;;; Formally closes the HTTP transport surface so no agent or contributor can
;;; add routes outside standard OpenAI `/v1/chat/completions` & `/v1/completions`
;;; (plus observability and frozen legacy benchmark shims).

(define-type CanonicalClientRouteType
  (Or (Exactly "/v1/chat/completions")
      (Exactly "/v1/completions")))

(define-type ObservabilityRouteType
  (Or (Exactly "/health")
      (Exactly "/v1/models")
      (Exactly "/metrics")))

(define-type AdmittedServerRouteType
  (Or CanonicalClientRouteType
      ObservabilityRouteType))

(def (%opt-bool-field? ht key)
  (let ((val (hash-ref ht key +evolution-missing-field+)))
    (or (eq? val +evolution-missing-field+) (boolean? val))))

(def (%opt-int-field? ht key)
  (let ((val (hash-ref ht key +evolution-missing-field+)))
    (or (eq? val +evolution-missing-field+) (exact-integer? val))))

(def (%opt-nonneg-int-field? ht key)
  (let ((val (hash-ref ht key +evolution-missing-field+)))
    (or (eq? val +evolution-missing-field+) (and (exact-integer? val) (>= val 0)))))

(def (%valid-fact-id? v)
  (or (and (string? v) (fx> (string-length v) 0))
      (exact-integer? v)))

(def (%producer-digest-map? pd)
  (and (hash-table? pd)
       (%opt-nonneg-int-field? pd "weights_id")
       (%opt-nonneg-int-field? pd "prefix_layer")
       (let ((nm (hash-ref pd "numeric_mode" +evolution-missing-field+)))
         (or (eq? nm +evolution-missing-field+)
             (and (exact-integer? nm) (or (= nm 0) (= nm 1)))))
       (%opt-nonneg-int-field? pd "kv_layout")))

(define-type (FactUpdateItemType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (let ((id-val (hash-ref v "id" +evolution-missing-field+))
               (sk-val (hash-ref v "subject_key" +evolution-missing-field+)))
           (or (and (not (eq? id-val +evolution-missing-field+)) (%valid-fact-id? id-val))
               (and (not (eq? sk-val +evolution-missing-field+)) (%valid-fact-id? sk-val))))
         (%opt-bool-field? v "valid")
         (%opt-bool-field? v "retract")
         (%opt-nonneg-int-field? v "valid_time")
         (%opt-nonneg-int-field? v "knowledge_time"))))

(define-type (ContextGraphEnvelopeType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (%nonempty-string? (hash-ref v "root_id" #f))
         (let ((nodes (hash-ref v "nodes" +evolution-missing-field+)))
           (or (eq? nodes +evolution-missing-field+) (list? nodes)))
         (let ((wf (hash-ref v "wire_format" +evolution-missing-field+)))
           (or (eq? wf +evolution-missing-field+) (context-graph-wire-format? wf)))
         (let ((pd (hash-ref v "producer_digest" +evolution-missing-field+)))
           (or (eq? pd +evolution-missing-field+) (%producer-digest-map? pd))))))

(define-type (CausalContextEnvelopeType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (exact-integer? (hash-ref v "query_digest" #f))
         (let ((qc (hash-ref v "query_cut" #f)))
           (and (hash-table? qc)
                (let ((vt (hash-ref qc "valid_time" #f))
                      (kt (hash-ref qc "knowledge_time" #f)))
                  (and (exact-integer? vt) (>= vt 0)
                       (exact-integer? kt) (>= kt 0)))))
         (let ((dks (hash-ref v "dep_keys" +evolution-missing-field+)))
           (or (eq? dks +evolution-missing-field+)
               (and (list? dks)
                    (andmap (lambda (k) (or (string? k) (exact-integer? k))) dks))))
         (let ((pd (hash-ref v "producer_digest" +evolution-missing-field+)))
           (or (eq? pd +evolution-missing-field+) (%producer-digest-map? pd)))
         (%opt-bool-field? v "policy_authorized")
         (%opt-bool-field? v "taint_clean"))))

(define-type (CanonicalOpenAIGenerateRequestType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (let ((fu (hash-ref v "fact_updates" +evolution-missing-field+)))
           (or (eq? fu +evolution-missing-field+)
               (and (list? fu)
                    (andmap (lambda (it) (element? FactUpdateItemType it)) fu))))
         (let ((cg (hash-ref v "context_graph" +evolution-missing-field+)))
           (or (eq? cg +evolution-missing-field+)
               (element? ContextGraphEnvelopeType cg)))
         (let ((cc (hash-ref v "causal_context" +evolution-missing-field+)))
           (or (eq? cc +evolution-missing-field+)
               (element? CausalContextEnvelopeType cc))))))

(define-type CompilerEvolutionScopeType
  (.cc (Record make-producer-digest: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [ProducerDigestType])]
               make-candidate-envelope: [(.cc Function. inputs: [String Symbol Symbol Bool Integer Integer ProducerDigestType (List Integer)] outputs: [CandidateEnvelopeType])]
               make-kv-root-descriptor: [(.cc Function. inputs: [Integer ProducerDigestType Integer Bool] outputs: [KvRootDescriptorType])]
               make-bitemporal-cut: [(.cc Function. inputs: [Integer Integer] outputs: [BiTemporalCutType])]
               make-temporal-event: [(.cc Function. inputs: [Integer Integer Integer] outputs: [TemporalEventType])]
               make-causal-evidence-node: [(.cc Function. inputs: [Integer Integer Integer ProducerDigestType BiTemporalCutType (List Integer) Bool Bool BypassPayloadType] outputs: [CausalEvidenceNodeType])]
               make-epoch-reply: [(.cc Function. inputs: [Integer Integer Integer Integer BypassPayloadType] outputs: [EpochReplyType])]
               producer-digest-equal?: [(.cc Function. inputs: [ProducerDigestType ProducerDigestType] outputs: [Bool])]
               kv-prefix-reusable?: [(.cc Function. inputs: [KvRootDescriptorType ProducerDigestType] outputs: [Bool])]
               causal-cone-dirty?: [(.cc Function. inputs: [(List Integer) BiTemporalCutType BiTemporalCutType (List TemporalEventType)] outputs: [Bool])]
               may-promote-causal-evidence?: [(.cc Function. inputs: [Bool Bool Bool] outputs: [Bool])]
               dusa-solve-evolution-routes: [(.cc Function. inputs: [CandidateEnvelopeType KvRootDescriptorType Bool Bool Bool] outputs: [(List Symbol)])]
               dusa-solve-marlin-tiers: [(.cc Function. inputs: [CausalEvidenceNodeType Integer ProducerDigestType Bool Bool Bool] outputs: [(List Symbol)])]
               evaluate-marlin-query-tier: [(.cc Function. inputs: [CausalEvidenceNodeType Integer ProducerDigestType BiTemporalCutType (List TemporalEventType) Bool Bool Integer Integer] outputs: [MarlinTierDecisionType])]
               make-epoch-store: [(.cc Function. inputs: [ProducerDigestType Integer Integer] outputs: [EpochStoreRefType])]
               epoch-store-current: [(.cc Function. inputs: [EpochStoreRefType] outputs: [EpochHandleType])]
               epoch-store-healthy?: [(.cc Function. inputs: [EpochStoreRefType] outputs: [Bool])]
               epoch-store-trip-fault!: [(.cc Function. inputs: [EpochStoreRefType] outputs: [VoidOrBoolType])]
               epoch-store-recreate-worker!: [(.cc Function. inputs: [EpochStoreRefType] outputs: [VoidOrBoolType])]
               admit-candidate-envelope!: [(.cc Function. inputs: [EpochStoreRefType CandidateEnvelopeType KvRootDescriptorType Integer Bool Bool] outputs: [QualificationReceiptType])]
               actor-epoch-adopt!: [(.cc Function. inputs: [EpochStoreRefType Integer Integer OneshotCellRefType EpochReplyType Bool] outputs: [ActorAdoptResultType])]
               qualification-receipt-selected-route: [(.cc Function. inputs: [QualificationReceiptType] outputs: [Symbol])]
               qualification-receipt-admissible-routes: [(.cc Function. inputs: [QualificationReceiptType] outputs: [(List Symbol)])]
               qualification-receipt-published-epoch: [(.cc Function. inputs: [QualificationReceiptType] outputs: [Integer])]
               qualification-receipt-status: [(.cc Function. inputs: [QualificationReceiptType] outputs: [Symbol])]
               marlin-tier-decision-selected-tier: [(.cc Function. inputs: [MarlinTierDecisionType] outputs: [Symbol])]
               marlin-tier-decision-admissible-tiers: [(.cc Function. inputs: [MarlinTierDecisionType] outputs: [(List Symbol)])]
               marlin-tier-decision-cone-dirty?: [(.cc Function. inputs: [MarlinTierDecisionType] outputs: [Bool])]
               marlin-tier-decision-thinking-tokens: [(.cc Function. inputs: [MarlinTierDecisionType] outputs: [Integer])]
               marlin-tier-decision-tokens-saved: [(.cc Function. inputs: [MarlinTierDecisionType] outputs: [Integer])]
               marlin-tier-decision-bypass-payload: [(.cc Function. inputs: [MarlinTierDecisionType] outputs: [BypassPayloadType])]
               qualify-metal-rmsnorm-candidate!: [(.cc Function. inputs: [String String Integer Integer] outputs: [MetalQualificationResultType])]
               qualify-metal-q4-gemm-candidate!: [(.cc Function. inputs: [String String Integer Integer] outputs: [MetalQualificationResultType])]
               reset-metal-eval-worker!: [(.cc Function. inputs: [] outputs: [Bool])]
               metal-qualification-result-status: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Symbol])]
               metal-qualification-result-exact-0ulp?: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Bool])]
               metal-qualification-result-weight-intact?: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Bool])]
               metal-qualification-result-worker-healthy?: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Bool])]
               metal-qualification-result-compile-us: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Integer])]
               metal-qualification-result-baseline-us: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Integer])]
               metal-qualification-result-candidate-us: [(.cc Function. inputs: [MetalQualificationResultType] outputs: [Integer])]
               make-context-graph-evidence: [(.cc Function. inputs: [String String ProducerDigestType ProducerDigestType Bool Bool Bool Bool Bool] outputs: [ContextGraphEvidenceType])]
               make-evidence-weights: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [EvidenceWeightsType])]
               make-candidate-metrics: [(.cc Function. inputs: [Integer Integer Integer Integer] outputs: [CandidateMetricsType])]
               broken-evidence-edges: [(.cc Function. inputs: [ContextGraphEvidenceType] outputs: [(List Symbol)])]
               calibrate-self-evolution-candidate: [(.cc Function. inputs: [Bool ContextGraphEvidenceType EvidenceWeightsType CandidateMetricsType] outputs: [CalibrationReportType])]
               rank-admissible-candidates: [(.cc Function. inputs: [EvidenceWeightsType (List CandidatePoolEntryType)] outputs: [(List RankedCandidateType)])]
               calibration-report-verdict: [(.cc Function. inputs: [CalibrationReportType] outputs: [Symbol])]
               calibration-report-admissible-verdicts: [(.cc Function. inputs: [CalibrationReportType] outputs: [(List Symbol)])]
               calibration-report-hallucination-caught?: [(.cc Function. inputs: [CalibrationReportType] outputs: [Bool])]
               calibration-report-effective-score: [(.cc Function. inputs: [CalibrationReportType] outputs: [Integer])]
               calibration-report-broken-edges: [(.cc Function. inputs: [CalibrationReportType] outputs: [(List Symbol)])]
               calibration-report-dusa-provenance: [(.cc Function. inputs: [CalibrationReportType] outputs: [(List DusaProvenanceEntryType)])]
               bitemporal-cut->lab-axes: [(.cc Function. inputs: [String BiTemporalCutType] outputs: [AgenticAILabTemporalAxes])]
               audit-calibration-with-lab-lineage: [(.cc Function. inputs: [String ContextGraphEvidenceType CalibrationReportType] outputs: [PooFlowEvidenceUseAudit])]
               admit-quarantined-evidence-promotion: [(.cc Function. inputs: [String String String Bool String MaybeStringType (List String)] outputs: [QuarantinePromotionResultType])]
               quarantine-promotion-result-promoted?: [(.cc Function. inputs: [QuarantinePromotionResultType] outputs: [Bool])]
               quarantine-promotion-result-reason: [(.cc Function. inputs: [QuarantinePromotionResultType] outputs: [Symbol])]
               quarantine-promotion-result-memory-tier: [(.cc Function. inputs: [QuarantinePromotionResultType] outputs: [Symbol])]
               quarantine-promotion-result-recalled-count: [(.cc Function. inputs: [QuarantinePromotionResultType] outputs: [Integer])]
               admit-governed-kv-prefix: [(.cc Function. inputs: [String String String ProducerDigestType String String String ProducerDigestType] outputs: [Bool])]
               reconcile-marlin-epoch-dispatch: [(.cc Function. inputs: [String EpochHandleType Integer Symbol] outputs: [MarlinDispatchReconciliationType])]
               marlin-dispatch-reconciliation-dispatch-admitted?: [(.cc Function. inputs: [MarlinDispatchReconciliationType] outputs: [Bool])]
               marlin-dispatch-reconciliation-abi-vector-len: [(.cc Function. inputs: [MarlinDispatchReconciliationType] outputs: [Integer])]
               marlin-dispatch-reconciliation-reconciled?: [(.cc Function. inputs: [MarlinDispatchReconciliationType] outputs: [Bool])]
               marlin-dispatch-reconciliation-reason: [(.cc Function. inputs: [MarlinDispatchReconciliationType] outputs: [Symbol])]
               marlin-dispatch-reconciliation-fencing-epoch: [(.cc Function. inputs: [MarlinDispatchReconciliationType] outputs: [Integer])])
       identity: 'evolution/scope
       sealed: #t))

(for-each force-object
          (list ProducerDigestType
                CandidateEnvelopeType
                KvRootDescriptorType
                BiTemporalCutType
                TemporalEventType
                CausalEvidenceNodeType
                EpochHandleType
                EpochReplyType
                MarlinTierDecisionType
                QualificationReceiptType
                MetalQualificationResultType
                ContextGraphEvidenceType
                EvidenceWeightsType
                CandidateMetricsType
                CalibrationReportType
                QuarantinePromotionResultType
                MarlinDispatchReconciliationType
                MaybeStringType
                CanonicalClientRouteType
                ObservabilityRouteType
                AdmittedServerRouteType
                FactUpdateItemType
                ContextGraphEnvelopeType
                CausalContextEnvelopeType
                CanonicalOpenAIGenerateRequestType
                CompilerEvolutionScopeType))
