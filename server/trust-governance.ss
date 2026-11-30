;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0014 Stage B: Live 4-Tuple Governed KV Prefix Admission & 5-Level Trust
;;; Lattice Adapter (`server/trust-governance.ss`).
;;;
;;; Directly imports and executes upstream `tao3k/agentic-ai-lab`:
;;;   - `modules/ai-agentic-context/funs-trust-lattice`:
;;;       `agentic-ai-lab-ai-agentic-context-trust-rank`
;;;       `agentic-ai-lab-ai-agentic-context-trust<=?`
;;;       `agentic-ai-lab-ai-agentic-context-endorsement-receipt`
;;;       `agentic-ai-lab-ai-agentic-context-admit-trust-promotion`
;;;       `agentic-ai-lab-ai-agentic-context-restriction-envelope`
;;;       `agentic-ai-lab-ai-agentic-context-kv-prefix-admit`
;;;
;;; Enforces across ALL live Kontinuum KV/prefix sharing surfaces (C4 Graph-KV,
;;; Radix TTL sessions, global COW spines, single-flight prefill coalescer,
;;; speculative lineage pool, and DRAM<->HBM tiering):
;;;   1. 4-Tuple KV Prefix Isolation: `domain x principal x restriction_digest x producer_key`.
;;;   2. 5-Level Trust Lattice (`untrusted-data < observed-fact < model-proposal <
;;;      user-intent < system-policy`): unendorsed trust escalation fails closed.
;;;   3. RestrictionEnvelope SHA-256 digest & trust ceiling enforcement.
;;; Strictly ZERO `Any` / `:t` types.

(import :std/sync/atomic
        (only-in :clan/poo/object .ref)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-trust-rank
                 agentic-ai-lab-ai-agentic-context-trust<=?
                 agentic-ai-lab-ai-agentic-context-endorsement-receipt
                 agentic-ai-lab-ai-agentic-context-admit-trust-promotion
                 agentic-ai-lab-ai-agentic-context-restriction-envelope
                 agentic-ai-lab-ai-agentic-context-kv-prefix-admit)
        :tao3k/kontinuum/server/http-json)

(export (struct-out kv-isolation-context)
        default-kv-domain
        default-kv-principal
        default-kv-restriction-digest
        parse-trust-role
        valid-trust-role-str?
        default-kv-isolation-context
        parse-and-evaluate-trust-governance
        governed-kv-prefix-admit
        kv-isolation-context->hash
        trust-governance-metrics
        reset-trust-governance-metrics!)

(def default-kv-domain "default-domain")
(def default-kv-principal "default-principal")
(def default-kv-restriction-digest "sha256:default-restriction")

;; Atomic telemetry counters exported on `GET /metrics`.
(def *gov-kv-admitted*            (make-atomic-fxbox 0))
(def *gov-kv-blocked-domain*      (make-atomic-fxbox 0))
(def *gov-kv-blocked-principal*   (make-atomic-fxbox 0))
(def *gov-kv-blocked-restriction* (make-atomic-fxbox 0))
(def *gov-kv-blocked-prefix*      (make-atomic-fxbox 0))
(def *gov-trust-denied*           (make-atomic-fxbox 0))
(def *gov-trust-endorsed*         (make-atomic-fxbox 0))

(def (reset-trust-governance-metrics!)
  => :void
  (atomic-fxbox-set! *gov-kv-admitted* 0 (memory-order release))
  (atomic-fxbox-set! *gov-kv-blocked-domain* 0 (memory-order release))
  (atomic-fxbox-set! *gov-kv-blocked-principal* 0 (memory-order release))
  (atomic-fxbox-set! *gov-kv-blocked-restriction* 0 (memory-order release))
  (atomic-fxbox-set! *gov-kv-blocked-prefix* 0 (memory-order release))
  (atomic-fxbox-set! *gov-trust-denied* 0 (memory-order release))
  (atomic-fxbox-set! *gov-trust-endorsed* 0 (memory-order release))
  (void))

