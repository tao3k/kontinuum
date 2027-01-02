;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-context/features/reasoning-causality/unified-causality-graph
;;;
;;; Core `Runtime.InferenceContext` Feature (`+reasoning-causality`):
;;; Correlates ALL THREE foundational `Reasoning` causality pillars into ONE unified
;;; `org-context-snapshot` (`SCC = 0`) + lossless `org-packstore` (F14) + live
;;; `ics-org-gql-store` + parser-verified `.org` SSOT (`orgize` AST + ISO GQL):
;;;   1. `Reasoning.temporal-causality`: `epistemic-org-graph-index`,
;;;      `EpistemicMemoryBeliefReviser.` DReD, `IsoGqlOrgTranslator.` (`sexpr->gql-source`);
;;;   2. `Reasoning.evidence`: Rank-3 SHA-256 sealed `evidence-store`;
;;;   3. `Reasoning.lineage`: `causal-lineage-session` (`:gerbil-ascent` Datalog
;;;      lineage DAG oracle + Seam 3 Immortal 60-bit `noneOf` negative fingerprint bans).
;;;
;;; Strictly pure Gerbil Scheme: ZERO `display` Org concatenation, ZERO `*-bridge`
;;; shims, ZERO C/FFI, ZERO `eval`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-fnv1a-64-string)
        (only-in :tao3k/agentic-ai-lab/modules/query/semantic/org-native-projection-scan
                 org-scan-projection-document)
        (prefix-in :tao3k/agentic-ai-lab/modules/graph-engine/interface ge.)
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-mvcc-sexpr-interlock
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-graph-search-index
        :tao3k/kontinuum/reasoning/temporal-causality/epistemic-memory-belief-revision
        :tao3k/kontinuum/reasoning/evidence/store
        :tao3k/kontinuum/reasoning/lineage/causal-lineage-projection
        :tao3k/kontinuum/reasoning/evolution/features/optimizer/objects
        "../../types.ss"
        "../../ics-types.ss"
        "../../objects.ss"
        "../../lifecycle.ss"
        "../org-gql-context/org-gql-jump.ss"
        "../org-gql-context/org-contract.ss"
        "../org-gql-context/org-temporal-memory-dsl.ss"
        "../org-gql-context/org-symbiotic-enrich-persistence.ss"
        "./types.ss"
        "./dual-sedimentation-and-lease-protocol.ss")

(export
  (import: "./dual-sedimentation-and-lease-protocol.ss")
  ics-project-opt-session-to-org-ssot
  ics-build-unified-causality-view
  ics-hydrate-opt-session-into-gql-store!
  ics-execute-dual-sedimentation-saga!
  ics-verify-bitemporal-trunk-lease!)

