;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-memory-evolution
;;;
;;; Constitutional Laws 11 & 12 — Live GPU `EMUU-KV` Temporal-Entropy Decoupled
;;; Epistemic Memory × Homoiconic Self-Evolving Narrow-Waist 3-DSL Organism
;;; (`epistemic-chat-memory-evolution.ss`).
;;;
;;; Unifies (ZERO built-in or injected prompts, ZERO sidecars, ZERO `eval`):
;;;   1. `Runtime.InferenceContext` CLOS-MOP `orgize` AST `.org` SSOT +
;;;      `OrgHomoiconicDslSsot.` (`#+TODO:` workflows + `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` rules),
;;;   2. `Reasoning.evolution` `EpistemicHomoiconicRuleEngine.` (`SymbioticDslCalibrator.`
;;;      + `StrictFourGateCompiler.` + Quarantined Shadow Isolation + independent
;;;      `Rank-3` `Proposer != Endorser` graduation + 0-byte Probationary GC),
;;;   3. `Reasoning.temporal-causality` `EpistemicMemoryBeliefReviser.` (joint
;;;      `Proto-Ascent-TC × Well-Founded DRed` LFP + Rule-Authority Dominance +
;;;      Witness Gate + alternative-support preservation),
;;;   4. `Runtime.Residency` `EpistemicChatLazyC4Session.` live uncompressed GPU
;;;      `EMUU-KV` mounting (`0` stale workaround tokens on Metal 3 / `M-Cone`!).
;;;
;;; Strictly pure Gerbil Scheme + POO/CLOS-MOP: ZERO C/FFI, ZERO raw I/O, ZERO `eval`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
                 ArgmaxInvariantCert.)
        :tao3k/kontinuum/reasoning/evidence/proto-ascent-dsl
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-causal-cut
        :tao3k/kontinuum/reasoning/evolution/self-evolution-loop
        :tao3k/kontinuum/reasoning/evolution/epistemic-memory-evolution
        :tao3k/kontinuum/reasoning/evolution/epistemic-dsl-self-evolution
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-temporal-memory-dsl
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-symbiotic-enrich-persistence
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-homoiconic-dsl-ssot
        "epistemic-chat-ics-emmu-kv.ss"
        "epistemic-chat-causal-cut.ss")

(export
  EpistemicMemoryEvolutionSession.
  (struct-out epistemic-memory-live-session)
  (struct-out epistemic-memory-query-result)
  (struct-out epistemic-dsl-ingest-receipt)
  epistemic-memory-session-open!
  epistemic-memory-session-open-structured!
  epistemic-memory-session-ensure-org-text!
  epistemic-memory-session-org-materialized?
  epistemic-memory-session-append-entry!
  epistemic-memory-session-close-entry!
  epistemic-memory-session-ingest-llm-dsl!
  epistemic-memory-session-endorse-rule!
  epistemic-memory-session-refute-rule!
  epistemic-memory-session-gc-rules!
  epistemic-memory-session-evaluate-rules
  epistemic-memory-session-rule-telemetry
  epistemic-memory-session-hydration-receipt
  epistemic-memory-session-query!
  epistemic-memory-session-execute-mcone!
  epistemic-memory-session-audit-revision
  epistemic-memory-session-evolution-snapshot
  epistemic-memory-session-export-org-ssot
  epistemic-memory-session-release!)

