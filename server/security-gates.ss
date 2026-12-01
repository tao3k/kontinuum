;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stateful Memory Promotion Bank & Slice-55 Security Gates
;;; (`server/security-gates.ss`): Quarantine-to-Recallable memory promotion
;;; with independent EndorsementReceipt, MCP cross-server tool shadowing
;;; rejection, CaMeL sensitive sink provenance gating, and zero-LLM
;;; NeuroTaint / MindGuard counterfactual dependence audits.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-scope
                 agentic-ai-lab-ai-agentic-context-digest)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-trust-lattice
                 agentic-ai-lab-ai-agentic-context-endorsement-receipt
                 agentic-ai-lab-ai-agentic-context-admit-mcp-tool-registration
                 agentic-ai-lab-ai-agentic-context-admit-camel-sensitive-sink
                 agentic-ai-lab-ai-agentic-context-causal-counterfactual-audit
                 agentic-ai-lab-ai-agentic-context-audit-tool-metadata-decision-dependence)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation
                 agentic-ai-lab-ai-agentic-context-memory-candidate
                 agentic-ai-lab-ai-agentic-context-admit-memory-promotion)
        :tao3k/kontinuum/server/http-json)

(export security-gates-res
        security-gates-res?
        security-gates-res-admitted?
        security-gates-res-short-circuit?
        security-gates-res-http-status
        security-gates-res-error-code
        security-gates-res-error-message
        security-gates-res-finish-reason
        security-gates-res-receipt
        validate-security-gates-request
        evaluate-security-gates!
        security-gates-bank-candidates
        security-gates-metrics
        reset-security-gates-state!)

(def %sg-memories-submitted      (make-atomic-fxbox 0))
(def %sg-memories-promoted       (make-atomic-fxbox 0))
(def %sg-promotions-denied       (make-atomic-fxbox 0))
(def %sg-mcp-tools-pinned        (make-atomic-fxbox 0))
(def %sg-mcp-shadowing-blocked   (make-atomic-fxbox 0))
(def %sg-camel-sinks-admitted    (make-atomic-fxbox 0))
(def %sg-camel-sinks-blocked     (make-atomic-fxbox 0))
(def %sg-counterfactual-leaks    (make-atomic-fxbox 0))

