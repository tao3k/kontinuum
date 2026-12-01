;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Governed Turn Context Assembly & Two-Zone KV-Prefix Pipeline
;;; (`server/context-assembly.ss`): zero-token Stage-1 ORG AST repair,
;;; L0..L3 progressive disclosure with defeater/retraction floor,
;;; Quarantine-Before-Recall memory filtering, APPA confined-detour return
;;; gating, MindGuard tool schema-digest pinning, Two-Zone KV-Prefix-Stable
;;; prompt serialization, and DeterministicAuditCapsule replay verification.

(import :std/sync/atomic
        (only-in :clan/poo/object .o .ref .slot? object?)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-scope
                 agentic-ai-lab-ai-agentic-context-digest)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-epistemic-consolidation
                 agentic-ai-lab-ai-agentic-context-memory-candidate)
        (only-in :tao3k/agentic-ai-lab/modules/ai-agentic-context/funs-assembly-pipeline
                 agentic-ai-lab-ai-agentic-context-assemble-governed-turn)
        :tao3k/kontinuum/runtime/temporal-causality/store
        :tao3k/kontinuum/server/http-json
        :tao3k/kontinuum/server/security-gates)

(export context-assembly-res
        context-assembly-res?
        context-assembly-res-admitted?
        context-assembly-res-short-circuit?
        context-assembly-res-http-status
        context-assembly-res-error-code
        context-assembly-res-error-message
        context-assembly-res-finish-reason
        context-assembly-res-assembled-prompt
        context-assembly-res-receipt
        validate-governed-context-request
        evaluate-governed-context!
        context-assembly-metrics
        reset-context-assembly-state!)

(def %ca-turns-assembled        (make-atomic-fxbox 0))
(def %ca-turns-rejected         (make-atomic-fxbox 0))
(def %ca-org-repairs-applied    (make-atomic-fxbox 0))
(def %ca-memories-recalled      (make-atomic-fxbox 0))
(def %ca-memories-quarantined   (make-atomic-fxbox 0))
(def %ca-tool-drifts-blocked    (make-atomic-fxbox 0))
(def %ca-detours-blocked        (make-atomic-fxbox 0))
(def %ca-stale-cuts-blocked     (make-atomic-fxbox 0))
(def %ca-l3-floors-forced       (make-atomic-fxbox 0))

(def (reset-context-assembly-state!)
  => :void
  (atomic-fxbox-set! %ca-turns-assembled 0 (memory-order release))
  (atomic-fxbox-set! %ca-turns-rejected 0 (memory-order release))
  (atomic-fxbox-set! %ca-org-repairs-applied 0 (memory-order release))
  (atomic-fxbox-set! %ca-memories-recalled 0 (memory-order release))
  (atomic-fxbox-set! %ca-memories-quarantined 0 (memory-order release))
  (atomic-fxbox-set! %ca-tool-drifts-blocked 0 (memory-order release))
  (atomic-fxbox-set! %ca-detours-blocked 0 (memory-order release))
  (atomic-fxbox-set! %ca-stale-cuts-blocked 0 (memory-order release))
  (atomic-fxbox-set! %ca-l3-floors-forced 0 (memory-order release))
  (void))

(def (context-assembly-metrics)
  (hash ("turns_assembled" (atomic-fxbox-ref %ca-turns-assembled (memory-order acquire)))
        ("turns_rejected" (atomic-fxbox-ref %ca-turns-rejected (memory-order acquire)))
        ("org_repairs_applied" (atomic-fxbox-ref %ca-org-repairs-applied (memory-order acquire)))
        ("memories_recalled" (atomic-fxbox-ref %ca-memories-recalled (memory-order acquire)))
        ("memories_quarantined_excluded" (atomic-fxbox-ref %ca-memories-quarantined (memory-order acquire)))
        ("tool_schema_drifts_blocked" (atomic-fxbox-ref %ca-tool-drifts-blocked (memory-order acquire)))
        ("detour_returns_blocked" (atomic-fxbox-ref %ca-detours-blocked (memory-order acquire)))
        ("stale_cuts_blocked" (atomic-fxbox-ref %ca-stale-cuts-blocked (memory-order acquire)))
        ("l3_disclosure_floors_forced" (atomic-fxbox-ref %ca-l3-floors-forced (memory-order acquire)))))

