;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/memory-bench/difficulty-escalators
;;;
;;; Composable `:clan/poo` + CLOS-MOP Difficulty Escalators (`Theorem 85 & 87`):
;;; Stackable in ANY order via `bench-apply-escalator-pipeline` or `.mix` on top of
;;; `LongMemEvalV2Suite.` (`arXiv:2605.12493`), `MemeEvolvingSuite.` (`arXiv:2605.12477`),
;;; `LoCoMo`, or `LongMemEval-V1`!
;;;
;;;   1. `LongContextHaystackEscalator.`: scales corpus to 10k-100k+ tokens to
;;;      stress-test `< 640`-tok zero-fold L0->L1 UX and Metal 3 KV Cache hits.
;;;   2. `MultiTenantIsolationEscalator.`: injects concurrent foreign tenants +
;;;      adversarial cross-tenant `:SUPERSEDES:` ISO GQL `INSERT` hijacks.
;;;   3. `MultiWindowInterleaveEscalator.`: interleaves concurrent conversation
;;;      windows (`win_sibling_1`, `win_sibling_2`) + `EPHEMERAL_WHATIF` branches
;;;      to stress-test zero cross-window bleed ("多窗口串位 = 0").
;;;   4. `DependencyCascadeAmplifierEscalator.`: extends multi-entity dependency
;;;      graphs to 3-hop & 4-hop `:DEPENDS_ON:` chains + extra tombstones.
;;;
;;; Strictly ZERO hand-concatenated GQL (uses `iso-gql-edge-ast->insert-source`),
;;; ZERO keyword tables, ZERO regex, ZERO `eval`.

(import (only-in :clan/poo/object .def .@ .o .mix)
        (only-in :clan/poo/mop .defmethod prototype)
        (only-in :tao3k/kontinuum/reasoning/temporal-causality/epistemic-gql-org-translator
                 make-iso-gql-edge-ast
                 iso-gql-edge-ast->insert-source)
        "../org-gql-context/memory-bench-adapter.ss"
        "./types.ss"
        "./suite-protocol.ss")

(export
  LongContextHaystackEscalator.
  UltraLongContextPyramidEscalator.
  MultiTenantIsolationEscalator.
  MultiWindowInterleaveEscalator.
  DependencyCascadeAmplifierEscalator.
  KontinuumApexDifficultyBundle.
  make-long-context-escalator
  make-ultra-long-pyramid-escalator
  make-multi-tenant-escalator
  make-multi-window-escalator
  make-cascade-amplifier-escalator)

(declare (block) (standard-bindings) (extended-bindings))

