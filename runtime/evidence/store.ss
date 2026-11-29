;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Modules.evidence` (`store.ss`)
;;;
;;; Owns Kontinuum's Causal Evidence Store, `producer-digest` identity,
;;; 0-ULP + untainted + authorized evidence promotion gate, Context-Graph
;;; Anti-Hallucination Calibration (broken-edge provenance + divergence-preserving
;;; weighted ranking), and Bi-Temporal Tier-0 Zero-Thinking Causal Bypass.
;;;
;;; Pure domain module — imports ONLY `../temporal-causality/store.ss`.
;;; Zero HTTP or JSON-library coupling.
;;;
;;; Formally aligned with:
;;;   - `dev/proofs/lean/MarlinCausalBypass.lean`
;;;   - `dev/proofs/lean/SelfEvolutionEval.lean`

(import "../temporal-causality/store.ss")

(export (struct-out producer-digest)
        (struct-out evidence-entry)
        (struct-out evidence-store)
        producer-digest-equal?
        producer-digest->hash
        hash->producer-digest
        make-live-evidence-store
        evidence-store-count
        evidence-store-seal!
        admissible-causal-tiers
        route-causal-query
        calibrate-context-graph-evidence
        evidence-store-execute-or-bypass!)

(def (%now-s)
  (time->seconds (current-time)))

(def (%as-fx v (d : :fixnum)) => :fixnum (if (fixnum? v) v d))
(def (%as-bool v (d : :boolean)) => :boolean (cond ((eq? v #t) #t) ((eq? v #f) #f) (else d)))
(def (%as-str v (d : :string)) => :string (if (string? v) v d))

(def (%hget obj key)
  (and (hash-table? obj) (hash-get obj key)))

(defstruct producer-digest
  ((weights-id   : :fixnum)
   (prefix-layer : :fixnum)
   (numeric-mode : :fixnum)
   (kv-layout    : :fixnum))
  final: #t)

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
  ((query-digest : :fixnum)
   (producer     : producer-digest)
   (sealed-vt    : :fixnum)
   (sealed-kt    : :fixnum)
   (dep-keys     : :list)
   (taint-clean? : :boolean)
   (from-0ulp?   : :boolean)
   (tokens-count : :fixnum)
   (payload      : :t))
  final: #t)

(defstruct evidence-store
  ((entries : :t)   ; hash-table: query-digest -> evidence-entry
   (mx      : :t))
  final: #t)

(def (make-live-evidence-store)
  => evidence-store
  (make-evidence-store (make-hash-table) (make-mutex 'kont-evidence-store)))

(def (evidence-store-count (es : evidence-store))
  => :fixnum
  (using (s es :- evidence-store)
    (mutex-lock! s.mx)
    (let ((n (hash-length s.entries)))
      (mutex-unlock! s.mx)
      n)))

;;; Seal verified 0-ULP causal evidence (`promotion_requires_0ulp_and_clean`).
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
                           payload)
  (using (s es :- evidence-store)
    (if (and from-0ulp? taint-clean? policy-auth?)
      (begin
        (mutex-lock! s.mx)
        (hash-put! s.entries qdig
                   (make-evidence-entry qdig prod sealed-vt sealed-kt dep-keys
                                        taint-clean? from-0ulp? tokens-count payload))
        (mutex-unlock! s.mx)
        (hash ("sealed" #t)
              ("query_digest" qdig)
              ("sealed_cut" (hash ("valid_time" sealed-vt) ("knowledge_time" sealed-kt)))))
      (hash ("sealed" #f)
            ("reason" "promotion-requires-0ulp-untainted-authorized")
            ("query_digest" qdig)))))

;;; Closed Dusa admissible tier set (`Kontinuum.MarlinCausalBypass.marlinThinkingChoices`).
(def (admissible-causal-tiers (auth? : :boolean)
                              (taint-clean? : :boolean)
                              (cone-dirty? : :boolean)
                              (from-0ulp? : :boolean)
                              (q-match? : :boolean)
                              (p-match? : :boolean)
                              (kv-clean? : :boolean))
  => :list
  (if (or (not auth?) (not taint-clean?))
    '(tier-decline)
    (let* ((bypass? (and (not cone-dirty?) from-0ulp? q-match? p-match?))
           (acc '(tier-decline tier-full-cold))
           (acc (if kv-clean? (cons 'tier-linear-delta acc) acc)))
      (if bypass? (cons 'tier-bypass acc) acc))))

;;; Pure bi-temporal tier routing query (stateless dry-run or live fact-store).
(def (route-causal-query obj (facts #f))
  (let* ((ev-obj      (%hget obj "evidence"))
         (req-query   (%as-fx (%hget obj "query_digest") 0))
         (req-prod    (hash->producer-digest (%hget obj "producer_digest")))
         (qcut-obj    (%hget obj "query_cut"))
         (qv          (if (hash-table? qcut-obj) (%as-fx (%hget qcut-obj "valid_time") 0) 0))
         (qk          (if (hash-table? qcut-obj) (%as-fx (%hget qcut-obj "knowledge_time") 0) 0))
         (events-raw  (%hget obj "temporal_events"))
         (kv-clean?   (%as-bool (%hget obj "kv_prefix_clean") #t))
         (auth?       (%as-bool (%hget obj "policy_authorized") #t))
         (delta-toks  (%as-fx (%hget obj "delta_tokens") 32))
         (full-toks   (%as-fx (%hget obj "full_tokens") 512))
         (has-ev?     (hash-table? ev-obj))
         (ev-query    (if has-ev? (%as-fx (%hget ev-obj "query_digest") -1) -1))
         (ev-prod     (if has-ev? (hash->producer-digest (%hget ev-obj "producer_digest")) req-prod))
         (scut-obj    (and has-ev? (%hget ev-obj "sealed_cut")))
         (sv          (if (hash-table? scut-obj) (%as-fx (%hget scut-obj "valid_time") 0) 0))
         (sk          (if (hash-table? scut-obj) (%as-fx (%hget scut-obj "knowledge_time") 0) 0))
         (dep-keys    (let ((ks (and has-ev? (%hget ev-obj "dep_keys")))) (if (list? ks) ks '())))
         (taint-ok?   (if has-ev? (%as-bool (%hget ev-obj "taint_clean") #t) #t))
         (from-0ulp?  (if has-ev? (%as-bool (%hget ev-obj "from_0ulp") #f) #f))
         (ev-payload  (and has-ev? (%hget ev-obj "payload")))
         (dirty?      (cond
                        ((list? events-raw)
                         (temporal-cone-dirty? dep-keys sv sk qv qk events-raw))
                        ((fact-store? facts)
                         (fact-store-cone-dirty? facts dep-keys sv sk qv qk))
                        (else #f)))
         (tiers       (admissible-causal-tiers
                        auth? taint-ok? dirty? from-0ulp?
                        (fx= ev-query req-query)
                        (producer-digest-equal? ev-prod req-prod)
                        kv-clean?))
         (best        (cond
                        ((memq 'tier-bypass tiers)       'tier-bypass)
                        ((memq 'tier-linear-delta tiers) 'tier-linear-delta)
                        ((memq 'tier-full-cold tiers)    'tier-full-cold)
                        (else                            'tier-decline)))
         (toks        (cond
                        ((eq? best 'tier-bypass)       0)
                        ((eq? best 'tier-linear-delta) delta-toks)
                        ((eq? best 'tier-full-cold)    full-toks)
                        (else                          0)))
         (saved       (cond
                        ((eq? best 'tier-bypass)       full-toks)
                        ((eq? best 'tier-linear-delta) (fxmax 0 (fx- full-toks delta-toks)))
                        (else                          0))))
    (hash ("selected_tier" (symbol->string best))
          ("admissible_tiers" (map symbol->string tiers))
          ("cone_dirty" dirty?)
          ("thinking_tokens" toks)
          ("tokens_saved" saved)
          ("bypass_payload" (if (eq? best 'tier-bypass) ev-payload #f)))))

;;; Context-Graph Anti-Hallucination Calibration (`SelfEvolutionEval.lean`):
;;; Verifies candidate promotion strictly against ground-truth evidence edges,
;;; independent of LLM self-report, returning exact broken-edge provenance and
;;; divergence-preserving weighted scores.
(def (calibrate-context-graph-evidence obj)
  (let* ((claim?     (%as-bool (%hget obj "llm_claimed_pass") #f))
         (ev-obj     (%hget obj "evidence"))
         (w-obj      (%hget obj "weights"))
         (m-obj      (%hget obj "metrics"))
         (exp-sha    (if (hash-table? ev-obj) (%as-str (%hget ev-obj "expected_sha") "") ""))
         (rec-sha    (if (hash-table? ev-obj) (%as-str (%hget ev-obj "receipt_sha") "") ""))
         (exp-prod   (if (hash-table? ev-obj) (hash->producer-digest (%hget ev-obj "expected_producer")) (hash->producer-digest #f)))
         (rec-prod   (if (hash-table? ev-obj) (hash->producer-digest (%hget ev-obj "receipt_producer")) (hash->producer-digest #f)))
         (cmd-ok?    (if (hash-table? ev-obj) (%as-bool (%hget ev-obj "cmd_receipt_ok") #f) #f))
         (hw-ok?     (if (hash-table? ev-obj) (%as-bool (%hget ev-obj "hw_receipt_ok") #f) #f))
         (spec-ok?   (if (hash-table? ev-obj) (%as-bool (%hget ev-obj "user_spec_ok") #f) #f))
         (bt-ok?     (if (hash-table? ev-obj) (%as-bool (%hget ev-obj "bitemporal_clean") #f) #f))
         (taint-ok?  (if (hash-table? ev-obj) (%as-bool (%hget ev-obj "taint_clean") #f) #f))
         (edges      (let ((acc '()))
                       (unless taint-ok? (set! acc (cons "tainted" acc)))
                       (unless bt-ok?    (set! acc (cons "bitemporal-dirty" acc)))
                       (unless spec-ok?  (set! acc (cons "spec-violated" acc)))
                       (unless hw-ok?    (set! acc (cons "hw-unverified" acc)))
                       (unless cmd-ok?   (set! acc (cons "cmd-unverified" acc)))
                       (unless (producer-digest-equal? rec-prod exp-prod) (set! acc (cons "producer-mismatch" acc)))
                       (unless (string=? rec-sha exp-sha) (set! acc (cons "sha-mismatch" acc)))
                       acc))
         (gt-ok?     (null? edges))
         (verdicts   (cond
                       ((not taint-ok?) '("decline"))
                       (gt-ok?          '("decline" "promote"))
                       (else            '("decline" "calibrated-reject"))))
         (chosen     (cond
                       ((not taint-ok?) "decline")
                       (gt-ok?          "promote")
                       (else            "calibrated-reject")))
         (raw-score  (if (and (hash-table? w-obj) (hash-table? m-obj))
                       (+ (* (%as-fx (%hget w-obj "token_saving") 1) (%as-fx (%hget m-obj "token_saving") 0))
                          (* (%as-fx (%hget w-obj "latency_gain") 1) (%as-fx (%hget m-obj "latency_gain") 0))
                          (* (%as-fx (%hget w-obj "kv_reuse") 1) (%as-fx (%hget m-obj "kv_reuse_bonus") 0))
                          (* (%as-fx (%hget w-obj "peer_headroom") 1) (%as-fx (%hget m-obj "peer_headroom") 0)))
                       0))
         (eff-score  (if (string=? chosen "promote") raw-score 0)))
    (hash ("verdict" chosen)
          ("admissible_verdicts" verdicts)
          ("hallucination_caught" (and claim? (not gt-ok?)))
          ("effective_score" eff-score)
          ("broken_edges" edges))))

;;; Stateful Tier-0 Zero-Thinking Causal Bypass against the unified `fact-store`:
;;;   - Clean causal cone + matching `producer-digest` + 0-ULP untainted receipt ->
;;;     short-circuits with 0 GPU tokens (`tier-bypass`).
;;;   - Dirty cone or cold query -> runs `run-live-decode!` and auto-seals receipt.
(def (evidence-store-execute-or-bypass! (estore : evidence-store)
                                        (facts : fact-store)
                                        cc-obj
                                        (prompt : :string)
                                        (max-toks : :fixnum)
                                        run-live-decode!)
  (using (es estore :- evidence-store)
    (let* ((t0        (%now-s))
           (qdig      (%as-fx (%hget cc-obj "query_digest") 0))
           (req-prod  (hash->producer-digest (%hget cc-obj "producer_digest")))
           (qcut      (%hget cc-obj "query_cut"))
           (qv        (if (hash-table? qcut) (%as-fx (%hget qcut "valid_time") 0) 0))
           (qk        (if (hash-table? qcut) (%as-fx (%hget qcut "knowledge_time") 0) 0))
           (deps      (let ((ks (%hget cc-obj "dep_keys"))) (if (list? ks) ks '())))
           (auth?     (%as-bool (%hget cc-obj "policy_authorized") #t))
           (taint-ok? (%as-bool (%hget cc-obj "taint_clean") #t)))
      (mutex-lock! es.mx)
      (let ((entry (hash-get es.entries qdig)))
        (mutex-unlock! es.mx)
        (cond
          ((or (not auth?) (not taint-ok?))
           (hash ("selected_tier" "tier-decline")
                 ("gpu_executed" #f)
                 ("cone_dirty" #f)
                 ("thinking_tokens" 0)
                 ("tokens_saved" 0)
                 ("wall_ms" (* (- (%now-s) t0) 1000.0))
                 ("text" "")))
          ((and entry
                (evidence-entry? entry)
                (using (e entry :- evidence-entry)
                  (and e.taint-clean?
                       e.from-0ulp?
                       (producer-digest-equal? e.producer req-prod)
                       (not (fact-store-cone-dirty? facts e.dep-keys e.sealed-vt e.sealed-kt qv qk)))))
           (using (e entry :- evidence-entry)
             (hash ("selected_tier" "tier-bypass")
                   ("gpu_executed" #f)
                   ("cone_dirty" #f)
                   ("thinking_tokens" 0)
                   ("tokens_saved" e.tokens-count)
                   ("wall_ms" (* (- (%now-s) t0) 1000.0))
                   ("text" (if (string? e.payload) e.payload ""))
                   ("sealed_cut" (hash ("valid_time" e.sealed-vt) ("knowledge_time" e.sealed-kt))))))
          (else
           (let* ((was-dirty? (and entry
                                   (evidence-entry? entry)
                                   (using (e entry :- evidence-entry)
                                     (fact-store-cone-dirty? facts e.dep-keys e.sealed-vt e.sealed-kt qv qk))))
                  (tier-str   (if was-dirty? "tier-linear-delta" "tier-full-cold")))
             (let-values (((gen-text n-gen) (run-live-decode! prompt max-toks)))
               (mutex-lock! es.mx)
               (hash-put! es.entries qdig
                          (make-evidence-entry
                            qdig req-prod qv qk deps #t #t n-gen gen-text))
               (mutex-unlock! es.mx)
               (hash ("selected_tier" tier-str)
                     ("gpu_executed" #t)
                     ("cone_dirty" (if was-dirty? #t #f))
                     ("thinking_tokens" n-gen)
                     ("tokens_saved" 0)
                     ("wall_ms" (* (- (%now-s) t0) 1000.0))
                     ("text" gen-text)
                     ("auto_sealed" #t))))))))))