;; Materialize every DReD-grounded surviving node of `opt-session` into a single
;; parser-verified `.org` SSOT strictly via `agentic-ai-lab`'s
;; `ge.compile-stratum-org-document` + `orgize` (ZERO `display` Org concatenation!).
(def (ics-project-opt-session-to-org-ssot (sess : opt-session)) => :string
  (let* ((idx   (opt-session-causal-index sess))
         (g     (epistemic-org-graph-index-graph idx))
         (nht   (epistemic-org-graph-nodes-by-id g))
         (gvis  (causal-opt-grounded-visible-ids sess))
         (gql   (causal-opt-grounded-cone-gql))
         (specs (let lp ((ids gvis) (acc '()))
                  (if (null? ids)
                    (reverse acc)
                    (let ((nd (hash-ref nht (car ids) #f)))
                      (if (epistemic-org-node? nd)
                        (lp (cdr ids)
                            (cons (make-org-section-spec
                                    1
                                    (epistemic-org-node-title nd)
                                    priority: (epistemic-org-authority->priority
                                                (epistemic-org-node-authority nd))
                                    tags: (epistemic-org-node-tags nd)
                                    properties: (epistemic-org-node-props-alist nd)
                                    body: (ge.format-org-babel-block "gql" gql))
                                  acc))
                        (lp (cdr ids) acc)))))))
    (let-values (((doc _scanned)
                  (ge.compile-stratum-org-document
                   (string-append "Kontinuum ICS Unified Causality SSOT: "
                                  (symbol->string (.@ (opt-session-spec sess) operator-name)))
                   specs)))
      doc)))

;; Correlate ALL THREE Reasoning causality pillars (`TemporalCausality` +
;; `Evidence` + `Lineage`) inside `Runtime.InferenceContext` core:
;;   1. Populate `org-context-snapshot` with immutable Stratum-0 spec atom +
;;      Stratum-1 trial/incumbent/taboo atoms in strict C4 rank order (`SCC = 0`).
;;   2. Non-destructively demote every DReD-retired superseded incumbent from hot
;;      `org-context-snapshot` into lossless Tier-3 `org-packstore` via F14
;;      `org-context-demote-atom-to-packstore` (conserving 100% lineage bytes while
;;      keeping `Stratum-0` strictly immutable and hot working set stale-free!).
;;   3. Hydrate live `ics-org-gql-store` from the parser-verified `.org` SSOT!
;;   4. Verify `:gerbil-ascent` lineage DAG (`causal-opt-verify-lineage-dag`) &
;;      report Rank-3 `evidence-store` seals + Seam-3 `noneOf` immortal bans.
(def (ics-build-unified-causality-view (sess : opt-session)) => ics-unified-causality-view
  (let* ((idx      (opt-session-causal-index sess))
         (g        (epistemic-org-graph-index-graph idx))
         (nodes    (epistemic-org-graph-nodes g))
         (spec-id  (causal-opt-spec-node-id (opt-session-spec sess)))
         (retired  (causal-opt-retracted-incumbents sess))
         (snap     (make-empty-org-context-snapshot (string-append "cut:" spec-id)))
         (pack     (make-empty-org-packstore))
         (store    (create-ics-org-gql-store))
         (rank     0)
         (demoted  0))
    ;; Step 1: Add all nodes in topological C4 rank order into `org-context-snapshot`
    (for-each
      (lambda (nd)
        (let* ((nid  (epistemic-org-node-id nd))
               (str  (epistemic-org-node-stratum nd))
               (par  (epistemic-org-node-parent-id nd))
               (ps   (if (and (string? par) (org-snapshot-find-atom snap par)) (list par) '()))
               (raw  (epistemic-org-node-title nd))
               (len  (string-length raw))
               (dig  (c4-fnv1a-64-string (string-append nid ":" raw)))
               (atom (make-org-context-atom
                       nid str rank ps 0 len raw dig #t #t
                       'ics-reasoning-causality (string-append "slab:" nid)
                       1 (epistemic-org-node-tx-time nd) '() '() '() 0.0 0.0)))
          (let-values (((ok? _rsn next-snap) (org-context-add-atom snap atom)))
            (when ok?
              (set! snap next-snap)
              (set! rank (fx+ rank 1))))))
      nodes)
    ;; Step 2: F14 Non-destructive Tier-3 `org-packstore` demotion of retired incumbents
    (for-each
      (lambda (rid)
        (when (org-snapshot-find-atom snap rid)
          (let-values (((ok? _rsn next-snap next-pack)
                        (org-context-demote-atom-to-packstore snap pack rid)))
            (when ok?
              (set! snap next-snap)
              (set! pack next-pack)
              (set! demoted (fx+ demoted 1))))))
      retired)
    ;; Step 3: Hydrate live `ics-org-gql-store` from parser-verified grounded `.org` SSOT
    (let* ((doc     (ics-project-opt-session-to-org-ssot sess))
           (scanned (org-scan-projection-document doc))
           (secs    (ics-extract-org-element-sections-from-scanned scanned "unified-causality.org"))
           (grank   0))
      (for-each
        (lambda (sp)
          (let* ((nid  (ics-org-element-section-spec-id sp))
                 (str  (ics-org-element-section-spec-emmu-stratum sp))
                 (raw  (ics-org-element-section-spec-raw-text sp))
                 (dig  (number->string (c4-fnv1a-64-string raw)))
                 (toks (fxmax 1 (fxquotient (string-length raw) 4)))
                 (wit  (make-ics-kv-numerical-witness #t #t #t #t #t #t))
                 (gnd  (make-ics-org-gql-node nid str grank raw dig toks (fx* toks 128) '() wit)))
            (ics-org-gql-upsert-node! store gnd)
            (set! grank (fx+ grank 1))))
        secs)
      ;; Step 4: Verify `:gerbil-ascent` lineage DAG + read Evidence & Lineage telemetry
      (let* ((lsess  (opt-session-lineage-session sess))
             (dag    (causal-opt-verify-lineage-dag sess))
             (dag-ok (let ((p (and (pair? dag) (assq 'valid? dag)))) (and p (eq? (cdr p) #t))))
             (ev-cnt (if (causal-lineage-session? lsess)
                       (evidence-store-count (causal-lineage-session-estore lsess))
                       0))
             (ban-n  (if (causal-lineage-session? lsess)
                       (hash-length (causal-lineage-session-immortal-bans lsess))
                       0)))
        (make-ics-unified-causality-view
          snap pack store doc (causal-opt-grounded-cone-gql)
          (org-snapshot-scc-zero? snap)
          dag-ok ev-cnt ban-n demoted
          (org-snapshot-atom-count snap))))))

(def (ics-hydrate-opt-session-into-gql-store! (sess : opt-session))
  (let ((view (ics-build-unified-causality-view sess)))
    (values (ics-unified-causality-view-gql-store view)
            (ics-org-gql-node-count (ics-unified-causality-view-gql-store view))
            (ics-unified-causality-view-demoted-incumbent-count view))))

;; Execute a verified three-phase atomic `PivotSaga` dual sedimentation over
;; a sequence of protocol events (`stage-symbolic-org`, `pivot-commit-org`,
;; `seal-neural-l0-crystal`, `abort-compensate`, `dred-bump-preempt`,
;; `idempotent-retry-seal`), suppressing any unauthorized transition fail-closed.
(def (ics-execute-dual-sedimentation-saga! (st : dual-sediment-state)
                                           (events : :list))
  (let lp ((evs events) (cur st) (suppressed 0))
    (match evs
      ([] (values (fx= suppressed 0) cur suppressed))
      ([ev . rest]
       (let-values (((ok? next) (dual-sediment-monitor-step cur ev)))
         (lp rest next (if ok? suppressed (fx+ suppressed 1))))))))

;; Verify and apply a bitemporal `ContextTrunk` delegation lease event under
;; strict clock-skew uncertainty (`+bitemporal-skew-bound+ = 2`).
(def (ics-verify-bitemporal-trunk-lease! (st : bitemporal-lease-state) event)
  (bitemporal-lease-monitor-step st event))
