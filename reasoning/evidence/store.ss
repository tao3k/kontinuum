;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Modules.evidence` (`store.ss`)
;;;
;;; Live Causal Evidence Store directly powered by upstream `tao3k/agentic-ai-lab`
;;; (ASCENT Dusa + POO):
;;;   - `modules/temporal-causality/evidence/calibration`:
;;;       real `:gerbil-ascent/program/api` Dusa tier routing (`solve-causal-tiers`)
;;;       and Anti-Hallucination Calibration (`evidence-calibrate` + `PooFlowEvidenceUseAudit`)
;;;   - `modules/ai-agentic-context/funs-epistemic-consolidation` + `funs-trust-lattice`:
;;;       real Slice 51 Quarantine-Before-Recall (`memory-candidate`, `endorsement-receipt`,
;;;       `admit-memory-promotion`)
;;;   - `../../reasoning/temporal-causality/store.ss`:
;;;       real upstream `AgenticAILabBitemporalConeReceipt` & Truth-Maintenance closure.
;;;
;;; Pure domain module — zero HTTP or JSON-library coupling.
;;;
;;; Formally aligned with:
;;;   - `dev/proofs/lean/MarlinCausalBypass.lean`
;;;   - `dev/proofs/lean/SelfEvolutionEval.lean`

(import (only-in :clan/poo/object .ref)
        (only-in :std/encoding/hex hex-encode)
        :tao3k/kontinuum/std/ops/completion-gate
        :std/sync/atomic
        (only-in :tao3k/agentic-ai-lab/modules/temporal-causality/evidence/calibration
                 agentic-ai-lab-evidence-calibration-spec
                 agentic-ai-lab-evidence-calibrate
                 agentic-ai-lab-solve-causal-tiers)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-endorsement-receipt)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation
                 agentic-ai-lab-ai-agentic-context-memory-candidate
                 agentic-ai-lab-ai-agentic-context-admit-memory-promotion)
        (only-in :tao3k/kontinuum/std/algorithms/epistemic-slab-packstore
                 epistemic-provenance-seal-create
                 epistemic-provenance-seal-equal?)
        :tao3k/kontinuum/reasoning/temporal-causality/store
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-crypto-ensemble-port-capability host-crypto-sha256))

(export (struct-out producer-digest) (struct-out evidence-entry) (struct-out evidence-store)
        producer-digest-valid? evidence-provenance-inputs-valid?
        evidence-seal-inputs-valid? evidence-store-sealed?
        producer-digest-equal? producer-digest->hash producer-digest->string hash->producer-digest
        create-evidence-store evidence-store-close! evidence-store-closed?
        evidence-store-count evidence-store-get evidence-store-seal!
        evidence-admit-quarantine-promotion evidence-assess-calibration admissible-causal-tiers
        evidence-store-build-provenance-seal evidence-store-provenance-matches?
        evidence-store-execute-or-bypass!)

(declare (block) (standard-bindings) (extended-bindings))

(def +sixty-bit-mask+ (- (arithmetic-shift 1 60) 1))

(def (%now-s)
  (host-clock-now-s))

(def (%as-fx v (d : :fixnum)) => :fixnum (if (fixnum? v) v d))
(def (%as-str v (d : :string)) => :string (if (string? v) v d))

(def (%hget obj key)
  (and (hash-table? obj) (hash-get obj key)))

(def (%hget-bool obj (key : :string) (d : :boolean))
  => :boolean
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
    d))

(def (%nonempty-str? v)
  => :boolean
  (and (string? v) (fx> (string-length v) 0)))

(def (%payload-digest (qdig : :fixnum) (cdig : :string) payload)
  => :string
  (string-append
    "sha256:"
    (hex-encode
      (host-crypto-sha256
        (string->utf8
          (call-with-output-string
            (lambda (port)
              (write (list 'kontinuum.evidence-payload.v1 qdig cdig payload) port))))))))

(def (%sha256-sixty-bit-digest (tag : :symbol) (payload : :string)) => :fixnum
  (let ((raw (host-crypto-sha256 (string->utf8 (string-append (symbol->string tag) ":" payload)))))
    (let lp ((i 0 :- :fixnum) (acc 0)) => :fixnum
      (if (fx>= i 8)
        (:- (bitwise-and acc +sixty-bit-mask+) :fixnum)
        (lp (fx+ i 1)
            (bitwise-ior acc (arithmetic-shift (u8vector-ref raw i) (fx* i 8))))))))

(def (evidence-provenance-inputs-valid? model-id grammar-id runtime-abi-id policy-epoch) => :boolean
  (if (and (%nonempty-str? model-id)
           (%nonempty-str? grammar-id)
           (%nonempty-str? runtime-abi-id)
           (fixnum? policy-epoch) (fx>= policy-epoch 0))
    #t #f))

;; Build a deterministic 4-tuple Epistemic Provenance Seal (`REQ-EZPR-2`)
;; binding `(model-id, grammar-id, runtime-abi-id, policy-epoch)` into 60-bit unboxed lanes.
(def (evidence-store-build-provenance-seal (model-id : :string)
                                           (grammar-id : :string)
                                           (runtime-abi-id : :string)
                                           (policy-epoch : :fixnum))
  (unless (evidence-provenance-inputs-valid? model-id grammar-id runtime-abi-id policy-epoch)
    (error "invalid provenance seal inputs" model-id grammar-id runtime-abi-id policy-epoch))
  (epistemic-provenance-seal-create
    (%sha256-sixty-bit-digest 'model model-id)
    (%sha256-sixty-bit-digest 'grammar grammar-id)
    (%sha256-sixty-bit-digest 'runtime-abi runtime-abi-id)
    policy-epoch))

(def (evidence-store-provenance-matches? seal-a seal-b) => :boolean
  (epistemic-provenance-seal-equal? seal-a seal-b))

(def (%normalize-origin-trust v)
  => :symbol
  (cond
   ((or (eq? v 'untrusted-ingest) (eq? v 'untrusted-data)) 'untrusted-ingest)
   ((and (string? v)
         (or (string=? v "untrusted-ingest")
             (string=? v "untrusted-data")
             (string=? v "untrusted")))
    'untrusted-ingest)
   (else 'trusted-internal)))

(def (%string-list v)
  => :list
  (if (list? v)
    (let lp ((xs v :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (lp (cdr xs)
            (if (%nonempty-str? (car xs)) (cons (car xs) acc) acc))))
    '()))

(def (%cut-string (vt : :fixnum) (kt : :fixnum) (vt-dom : :string) (kt-dom : :string))
  => :string
  (string-append vt-dom ":" (number->string vt) "|" kt-dom ":" (number->string kt)))

(defstruct producer-digest
  ((weights-id   : :fixnum)
   (prefix-layer : :fixnum)
   (numeric-mode : :fixnum)
   (kv-layout    : :fixnum))
  final: #t)

(def (producer-digest-valid? p) => :boolean
  (if (producer-digest? p)
    (using (pd p :- producer-digest)
      (and (fixnum? pd.weights-id) (fx>= pd.weights-id 0)
           (fixnum? pd.prefix-layer) (fx>= pd.prefix-layer 0)
           (fixnum? pd.numeric-mode) (fx>= pd.numeric-mode 0)
           (fixnum? pd.kv-layout) (fx>= pd.kv-layout 0)))
    #f))

(def (evidence-seal-inputs-valid? prod sealed-vt sealed-kt tokens-count vt-dom kt-dom) => :boolean
  (if (and (producer-digest-valid? prod)
           (fixnum? sealed-vt) (fx>= sealed-vt 0)
           (fixnum? sealed-kt) (fx>= sealed-kt 0)
           (fixnum? tokens-count) (fx>= tokens-count 0)
           (%nonempty-str? vt-dom)
           (%nonempty-str? kt-dom))
    #t #f))

(def (producer-digest-equal? (a : producer-digest) (b : producer-digest))
  => :boolean
  (using ((pa a :- producer-digest)
          (pb b :- producer-digest))
    (and (fx= pa.weights-id pb.weights-id)
         (fx= pa.prefix-layer pb.prefix-layer)
         (fx= pa.numeric-mode pb.numeric-mode)
         (fx= pa.kv-layout pb.kv-layout))))

(def (producer-digest->hash (p : producer-digest))
  (using (pd p :- producer-digest)
    (hash ("weights_id" pd.weights-id)
          ("prefix_layer" pd.prefix-layer)
          ("numeric_mode" pd.numeric-mode)
          ("kv_layout" pd.kv-layout))))

(def (producer-digest->string (p : producer-digest))
  => :string
  (using (pd p :- producer-digest)
    (string-append
      (number->string pd.weights-id) ":"
      (number->string pd.prefix-layer) ":"
      (number->string pd.numeric-mode) ":"
      (number->string pd.kv-layout))))

(def (hash->producer-digest obj)
  => producer-digest
  (if (hash-table? obj)
    (make-producer-digest
      (%as-fx (%hget obj "weights_id") 1)
      (%as-fx (%hget obj "prefix_layer") 0)
      (%as-fx (%hget obj "numeric_mode") 1)
      (%as-fx (%hget obj "kv_layout") 16))
    (make-producer-digest 1 0 1 16)))

(defstruct evidence-entry
  ((query-digest       : :fixnum)
   (contract-digest    : :string)
   (producer           : producer-digest)
   (sealed-vt          : :fixnum)
   (sealed-kt          : :fixnum)
   (sealed-vt-domain   : :string)
   (sealed-kt-domain   : :string)
   (sealed-modality    : :symbol)
   (dep-keys           : :list)
   (taint-clean?       : :boolean)
   (from-0ulp?         : :boolean)
   (tokens-count       : :fixnum)
   (payload            : :t)
   ;; Real upstream `MemoryContractCandidate` POO object (Slice 51)
   (memory-candidate   : :t)
   (endorser           :? :string)
   (calibration-digest : :string))
  final: #t)

(defstruct evidence-store
  ((entries  :~ hash-table?)   ; (cons query-digest contract-digest) -> evidence-entry
   (mx       :- :object)
   (closed-b :- AtomicFxBox))
  final: #t)

(def (%evidence-key (qdig : :fixnum) (cdig : :string))
  (cons qdig cdig))

(def (create-evidence-store)
  => evidence-store
  (make-evidence-store (make-hash-table) (make-completion-fifo-gate 'kont-evidence-store) (make-atomic-fxbox 0)))

(def (evidence-store-closed? (es : evidence-store))
  => :boolean
  (using (s es :- evidence-store)
    (not (fx= (atomic-fxbox-ref s.closed-b (memory-order acquire)) 0))))

(def (evidence-store-close! (es : evidence-store))
  => :boolean
  (using (s es :- evidence-store)
    (with-completion-fifo-gate s.mx
        (let ((first? (fx= (atomic-fxbox-compare-and-swap! s.closed-b 0 1 (memory-order acquire-release)) 0)))
          (when first?
            (hash-clear! s.entries))
          first?))))

(def (evidence-store-count (es : evidence-store))
  => :fixnum
  (using (s es :- evidence-store)
    (with-completion-fifo-gate s.mx
      (hash-length s.entries))))

(def (evidence-store-get (es : evidence-store) (qdig : :fixnum) (cdig : :string := ""))
  (using (s es :- evidence-store)
    (with-completion-fifo-gate s.mx
      
        (if (evidence-store-closed? s)
          #f
          (hash-get s.entries (%evidence-key qdig cdig))))))

(def (%make-upstream-memory-candidate (qdig : :fixnum)
                                      (origin : :symbol)
                                      (pdig : :string)
                                      (proposer : :string)
                                      (defs : :list)
                                      (self-ok? : :boolean))
  (agentic-ai-lab-ai-agentic-context-memory-candidate
    (string-append "ev-cand-" (number->string qdig))
    origin
    pdig
    self-claimed-success?: self-ok?
    open-defeaters: defs
    proposer: (if (%nonempty-str? proposer) proposer "agent-proposer")))

;;; Slice 51 Quarantine-Before-Recall promotion gate directly invoking upstream
;;; `agentic-ai-lab-ai-agentic-context-endorsement-receipt` +
;;; `agentic-ai-lab-ai-agentic-context-admit-memory-promotion`.
;;; Returns `(values updated-candidate decision-hash)`.
(def (evidence-admit-quarantine-promotion (entry : evidence-entry)
                                          (live-cut : :string)
                                          (endorsement #f)
                                          (reject? : :boolean := #f))
  (using (e entry :- evidence-entry)
    (let* ((cand e.memory-candidate)
           (prop (.ref cand 'proposer))
           (pdig (.ref cand 'payload-digest))
           (defs (.ref cand 'open-defeaters))
           (end-prop (and (hash-table? endorsement) (%hget endorsement "proposer")))
           (end-end  (and (hash-table? endorsement) (%hget endorsement "endorser")))
           (end-cut  (and (hash-table? endorsement) (%hget endorsement "bound_cut")))
           (end-dig  (let ((d (and (hash-table? endorsement) (%hget endorsement "content_digest"))))
                       (if (%nonempty-str? d) d pdig))))
      (cond
       ;; Fail closed if candidate was already rejected (prevent resurrection)
       ((eq? (.ref cand 'memory-tier) 'rejected)
        (values cand
                (hash ("kind" "agentic-ai-lab.ai-agentic-context.memory-promotion-decision.v1")
                      ("promoted" #f)
                      ("reason" "candidate-already-rejected")
                      ("memory_tier" "rejected")
                      ("origin_trust" (symbol->string (.ref cand 'origin-trust)))
                      ("proposer" prop)
                      ("endorser" (or e.endorser ""))
                      ("bound_cut" live-cut)
                      ("payload_digest" pdig)
                      ("open_defeaters" defs)
                      ("action_authorized" #f))))
       ;; Enforce strict Slice 51 `proposer != endorser` against BOTH endorsement.proposer
       ;; AND the candidate's authoritative `cand.proposer` (blocks proposer-spoofing self-endorsement!).
       ((and (not reject?)
             (hash-table? endorsement)
             (%nonempty-str? end-end)
             (or (and (%nonempty-str? end-prop) (string=? end-prop end-end))
                 (string=? end-end prop)))
        (values cand
                (hash ("kind" "agentic-ai-lab.ai-agentic-context.memory-promotion-decision.v1")
                      ("promoted" #f)
                      ("reason" "self-endorsement-forbidden")
                      ("memory_tier" (symbol->string (.ref cand 'memory-tier)))
                      ("origin_trust" (symbol->string (.ref cand 'origin-trust)))
                      ("proposer" prop)
                      ("endorser" (or e.endorser ""))
                      ("bound_cut" live-cut)
                      ("payload_digest" pdig)
                      ("open_defeaters" defs)
                      ("action_authorized" #f))))
       ;; Reject forged endorsement whose `proposer` does not match candidate's authoritative `proposer`
       ((and (not reject?)
             (hash-table? endorsement)
             (%nonempty-str? end-prop)
             (not (string=? end-prop prop)))
        (values cand
                (hash ("kind" "agentic-ai-lab.ai-agentic-context.memory-promotion-decision.v1")
                      ("promoted" #f)
                      ("reason" "proposer-mismatch-forbidden")
                      ("memory_tier" (symbol->string (.ref cand 'memory-tier)))
                      ("origin_trust" (symbol->string (.ref cand 'origin-trust)))
                      ("proposer" prop)
                      ("endorser" (or e.endorser ""))
                      ("bound_cut" live-cut)
                      ("payload_digest" pdig)
                      ("open_defeaters" defs)
                      ("action_authorized" #f))))
       (else
        (let* ((up-end
                (if (and (hash-table? endorsement)
                         (%nonempty-str? end-prop)
                         (%nonempty-str? end-end)
                         (%nonempty-str? end-cut)
                         (string=? end-prop prop)
                         (not (string=? end-end prop)))
                  (agentic-ai-lab-ai-agentic-context-endorsement-receipt
                    end-dig end-cut prop end-end 'observed-fact)
                  #f))
               (dec (agentic-ai-lab-ai-agentic-context-admit-memory-promotion
                      cand live-cut up-end reject?))
               (updated (.ref dec 'candidate))
               (prom? (.ref dec 'promoted?)))
          (values updated
                  (hash ("kind" (symbol->string (.ref dec 'kind)))
                        ("promoted" prom?)
                        ("reason" (symbol->string (.ref dec 'reason)))
                        ("memory_tier" (symbol->string (.ref dec 'memory-tier)))
                        ("origin_trust" (symbol->string (.ref updated 'origin-trust)))
                        ("proposer" prop)
                        ("endorser" (if prom? end-end (or e.endorser "")))
                        ("bound_cut" live-cut)
                        ("payload_digest" pdig)
                        ("open_defeaters" defs)
                        ("endorsement_digest" (if up-end (.ref up-end 'semantic-digest) ""))
                        ("action_authorized" (.ref dec 'action-authorized?))))))))))

;;; Live Anti-Hallucination Evidence Calibration directly invoking upstream
;;; `agentic-ai-lab-evidence-calibration-spec` + `agentic-ai-lab-evidence-calibrate`
;;; (backed by live `:gerbil-ascent/program/api` Dusa solver, provenance & SHA-256
;;; `PooFlowEvidenceUseAudit`).
(def (evidence-assess-calibration (cal-id : :string)
                                  (cal-obj :~ hash-table?)
                                  (live-cone-clean? : :boolean)
                                  (live-taint-clean? : :boolean)
                                  (live-prod-str : :string))
  (let* ((cid       (%as-str (%hget cal-obj "candidate_identity") cal-id))
         (exp-art   (%as-str (%hget cal-obj "expected_artifact_digest") "sha256:live"))
         (rec-art   (%as-str (%hget cal-obj "receipt_artifact_digest") exp-art))
         (exp-prod  (%as-str (%hget cal-obj "expected_producer_digest") live-prod-str))
         (rec-prod  (%as-str (%hget cal-obj "receipt_producer_digest") exp-prod))
         (cmd-ok?   (%hget-bool cal-obj "command_receipt_verified" #t))
         (hw-ok?    (%hget-bool cal-obj "hardware_receipt_verified" #t))
         (spec-ok?  (%hget-bool cal-obj "specification_verified" #t))
         (bt-ok?    (and live-cone-clean?
                         (%hget-bool cal-obj "bitemporal_cone_clean" #t)))
         (taint-ok? (and live-taint-clean?
                         (%hget-bool cal-obj "taint_clean" #t)))
         (llm-pass? (%hget-bool cal-obj "llm_claimed_pass" #f))
         (raw-score (let ((s (%as-fx (%hget cal-obj "raw_score") 100)))
                      (if (fx>= s 0) s 0)))
         (spec      (agentic-ai-lab-evidence-calibration-spec
                      (string-append "spec:" cal-id) cid
                      exp-art rec-art exp-prod rec-prod
                      cmd-ok? hw-ok? spec-ok? bt-ok? taint-ok?))
         (rcpt      (agentic-ai-lab-evidence-calibrate cal-id spec llm-pass? raw-score))
         (audit     (.ref rcpt 'lineage-audit))
         (prov      (.ref rcpt 'dusa-provenance)))
    (hash ("kind" (symbol->string (.ref rcpt 'kind)))
          ("identity" (.ref rcpt 'identity))
          ("semantic_digest" (.ref rcpt 'semantic-digest))
          ("spec_digest" (.ref spec 'semantic-digest))
          ("lineage_audit_digest" (.ref audit 'semantic-digest))
          ("candidate_identity" (.ref rcpt 'candidate-identity))
          ("verdict" (symbol->string (.ref rcpt 'verdict)))
          ("admissible_verdicts" (map symbol->string (.ref rcpt 'admissible-verdicts)))
          ("hallucination_caught" (.ref rcpt 'hallucination-caught?))
          ("broken_edges" (map symbol->string (.ref rcpt 'broken-edges)))
          ("effective_score" (.ref rcpt 'effective-score))
          ("dusa_provenance_steps" (length prov))
          ("release_authorized" (.ref rcpt 'release-authorized?))
          ("runtime_executed" (.ref rcpt 'runtime-executed?)))))

;;; Seal verified 0-ULP causal evidence (`promotion_requires_0ulp_and_clean`).
;;; Constructs a real upstream Slice 51 `MemoryContractCandidate`.
(def (evidence-store-seal! (es : evidence-store)
                           (qdig : :fixnum)
                           (prod : producer-digest)
                           (sealed-vt : :fixnum)
                           (sealed-kt : :fixnum)
                           (dep-keys : :list)
                           (taint-clean? : :boolean)
                           (from-0ulp? : :boolean)
                           (policy-auth? : :boolean)
                           (tokens-count : :fixnum)
                           payload
                           (contract-digest : :string := "")
                           (sealed-vt-domain : :string := default-valid-time-domain)
                           (sealed-kt-domain : :string := default-knowledge-time-domain)
                           (sealed-modality : :symbol := 'observed)
                           (origin-trust : :symbol := 'trusted-internal)
                           (proposer : :string := "runtime-proposer")
                           (open-defeaters : :list := '())
                           (calibration-digest : :string := "")
                           (self-claimed-success? : :boolean := #f))
  (using (s es :- evidence-store)
    (if (and (not (evidence-store-closed? s))
             (evidence-seal-inputs-valid? prod sealed-vt sealed-kt tokens-count sealed-vt-domain sealed-kt-domain)
             from-0ulp? taint-clean? policy-auth? (eq? sealed-modality 'observed))
      (let* ((norm-origin (%normalize-origin-trust origin-trust))
             (defs (%string-list open-defeaters))
             (pdig (%payload-digest qdig contract-digest payload))
             (cand (%make-upstream-memory-candidate
                     qdig norm-origin pdig proposer defs self-claimed-success?))
             (tier (.ref cand 'memory-tier))
             (entry (make-evidence-entry
                      qdig contract-digest prod sealed-vt sealed-kt
                      sealed-vt-domain sealed-kt-domain sealed-modality
                      dep-keys taint-clean? from-0ulp? tokens-count payload
                      cand #f calibration-digest))
             (stored?
              (with-completion-fifo-gate s.mx
                
                  (if (evidence-store-closed? s)
                    #f
                    (begin
                      (hash-put! s.entries (%evidence-key qdig contract-digest) entry)
                      #t)))))
        (if stored?
          (hash ("sealed" #t)
                ("query_digest" qdig)
                ("contract_digest" contract-digest)
                ("memory_tier" (symbol->string tier))
                ("payload_digest" pdig)
                ("candidate_digest" (.ref cand 'semantic-digest))
                ("sealed_cut" (hash ("valid_time" sealed-vt)
                                    ("knowledge_time" sealed-kt)
                                    ("valid_time_domain" sealed-vt-domain)
                                    ("knowledge_time_domain" sealed-kt-domain)
                                    ("modality" (symbol->string sealed-modality)))))
          (hash ("sealed" #f)
                ("reason" "evidence-store-closed")
                ("query_digest" qdig))))
      (hash ("sealed" #f)
            ("reason" (cond
                       ((evidence-store-closed? s) "evidence-store-closed")
                       ((not (evidence-seal-inputs-valid? prod sealed-vt sealed-kt tokens-count sealed-vt-domain sealed-kt-domain))
                        "invalid-seal-inputs")
                       ((not (eq? sealed-modality 'observed)) "unobserved-temporal-modality-forbidden")
                       (else "promotion-requires-0ulp-untainted-authorized")))
            ("query_digest" qdig)))))

;;; Closed ASCENT Dusa admissible tier set directly invoking upstream
;;; `agentic-ai-lab-solve-causal-tiers`.
(def (admissible-causal-tiers (auth? : :boolean)
                              (taint-clean? : :boolean)
                              (cone-dirty? : :boolean)
                              (from-0ulp? : :boolean)
                              (q-match? : :boolean)
                              (p-match? : :boolean)
                              (kv-clean? : :boolean))
  => :list
  (let ((rcpt (agentic-ai-lab-solve-causal-tiers
                "live-tier-solve" auth? taint-clean? cone-dirty?
                from-0ulp? q-match? p-match? kv-clean?)))
    (:- (.ref rcpt 'admissible-tiers) :list)))

(def (%extract-endorsement cc-obj)
  (let ((end-obj (%hget cc-obj "endorsement")))
    (cond
     ((hash-table? end-obj) end-obj)
     ((%nonempty-str? (%hget cc-obj "endorser"))
      (let ((h (hash ("proposer" (%as-str (%hget cc-obj "proposer") "agent-proposer"))
                     ("endorser" (%as-str (%hget cc-obj "endorser") ""))
                     ("bound_cut" (%as-str (%hget cc-obj "endorsement_bound_cut") "")))))
        (when (%nonempty-str? (%hget cc-obj "endorsement_content_digest"))
          (hash-put! h "content_digest" (%hget cc-obj "endorsement_content_digest")))
        h))
     (else #f))))

;;; Stateful Tier-0 Zero-Thinking Causal Bypass against the unified `fact-store`:
;;;   - Invokes real upstream `agentic-ai-lab-bitemporal-cone-assess` (SHA-256 receipt
;;;     with strict clock-domain & modality fail-closed).
;;;   - Invokes real upstream `agentic-ai-lab-solve-causal-tiers` (ASCENT Dusa solver).
;;;   - Invokes real upstream Slice 51 `agentic-ai-lab-ai-agentic-context-admit-memory-promotion`.
;;;   - Invokes real upstream `agentic-ai-lab-evidence-calibrate` when calibration inputs
;;;     or `llm_claimed_pass` are present.
(def (evidence-store-execute-or-bypass! (estore : evidence-store)
                                        (facts : fact-store)
                                        cc-obj
                                        (prompt : :string)
                                        (max-toks : :fixnum)
                                        run-live-decode!)
  (using (es estore :- evidence-store)
    (let* ((t0        (%now-s))
           (qdig      (%as-fx (%hget cc-obj "query_digest") 0))
           (cdig      (%as-str (%hget cc-obj "contract_digest") ""))
           (ekey      (%evidence-key qdig cdig))
           (req-prod  (hash->producer-digest (%hget cc-obj "producer_digest")))
           (prod-str  (producer-digest->string req-prod))
           (qcut      (%hget cc-obj "query_cut"))
           (qv        (if (hash-table? qcut) (%as-fx (%hget qcut "valid_time") 0) 0))
           (qk        (if (hash-table? qcut) (%as-fx (%hget qcut "knowledge_time") 0) 0))
           (q-vt-dom  (if (and (hash-table? qcut) (%nonempty-str? (%hget qcut "valid_time_domain")))
                        (%hget qcut "valid_time_domain")
                        default-valid-time-domain))
           (q-kt-dom  (if (and (hash-table? qcut) (%nonempty-str? (%hget qcut "knowledge_time_domain")))
                        (%hget qcut "knowledge_time_domain")
                        default-knowledge-time-domain))
           (q-mod     (normalize-temporal-modality (and (hash-table? qcut) (%hget qcut "modality"))))
           (q-axes    (make-temporal-axes
                        (string-append "query-" (number->string qdig))
                        qv qk q-vt-dom q-kt-dom q-mod q-mod))
           (live-cut  (%cut-string qv qk q-vt-dom q-kt-dom))
           (deps      (let ((ks (%hget cc-obj "dep_keys"))) (if (list? ks) ks '())))
           (auth?     (%hget-bool cc-obj "policy_authorized" #t))
           (taint-ok? (%hget-bool cc-obj "taint_clean" #t))
           (origin    (%normalize-origin-trust (or (%hget cc-obj "origin_trust")
                                                   (%hget cc-obj "origin_role"))))
           (req-quar? (or (%hget-bool cc-obj "quarantine" #f)
                          (eq? origin 'untrusted-ingest)))
           (proposer  (%as-str (%hget cc-obj "proposer") "agent-proposer"))
           (req-defs  (%string-list (%hget cc-obj "open_defeaters")))
           (endorsement (%extract-endorsement cc-obj))
           (reject-q? (%hget-bool cc-obj "reject_quarantined" #f))
           (self-ok?  (%hget-bool cc-obj "self_claimed_success"
                                  (%hget-bool cc-obj "llm_claimed_pass" #f)))
           (cal-raw   (%hget cc-obj "calibration"))
           (has-cal?  (or (hash-table? cal-raw)
                          (and (hash-table? cc-obj) (hash-key? cc-obj "llm_claimed_pass")))))
      ;; Atomically fetch entry and execute any Slice 51 quarantine promotion/rejection
      ;; under `es.mx` so concurrent reject vs promote cannot resurrect a rejected entry.
      (let-values (((entry quar-decision recallable? cand-tier)
                    (with-completion-fifo-gate es.mx
                      
                        (let ((ent (if (evidence-store-closed? es) #f (hash-get es.entries ekey))))
                          (if (and ent (evidence-entry? ent)
                                   (string=? (evidence-entry-contract-digest ent) cdig))
                            (using (e ent :- evidence-entry)
                              (let ((cur-tier (.ref e.memory-candidate 'memory-tier)))
                                (if (not (eq? cur-tier 'recallable))
                                  (let-values (((updated-cand dec)
                                                (evidence-admit-quarantine-promotion
                                                  ent live-cut endorsement reject-q?)))
                                    (when (or (eq? (hash-get dec "promoted") #t) reject-q?)
                                      (set! e.memory-candidate updated-cand)
                                      (when (eq? (hash-get dec "promoted") #t)
                                        (set! e.endorser (hash-get dec "endorser"))))
                                    (let ((new-tier (.ref e.memory-candidate 'memory-tier)))
                                      (values ent dec (eq? new-tier 'recallable) new-tier)))
                                  (values ent #f #t 'recallable))))
                            (values #f #f #f #f))))))
        (let* ((has-entry? (and entry (evidence-entry? entry)
                                (string=? (evidence-entry-contract-digest entry) cdig)))
               (s-axes     (if has-entry?
                             (using (e entry :- evidence-entry)
                               (make-temporal-axes
                                 (string-append "sealed-" (number->string qdig))
                                 e.sealed-vt e.sealed-kt
                                 e.sealed-vt-domain e.sealed-kt-domain
                                 e.sealed-modality e.sealed-modality))
                             q-axes))
               (cone-deps  (if has-entry? (evidence-entry-dep-keys entry) deps))
               (cone-rcpt  (fact-store-assess-bitemporal-cone
                             facts
                             (string-append "cone-" (number->string qdig))
                             cone-deps s-axes q-axes))
               (uncertain? (eq? (hash-get cone-rcpt "incomparable_or_unknown") #t))
               (dirty?     (if has-entry?
                             (eq? (hash-get cone-rcpt "cone_dirty") #t)
                             uncertain?))
               (e-taint?   (if has-entry? (evidence-entry-taint-clean? entry) #t))
               (e-0ulp?    (if has-entry? (evidence-entry-from-0ulp? entry) #f))
               (p-match?   (if has-entry?
                             (producer-digest-equal? (evidence-entry-producer entry) req-prod)
                             #f))
               ;; Live ASCENT Dusa Anti-Hallucination Calibration
               (cal-rcpt
                (if has-cal?
                  (let ((c-in (if (hash-table? cal-raw)
                                (let ((cp (hash-copy cal-raw)))
                                  (when (and (not (hash-key? cp "llm_claimed_pass"))
                                             (hash-key? cc-obj "llm_claimed_pass"))
                                    (hash-put! cp "llm_claimed_pass" (hash-get cc-obj "llm_claimed_pass")))
                                  cp)
                                (hash ("llm_claimed_pass" self-ok?)))))
                    (evidence-assess-calibration
                      (string-append "cal-" (number->string qdig))
                      c-in (not dirty?) (and taint-ok? e-taint?) prod-str))
                  #f))
               (cal-rejected? (and cal-rcpt
                                   (not (string=? (hash-get cal-rcpt "verdict") "promote"))))
               (eff-auth? (and auth? (not cal-rejected?)))
               ;; Real upstream ASCENT Dusa closed-set tier routing
               (tier-rcpt (agentic-ai-lab-solve-causal-tiers
                            (string-append "tier-" (number->string qdig))
                            eff-auth? (and taint-ok? e-taint?) dirty? e-0ulp?
                            (and has-entry? recallable?) p-match? (and dirty? (not uncertain?))))
               (tiers     (.ref tier-rcpt 'admissible-tiers))
               (best      (.ref tier-rcpt 'selected-tier))
               (tier-wire (hash ("kind" (symbol->string (.ref tier-rcpt 'kind)))
                                ("identity" (.ref tier-rcpt 'identity))
                                ("semantic_digest" (.ref tier-rcpt 'semantic-digest))
                                ("selected_tier" (symbol->string best))
                                ("admissible_tiers" (map symbol->string tiers))
                                ("dusa_provenance_steps" (length (.ref tier-rcpt 'dusa-provenance)))
                                ("runtime_executed" (.ref tier-rcpt 'runtime-executed?)))))
          (let ((attach-receipts!
                 (lambda (out)
                   (hash-put! out "bitemporal_cone_receipt" cone-rcpt)
                   (hash-put! out "causal_tier_receipt" tier-wire)
                   (when cal-rcpt
                     (hash-put! out "evidence_calibration" cal-rcpt))
                   (when quar-decision
                     (hash-put! out "quarantine" quar-decision))
                   (when (fx> (string-length cdig) 0)
                     (hash-put! out "contract_digest" cdig))
                   out)))
            (cond
              ((eq? best 'tier-decline)
               (attach-receipts!
                 (hash ("selected_tier" "tier-decline")
                       ("admissible_tiers" (map symbol->string tiers))
                       ("gpu_executed" #f)
                       ("cone_dirty" dirty?)
                       ("thinking_tokens" 0)
                       ("tokens_saved" 0)
                       ("wall_ms" (* (- (%now-s) t0) 1000.0))
                       ("text" ""))))
              ((and (eq? best 'tier-bypass) has-entry?)
               (using (e entry :- evidence-entry)
                 (attach-receipts!
                   (hash ("selected_tier" "tier-bypass")
                         ("admissible_tiers" (map symbol->string tiers))
                         ("gpu_executed" #f)
                         ("cone_dirty" #f)
                         ("thinking_tokens" 0)
                         ("tokens_saved" e.tokens-count)
                         ("wall_ms" (* (- (%now-s) t0) 1000.0))
                         ("text" (if (string? e.payload) e.payload ""))
                         ("memory_tier" (symbol->string (or cand-tier 'recallable)))
                         ("sealed_cut" (hash ("valid_time" e.sealed-vt)
                                             ("knowledge_time" e.sealed-kt)
                                             ("valid_time_domain" e.sealed-vt-domain)
                                             ("knowledge_time_domain" e.sealed-kt-domain)
                                             ("modality" (symbol->string e.sealed-modality))))))))
              (else
               (let ((pre-decode-epoch (fact-store-epoch facts))
                     (pre-log-len (length (fact-store-temporal-log-snapshot facts))))
                 (call-with-values
                   (lambda () (run-live-decode! prompt max-toks))
                   (lambda vals
                     (let* ((gen-text (if (and (pair? vals) (string? (car vals))) (car vals) ""))
                            (n-gen    (if (and (pair? vals) (pair? (cdr vals)) (fixnum? (cadr vals))) (cadr vals) 0))
                            (elig?    (if (and (pair? vals) (pair? (cdr vals)) (pair? (cddr vals)))
                                        (eq? (caddr vals) #t)
                                        #t))
                            (post-decode-epoch (fact-store-epoch facts))
                            (mid-flight-mutated?
                             (and (not (fx= post-decode-epoch pre-decode-epoch))
                                  (pair? deps)
                                  (let* ((dep-ks (map canon-dep-key deps))
                                         (dep-set (let ((ht (make-hash-table)))
                                                    (for-each (lambda (dk) (hash-put! ht dk #t)) dep-ks)
                                                    ht))
                                         (cur-log (fact-store-temporal-log-snapshot facts))
                                         (new-n (fxmax 0 (fx- (length cur-log) pre-log-len))))
                                    (or (let lp ((xs cur-log) (k new-n))
                                          (and (fx> k 0) (pair? xs)
                                               (let ((ev (car xs)))
                                                 (or (and (vector? ev)
                                                          (fx>= (vector-length ev) 1)
                                                          (hash-key? dep-set (canon-dep-key (vector-ref ev 0))))
                                                     (lp (cdr xs) (fx- k 1))))))
                                        (let lp2 ((ks dep-ks))
                                          (and (pair? ks)
                                               (let ((fe (fact-store-get facts (car ks))))
                                                 (or (and fe (not (fact-entry-valid? fe)))
                                                     (lp2 (cdr ks))))))))))
                            (can-seal? (and (not (evidence-store-closed? es))
                                            (not mid-flight-mutated?)
                                            auth? taint-ok? elig? (fx> n-gen 0)
                                            (eq? q-mod 'observed)
                                            (not cal-rejected?)))
                            (seal-origin (if req-quar? 'untrusted-ingest origin))
                            (pdig (%payload-digest qdig cdig gen-text))
                            (cal-dig (if cal-rcpt (hash-get cal-rcpt "semantic_digest") ""))
                            (cand (and can-seal?
                                       (%make-upstream-memory-candidate
                                         qdig seal-origin pdig proposer req-defs self-ok?)))
                            (seal-tier (and cand (.ref cand 'memory-tier)))
                            (did-seal?
                             (and can-seal?
                                  (with-completion-fifo-gate es.mx
                                    
                                      (if (evidence-store-closed? es)
                                        #f
                                        (begin
                                          (hash-put! es.entries ekey
                                                     (make-evidence-entry
                                                       qdig cdig req-prod qv qk q-vt-dom q-kt-dom q-mod
                                                       deps #t #t n-gen gen-text cand #f cal-dig))
                                          #t))))))
                       (let ((out (hash ("selected_tier" (symbol->string best))
                                        ("admissible_tiers" (map symbol->string tiers))
                                        ("gpu_executed" #t)
                                        ("cone_dirty" (or dirty? mid-flight-mutated?))
                                        ("thinking_tokens" n-gen)
                                        ("tokens_saved" 0)
                                        ("wall_ms" (* (- (%now-s) t0) 1000.0))
                                        ("text" gen-text)
                                        ("auto_sealed" (and did-seal? #t)))))
                         (when did-seal?
                           (hash-put! out "memory_tier" (symbol->string seal-tier))
                           (hash-put! out "payload_digest" pdig)
                           (when (and (not quar-decision) (eq? seal-tier 'quarantined))
                             (let ((probe (agentic-ai-lab-ai-agentic-context-admit-memory-promotion
                                            cand live-cut #f)))
                               (hash-put! out "quarantine"
                                          (hash ("kind" (symbol->string (.ref probe 'kind)))
                                                ("promoted" (.ref probe 'promoted?))
                                                ("reason" (symbol->string (.ref probe 'reason)))
                                                ("memory_tier" (symbol->string (.ref probe 'memory-tier)))
                                                ("origin_trust" (symbol->string (.ref cand 'origin-trust)))
                                                ("proposer" (.ref cand 'proposer))
                                                ("bound_cut" live-cut)
                                                ("payload_digest" pdig)
                                                ("open_defeaters" (.ref cand 'open-defeaters))
                                                ("action_authorized" (.ref probe 'action-authorized?)))))))
                         (unless did-seal?
                           (hash-put! out "seal_blocked_reason"
                                      (cond
                                       ((evidence-store-closed? es) "evidence-store-closed")
                                       (mid-flight-mutated? "bitemporal-cone-mutated-during-decode")
                                       ((not (eq? q-mod 'observed)) "unobserved-temporal-modality-forbidden")
                                       (cal-rejected? "evidence-calibration-rejected")
                                       (else "decode-unverified-or-rejected"))))
                         (attach-receipts! out))))))))))))))

(def (evidence-store-sealed?) => :boolean
  (if (and (producer-digest-valid? (make-producer-digest 1 0 1 16))
           (evidence-provenance-inputs-valid? "m" "g" "abi" 0)
           (evidence-seal-inputs-valid? (make-producer-digest 1 0 1 16) 0 0 0
                                        default-valid-time-domain default-knowledge-time-domain))
    #t #f))
