;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Domain Module: `Modules.evidence` (`store.ss`)
;;;
;;; Owns Kontinuum's Causal Evidence Store, `producer-digest` identity,
;;; 0-ULP + untainted + authorized evidence promotion gate, and Bi-Temporal
;;; Tier-0 Zero-Thinking Causal Bypass.
;;;
;;; Note: Context-Graph Anti-Hallucination Calibration lives exclusively in
;;; upstream `tao3k/agentic-ai-lab` (`modules/temporal-causality/evidence/calibration.ss`,
;;; backed by real `:gerbil-ascent/program/api` Dusa provenance) and is consumed
;;; via `Compiler.live-evolution` — never duplicated in Runtime.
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
  ((query-digest    : :fixnum)
   (contract-digest : :string)
   (producer        : producer-digest)
   (sealed-vt       : :fixnum)
   (sealed-kt       : :fixnum)
   (dep-keys        : :list)
   (taint-clean?    : :boolean)
   (from-0ulp?      : :boolean)
   (tokens-count    : :fixnum)
   (payload         : :t))
  final: #t)

(defstruct evidence-store
  ((entries : :t)   ; hash-table: (cons query-digest contract-digest) -> evidence-entry
   (mx      : :t))
  final: #t)

(def (%evidence-key (qdig : :fixnum) (cdig : :string))
  (cons qdig cdig))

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
                           payload
                           (contract-digest : :string := ""))
  (using (s es :- evidence-store)
    (if (and from-0ulp? taint-clean? policy-auth?)
      (begin
        (mutex-lock! s.mx)
        (hash-put! s.entries (%evidence-key qdig contract-digest)
                   (make-evidence-entry qdig contract-digest prod sealed-vt sealed-kt dep-keys
                                        taint-clean? from-0ulp? tokens-count payload))
        (mutex-unlock! s.mx)
        (hash ("sealed" #t)
              ("query_digest" qdig)
              ("contract_digest" contract-digest)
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
           (cdig      (%as-str (%hget cc-obj "contract_digest") ""))
           (ekey      (%evidence-key qdig cdig))
           (req-prod  (hash->producer-digest (%hget cc-obj "producer_digest")))
           (qcut      (%hget cc-obj "query_cut"))
           (qv        (if (hash-table? qcut) (%as-fx (%hget qcut "valid_time") 0) 0))
           (qk        (if (hash-table? qcut) (%as-fx (%hget qcut "knowledge_time") 0) 0))
           (deps      (let ((ks (%hget cc-obj "dep_keys"))) (if (list? ks) ks '())))
           (auth?     (%as-bool (%hget cc-obj "policy_authorized") #t))
           (taint-ok? (%as-bool (%hget cc-obj "taint_clean") #t)))
      (mutex-lock! es.mx)
      (let ((entry (hash-get es.entries ekey)))
        (mutex-unlock! es.mx)
        (let* ((has-entry? (and entry (evidence-entry? entry)
                                (string=? (evidence-entry-contract-digest entry) cdig)))
               (dirty?     (if has-entry?
                             (using (e entry :- evidence-entry)
                               (fact-store-cone-dirty? facts e.dep-keys e.sealed-vt e.sealed-kt qv qk))
                             #f))
               (e-taint?   (if has-entry? (evidence-entry-taint-clean? entry) #t))
               (e-0ulp?    (if has-entry? (evidence-entry-from-0ulp? entry) #f))
               (p-match?   (if has-entry?
                             (producer-digest-equal? (evidence-entry-producer entry) req-prod)
                             #f))
               (tiers      (admissible-causal-tiers
                             auth? (and taint-ok? e-taint?) dirty? e-0ulp?
                             has-entry? p-match? dirty?))
               (best       (cond
                             ((memq 'tier-bypass tiers)       'tier-bypass)
                             ((memq 'tier-linear-delta tiers) 'tier-linear-delta)
                             ((memq 'tier-full-cold tiers)    'tier-full-cold)
                             (else                            'tier-decline))))
          (cond
            ((eq? best 'tier-decline)
             (hash ("selected_tier" "tier-decline")
                   ("admissible_tiers" (map symbol->string tiers))
                   ("gpu_executed" #f)
                   ("cone_dirty" dirty?)
                   ("thinking_tokens" 0)
                   ("tokens_saved" 0)
                   ("wall_ms" (* (- (%now-s) t0) 1000.0))
                   ("text" "")))
            ((eq? best 'tier-bypass)
             (using (e entry :- evidence-entry)
               (let ((out (hash ("selected_tier" "tier-bypass")
                                ("admissible_tiers" (map symbol->string tiers))
                                ("gpu_executed" #f)
                                ("cone_dirty" #f)
                                ("thinking_tokens" 0)
                                ("tokens_saved" e.tokens-count)
                                ("wall_ms" (* (- (%now-s) t0) 1000.0))
                                ("text" (if (string? e.payload) e.payload ""))
                                ("sealed_cut" (hash ("valid_time" e.sealed-vt) ("knowledge_time" e.sealed-kt))))))
                 (when (fx> (string-length cdig) 0)
                   (hash-put! out "contract_digest" cdig))
                 out)))
            (else
             (call-with-values
               (lambda () (run-live-decode! prompt max-toks))
               (lambda vals
                 (let* ((gen-text (if (and (pair? vals) (string? (car vals))) (car vals) ""))
                        (n-gen    (if (and (pair? vals) (pair? (cdr vals)) (fixnum? (cadr vals))) (cadr vals) 0))
                        (elig?    (if (and (pair? vals) (pair? (cdr vals)) (pair? (cddr vals)))
                                    (eq? (caddr vals) #t)
                                    #t))
                        (can-seal? (and auth? taint-ok? elig? (fx> n-gen 0))))
                   (when can-seal?
                     (mutex-lock! es.mx)
                     (hash-put! es.entries ekey
                                (make-evidence-entry
                                  qdig cdig req-prod qv qk deps #t #t n-gen gen-text))
                     (mutex-unlock! es.mx))
                   (let ((out (hash ("selected_tier" (symbol->string best))
                                    ("admissible_tiers" (map symbol->string tiers))
                                    ("gpu_executed" #t)
                                    ("cone_dirty" dirty?)
                                    ("thinking_tokens" n-gen)
                                    ("tokens_saved" 0)
                                    ("wall_ms" (* (- (%now-s) t0) 1000.0))
                                    ("text" gen-text)
                                    ("auto_sealed" can-seal?))))
                     (when (fx> (string-length cdig) 0)
                       (hash-put! out "contract_digest" cdig))
                     (unless can-seal?
                       (hash-put! out "seal_blocked_reason" "decode-unverified-or-rejected"))
                     out)))))))))))
