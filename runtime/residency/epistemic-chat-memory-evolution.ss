;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-memory-evolution
;;;
;;; Constitutional Law 11 — Live GPU `EMUU-KV` Temporal-Entropy Decoupled Epistemic
;;; Memory × `DRed` Self-Healing × Self-Evolution Closed-Loop Session Controller
;;; (`epistemic-chat-memory-evolution.ss`).
;;;
;;; Unifies:
;;;   1. `Runtime.InferenceContext` CLOS-MOP `orgize` AST `.org` SSOT (`0` sidecars,
;;;      `0` destructive overwrites, `0` lossy summarization!),
;;;   2. `Reasoning.temporal-causality` `EpistemicMemoryBeliefReviser.` (`DRed` LFP
;;;      transitive workaround healing + alternative-support preservation + authority
;;;      dominance + upstream-fix witness gate),
;;;   3. `Reasoning.evolution` `EpistemicMemorySelfEvolutionController.` +
;;;      `EpistemicMemoryPurityGuard.` attached directly to `self-evolution-controller`,
;;;   4. `Runtime.Residency` `EpistemicChatLazyC4Session.` live uncompressed GPU
;;;      `EMUU-KV` mounting (`0` stale workaround tokens on Metal 3 / `M-Cone`!).
;;;
;;; Strictly pure Gerbil Scheme + POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-poo-lazy-causal-cut
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/epistemic-memory-evolution
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-temporal-memory-dsl
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-jump-materializer/org-symbiotic-enrich-persistence
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-lazy-causal-cut.ss")

(export
  EpistemicMemoryEvolutionSession.
  (struct-out epistemic-memory-live-session)
  (struct-out epistemic-memory-query-result)
  epistemic-memory-session-open!
  epistemic-memory-session-append-entry!
  epistemic-memory-session-close-entry!
  epistemic-memory-session-query!
  epistemic-memory-session-execute-mcone!
  epistemic-memory-session-audit-revision
  epistemic-memory-session-evolution-snapshot
  epistemic-memory-session-export-org-ssot
  epistemic-memory-session-release!)