(def (trust-governance-metrics)
  (hash ("kv_prefix_admitted" (atomic-fxbox-ref *gov-kv-admitted* (memory-order acquire)))
        ("kv_prefix_blocked_domain" (atomic-fxbox-ref *gov-kv-blocked-domain* (memory-order acquire)))
        ("kv_prefix_blocked_principal" (atomic-fxbox-ref *gov-kv-blocked-principal* (memory-order acquire)))
        ("kv_prefix_blocked_restriction" (atomic-fxbox-ref *gov-kv-blocked-restriction* (memory-order acquire)))
        ("kv_prefix_blocked_prefix" (atomic-fxbox-ref *gov-kv-blocked-prefix* (memory-order acquire)))
        ("trust_escalations_blocked" (atomic-fxbox-ref *gov-trust-denied* (memory-order acquire)))
        ("trust_promotions_endorsed" (atomic-fxbox-ref *gov-trust-endorsed* (memory-order acquire)))))

(def (%nonempty-str? v)
  => :boolean
  (and (string? v) (fx> (string-length v) 0)))

(def (%opt-str obj (key : :string) (default-val : :string))
  => :string
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((v (hash-get obj key)))
      (if (%nonempty-str? v) v default-val))
    default-val))

(def (%str-list obj (key : :string))
  => :list
  (if (and (hash-table? obj) (hash-key? obj key))
    (let ((xs (hash-get obj key)))
      (if (list? xs)
        (let lp ((rs xs :- :list) (acc '() :- :list))
          => :list
          (if (null? rs)
            (reverse acc)
            (lp (cdr rs) (if (%nonempty-str? (car rs)) (cons (car rs) acc) acc))))
        '()))
    '()))

(def (valid-trust-role-str? s)
  => :boolean
  (and (string? s)
       (or (string=? s "untrusted-data")
           (string=? s "observed-fact")
           (string=? s "model-proposal")
           (string=? s "user-intent")
           (string=? s "system-policy"))))

(def (parse-trust-role v (default-role : :symbol := 'user-intent))
  => :symbol
  (cond
   ((or (eq? v 'untrusted-data) (and (string? v) (string=? v "untrusted-data"))) 'untrusted-data)
   ((or (eq? v 'observed-fact)  (and (string? v) (string=? v "observed-fact")))  'observed-fact)
   ((or (eq? v 'model-proposal) (and (string? v) (string=? v "model-proposal"))) 'model-proposal)
   ((or (eq? v 'user-intent)    (and (string? v) (string=? v "user-intent")))    'user-intent)
   ((or (eq? v 'system-policy)  (and (string? v) (string=? v "system-policy")))  'system-policy)
   (else default-role)))

;;; Fixed-slot governed KV & Trust Lattice context attached to every live request
;;; and every pinned HBM/DRAM session/spine entry.
(defstruct kv-isolation-context
  ((domain              : :string)
   (principal           : :string)
   (restriction-digest  : :string)
   (producer-key        : :string)
   (composite-scope-key : :string)
   (origin-role         : :symbol)
   (requested-role      : :symbol)
   (effective-role      : :symbol)
   (trust-admitted?     : :boolean)
   (trust-reason        : :string)
   (envelope-digest     : :string)
   (endorsement-digest  : :string)
   (explicit?           : :boolean))
  final: #t)

(def (%make-scope-key (dom : :string) (prin : :string) (rdig : :string) (pkey : :string))
  => :string
  (string-append dom "|" prin "|" rdig "|" pkey))

(def (default-kv-isolation-context (producer-key : :string := "1:0:1:16"))
  => kv-isolation-context
  (make-kv-isolation-context
    default-kv-domain
    default-kv-principal
    default-kv-restriction-digest
    producer-key
    (%make-scope-key default-kv-domain default-kv-principal default-kv-restriction-digest producer-key)
    'user-intent
    'user-intent
    'user-intent
    #t
    "non-escalating"
    ""
    ""
    #f))

;;; Parse optional `"governance"` object from an OpenAI or `context_graph` payload
;;; and evaluate it directly through upstream `tao3k/agentic-ai-lab` Trust Lattice
;;; (`restriction-envelope`, `endorsement-receipt`, `admit-trust-promotion`, `trust<=?`).
(def (parse-and-evaluate-trust-governance (req-obj :~ hash-table?)
                                          (live-producer-key : :string))
  => kv-isolation-context
  (let* ((top-gov (json-get req-obj "governance"))
         (cg-obj  (json-get req-obj "context_graph"))
         (cg-gov  (and (hash-table? cg-obj) (json-get cg-obj "governance")))
         (gov-obj (cond
                   ((hash-table? top-gov) top-gov)
                   ((hash-table? cg-gov)  cg-gov)
                   (else #f))))
    (if (not gov-obj)
      (default-kv-isolation-context live-producer-key)
      (let* ((env-raw (json-get gov-obj "restriction_envelope"))
             (up-env
              (if (hash-table? env-raw)
                (let* ((edom  (%opt-str env-raw "domain" (%opt-str gov-obj "domain" default-kv-domain)))
                       (rdrs  (%str-list env-raw "readers"))
                       (dsts  (%str-list env-raw "destinations"))
                       (caps  (%str-list env-raw "capabilities"))
                       (obls  (%str-list env-raw "obligations"))
                       (ls-r  (json-get env-raw "lease_start"))
                       (le-r  (json-get env-raw "lease_end"))
                       (ls    (if (and (integer? ls-r) (exact? ls-r)) ls-r 0))
                       (le    (if (and (integer? le-r) (exact? le-r)) le-r 999999999))
                       (ceil  (parse-trust-role (json-get env-raw "trust_ceiling") 'system-policy)))
                  (agentic-ai-lab-ai-agentic-context-restriction-envelope
                    edom rdrs dsts caps ls le ceil obls))
                #f))
             (env-dig (if up-env (:- (.ref up-env 'semantic-digest) :string) ""))
             (dom     (if up-env
                        (:- (.ref up-env 'domain) :string)
                        (%opt-str gov-obj "domain" default-kv-domain)))
             (prin    (%opt-str gov-obj "principal" default-kv-principal))
             (rdig    (if (%nonempty-str? env-dig)
                        env-dig
                        (%opt-str gov-obj "restriction_digest" default-kv-restriction-digest)))
             (orig-r  (parse-trust-role (json-get gov-obj "origin_role") 'user-intent))
             (req-r   (parse-trust-role (json-get gov-obj "requested_role") orig-r))
             (cdig    (%opt-str gov-obj "content_digest" "sha256:live-request"))
             (lcut    (%opt-str gov-obj "live_cut" "live-cut-1"))
             (prop    (%opt-str gov-obj "proposer" prin))
             (end-raw (json-get gov-obj "endorsement"))
             (end-prop (and (hash-table? end-raw) (%opt-str end-raw "proposer" "")))
             (end-end  (and (hash-table? end-raw) (%opt-str end-raw "endorser" "")))
             (self-end? (and (hash-table? end-raw)
                             (%nonempty-str? end-prop)
                             (%nonempty-str? end-end)
                             (string=? end-prop end-end)))
             (up-end
              (if (and (hash-table? end-raw) (not self-end?)
                       (%nonempty-str? end-prop) (%nonempty-str? end-end))
                (let ((ecdig (%opt-str end-raw "content_digest" cdig))
                      (ecut  (%opt-str end-raw "bound_cut" ""))
                      (etgt  (parse-trust-role (json-get end-raw "target_role") req-r)))
                  (if (%nonempty-str? ecut)
                    (agentic-ai-lab-ai-agentic-context-endorsement-receipt
                      ecdig ecut end-prop end-end etgt)
                    #f))
                #f))
             (end-dig (if up-end (:- (.ref up-end 'semantic-digest) :string) ""))
             ;; Direct upstream 5-level Trust Lattice promotion check
             (dec (if self-end?
                    #f
                    (agentic-ai-lab-ai-agentic-context-admit-trust-promotion
                      orig-r req-r cdig lcut prop up-end)))
             (prom-ok? (if dec (eq? (.ref dec 'accepted?) #t) #f))
             (prom-rsn (if dec
                         (symbol->string (.ref dec 'reason))
                         "self-endorsement-forbidden"))
             (prom-role (if dec (:- (.ref dec 'effective-role) :symbol) orig-r))
             ;; Optional RestrictionEnvelope trust-ceiling check via upstream `trust<=?`
             (ceil-ok? (if (and prom-ok? up-env)
                         (eq? (agentic-ai-lab-ai-agentic-context-trust<=?
                                prom-role (.ref up-env 'trust-ceiling)) #t)
                         #t))
             (admitted? (and prom-ok? ceil-ok?))
             (final-rsn (if (and prom-ok? (not ceil-ok?))
                          "exceeds-envelope-trust-ceiling"
                          prom-rsn))
             (eff-role  (if admitted? prom-role orig-r)))
        (cond
         ((not admitted?)
          (atomic-fxbox-fetch-add! *gov-trust-denied* 1 (memory-order relaxed)))
         ((string=? final-rsn "endorsed-promotion")
          (atomic-fxbox-fetch-add! *gov-trust-endorsed* 1 (memory-order relaxed))))
        (make-kv-isolation-context
          dom prin rdig live-producer-key
          (%make-scope-key dom prin rdig live-producer-key)
          orig-r req-r eff-role admitted? final-rsn env-dig end-dig #t)))))

;;; Direct upstream 4-tuple KV prefix admission (`domain x principal x
;;; restriction_digest x producer_key|prefix`).
;;; Returns `(values admitted? reason-str)` and updates live `/metrics` counters.
(def (governed-kv-prefix-admit (cached : kv-isolation-context)
                               (req : kv-isolation-context)
                               (cached-prefix : :string := "")
                               (req-prefix : :string := "")
                               (record-metrics? : :boolean := #t))
  (using ((c cached :- kv-isolation-context)
          (r req :- kv-isolation-context))
    (let* ((cp (if (fx> (string-length cached-prefix) 0)
                 (string-append c.producer-key "|" cached-prefix)
                 c.producer-key))
           (rp (if (fx> (string-length req-prefix) 0)
                 (string-append r.producer-key "|" req-prefix)
                 r.producer-key))
           (dec (agentic-ai-lab-ai-agentic-context-kv-prefix-admit
                  c.domain c.principal c.restriction-digest cp
                  r.domain r.principal r.restriction-digest rp))
           (ok? (eq? (.ref dec 'reuse-admitted?) #t))
           (rsn-sym (.ref dec 'reason))
           (rsn (symbol->string rsn-sym)))
      (when record-metrics?
        (cond
         (ok? (atomic-fxbox-fetch-add! *gov-kv-admitted* 1 (memory-order relaxed)))
         ((eq? rsn-sym 'cross-domain-kv-blocked)
          (atomic-fxbox-fetch-add! *gov-kv-blocked-domain* 1 (memory-order relaxed)))
         ((eq? rsn-sym 'cross-principal-kv-blocked)
          (atomic-fxbox-fetch-add! *gov-kv-blocked-principal* 1 (memory-order relaxed)))
         ((eq? rsn-sym 'restriction-mismatch-kv-blocked)
          (atomic-fxbox-fetch-add! *gov-kv-blocked-restriction* 1 (memory-order relaxed)))
         (else
          (atomic-fxbox-fetch-add! *gov-kv-blocked-prefix* 1 (memory-order relaxed)))))
      (values ok? rsn))))

(def (kv-isolation-context->hash (gov : kv-isolation-context)
                                 (kv-decision-reason : :string := ""))
  (using (g gov :- kv-isolation-context)
    (let ((ht (hash ("domain" g.domain)
                    ("principal" g.principal)
                    ("restriction_digest" g.restriction-digest)
                    ("producer_key" g.producer-key)
                    ("origin_role" (symbol->string g.origin-role))
                    ("requested_role" (symbol->string g.requested-role))
                    ("effective_role" (symbol->string g.effective-role))
                    ("effective_trust_rank" (agentic-ai-lab-ai-agentic-context-trust-rank g.effective-role))
                    ("trust_admitted" g.trust-admitted?)
                    ("trust_reason" g.trust-reason))))
      (when (%nonempty-str? g.envelope-digest)
        (hash-put! ht "restriction_envelope_digest" g.envelope-digest))
      (when (%nonempty-str? g.endorsement-digest)
        (hash-put! ht "endorsement_digest" g.endorsement-digest))
      (when (%nonempty-str? kv-decision-reason)
        (hash-put! ht "kv_prefix_decision"
                   (hash ("kind" "agentic-ai-lab.ai-agentic-context.kv-prefix-decision.v1")
                         ("reuse_admitted" (string=? kv-decision-reason "isolated-prefix-reusable"))
                         ("reason" kv-decision-reason))))
      ht)))