(defstruct epistemic-memory-live-session
  ((cut-session        : epistemic-causal-cut-session)
   (evo-state          : epistemic-memory-evolution-state)
   (rule-engine        : epistemic-homoiconic-rule-engine)
   (hydration-receipt  : org-dsl-hydration-receipt)
   (org-text           : :string)
   (org-ssot-loader    : :t)       ;; `#f` when materialized, or 0-arg thunk returning canonical `.org`
   (source-id          : :string)
   (reviser            : :t)
   (emitter            : :t)
   (controller         : :t))
  transparent: #t
  final: #t)

(defstruct epistemic-memory-query-result
  ((query-report : epistemic-causal-cut-query-report)
   (rev-receipt  : memory-revision-receipt)
   (evo-obs      : memory-evolution-observation)
   (evo-snap     : memory-evolution-snapshot)
   (stale-in-cut : :fixnum)    ;; ALWAYS `0` (`Theorems ME-3b & SE-3b`!)
   (rule-eval    : homoiconic-rule-eval-receipt))
  transparent: #t
  final: #t)

(defstruct epistemic-dsl-ingest-receipt
  ((admitted?   : :boolean)
   (kind        : :symbol)     ;; 'proto-rule | 'org-workflow | 'rejected
   (reason      : :symbol)
   (repaired?   : :boolean)
   (added-parens : :fixnum)
   (rule-id     : :t)          ;; `#f` or admitted rule ID string
   (lifecycle   : :symbol)     ;; 'quarantined | 'workflow-updated | 'rejected
   (cal-receipt : dsl-calibration-receipt)
   (verdict-opt : :t))
  transparent: #t
  final: #t)

(def (%count-overlap (xs : :list) (ys : :list)) => :fixnum
  (let ((ht (make-hash-table)) (c 0))
    (for-each (lambda (y) (hash-put! ht y #t)) ys)
    (for-each (lambda (x) (when (hash-key? ht x) (set! c (fx+ c 1)))) xs)
    c))

;; Open an immutable `.org` SSOT memory corpus on a live Metal 3 `EpistemicChatLazyC4Session.`
;; (`0 B` GPU VRAM on open!), attach `EpistemicMemorySelfEvolutionController.`, and
;; automatically hydrate & 4-Gate re-verify ALL persisted `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` rules
;; and `#+TODO:` workflows directly from the single `.org` SSOT (`Theorem SE-6a`, `0` sidecars!).
(def (epistemic-memory-session-open!
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-text : :string)
       source-id:    (source-id : :string := "session/law11-memory-ssot.org")
       evo-ctrl-opt: (evo-ctrl-opt #f)
       reviser:      (reviser EpistemicMemoryBeliefReviser.)
       emitter:      (emitter OrgHomoiconicRuleEmitter.)
       controller:   (controller EpistemicMemorySelfEvolutionController.)
       compiler:     (compiler StrictFourGateCompiler.)) => epistemic-memory-live-session
  (let* ((csess (epistemic-chat-causal-cut-open-corpus! ekv org-text source-id: source-id))
         (est   (make-epistemic-memory-evolution-controller evo-ctrl-opt: evo-ctrl-opt))
         (reng  (create-epistemic-homoiconic-rule-engine))
         (hrec  (ics-org-hydrate-homoiconic-dsl-ssot! reng org-text compiler: compiler)))
    (make-epistemic-memory-live-session
      csess est reng hrec org-text #f source-id reviser emitter controller)))

;; Materialize deferred canonical `orgize` `.org` SSOT strictly on demand
;; (`Theorem MK-2b`: bit-exact parity with eager `ics-sediment-hydrate-to-org-ssot`!).
(def (epistemic-memory-session-ensure-org-text!
       (msess : epistemic-memory-live-session)) => :string
  (using (ms msess :- epistemic-memory-live-session)
    (let ((ldr ms.org-ssot-loader))
      (when (procedure? ldr)
        (let ((doc (:- (ldr) :string)))
          (set! ms.org-text doc)
          (set! ms.org-ssot-loader #f)))
      ms.org-text)))

(def (epistemic-memory-session-org-materialized?
       (msess : epistemic-memory-live-session)) => :boolean
  (not (procedure? (epistemic-memory-live-session-org-ssot-loader msess))))

;; Law 30 Direct Structured Cut Open (`Theorems MK-2a & MK-2b`):
;; Mounts verified `(epistemic-org-graph, raw-text-by-id)` directly onto
;; `epistemic-chat-causal-cut-open-graph!` with `0` eager `org-document-from-specs`
;; and `0` eager `org-scan-projection-document` reparses! Re-verifies every
;; rule descriptor `(list rule-id proposer endorser endorser-rank canonical-sexpr)`
;; strictly through `StrictFourGateCompiler.` and retains `org-ssot-loader` for
;; lossless on-demand `orgize` `.org` SSOT export/mutation.
(def (epistemic-memory-session-open-structured!
       (ekv : epistemic-chat-ics-emmu-kv)
       (graph : epistemic-org-graph)
       (raw-text-by-id : :t)
       (org-ssot-loader : :procedure)
       verified-rule-specs: (rule-specs : :list := '())
       source-id:           (source-id : :string := "session/law30-direct-cut.org")
       evo-ctrl-opt:        (evo-ctrl-opt #f)
       reviser:             (reviser EpistemicMemoryBeliefReviser.)
       emitter:             (emitter OrgHomoiconicRuleEmitter.)
       controller:          (controller EpistemicMemorySelfEvolutionController.)
       compiler:            (compiler StrictFourGateCompiler.))
  => epistemic-memory-live-session
  (let* ((csess (epistemic-chat-causal-cut-open-graph! ekv graph raw-text-by-id))
         (est   (make-epistemic-memory-evolution-controller evo-ctrl-opt: evo-ctrl-opt))
         (reng  (create-epistemic-homoiconic-rule-engine))
         (adm-q 0)
         (regrd 0)
         (rej-n 0)
         (rej-ids '()))
    (for-each
      (lambda (spec)
        (let* ((rid   (list-ref spec 0))
               (prop  (list-ref spec 1))
               (endr  (list-ref spec 2))
               (erank (list-ref spec 3))
               (sexp  (list-ref spec 4)))
          (let-values (((ok? _rsn _cal _verdict meta)
                        (epistemic-rule-engine-admit-sexpr!
                          reng sexp proposer: prop compiler: compiler)))
            (if (not ok?)
              (begin (set! rej-n (fx+ rej-n 1)) (set! rej-ids (cons rid rej-ids)))
              (begin
                (set! adm-q (fx+ adm-q 1))
                (when (and (string? endr) (fx>= erank 3)
                           (epistemic-rule-engine-endorse!
                             reng (homoiconic-rule-meta-rule-id meta) endr
                             rank: erank compiler: compiler))
                  (set! regrd (fx+ regrd 1))))))))
      rule-specs)
    (let ((hrec (make-org-dsl-hydration-receipt
                  (length rule-specs) adm-q regrd 0 rej-n (reverse rej-ids) '() '())))
      (make-epistemic-memory-live-session
        csess est reng hrec "" org-ssot-loader source-id reviser emitter controller))))

;; Non-destructively append a typed `memory-entry-descriptor` to `.org` SSOT strictly
;; via CLOS-MOP `orgize` AST (`0` sidecars), reload index, evaluate active rules + `DRed`.
(def (epistemic-memory-session-append-entry!
       (msess : epistemic-memory-live-session)
       (desc : memory-entry-descriptor)
       query-vt:   (query-vt : :fixnum := 25)
       query-kt:   (query-kt : :fixnum := 25)
       level:      (level : :fixnum := 2)
       event-kind: (event-kind : :symbol := 'audit-query)
       tenant:     (tenant (make-default-ics-tenant-scope)))
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((base-org    (epistemic-memory-session-ensure-org-text! msess))
           (updated-org (ics-org-append-memory-entry base-org desc level: level emitter: ms.emitter)))
      (set! ms.org-text updated-org)
      (epistemic-chat-causal-cut-reload-corpus! ms.cut-session updated-org source-id: ms.source-id)
      (let* ((idx  (epistemic-causal-cut-session-graph-index ms.cut-session))
             (ctx  (make-epistemic-mvcc-query-ctx
                     query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
             (reval (epistemic-rule-engine-evaluate! ms.rule-engine idx ctx))
             (rev   (epistemic-memory-compute-dred-revision
                      idx ctx
                      external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats reval)
                      reviser: ms.reviser))
             (ek   (if (eq? event-kind 'audit-query)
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

;; Transition an existing `.org` SSOT memory headline to native closed status (`DONE` / etc.)
;; with `CLOSED: [YYYY-MM-DD HH:MM]` via `orgize`, reload index, and run joint `DRed`.
(def (epistemic-memory-session-close-entry!
       (msess : epistemic-memory-live-session)
       (target-id : :string)
       (closed-ts : :string)
       done-keyword: (done-kw : :string := "DONE")
       query-vt:     (query-vt : :fixnum := 202612151500)
       query-kt:     (query-kt : :fixnum := 202612151500)
       tenant:       (tenant (make-default-ics-tenant-scope)))
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((base-org    (epistemic-memory-session-ensure-org-text! msess))
           (updated-org (ics-org-close-headline-with-timestamp
                          base-org target-id closed-ts done-keyword: done-kw)))
      (set! ms.org-text updated-org)
      (epistemic-chat-causal-cut-reload-corpus! ms.cut-session updated-org source-id: ms.source-id)
      (let* ((idx   (epistemic-causal-cut-session-graph-index ms.cut-session))
             (ctx   (make-epistemic-mvcc-query-ctx
                      query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
             (reval (epistemic-rule-engine-evaluate! ms.rule-engine idx ctx))
             (rev   (epistemic-memory-compute-dred-revision
                      idx ctx
                      external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats reval)
                      reviser: ms.reviser)))
        (let-values (((obs snap)
                      (epistemic-memory-evolution-record-revision!
                        ms.evo-state idx rev
                        event-kind: 'upstream-fix-heal
                        active-cut-ids: (memory-revision-receipt-grounded-visible-ids rev)
                        controller: ms.controller)))
          (values rev obs snap updated-org))))))

;; Law 12 Autonomous Narrow-Waist 3-DSL Ingestion:
;; Accepts raw live LLM token output (ZERO prompt injection, ZERO `eval`!),
;; runs `SymbioticDslCalibrator.` (deterministic 1..4 missing-paren repair):
;;   - `(org-workflow ...)` -> compiles POO `.mix` policy & upserts `#+TODO:` in `.org` SSOT!
;;   - `(proto-rule ...)` -> runs 4-Gate Static Meta-Compiler -> admits strictly into
;;     `'quarantined` (ZERO live `DRed`/KV mutation until independent `Rank-3` endorsement!)
;;     and persists homoiconically as `#+BEGIN_SRC scheme :dialect gerbil :dsl ascent` in `.org` SSOT via `orgize`!
;;   - Malformed / `eval` / `sensor/*` / negative cycle -> FAILS CLOSED (`0` SSOT mutation)!
(def (epistemic-memory-session-ingest-llm-dsl!
       (msess : epistemic-memory-live-session)
       (raw-llm-text : :string)
       proposer:         (proposer : :string := "llm/self-evolve")
       witness-digest:   (witness-digest #f)
       level:            (level : :fixnum := 2)
       golden-snapshots: (golden-snapshots : :list := '())
       compiler:         (compiler StrictFourGateCompiler.)) => epistemic-dsl-ingest-receipt
  (using (ms msess :- epistemic-memory-live-session)
    (let ((cal (epistemic-dsl-scan-and-calibrate-sexpr raw-llm-text)))
      (cond
        ((not (dsl-calibration-receipt-admitted? cal))
         (make-epistemic-dsl-ingest-receipt
           #f 'rejected (dsl-calibration-receipt-reason cal)
           #f 0 #f 'rejected cal #f))
        ((eq? (dsl-calibration-receipt-head-kind cal) 'org-workflow)
         (let-values (((_policy updated-org)
                       (ics-org-upsert-workflow-todo-header
                         (epistemic-memory-session-ensure-org-text! msess)
                         (dsl-calibration-receipt-parsed-form cal))))
           (set! ms.org-text updated-org)
           (epistemic-chat-causal-cut-reload-corpus! ms.cut-session updated-org source-id: ms.source-id)
           (make-epistemic-dsl-ingest-receipt
             #t 'org-workflow (dsl-calibration-receipt-reason cal)
             (dsl-calibration-receipt-repaired? cal)
             (dsl-calibration-receipt-added-parens cal)
             #f 'workflow-updated cal #f)))
        ((eq? (dsl-calibration-receipt-head-kind cal) 'proto-rule)
         (let-values (((ok? rsn _cal2 verdict meta)
                       (epistemic-rule-engine-admit-sexpr!
                         ms.rule-engine (dsl-calibration-receipt-canonical-text cal)
                         proposer: proposer
                         witness-digest: witness-digest
                         golden-snapshots: golden-snapshots
                         compiler: compiler)))
           (if (not ok?)
             (make-epistemic-dsl-ingest-receipt
               #f 'rejected rsn
               (dsl-calibration-receipt-repaired? cal)
               (dsl-calibration-receipt-added-parens cal)
               #f 'rejected cal verdict)
             (let* ((rid (homoiconic-rule-meta-rule-id meta))
                    (upd (ics-org-append-homoiconic-rule
                           (epistemic-memory-session-ensure-org-text! msess) meta
                           lifecycle: 'quarantined level: level emitter: ms.emitter)))
               (set! ms.org-text upd)
               (epistemic-chat-causal-cut-reload-corpus! ms.cut-session upd source-id: ms.source-id)
               (make-epistemic-dsl-ingest-receipt
                 #t 'proto-rule 'admitted-to-quarantine
                 (dsl-calibration-receipt-repaired? cal)
                 (dsl-calibration-receipt-added-parens cal)
                 rid 'quarantined cal verdict)))))
        (else
         (make-epistemic-dsl-ingest-receipt
           #f 'rejected 'unsupported-dsl-kind #f 0 #f 'rejected cal #f))))))

;; Independent `Rank-3` Graduation (`Theorem SE-1b`: `proposer != endorser` & `rank >= 3`).
;; Persists `:RULE_LIFECYCLE: active-persistent` & `:ENDORSER:` into `.org` SSOT and
;; invalidates cached GPU cut so the next query immediately reflects the graduated rule!
(def (epistemic-memory-session-endorse-rule!
       (msess : epistemic-memory-live-session)
       (rule-id : :string)
       (endorser : :string)
       rank:                  (rank : :fixnum := 3)
       golden-false-prunings: (gfp : :fixnum := 0)
       compiler:              (compiler StrictFourGateCompiler.)) => :boolean
  (using (ms msess :- epistemic-memory-live-session)
    (let ((ok? (epistemic-rule-engine-endorse!
                 ms.rule-engine rule-id endorser
                 rank: rank golden-false-prunings: gfp compiler: compiler)))
      (when ok?
        (let ((upd (ics-org-update-homoiconic-rule-lifecycle
                     (epistemic-memory-session-ensure-org-text! msess)
                     rule-id 'active-persistent
                     endorser: endorser endorser-rank: rank)))
          (set! ms.org-text upd)
          (epistemic-chat-causal-cut-reload-corpus! ms.cut-session upd source-id: ms.source-id)))
      ok?)))

;; Immediate `Rank-3` Refutation -> `'excised-zero-byte` (`active-bytes = 0`, `0` ghost defeats!).
(def (epistemic-memory-session-refute-rule!
       (msess : epistemic-memory-live-session)
       (rule-id : :string)) => :boolean
  (using (ms msess :- epistemic-memory-live-session)
    (let ((ok? (epistemic-rule-engine-refute! ms.rule-engine rule-id)))
      (when ok?
        (let ((upd (ics-org-update-homoiconic-rule-lifecycle
                     (epistemic-memory-session-ensure-org-text! msess)
                     rule-id 'excised-zero-byte)))
          (set! ms.org-text upd)
          (epistemic-chat-causal-cut-reload-corpus! ms.cut-session upd source-id: ms.source-id)))
      ok?)))

;; Advance idle Probationary Rule GC (`Theorem SE-4b`: idle quarantined rules -> 0 bytes!).
(def (epistemic-memory-session-gc-rules!
       (msess : epistemic-memory-live-session)
       max-idle-epochs: (max-idle : :fixnum := +PATC-DEFAULT-MAX-IDLE-EPOCHS+)) => :fixnum
  (using (ms msess :- epistemic-memory-live-session)
    (let ((excised (epistemic-rule-engine-gc! ms.rule-engine max-idle-epochs: max-idle)))
      (when (fx> excised 0)
        (epistemic-memory-session-ensure-org-text! msess)
        (let ((reg (epistemic-homoiconic-rule-engine-registry ms.rule-engine)))
          (for-each
            (lambda (meta)
              (let* ((rid (homoiconic-rule-meta-rule-id meta))
                     (ent (proto-registry-get-entry reg rid)))
                (when (and ent (eq? (proto-rule-entry-lifecycle ent) 'excised-zero-byte))
                  (let ((upd (ics-org-update-homoiconic-rule-lifecycle
                               ms.org-text rid 'excised-zero-byte)))
                    (set! ms.org-text upd)))))
            (epistemic-rule-engine-all-metas ms.rule-engine))
          (epistemic-chat-causal-cut-reload-corpus! ms.cut-session ms.org-text source-id: ms.source-id)))
      excised)))

;; Evaluate live 60-bit `ProtoSlotSlab` rules at `(query-vt, query-kt)` without GPU prefill.
(def (epistemic-memory-session-evaluate-rules
       (msess : epistemic-memory-live-session)
       query-vt: (query-vt : :fixnum := 25)
       query-kt: (query-kt : :fixnum := 25)
       tenant:   (tenant (make-default-ics-tenant-scope))) => homoiconic-rule-eval-receipt
  (using (ms msess :- epistemic-memory-live-session)
    (let ((idx (epistemic-causal-cut-session-graph-index ms.cut-session))
          (ctx (make-epistemic-mvcc-query-ctx
                 query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4)))
      (epistemic-rule-engine-evaluate! ms.rule-engine idx ctx))))

(def (epistemic-memory-session-rule-telemetry (msess : epistemic-memory-live-session))
  (epistemic-rule-engine-telemetry (epistemic-memory-live-session-rule-engine msess)))

(def (epistemic-memory-session-hydration-receipt
       (msess : epistemic-memory-live-session)) => org-dsl-hydration-receipt
  (epistemic-memory-live-session-hydration-receipt msess))

;; Audit joint `Proto-Ascent-TC × Well-Founded DRed` belief-revision frontier at `(vt, kt)`.
(def (epistemic-memory-session-audit-revision
       (msess : epistemic-memory-live-session)
       query-vt: (query-vt : :fixnum := 25)
       query-kt: (query-kt : :fixnum := 25)
       tenant:   (tenant (make-default-ics-tenant-scope))) => memory-revision-receipt
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((idx   (epistemic-causal-cut-session-graph-index ms.cut-session))
           (ctx   (make-epistemic-mvcc-query-ctx
                    query-vt query-kt 0 (ics-tenant-scope-domain-id tenant) 4))
           (reval (epistemic-rule-engine-evaluate! ms.rule-engine idx ctx)))
      (epistemic-memory-compute-dred-revision
        idx ctx
        external-defeats: (homoiconic-rule-eval-receipt-active-external-defeats reval)
        reviser: ms.reviser))))

;; Execute a live Metal 3 GPU `EMUU-KV` query at exact bitemporal `(query-vt, query-kt)`:
;; evaluates active graduated `Proto-Ascent-TC` rules (strictly `0` mutations from
;; `'quarantined` shadow rules!), runs joint `DRed`, mounts ONLY grounded non-retired
;; POO `C4` cut tokens (`0` stale leakage!), and records Self-Evolution observation!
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
       evict-turn-chatter?: (evict-chatter? : :boolean := #t)
       enable-thinking?: (enable-thinking? : :boolean := #f)
       enable-folding?:  (enable-folding? : :boolean := #t)) => epistemic-memory-query-result
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((idx   (epistemic-causal-cut-session-graph-index ms.cut-session))
           (ctx   (make-epistemic-mvcc-query-ctx
                    query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (reval (epistemic-rule-engine-evaluate! ms.rule-engine idx ctx))
           (edefs (homoiconic-rule-eval-receipt-active-external-defeats reval))
           (rev   (epistemic-memory-compute-dred-revision
                    idx ctx external-defeats: edefs reviser: ms.reviser))
           (qrep  (epistemic-chat-causal-cut-query!
                    ms.cut-session raw-query prompt-text max-tokens
                    query-vt: query-vt query-kt: query-kt
                    active-branch: active-branch max-hops: max-hops
                    tenant: tenant certificate: cert
                    external-defeats: edefs
                     evict-turn-chatter?: evict-chatter?
                     enable-thinking?: enable-thinking?
                     enable-folding?: enable-folding?))
           (mnt   (epistemic-causal-cut-plan-mount-order-ids (epistemic-causal-cut-query-report-cut-plan qrep)))
           (leak  (%count-overlap mnt (memory-revision-receipt-all-retired-ids rev))))
      (let-values (((obs snap)
                    (epistemic-memory-evolution-record-revision!
                      ms.evo-state idx rev
                      event-kind: 'audit-query
                      active-cut-ids: mnt
                      controller: ms.controller)))
        (make-epistemic-memory-query-result qrep rev obs snap leak reval)))))

;; Execute parallel `M-Cone` single-request inference directly over the Law 11 + Law 12
;; self-evolved grounded POO `C4` cut (`K = 1` multi-hole throughput + `0` stale leakage!).
(def (epistemic-memory-session-execute-mcone!
       (msess : epistemic-memory-live-session)
       raw-query
       (hole-stems : :list)
       (max-toks-per-hole : :fixnum)
       max-lanes:     (max-lanes : :fixnum := 16)
       query-vt:      (query-vt : :fixnum := 25)
       query-kt:      (query-kt : :fixnum := 25)
       active-branch: (active-branch : :fixnum := 0)
       max-hops:      (max-hops : :fixnum := 4)
       tenant:        (tenant (make-default-ics-tenant-scope))
       certificate:   (cert ArgmaxInvariantCert.)) => epistemic-causal-cut-mcone-report
  (using (ms msess :- epistemic-memory-live-session)
    (let* ((idx   (epistemic-causal-cut-session-graph-index ms.cut-session))
           (ctx   (make-epistemic-mvcc-query-ctx
                    query-vt query-kt active-branch (ics-tenant-scope-domain-id tenant) (fxmax 1 max-hops)))
           (reval (epistemic-rule-engine-evaluate! ms.rule-engine idx ctx))
           (edefs (homoiconic-rule-eval-receipt-active-external-defeats reval)))
      (epistemic-chat-causal-cut-execute-mcone!
        ms.cut-session raw-query hole-stems
        max-gen-per-hole: max-toks-per-hole
        max-lanes: max-lanes
        query-vt: query-vt query-kt: query-kt
        active-branch: active-branch max-hops: max-hops
        tenant: tenant certificate: cert
        external-defeats: edefs))))

(def (epistemic-memory-session-evolution-snapshot
       (msess : epistemic-memory-live-session)) => memory-evolution-snapshot
  (epistemic-memory-evolution-snapshot (epistemic-memory-live-session-evo-state msess)))

(def (epistemic-memory-session-export-org-ssot
       (msess : epistemic-memory-live-session)) => :string
  (epistemic-memory-session-ensure-org-text! msess))

(def (epistemic-memory-session-release! (msess : epistemic-memory-live-session)) => :void
  (epistemic-chat-causal-cut-release! (epistemic-memory-live-session-cut-session msess)))

(.def EpistemicMemoryEvolutionSession.
  feature-name:           'law12-homoiconic-self-evolving-emmu-kv-memory-session
  implementation-name:    'poo-mop-3dsl-proto-ascent-dred-org-babel-ssot-session
  zero-sidecars?:         #t
  zero-stale-kv-leakage?: #t
  zero-lossy-summary?:    #t
  zero-prompt-injection?: #t
  open!:                  epistemic-memory-session-open!
  open-structured!:       epistemic-memory-session-open-structured!
  ensure-org-text!:       epistemic-memory-session-ensure-org-text!
  org-materialized?:      epistemic-memory-session-org-materialized?
  append-entry!:          epistemic-memory-session-append-entry!
  close-entry!:           epistemic-memory-session-close-entry!
  ingest-llm-dsl!:        epistemic-memory-session-ingest-llm-dsl!
  endorse-rule!:          epistemic-memory-session-endorse-rule!
  refute-rule!:           epistemic-memory-session-refute-rule!
  gc-rules!:              epistemic-memory-session-gc-rules!
  evaluate-rules:         epistemic-memory-session-evaluate-rules
  rule-telemetry:         epistemic-memory-session-rule-telemetry
  hydration-receipt:      epistemic-memory-session-hydration-receipt
  query!:                 epistemic-memory-session-query!
  execute-mcone!:         epistemic-memory-session-execute-mcone!
  audit-revision:         epistemic-memory-session-audit-revision
  evolution-snapshot:     epistemic-memory-session-evolution-snapshot
  export-org-ssot:        epistemic-memory-session-export-org-ssot
  release!:               epistemic-memory-session-release!)