(defstruct epistemic-memory-live-session
  ((lazy-session : lazy-c4-logical-session)
   (evo-state    : epistemic-memory-evolution-state)
   (org-text     : :string)
   (source-id    : :string)
   (reviser      : :t)
   (emitter      : :t)
   (controller   : :t))
  transparent: #t
  final: #t)

(defstruct epistemic-memory-query-result
  ((query-report : lazy-c4-query-report)
   (rev-receipt  : memory-revision-receipt)
   (evo-obs      : memory-evolution-observation)
   (evo-snap     : memory-evolution-snapshot)
   (stale-in-cut : :fixnum))   ;; ALWAYS `0` (`Theorem ME-3b`!)
  transparent: #t
  final: #t)

(def (%count-overlap (xs : :list) (ys : :list)) => :fixnum
  (let ((ht (make-hash-table)) (c 0))
    (for-each (lambda (y) (hash-put! ht y #t)) ys)
    (for-each (lambda (x) (when (hash-key? ht x) (set! c (fx+ c 1)))) xs)
    c))

;; Open an immutable `.org` SSOT memory corpus on a live Metal 3 `EpistemicChatLazyC4Session.`
;; (`0 B` GPU VRAM on open!) and attach `EpistemicMemorySelfEvolutionController.` +
;; `EpistemicMemoryPurityGuard.` directly to `evo-ctrl-opt` (if provided).
(def (epistemic-memory-session-open!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       source-id:    (source-id : :string := "session/law11-memory-ssot.org")
       evo-ctrl-opt: (evo-ctrl-opt #f)
       reviser:      (reviser EpistemicMemoryBeliefReviser.)
       emitter:      (emitter OrgSymbioticEnrichPersister.)
       controller:   (controller EpistemicMemorySelfEvolutionController.)) => epistemic-memory-live-session
  (let* ((lsess (epistemic-chat-lazy-c4-open-corpus! ekv org-text source-id: source-id))
         (est   (make-epistemic-memory-evolution-controller evo-ctrl-opt: evo-ctrl-opt)))
    (make-epistemic-memory-live-session
      lsess est org-text source-id reviser emitter controller)))

;; Non-destructively append a typed `memory-entry-descriptor` (user rectification,
;; bug report, workaround, derived tactic, or verified upstream fix) to `.org` SSOT
;; strictly via CLOS-MOP `orgize` AST (`0` `display` Org builders, `0` sidecars!),
;; rebuild `OrgGraphSearchIndex.`, run Law 11 Well-Founded `DRed` self-healing at
;; `(query-vt, query-kt)`, and record the anti-entropy evolution delta!
(def (epistemic-memory-session-append-entry!
       (msess : epistemic-memory-live-session)
       (desc : memory-entry-descriptor)
       query-vt:   (query-vt : :fixnum := 25)
       query-kt:   (query-kt : :fixnum := 25)
       level:      (level : :fixnum := 2)
       event-kind: (event-kind : :symbol := 'audit-query)
       tenant:     (tenant (make-default-ics-tenant-scope)))
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((updated-org (ics-org-append-memory-entry ms.org-text desc level: level emitter: ms.emitter)))
      (set! ms.org-text updated-org)
      (epistemic-chat-lazy-c4-reload-corpus! ms.lazy-session updated-org source-id: ms.source-id)
      (let* ((idx (lazy-c4-logical-session-graph-index ms.lazy-session))
             (ctx (make-epistemic-mvcc-query-ctx
                    query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
             (rev (epistemic-memory-compute-dred-revision idx ctx reviser: ms.reviser))
             (ek  (if (eq? event-kind 'audit-query)
                    (case (memory-entry-descriptor-memory-kind desc)
                      ((user-rectification) 'user-rectification)
                      ((upstream-fix)       'upstream-fix-heal)
                      ((bug-report)         'bug-registered)
                      (else                 'audit-query))
                    event-kind)))
        (let-values (((obs snap)
                      (epistemic-memory-evolution-record-revision!
                        ms.evo-state idx rev
                        event-kind: ek
                        active-cut-ids: (memory-revision-receipt-grounded-visible-ids rev)
                        controller: ms.controller)))
          (values rev obs snap updated-org))))))

;; Transition an existing `.org` SSOT memory headline to native closed status (`DONE` / `OBSOLETE`)
;; with an inactive `CLOSED: [YYYY-MM-DD HH:MM]` timestamp via `orgize`, reload `OrgGraphSearchIndex.`,
;; and trigger `DRed` cascading retirement of dependent workarounds (`Theorem ME-5b`)!
(def (epistemic-memory-session-close-entry!
       (msess : epistemic-memory-live-session)
       (target-id : :string)
       (closed-ts : :string)
       done-keyword: (done-kw : :string := "DONE")
       query-vt:     (query-vt : :fixnum := 202612151500)
       query-kt:     (query-kt : :fixnum := 202612151500)
       tenant:       (tenant (make-default-ics-tenant-scope)))
  (using (ms msess :- epistemic-memory-live-session)
    (let ((updated-org (ics-org-close-headline-with-timestamp
                         ms.org-text target-id closed-ts done-keyword: done-kw)))
      (set! ms.org-text updated-org)
      (epistemic-chat-lazy-c4-reload-corpus! ms.lazy-session updated-org source-id: ms.source-id)
      (let* ((idx (lazy-c4-logical-session-graph-index ms.lazy-session))
             (ctx (make-epistemic-mvcc-query-ctx
                    query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
             (rev (epistemic-memory-compute-dred-revision idx ctx reviser: ms.reviser)))
        (let-values (((obs snap)
                      (epistemic-memory-evolution-record-revision!
                        ms.evo-state idx rev
                        event-kind: 'upstream-fix-heal
                        active-cut-ids: (memory-revision-receipt-grounded-visible-ids rev)
                        controller: ms.controller)))
          (values rev obs snap updated-org))))))

;; Audit the Well-Founded `DRed` belief-revision frontier at any bitemporal `(query-vt, query-kt)`
;; without triggering GPU prefill (useful for unit/time-travel verification).
(def (epistemic-memory-session-audit-revision
       (msess : epistemic-memory-live-session)
       query-vt: (query-vt : :fixnum := 25)
       query-kt: (query-kt : :fixnum := 25)
       tenant:   (tenant (make-default-ics-tenant-scope))) => memory-revision-receipt
  (using (ms msess :- epistemic-memory-live-session)
    (let ((idx (lazy-c4-logical-session-graph-index ms.lazy-session))
          (ctx (make-epistemic-mvcc-query-ctx
                 query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4)))
      (epistemic-memory-compute-dred-revision idx ctx reviser: ms.reviser))))

;; Execute a live Metal 3 GPU `EMUU-KV` query at exact bitemporal `(query-vt, query-kt)`:
;; mounts ONLY the grounded non-retired POO `C4` causal cut (`0` defeated/stale workaround
;; leakage!) and records the closed-loop Self-Evolution observation!
(def (epistemic-memory-session-query!
       (msess : epistemic-memory-live-session)
       raw-query
       (prompt-text : :string)
       (max-tokens : :fixnum)
       query-vt:      (query-vt : :fixnum := 25)
       query-kt:      (query-kt : :fixnum := 25)
       active-branch: (active-branch : :fixnum := 0)
       max-hops:      (max-hops : :fixnum := 4)
       tenant:        (tenant (make-default-ics-tenant-scope))
       certificate:   (cert ArgmaxInvariantCert.)
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)) => epistemic-memory-query-result
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((idx  (lazy-c4-logical-session-graph-index ms.lazy-session))
           (ctx  (make-epistemic-mvcc-query-ctx
                   query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (rev  (epistemic-memory-compute-dred-revision idx ctx reviser: ms.reviser))
           (qrep (epistemic-chat-lazy-c4-query!
                   ms.lazy-session raw-query prompt-text max-tokens
                   query-vt: query-vt query-kt: query-kt
                   active-branch: active-branch max-hops: max-hops
                   tenant: tenant certificate: cert
                   evict-turn-chatter?: evict-chatter?))
           (mnt  (poo-c4-lazy-cut-plan-mount-order-ids (lazy-c4-query-report-cut-plan qrep)))
           (leak (%count-overlap mnt (memory-revision-receipt-all-retired-ids rev))))
      (let-values (((obs snap)
                    (epistemic-memory-evolution-record-revision!
                      ms.evo-state idx rev
                      event-kind: 'audit-query
                      active-cut-ids: mnt
                      controller: ms.controller)))
        (make-epistemic-memory-query-result qrep rev obs snap leak)))))

;; Execute parallel `M-Cone` single-request inference directly over the self-healed
;; Law 11 POO `C4` cut (`K = 1` multi-hole throughput + `0` stale workaround leakage!).
(def (epistemic-memory-session-execute-mcone!
       (msess : epistemic-memory-live-session)
       raw-query
       (hole-stems : :list)
       (max-toks-per-hole : :fixnum)
       query-vt:      (query-vt : :fixnum := 25)
       query-kt:      (query-kt : :fixnum := 25)
       active-branch: (active-branch : :fixnum := 0)
       max-hops:      (max-hops : :fixnum := 4)
       tenant:        (tenant (make-default-ics-tenant-scope))
       certificate:   (cert ArgmaxInvariantCert.)) => lazy-c4-mcone-report
  (using (ms msess :- epistemic-memory-live-session)
    (epistemic-chat-lazy-c4-execute-mcone!
      ms.lazy-session raw-query hole-stems
      max-gen-per-hole: max-toks-per-hole
      query-vt: query-vt query-kt: query-kt
      active-branch: active-branch max-hops: max-hops
      tenant: tenant certificate: cert)))

(def (epistemic-memory-session-evolution-snapshot
       (msess : epistemic-memory-live-session)) => memory-evolution-snapshot
  (epistemic-memory-evolution-snapshot (epistemic-memory-live-session-evo-state msess)))

(def (epistemic-memory-session-export-org-ssot
       (msess : epistemic-memory-live-session)) => :string
  (epistemic-memory-live-session-org-text msess))

(def (epistemic-memory-session-release! (msess : epistemic-memory-live-session)) => :void
  (epistemic-chat-lazy-c4-release! (epistemic-memory-live-session-lazy-session msess)))

(.def EpistemicMemoryEvolutionSession.
  feature-name:           'law11-live-emmu-kv-temporal-entropy-memory-evolution-session
  implementation-name:    'poo-mop-dred-self-healing-org-ssot-and-self-evolution-session
  zero-sidecars?:         #t
  zero-stale-kv-leakage?: #t
  zero-lossy-summary?:    #t
  open!:                  epistemic-memory-session-open!
  append-entry!:          epistemic-memory-session-append-entry!
  close-entry!:           epistemic-memory-session-close-entry!
  query!:                 epistemic-memory-session-query!
  execute-mcone!:         epistemic-memory-session-execute-mcone!
  audit-revision:         epistemic-memory-session-audit-revision
  evolution-snapshot:     epistemic-memory-session-evolution-snapshot
  export-org-ssot:        epistemic-memory-session-export-org-ssot
  release!:               epistemic-memory-session-release!)