(defstruct context-assembly-res
  ((admitted?        :- :boolean)
   (short-circuit?   :- :boolean)
   (http-status      :- :fixnum)
   (error-code       :- :string)
   (error-message    :- :string)
   (finish-reason    :- :symbol)
   (assembled-prompt :- :string)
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

(def (%opt-fx (ht :~ hash-table?) (k : :string) (defv : :fixnum))
  => :fixnum
  (let ((v (json-get ht k)))
    (if (fixnum? v) v defv)))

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

(def (%opt-fx-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (fixnum? (hash-get ht k)) #t))

(def (%opt-hash-field? ht (k : :string))
  => :boolean
  (if (hash-key? ht k) (hash-table? (hash-get ht k)) #t))

;;; Validates optional `"governed_context"` payload on canonical OpenAI routes.
(def (validate-governed-context-request obj)
  (if (not (and (hash-table? obj) (hash-key? obj "governed_context")))
    #f
    (let ((gc (hash-get obj "governed_context")))
      (if (and (hash-table? gc)
               (%opt-str-field? gc "org_text")
               (%opt-str-field? gc "bound_cut")
               (%opt-str-field? gc "live_cut")
               (%opt-fx-field? gc "epoch")
               (%opt-fx-field? gc "requested_depth")
               (%opt-fx-field? gc "repeated_failures")
               (%opt-fx-field? gc "consecutive_invalidations")
               (%opt-fx-field? gc "stall_threshold")
               (%opt-bool-field? gc "has_active_defeater")
               (%opt-bool-field? gc "explicit_drill_down")
               (%opt-bool-field? gc "execute_llm")
               (%opt-bool-field? gc "include_memory_bank")
               (%opt-hash-field? gc "detour_return")
               (%opt-list-field? gc "frozen_entries")
               (%opt-list-field? gc "memory_candidates")
               (%opt-list-field? gc "tool_pin_checks")
               (%opt-list-field? gc "extra_suffix_frames")
               (%opt-list-field? gc "premise_ids"))
        #f
        "invalid governed_context: expected typed org_text/frozen_entries/memory_candidates/tool_pin_checks/detour_return"))))

(def (%parse-frozen-entries raw-list (default-epoch : :fixnum))
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((e (car xs)))
          (if (hash-table? e)
            (let ((nid (%opt-str e "node_id" "")))
              (if (fx> (string-length nid) 0)
                (lp (cdr xs)
                    (cons (.o (epoch := (%opt-fx e "epoch" default-epoch))
                              (node-id := nid)
                              (content := (%opt-str e "content" "")))
                          acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%parse-memory-candidates raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((m (car xs)))
          (if (hash-table? m)
            (let* ((cid (%opt-str m "candidate_id" ""))
                   (payload (%opt-str m "payload" cid))
                   (origin-s (%opt-str m "origin_trust" "untrusted-ingest"))
                   (origin (if (string=? origin-s "trusted-internal")
                             'trusted-internal
                             'untrusted-ingest))
                   (pdig (%opt-str m "payload_digest"
                           (agentic-ai-lab-ai-agentic-context-digest
                             (list 'memory-payload.v1 cid payload))))
                   (defs (%str-list-of m "open_defeaters"))
                   (self-ok? (%opt-bool m "self_claimed_success" #f))
                   (explicit-tier (json-get m "memory_tier")))
              (if (fx> (string-length cid) 0)
                (let* ((base (agentic-ai-lab-ai-agentic-context-memory-candidate
                               cid origin pdig
                               self-claimed-success?: self-ok?
                               open-defeaters: defs
                               proposer: (%opt-str m "proposer" "agent-proposer")))
                       ;; Allow explicit rejected tier override while never promoting untrusted to recallable
                       (tier* (if (and (string? explicit-tier) (string=? explicit-tier "rejected"))
                                'rejected
                                (.ref base 'memory-tier)))
                       (cand (.o (:: @ base) (memory-tier := tier*) (payload := payload))))
                  (lp (cdr xs) (cons cand acc)))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

(def (%parse-detour-return raw-dt (bound-cut : :string) (live-cut : :string))
  (if (not (hash-table? raw-dt))
    #f
    (.o (detour-tainted? := (%opt-bool raw-dt "detour_tainted" #t))
        (egress-attempted? := (%opt-bool raw-dt "egress_attempted" #f))
        (schema-attested? := (%opt-bool raw-dt "schema_attested" #f))
        (declass-cert := #f)
        (declass-cert-active? := #f)
        (live-source-cut := (%opt-str raw-dt "live_source_cut" bound-cut))
        (live-target-cut := (%opt-str raw-dt "live_target_cut" live-cut))
        (payload := (let ((p (json-get raw-dt "payload"))) (and (string? p) p))))))

(def (%parse-tool-pin-checks raw-list)
  => :list
  (if (not (list? raw-list))
    '()
    (let lp ((xs raw-list :- :list) (acc '() :- :list))
      => :list
      (if (null? xs)
        (reverse acc)
        (let ((t (car xs)))
          (if (hash-table? t)
            (let ((tid (%opt-str t "tool_id" ""))
                  (pdig (%opt-str t "pinned_digest" ""))
                  (lschema (%opt-str t "live_schema" "")))
              (if (and (fx> (string-length tid) 0) (fx> (string-length pdig) 0))
                (lp (cdr xs)
                    (cons (.o (tool-id := tid)
                              (pinned-digest := pdig)
                              (live-schema := lschema))
                          acc))
                (lp (cdr xs) acc)))
            (lp (cdr xs) acc)))))))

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

(def (%any-premise-retracted? (premises : :list) (retracted-ids : :list))
  => :boolean
  (let lp ((ps premises :- :list))
    => :boolean
    (cond
     ((null? ps) #f)
     ((or (member (car ps) retracted-ids)
          (member (canon-fact-id (car ps)) retracted-ids))
      #t)
     (else (lp (cdr ps))))))

(def (%serialize-journal-entries (entries : :list))
  => :list
  (let lp ((xs entries :- :list) (acc '() :- :list))
    => :list
    (if (null? xs)
      (reverse acc)
      (let ((e (car xs)))
        (lp (cdr xs)
            (cons (cond
                   ((and (pair? e) (symbol? (car e)) (pair? (cdr e)))
                    (list (symbol->string (car e)) (cadr e)))
                   ((string? e) e)
                   (else ""))
                  acc))))))

(def (%merge-memory-candidates (local-mems : :list) (bank-mems : :list))
  => :list
  (if (null? bank-mems)
    local-mems
    (let ((seen (make-hash-table)))
      (for-each (lambda (m) (hash-put! seen (.ref m 'candidate-id) #t)) local-mems)
      (let lp ((xs bank-mems :- :list) (acc (reverse local-mems) :- :list))
        => :list
        (if (null? xs)
          (reverse acc)
          (let* ((m (car xs))
                 (cid (.ref m 'candidate-id)))
            (lp (cdr xs) (if (hash-get seen cid) acc (cons m acc)))))))))

;;; Evaluates an optional `"governed_context"` payload through the 5-stage
;;; upstream Governed Turn Context Assembly pipeline.
;;; Returns `#f` when `"governed_context"` is absent.
(def (evaluate-governed-context! (req-obj :~ hash-table?)
                                 (facts : fact-store)
                                 (live-evo-epoch : :fixnum))
  (let ((gc (json-get req-obj "governed_context")))
    (if (not (hash-table? gc))
      #f
      (let* ((org-text (%opt-str gc "org_text" ""))
             (epoch (%opt-fx gc "epoch" live-evo-epoch))
             (default-live-cut (string-append "cut:epoch-" (number->string live-evo-epoch)))
             (live-cut (%opt-str gc "live_cut" default-live-cut))
             (bound-cut (%opt-str gc "bound_cut" live-cut))
             (retracted-ids (fact-store-retracted-ids facts))
             (premises (%str-list-of gc "premise_ids"))
             (retracted-prem? (%any-premise-retracted? premises retracted-ids))
             (has-def? (or (%opt-bool gc "has_active_defeater" #f) retracted-prem?))
             (req-depth (%opt-fx gc "requested_depth" 2))
             (drill? (%opt-bool gc "explicit_drill_down" #f))
             (exec-llm? (%opt-bool gc "execute_llm" #t))
             (include-bank? (%opt-bool gc "include_memory_bank" #t))
             (frozen (%parse-frozen-entries (json-get gc "frozen_entries") epoch))
             (local-mems (%parse-memory-candidates (json-get gc "memory_candidates")))
             (mems (if include-bank?
                     (%merge-memory-candidates local-mems (security-gates-bank-candidates))
                     local-mems))
             (detour (%parse-detour-return (json-get gc "detour_return") bound-cut live-cut))
             (pins (%parse-tool-pin-checks (json-get gc "tool_pin_checks")))
             (extra-suf (%str-list-of gc "extra_suffix_frames"))
             (rep-fail (%opt-fx gc "repeated_failures" 0))
             (consec-inv (%opt-fx gc "consecutive_invalidations" 0))
             (stall-thr (fxmax 1 (%opt-fx gc "stall_threshold" 3)))
             (asm (agentic-ai-lab-ai-agentic-context-assemble-governed-turn
                    org-text
                    epoch: epoch
                    bound-cut: bound-cut
                    live-cut: live-cut
                    frozen-entries: frozen
                    memory-candidates: mems
                    detour-return: detour
                    tool-pin-checks: pins
                    repeated-failures: rep-fail
                    consecutive-invalidations: consec-inv
                    stall-threshold: stall-thr
                    has-active-defeater?: has-def?
                    requested-depth: req-depth
                    explicit-drill-down?: drill?
                    extra-suffix-frames: extra-suf))
             (ok? (if (.ref asm 'admitted?) #t #f))
             (rsn (.ref asm 'reason))
             (rep-obj (.ref asm 'repaired-org))
             (fixes (.ref rep-obj 'fixes))
             (eff-depth (.ref asm 'effective-disclosure-depth))
             (rview (.ref asm 'recall-view))
             (recalled-cnt (.ref rview 'recalled-count))
             (quar-cnt (.ref rview 'quarantined-or-rejected-excluded))
             (recalled-ids (map (lambda (m) (.ref m 'candidate-id)) (.ref rview 'recalled)))
             (tz (.ref asm 'two-zone-prompt))
             (full-prompt (.ref tz 'full-prompt))
             (cap (.ref asm 'audit-capsule))
             (stall (.ref asm 'stall-advisory))
             (rcpt (hash ("admitted" ok?)
                         ("reason" (symbol->string rsn))
                         ("bound_cut" bound-cut)
                         ("live_cut" live-cut)
                         ("effective_disclosure_depth" eff-depth)
                         ("retracted_premise_triggered_l3" retracted-prem?)
                         ("org_repair_fixes" (map symbol->string fixes))
                         ("recalled_memory_ids" recalled-ids)
                         ("recalled_count" recalled-cnt)
                         ("quarantined_or_rejected_excluded" quar-cnt)
                         ("frozen_prefix_digest" (.ref tz 'frozen-prefix-digest))
                         ("frozen_prefix_count" (.ref tz 'frozen-prefix-count))
                         ("dynamic_suffix_count" (.ref tz 'dynamic-suffix-count))
                         ("audit_capsule_commitment" (.ref cap 'commitment))
                         ("audit_capsule_repaired_bytes" (.ref cap 'repaired-bytes))
                         ("audit_capsule_journal_entries" (%serialize-journal-entries (.ref cap 'journal-entries)))
                         ("audit_capsule_hot_applicable" (if (.ref (.ref cap 'replay) 'hot-applicable?) #t #f))
                         ("stall_suggest_park_or_cancel" (if (.ref stall 'suggest-park-or-cancel?) #t #f))
                         ("action_authorized" (if (.ref asm 'action-authorized?) #t #f))
                         ("short_circuited_zero_llm" (or (not ok?) (not exec-llm?))))))
        (when (pair? fixes)
          (atomic-fxbox-fetch-add! %ca-org-repairs-applied (length fixes) (memory-order relaxed)))
        (when (fx> recalled-cnt 0)
          (atomic-fxbox-fetch-add! %ca-memories-recalled recalled-cnt (memory-order relaxed)))
        (when (fx> quar-cnt 0)
          (atomic-fxbox-fetch-add! %ca-memories-quarantined quar-cnt (memory-order relaxed)))
        (when (and has-def? (fx= eff-depth 3))
          (atomic-fxbox-fetch-add! %ca-l3-floors-forced 1 (memory-order relaxed)))
        (if ok?
          (begin
            (atomic-fxbox-fetch-add! %ca-turns-assembled 1 (memory-order relaxed))
            (make-context-assembly-res
              #t (not exec-llm?) 200 "" ""
              (if exec-llm? 'stop 'governed_context_assembled)
              full-prompt
              rcpt))
          (let* ((is-stale? (eq? rsn 'audit-capsule-stale-cut))
                 (status (if is-stale? 409 403))
                 (code (%code-for-sym rsn)))
            (atomic-fxbox-fetch-add! %ca-turns-rejected 1 (memory-order relaxed))
            (cond
             ((eq? rsn 'tool-schema-drift-blocked)
              (atomic-fxbox-fetch-add! %ca-tool-drifts-blocked 1 (memory-order relaxed)))
             (is-stale?
              (atomic-fxbox-fetch-add! %ca-stale-cuts-blocked 1 (memory-order relaxed)))
             (else
              (atomic-fxbox-fetch-add! %ca-detours-blocked 1 (memory-order relaxed))))
            (make-context-assembly-res
              #f #t status code
              (string-append "Governed turn context assembly denied: " (symbol->string rsn))
              'declined
              ""
              rcpt)))))))