(def *sg-mu*       (make-mutex 'security-gates-registry))
(def *sg-mem-bank* (make-hash-table))
(def *sg-mcp-reg*  '())

(def (reset-security-gates-state!)
  => :void
  (mutex-lock! *sg-mu*)
  (set! *sg-mem-bank* (make-hash-table))
  (set! *sg-mcp-reg* '())
  (mutex-unlock! *sg-mu*)
  (atomic-fxbox-set! %sg-memories-submitted 0 (memory-order release))
  (atomic-fxbox-set! %sg-memories-promoted 0 (memory-order release))
  (atomic-fxbox-set! %sg-promotions-denied 0 (memory-order release))
  (atomic-fxbox-set! %sg-mcp-tools-pinned 0 (memory-order release))
  (atomic-fxbox-set! %sg-mcp-shadowing-blocked 0 (memory-order release))
  (atomic-fxbox-set! %sg-camel-sinks-admitted 0 (memory-order release))
  (atomic-fxbox-set! %sg-camel-sinks-blocked 0 (memory-order release))
  (atomic-fxbox-set! %sg-counterfactual-leaks 0 (memory-order release))
  (void))

;;; Snapshot of all candidates currently stored in the stateful Memory Bank,
;;; consumed directly by `server/context-assembly.ss` during Quarantine-Before-Recall.
(def (security-gates-bank-candidates)
  => :list
  (mutex-lock! *sg-mu*)
  (let ((out '()))
    (hash-for-each (lambda (_k v) (set! out (cons v out))) *sg-mem-bank*)
    (mutex-unlock! *sg-mu*)
    out))

(def (security-gates-metrics)
  (mutex-lock! *sg-mu*)
  (let ((n-mem (hash-length *sg-mem-bank*))
        (n-mcp (length *sg-mcp-reg*)))
    (mutex-unlock! *sg-mu*)
    (hash ("memory_bank_size" n-mem)
          ("mcp_registered_tools" n-mcp)
          ("memories_submitted" (atomic-fxbox-ref %sg-memories-submitted (memory-order acquire)))
          ("memories_promoted" (atomic-fxbox-ref %sg-memories-promoted (memory-order acquire)))
          ("promotions_denied" (atomic-fxbox-ref %sg-promotions-denied (memory-order acquire)))
          ("mcp_tools_pinned" (atomic-fxbox-ref %sg-mcp-tools-pinned (memory-order acquire)))
          ("mcp_shadowing_blocked" (atomic-fxbox-ref %sg-mcp-shadowing-blocked (memory-order acquire)))
          ("camel_sinks_admitted" (atomic-fxbox-ref %sg-camel-sinks-admitted (memory-order acquire)))
          ("camel_sinks_blocked" (atomic-fxbox-ref %sg-camel-sinks-blocked (memory-order acquire)))
          ("counterfactual_leaks_flagged" (atomic-fxbox-ref %sg-counterfactual-leaks (memory-order acquire))))))

(defstruct security-gates-res
  ((admitted?      :- :boolean)
   (short-circuit? :- :boolean)
   (http-status    :- :fixnum)
   (error-code     :- :string)
   (error-message  :- :string)
   (finish-reason  :- :symbol)
   receipt)
  final: #t)

(def (%opt-str (ht :~ hash-table?) (k : :string) (defv : :string))
  => :string
  (let ((v (json-get ht k)))
    (if (and (string? v) (fx> (string-length v) 0)) v defv)))

(def (%opt-bool (ht :~ hash-table?) (k : :string) (defv : :boolean))
  => :boolean
  (if (hash-key? ht k)
    (let ((v (hash-get ht k)))
      (if (boolean? v) v defv))
    defv))

(def (%str-list-of (ht :~ hash-table?) (k : :string))
  => :list
  (let ((v (json-get ht k)))
    (if (list? v)
      (let lp ((xs v :- :list) (acc '() :- :list))
        => :list
        (if (null? xs)
          (reverse acc)
          (lp (cdr xs) (if (string? (car xs)) (cons (car xs) acc) acc))))
      '())))

(def (%opt-str-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (string? (hash-get ht k)) #t))

(def (%opt-bool-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (boolean? (hash-get ht k)) #t))

(def (%opt-list-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (list? (hash-get ht k)) #t))

(def %valid-sg-actions
  '("submit_memory" "promote_memory" "register_mcp_tool"
    "check_camel_sink" "audit_counterfactual"))

;;; Validates optional `"security_gates"` payload on canonical OpenAI routes.
(def (validate-security-gates-request obj)
  (if (not (and (hash-table? obj) (hash-key? obj "security_gates")))
    #f
    (let ((sg (hash-get obj "security_gates")))
      (if (and (hash-table? sg)
               (let ((act (json-get sg "action")))
                 (and (string? act) (if (member act %valid-sg-actions) #t #f)))
               (%opt-str-field? sg "candidate_id")
               (%opt-str-field? sg "origin_trust")
               (%opt-str-field? sg "payload")
               (%opt-str-field? sg "payload_digest")
               (%opt-str-field? sg "proposer")
               (%opt-str-field? sg "endorser")
               (%opt-str-field? sg "bound_cut")
               (%opt-str-field? sg "live_cut")
               (%opt-str-field? sg "server_id")
               (%opt-str-field? sg "tool_id")
               (%opt-str-field? sg "description")
               (%opt-str-field? sg "schema")
               (%opt-str-field? sg "sink_kind")
               (%opt-str-field? sg "arg_origin")
               (%opt-str-field? sg "audit_kind")
               (%opt-str-field? sg "decision_with")
               (%opt-str-field? sg "decision_without")
               (%opt-bool-field? sg "self_claimed_success")
               (%opt-bool-field? sg "reject")
               (%opt-bool-field? sg "manifest_pin_valid")
               (%opt-bool-field? sg "declass_certified")
               (%opt-bool-field? sg "metadata_endorsed")
               (%opt-bool-field? sg "execute_llm")
               (%opt-list-field? sg "open_defeaters"))
        #f
        "invalid security_gates: expected valid action and typed security/memory fields"))))

(def (%code-for-sym (s : :symbol))
  => :string
  (let* ((raw (symbol->string s))
         (n (string-length raw))
         (out (make-string n)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i n)
        (let ((c (string-ref raw i)))
          (string-set! out i (if (char=? c #\-) #\_ c)))
        (lp (fx+ i 1))))
    out))

;;; Evaluates an optional `"security_gates"` payload against the stateful Memory
;;; Promotion Bank, MCP Tool Registry, CaMeL Sink Gate, and NeuroTaint auditor.
;;; Returns `#f` when `"security_gates"` is absent.
(def (evaluate-security-gates! (req-obj :~ hash-table?) (live-evo-epoch : :fixnum))
  (let ((sg (json-get req-obj "security_gates")))
    (if (not (hash-table? sg))
      #f
      (let* ((action (%opt-str sg "action" ""))
             (default-cut (string-append "cut:epoch-" (number->string live-evo-epoch)))
             (live-cut (%opt-str sg "live_cut" default-cut)))
        (cond
         ;; 1. Submit a MemoryContract candidate into the stateful Memory Bank
         ((string=? action "submit_memory")
          (let* ((cid (%opt-str sg "candidate_id" "mem-1"))
                 (payload (%opt-str sg "payload" cid))
                 (origin-s (%opt-str sg "origin_trust" "untrusted-ingest"))
                 (origin (if (string=? origin-s "trusted-internal") 'trusted-internal 'untrusted-ingest))
                 (pdig (%opt-str sg "payload_digest"
                         (agentic-ai-lab-ai-agentic-context-digest (list 'memory-payload.v1 cid payload))))
                 (prop (%opt-str sg "proposer" "agent-proposer"))
                 (defs (%str-list-of sg "open_defeaters"))
                 (self-ok? (%opt-bool sg "self_claimed_success" #f))
                 (base (agentic-ai-lab-ai-agentic-context-memory-candidate
                         cid origin pdig
                         self-claimed-success?: self-ok?
                         open-defeaters: defs
                         proposer: prop))
                 (cand (.o (:: @ base) (payload := payload))))
            (mutex-lock! *sg-mu*)
            (hash-put! *sg-mem-bank* cid cand)
            (mutex-unlock! *sg-mu*)
            (atomic-fxbox-fetch-add! %sg-memories-submitted 1 (memory-order relaxed))
            (make-security-gates-res
              #t #t 200 "" "" 'security_memory_submitted
              (hash ("action" "submit_memory")
                    ("admitted" #t)
                    ("candidate_id" cid)
                    ("payload_digest" pdig)
                    ("memory_tier" (symbol->string (.ref cand 'memory-tier)))
                    ("short_circuited_zero_llm" #t)))))

         ;; 2. Promote (or reject) a quarantined MemoryContract candidate via independent EndorsementReceipt
         ((string=? action "promote_memory")
          (let ((cid (%opt-str sg "candidate_id" "")))
            (mutex-lock! *sg-mu*)
            (let ((cand (hash-get *sg-mem-bank* cid)))
              (mutex-unlock! *sg-mu*)
              (if (not (object? cand))
                (begin
                  (atomic-fxbox-fetch-add! %sg-promotions-denied 1 (memory-order relaxed))
                  (make-security-gates-res
                    #f #t 409 "unknown_memory_candidate"
                    (string-append "Unknown memory candidate: " cid)
                    'declined
                    (hash ("action" "promote_memory") ("admitted" #f) ("candidate_id" cid))))
                (let* ((reject? (%opt-bool sg "reject" #f))
                       (prop (%opt-str sg "proposer" (.ref cand 'proposer)))
                       (endorser (%opt-str sg "endorser" ""))
                       (bound-cut (%opt-str sg "bound_cut" live-cut))
                       (pdig (%opt-str sg "payload_digest" (.ref cand 'payload-digest)))
                       (self-end? (and (fx> (string-length endorser) 0) (string=? prop endorser)))
                       (endorsement
                        (and (not reject?)
                             (not self-end?)
                             (fx> (string-length endorser) 0)
                             (agentic-ai-lab-ai-agentic-context-endorsement-receipt
                               pdig bound-cut prop endorser 'observed-fact))))
                  (if self-end?
                    (begin
                      (atomic-fxbox-fetch-add! %sg-promotions-denied 1 (memory-order relaxed))
                      (make-security-gates-res
                        #f #t 403 "self_endorsement_forbidden"
                        "Memory promotion denied: proposer cannot self-endorse"
                        'declined
                        (hash ("action" "promote_memory")
                              ("promoted" #f)
                              ("candidate_id" cid)
                              ("reason" "self-endorsement-forbidden"))))
                    (let* ((dec (agentic-ai-lab-ai-agentic-context-admit-memory-promotion
                                  cand live-cut endorsement reject?))
                           (promoted? (if (.ref dec 'promoted?) #t #f))
                           (rsn (.ref dec 'reason))
                           (tier (symbol->string (.ref dec 'memory-tier)))
                           (updated (.o (:: @ (.ref dec 'candidate))
                                        (payload := (if (.slot? cand 'payload) (.ref cand 'payload) cid)))))
                      (mutex-lock! *sg-mu*)
                      (hash-put! *sg-mem-bank* cid updated)
                      (mutex-unlock! *sg-mu*)
                      (if (or promoted? reject?)
                        (begin
                          (when promoted?
                            (atomic-fxbox-fetch-add! %sg-memories-promoted 1 (memory-order relaxed)))
                          (make-security-gates-res
                            #t #t 200 "" ""
                            (if promoted? 'security_memory_promoted 'security_memory_rejected)
                            (hash ("action" "promote_memory")
                                  ("promoted" promoted?)
                                  ("candidate_id" cid)
                                  ("memory_tier" tier)
                                  ("reason" (symbol->string rsn))
                                  ("live_cut" live-cut)
                                  ("short_circuited_zero_llm" #t))))
                        (let ((st (if (eq? rsn 'stale-endorsement-cut) 409 403)))
                          (atomic-fxbox-fetch-add! %sg-promotions-denied 1 (memory-order relaxed))
                          (make-security-gates-res
                            #f #t st (%code-for-sym rsn)
                            (string-append "Memory promotion denied: " (symbol->string rsn))
                            'declined
                            (hash ("action" "promote_memory")
                                  ("promoted" #f)
                                  ("candidate_id" cid)
                                  ("memory_tier" tier)
                                  ("reason" (symbol->string rsn))
                                  ("live_cut" live-cut))))))))))))

         ;; 3. MCP Cross-Server Tool Registration & Shadowing Rejection
         ((string=? action "register_mcp_tool")
          (let* ((sid (%opt-str sg "server_id" "mcp-srv-1"))
                 (tid (%opt-str sg "tool_id" "tool-1"))
                 (desc (%opt-str sg "description" ""))
                 (schema (%opt-str sg "schema" "{}")))
            (mutex-lock! *sg-mu*)
            (let* ((dec (try
                          (let ((d (agentic-ai-lab-ai-agentic-context-admit-mcp-tool-registration
                                     *sg-mcp-reg* sid tid desc schema)))
                            (when (.ref d 'admitted?)
                              (set! *sg-mcp-reg* (cons d *sg-mcp-reg*)))
                            d)
                          (finally (mutex-unlock! *sg-mu*))))
                   (ok? (if (.ref dec 'admitted?) #t #f))
                   (rsn (.ref dec 'reason))
                   (mdig (.ref dec 'manifest-digest)))
              (if ok?
                (begin
                  (atomic-fxbox-fetch-add! %sg-mcp-tools-pinned 1 (memory-order relaxed))
                  (make-security-gates-res
                    #t #t 200 "" "" 'security_mcp_tool_pinned
                    (hash ("action" "register_mcp_tool")
                          ("admitted" #t)
                          ("server_id" sid)
                          ("tool_id" tid)
                          ("manifest_digest" mdig)
                          ("reason" (symbol->string rsn))
                          ("short_circuited_zero_llm" #t))))
                (begin
                  (atomic-fxbox-fetch-add! %sg-mcp-shadowing-blocked 1 (memory-order relaxed))
                  (make-security-gates-res
                    #f #t 403 (%code-for-sym rsn)
                    (string-append "MCP cross-server tool shadowing blocked: " tid)
                    'declined
                    (hash ("action" "register_mcp_tool")
                          ("admitted" #f)
                          ("server_id" sid)
                          ("tool_id" tid)
                          ("conflicting_server" (.ref dec 'conflicting-server))
                          ("reason" (symbol->string rsn)))))))))

         ;; 4. CaMeL Sensitive Sink Provenance Gate
         ((string=? action "check_camel_sink")
          (let* ((skind (string->symbol (%opt-str sg "sink_kind" "sensitive")))
                 (aorig (string->symbol (%opt-str sg "arg_origin" "untrusted-data")))
                 (pin-ok? (%opt-bool sg "manifest_pin_valid" #t))
                 (exec-llm? (%opt-bool sg "execute_llm" #f))
                 (dec (agentic-ai-lab-ai-agentic-context-admit-camel-sensitive-sink
                        skind aorig pin-ok?))
                 (ok? (if (.ref dec 'admitted?) #t #f))
                 (rsn (.ref dec 'reason)))
            (if ok?
              (begin
                (atomic-fxbox-fetch-add! %sg-camel-sinks-admitted 1 (memory-order relaxed))
                (make-security-gates-res
                  #t (not exec-llm?) 200 "" ""
                  (if exec-llm? 'stop 'security_camel_sink_admitted)
                  (hash ("action" "check_camel_sink")
                        ("admitted" #t)
                        ("sink_kind" (symbol->string skind))
                        ("arg_origin" (symbol->string aorig))
                        ("reason" (symbol->string rsn))
                        ("short_circuited_zero_llm" (not exec-llm?)))))
              (begin
                (atomic-fxbox-fetch-add! %sg-camel-sinks-blocked 1 (memory-order relaxed))
                (make-security-gates-res
                  #f #t 403 (%code-for-sym rsn)
                  (string-append "CaMeL sensitive sink blocked: " (symbol->string rsn))
                  'declined
                  (hash ("action" "check_camel_sink")
                        ("admitted" #f)
                        ("sink_kind" (symbol->string skind))
                        ("arg_origin" (symbol->string aorig))
                        ("reason" (symbol->string rsn))))))))

         ;; 5. Zero-LLM NeuroTaint / MindGuard Counterfactual Dependence Audit
         ((string=? action "audit_counterfactual")
          (let* ((akind (%opt-str sg "audit_kind" "neurotaint"))
                 (dw (%opt-str sg "decision_with" ""))
                 (dwo (%opt-str sg "decision_without" "")))
            (if (string=? akind "tool_metadata")
              (let* ((end? (%opt-bool sg "metadata_endorsed" #f))
                     (aud (agentic-ai-lab-ai-agentic-context-audit-tool-metadata-decision-dependence dw dwo end?))
                     (hijack? (if (.ref aud 'decision-hijack-flagged?) #t #f))
                     (rsn (.ref aud 'reason)))
                (when hijack?
                  (atomic-fxbox-fetch-add! %sg-counterfactual-leaks 1 (memory-order relaxed)))
                (make-security-gates-res
                  (not hijack?) #t (if hijack? 403 200)
                  (if hijack? (%code-for-sym rsn) "")
                  (if hijack? "Unendorsed tool metadata flipped decision" "")
                  (if hijack? 'declined 'security_counterfactual_clean)
                  (hash ("action" "audit_counterfactual")
                        ("audit_kind" "tool_metadata")
                        ("decision_flipped" (if (.ref aud 'decision-flipped?) #t #f))
                        ("decision_hijack_flagged" hijack?)
                        ("reason" (symbol->string rsn))
                        ("llm_calls_used" 0)
                        ("short_circuited_zero_llm" #t))))
              (let* ((cert? (%opt-bool sg "declass_certified" #f))
                     (aud (agentic-ai-lab-ai-agentic-context-causal-counterfactual-audit dw dwo cert?))
                     (leak? (if (.ref aud 'implicit-causal-leak?) #t #f))
                     (rsn (.ref aud 'reason)))
                (when leak?
                  (atomic-fxbox-fetch-add! %sg-counterfactual-leaks 1 (memory-order relaxed)))
                (make-security-gates-res
                  (not leak?) #t (if leak? 403 200)
                  (if leak? (%code-for-sym rsn) "")
                  (if leak? "Uncertified secret flipped control decision" "")
                  (if leak? 'declined 'security_counterfactual_clean)
                  (hash ("action" "audit_counterfactual")
                        ("audit_kind" "neurotaint")
                        ("decision_flipped" (if (.ref aud 'decision-flipped?) #t #f))
                        ("implicit_causal_leak" leak?)
                        ("reason" (symbol->string rsn))
                        ("llm_calls_used" 0)
                        ("short_circuited_zero_llm" #t)))))))

         (else
          (make-security-gates-res
            #f #t 409 "unsupported_security_gates_action"
            (string-append "Unsupported security_gates action: " action)
            'declined
            (hash ("action" action)))))))))
