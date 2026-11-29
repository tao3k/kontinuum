;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Dual-layer Gerbil v0.19 final structs & sealed POO scope contract (ADR-0005)
;;; for Kontinuum's four-plane Live Evolution + Marlin-class Bi-Temporal Causal
;;; Thinking-Bypass engine boundary.

(import (only-in :clan/poo/object .cc)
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
        LiveEvolutionScopeType)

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
   (payload         : :t))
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
   (payload       : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#epoch-reply)

(defstruct marlin-tier-decision
  ((selected-tier     : :symbol)   ; 'tier-bypass | 'tier-linear-delta | 'tier-full-cold | 'tier-decline
   (admissible-tiers  : :list)
   (cone-dirty?       : :boolean)
   (thinking-tokens   : :fixnum)
   (tokens-saved      : :fixnum)
   (bypass-payload    : :t))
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

(define-type (ProducerDigestType @ Type.) .element?: producer-digest?)
(define-type (CandidateEnvelopeType @ Type.) .element?: candidate-envelope?)
(define-type (KvRootDescriptorType @ Type.) .element?: kv-root-descriptor?)
(define-type (BiTemporalCutType @ Type.) .element?: bitemporal-cut?)
(define-type (TemporalEventType @ Type.) .element?: temporal-event?)
(define-type (CausalEvidenceNodeType @ Type.) .element?: causal-evidence-node?)
(define-type (EpochHandleType @ Type.) .element?: epoch-handle?)
(define-type (EpochReplyType @ Type.) .element?: epoch-reply?)
(define-type (MarlinTierDecisionType @ Type.) .element?: marlin-tier-decision?)
(define-type (QualificationReceiptType @ Type.) .element?: qualification-receipt?)
(define-type (MetalQualificationResultType @ Type.) .element?: metal-qualification-result?)
(define-type (ContextGraphEvidenceType @ Type.) .element?: context-graph-evidence?)
(define-type (EvidenceWeightsType @ Type.) .element?: evidence-weights?)
(define-type (CandidateMetricsType @ Type.) .element?: candidate-metrics?)
(define-type (CalibrationReportType @ Type.) .element?: calibration-report?)
(define-type (QuarantinePromotionResultType @ Type.) .element?: quarantine-promotion-result?)
(define-type (MarlinDispatchReconciliationType @ Type.) .element?: marlin-dispatch-reconciliation?)
(define-type MaybeStringType (Or String (Exactly #f)))

(define-type (EpochStoreRefType @ Type.)
  .element?: (lambda (v) (and (not (null? v)) (not (boolean? v)))))
(define-type (OneshotCellRefType @ Type.)
  .element?: (lambda (v) (and (not (null? v)) (not (boolean? v)))))
(define-type (ActorAdoptResultType @ Type.)
  .element?: (lambda (v) (and (pair? v) (memq (car v) '(adopted rejected)) #t)))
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
  (or (not (hash-key? ht key)) (boolean? (hash-get ht key))))

(def (%opt-int-field? ht key)
  (or (not (hash-key? ht key)) (exact-integer? (hash-get ht key))))

(def (%producer-digest-map? pd)
  (and (hash-table? pd)
       (%opt-int-field? pd "weights_id")
       (%opt-int-field? pd "prefix_layer")
       (%opt-int-field? pd "numeric_mode")
       (%opt-int-field? pd "kv_layout")))

(define-type (FactUpdateItemType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (let ((fid (or (hash-get v "id") (hash-get v "subject_key"))))
           (or (and (string? fid) (> (string-length fid) 0))
               (exact-integer? fid)))
         (%opt-bool-field? v "valid")
         (%opt-bool-field? v "retract")
         (%opt-int-field? v "valid_time")
         (%opt-int-field? v "knowledge_time"))))

(define-type (ContextGraphEnvelopeType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (let ((rid (hash-get v "root_id")))
           (and (string? rid) (> (string-length rid) 0)))
         (or (not (hash-key? v "nodes")) (list? (hash-get v "nodes")))
         (or (not (hash-key? v "wire_format"))
             (and (member (hash-get v "wire_format")
                          '("compact-canonical" "sorted-json" "canonical-sexpr"))
                  #t))
         (or (not (hash-key? v "producer_digest"))
             (%producer-digest-map? (hash-get v "producer_digest"))))))

(define-type (CausalContextEnvelopeType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (exact-integer? (hash-get v "query_digest"))
         (let ((qc (hash-get v "query_cut")))
           (and (hash-table? qc)
                (exact-integer? (hash-get qc "valid_time"))
                (exact-integer? (hash-get qc "knowledge_time"))))
         (or (not (hash-key? v "dep_keys"))
             (and (list? (hash-get v "dep_keys"))
                  (andmap (lambda (k) (or (string? k) (exact-integer? k)))
                          (hash-get v "dep_keys"))))
         (or (not (hash-key? v "producer_digest"))
             (%producer-digest-map? (hash-get v "producer_digest")))
         (%opt-bool-field? v "policy_authorized")
         (%opt-bool-field? v "taint_clean"))))

(define-type (CanonicalOpenAIGenerateRequestType @ Type.)
  .element?:
  (lambda (v)
    (and (hash-table? v)
         (or (not (hash-key? v "fact_updates"))
             (and (list? (hash-get v "fact_updates"))
                  (andmap (lambda (it) (element? FactUpdateItemType it))
                          (hash-get v "fact_updates"))))
         (or (not (hash-key? v "context_graph"))
             (element? ContextGraphEnvelopeType (hash-get v "context_graph")))
         (or (not (hash-key? v "causal_context"))
             (element? CausalContextEnvelopeType (hash-get v "causal_context"))))))

(define-type LiveEvolutionScopeType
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
       identity: 'live-evolution/scope
       sealed: #t))