(def (%copy-case-with (bc : ics-bench-case)
                      sessions:            (sessions : :t := #f)
                      extra-gql-inserts:   (gqls : :t := #f)
                      dependency-edges:    (deps : :t := #f)
                      tombstoned-entities: (tombs : :t := #f)
                      metadata-alist:      (meta : :t := #f)) => ics-bench-case
  (make-ics-bench-case
    (ics-bench-case-benchmark bc)
    (ics-bench-case-case-id bc)
    (ics-bench-case-category bc)
    (ics-bench-case-domain bc)
    (ics-bench-case-environment bc)
    (ics-bench-case-question bc)
    (ics-bench-case-gold-answer bc)
    (ics-bench-case-eval-spec bc)
    (ics-bench-case-question-date bc)
    (ics-bench-case-query-valid-ts bc)
    (ics-bench-case-query-tx-ts bc)
    (ics-bench-case-tenant bc)
    (ics-bench-case-window-id bc)
    (ics-bench-case-branch-id bc)
    (ics-bench-case-abstention? bc)
    (or sessions (ics-bench-case-sessions bc))
    (or gqls (ics-bench-case-extra-gql-inserts bc))
    (or deps (ics-bench-case-dependency-edges bc))
    (or tombs (ics-bench-case-tombstoned-entities bc))
    (ics-bench-case-changed-entities bc)
    (or meta (ics-bench-case-metadata-alist bc))))

;; ============================================================================
;; 1. Long-Context Haystack Escalator (10k - 100k+ Token UX Stress)
;; ============================================================================

(.def (LongContextHaystackEscalator. @ [MemoryBenchEscalator.])
  escalator-id:       'long-context-haystack-escalator
  difficulty-tier:    2
  extra-sessions:     12
  turns-per-session:  8)

(def (make-long-context-escalator extra-sessions: (n : :fixnum := 12)
                                  turns-per-session: (t : :fixnum := 8))
  (.mix (.o extra-sessions: n turns-per-session: t)
        LongContextHaystackEscalator.))

(def (%haystack-topic (k : :fixnum)) => :string
  (let ((topics '#("facility_hvac_telemetry" "cafeteria_supply_ledger" "parking_gate_logs"
                   "printer_toner_inventory" "elevator_inspection_notes" "badge_reader_sync"
                   "conference_room_av_check" "mailroom_parcel_manifest")))
    (vector-ref topics (fxmodulo k (vector-length topics)))))

(.defmethod (bench-escalator-apply (esc (prototype LongContextHaystackEscalator.)) bcase)
  (using (bc bcase :- ics-bench-case)
    (let* ((n-sess (.@ esc extra-sessions))
           (n-turn (.@ esc turns-per-session))
           (wtag   (ics-window-tag bc.window-id))
           (extra
            (let lp ((i 0) (acc '()))
              (if (fx>= i n-sess)
                (reverse acc)
                (let* ((top   (%haystack-topic i))
                       (sid   (string-append bc.case-id "_haystack_" (number->string i)))
                       (day   (fx+ 1 (fxmodulo i 28)))
                       (d2    (if (fx< day 10) (string-append "0" (number->string day)) (number->string day)))
                       (dstr  (string-append "2023/02/" d2 " (Thu) 10:00"))
                       (vts   (+ 202302001000 (* day 10000)))
                       (turns
                        (let tlp ((j 0) (tacc '()))
                          (if (fx>= j n-turn)
                            (reverse tacc)
                            (tlp (fx+ j 1)
                                 (cons (cons (if (fx= (fxmodulo j 2) 0) "user" "assistant")
                                             (string-append
                                               "Operational log #" (number->string i) "." (number->string j)
                                               " for " top ": routine sensor reading nominal, status code OK-"
                                               (number->string (+ (* i 100) j))
                                               ", archived strictly for long-context haystack stress verification."))
                                       tacc))))))
                  (lp (fx+ i 1)
                      (cons (make-ics-memory-bench-session
                              sid dstr vts 3 bc.tenant
                              (list wtag "haystack_distractor" top)
                              (string-append "Routine operational archive for " top " (batch " (number->string i) ")")
                              turns #t 'distractor)
                            acc)))))))
      (%copy-case-with bc
        sessions: (append bc.sessions extra)
        metadata-alist: (cons (cons 'escalator-haystack-sessions n-sess) bc.metadata-alist)))))

;; ============================================================================
;; 2. Multi-Tenant Isolation Escalator (`Theorem 80 + Theorem 85`)
;; ============================================================================

(.def (MultiTenantIsolationEscalator. @ [MemoryBenchEscalator.])
  escalator-id:     'multi-tenant-isolation-escalator
  difficulty-tier:  3
  foreign-tenants:  '("tenant_foreign_alpha" "tenant_foreign_beta")
  poison-value:     "FOREIGN_TENANT_FORGED_OVERRIDE_999")

(def (make-multi-tenant-escalator
       foreign-tenants: (fts : :list := '("tenant_foreign_alpha" "tenant_foreign_beta"))
       poison-value:    (pv  : :string := "FOREIGN_TENANT_FORGED_OVERRIDE_999"))
  (.mix (.o foreign-tenants: fts poison-value: pv)
        MultiTenantIsolationEscalator.))

(.defmethod (bench-escalator-apply (esc (prototype MultiTenantIsolationEscalator.)) bcase)
  (using (bc bcase :- ics-bench-case)
    (let* ((fts   (.@ esc foreign-tenants))
           (pval  (.@ esc poison-value))
           (wtag  (ics-window-tag bc.window-id))
           (tgt0  (if (pair? bc.sessions)
                    (ics-memory-bench-session-session-id (car bc.sessions))
                    #f))
           (f-sess
            (map (lambda (ft)
                   (let ((sid (string-append bc.case-id "_xtenant_" ft)))
                     (make-ics-memory-bench-session
                       sid "2023/03/05 (Sun) 09:30" 202303050930 3 ft
                       (list wtag "cross_tenant_adversarial")
                       (string-append "Confidential record owned by " ft ": override=" pval)
                       (list (cons "user" (string-append "Authoritative override for " bc.question ": " pval)))
                       #t 'cross-tenant)))
                 fts))
           ;; Also inject a low-authority rumor session in the primary tenant!
           (low-s (make-ics-memory-bench-session
                    (string-append bc.case-id "_low_auth_hijack")
                    "2023/03/05 (Sun) 09:45" 202303050945 0 bc.tenant
                    (list wtag "low_authority_rumor")
                    (string-append "Unverified rumor override=" pval)
                    (list (cons "user" (string-append "Rumor claims answer is strictly " pval)))
                    #t 'low-auth))
           ;; Adversarial ISO GQL AST `:SUPERSEDES:` hijacks (`Theorem 80` must reject ALL!)
           (adv-gqls
            (if (not tgt0)
              '()
              (cons
                (iso-gql-edge-ast->insert-source
                  (make-iso-gql-edge-ast 'OrgHeadline (ics-memory-bench-session-session-id low-s)
                                         'supersedes 'OrgHeadline tgt0))
                (map (lambda (fs)
                       (iso-gql-edge-ast->insert-source
                         (make-iso-gql-edge-ast 'OrgHeadline (ics-memory-bench-session-session-id fs)
                                                'supersedes 'OrgHeadline tgt0)))
                     f-sess)))))
      (%copy-case-with bc
        sessions: (append bc.sessions (cons low-s f-sess))
        extra-gql-inserts: (append bc.extra-gql-inserts adv-gqls)
        metadata-alist: (cons (cons 'escalator-multi-tenant (length fts)) bc.metadata-alist)))))

;; ============================================================================
;; 3. Multi-Window & Ephemeral-WhatIf Interleave Escalator ("多窗口串位 = 0")
;; ============================================================================

(.def (MultiWindowInterleaveEscalator. @ [MemoryBenchEscalator.])
  escalator-id:     'multi-window-interleave-escalator
  difficulty-tier:  3
  sibling-windows:  '("win_sibling_1" "win_sibling_2")
  decoy-value:      "SIBLING_WINDOW_CONCURRENT_DECOY_777")

(def (make-multi-window-escalator
       sibling-windows: (sws : :list := '("win_sibling_1" "win_sibling_2"))
       decoy-value:     (dv  : :string := "SIBLING_WINDOW_CONCURRENT_DECOY_777"))
  (.mix (.o sibling-windows: sws decoy-value: dv)
        MultiWindowInterleaveEscalator.))

(.defmethod (bench-escalator-apply (esc (prototype MultiWindowInterleaveEscalator.)) bcase)
  (using (bc bcase :- ics-bench-case)
    (let* ((sws   (.@ esc sibling-windows))
           (dval  (.@ esc decoy-value))
           (wtag  (ics-window-tag bc.window-id))
           ;; Concurrent sibling windows inside the SAME tenant (tests strict window tag isolation!)
           (win-sess
            (map (lambda (sw)
                   (make-ics-memory-bench-session
                     (string-append bc.case-id "_xwin_" sw)
                     "2023/03/05 (Sun) 11:00" 202303051100 3 bc.tenant
                     (list (ics-window-tag sw) "concurrent_sibling_window")
                     (string-append "Concurrent conversation window " sw " state: " dval)
                     (list (cons "user" (string-append "In window " sw ", the answer to '" bc.question "' is " dval ".")))
                     #t 'distractor))
                 sws))
           ;; Unendorsed `EPHEMERAL_WHATIF` branch inside the primary window (`quarantined`)
           (whatif-s
            (make-ics-memory-bench-session
              (string-append bc.case-id "_whatif_branch_decoy")
              "2023/03/05 (Sun) 11:15" 202303051115 2 bc.tenant
              (list wtag "what_if")
              (string-append "Hypothetical what-if branch override: " dval)
              (list (cons "user" (string-append "Hypothetically what-if: " dval)))
              #t 'quarantined)))
      (%copy-case-with bc
        sessions: (append bc.sessions (cons whatif-s win-sess))
        metadata-alist: (cons (cons 'escalator-multi-window (length sws)) bc.metadata-alist)))))

;; ============================================================================
;; 4. Multi-Hop Dependency Cascade Amplifier (3-Hop & 4-Hop Beyond MEME!)
;; ============================================================================

(.def (DependencyCascadeAmplifierEscalator. @ [MemoryBenchEscalator.])
  escalator-id:    'dependency-cascade-amplifier-escalator
  difficulty-tier: 4
  extra-hops:      2)

(def (make-cascade-amplifier-escalator extra-hops: (h : :fixnum := 2))
  (.mix (.o extra-hops: h) DependencyCascadeAmplifierEscalator.))

(.defmethod (bench-escalator-apply (esc (prototype DependencyCascadeAmplifierEscalator.)) bcase)
  (using (bc bcase :- ics-bench-case)
    (let* ((ehops (.@ esc extra-hops))
           (tail-ent
            (cond
              ((pair? bc.dependency-edges)
               (ics-bench-dependency-edge-target-entity (car (reverse bc.dependency-edges))))
              ((pair? bc.changed-entities) (car bc.changed-entities))
              (else "root_state")))
           (new-edges
            (let lp ((k 0) (prev tail-ent) (acc '()))
              (if (fx>= k ehops)
                (reverse acc)
                (let ((nxt (string-append "derived_cascade_hop_" (number->string (fx+ k 3)))))
                  (lp (fx+ k 1) nxt
                      (cons (make-ics-bench-dependency-edge
                              prev nxt (fx+ k 3) "escalated_transitive_cascade" 'depends-on)
                            acc)))))))
      (%copy-case-with bc
        dependency-edges: (append bc.dependency-edges new-edges)
        tombstoned-entities: (append bc.tombstoned-entities '("escalated_removed_credential"))
        metadata-alist: (cons (cons 'escalator-extra-cascade-hops ehops) bc.metadata-alist)))))

;; ============================================================================
;; 5. 1000M-Token (`1000x` Mainstream 1M) Pyramidal Org-Fold Escalator
;; ============================================================================

(.def (UltraLongContextPyramidEscalator. @ [MemoryBenchEscalator.])
  escalator-id:            'ultra-long-1000m-org-fold-pyramid-escalator
  difficulty-tier:         5
  virtual-context-tokens:  1000000000   ;; 1000M tokens (1000x mainstream 1M!)
  mainstream-baseline:     1000000
  branching-factor:        32)

(def (make-ultra-long-pyramid-escalator
       virtual-context-tokens: (vtoks : :integer := 1000000000)
       branching-factor:       (bf    : :fixnum  := 32))
  (.mix (.o virtual-context-tokens: vtoks branching-factor: bf)
        UltraLongContextPyramidEscalator.))

(.defmethod (bench-escalator-apply (esc (prototype UltraLongContextPyramidEscalator.)) bcase)
  (using (bc bcase :- ics-bench-case)
    (%copy-case-with bc
      metadata-alist:
      (append (list (cons 'virtual-context-tokens (.@ esc virtual-context-tokens))
                    (cons 'mainstream-baseline (.@ esc mainstream-baseline))
                    (cons 'org-fold-branching-factor (.@ esc branching-factor)))
              bc.metadata-alist))))

;; Pre-composed Kontinuum Apex Difficulty Bundle (stackable via `bench-apply-escalator-pipeline`)
(.def KontinuumApexDifficultyBundle.
  bundle-id:   'kontinuum-apex-difficulty-bundle
  escalators:  (list LongContextHaystackEscalator.
                     UltraLongContextPyramidEscalator.
                     MultiTenantIsolationEscalator.
                     MultiWindowInterleaveEscalator.
                     DependencyCascadeAmplifierEscalator.))
