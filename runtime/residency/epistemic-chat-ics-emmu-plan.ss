;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-plan
;;;
;;; Native `EMUU-KV` Plane-A + Multi-Document Org/GQL Layer Planning Module
;;; factored cleanly from `epistemic-chat-ics-emmu-kv.ss`.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .ref)
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-emmu-kv-store
        :tao3k/kontinuum/runtime/residency/epistemic-chat-emmu-kv-gdn-chain
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/org-contract
        :tao3k/kontinuum/runtime/inference-context/features/org-gql-context/objects
        :tao3k/kontinuum/runtime/inference-context/features/pyramidal-index/silicon-index)

(export
  %plan-org-sections
  %compose-layer-sections-and-graph
  epistemic-chat-emmu-kv-plan-org-turn
  epistemic-chat-emmu-kv-plan-org-layer)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Planning Over Native `EMUU-KV` Plane-A + Multi-Document Org/GQL Graph
;; ============================================================================

(def (%plan-org-sections
       (ekv : epistemic-chat-ics-emmu-kv)
       (sections : :list)
       egraph
       prog-rec
       (tenant : ics-tenant-scope)
       has-gdn-ov) => ics-emmu-kv-turn-plan
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((has-gdn? (if (eq? has-gdn-ov 'auto)
                       (and (ics-gpu-topology? e.topology-opt)
                            (ics-gpu-topology-has-gdn-layers? (:- e.topology-opt ics-gpu-topology)))
                       (not (not has-gdn-ov))))
           (st       (atomic-box-ref e.state-box (memory-order acquire)))
           (bindings (vector-ref st 0)))
      (if (null? sections)
        (make-ics-emmu-kv-turn-plan
          'cold-prefill #f 'empty-org-document "" #f '() '() '() 0 0 egraph prog-rec)
        (let-values (((anchor siblings) (ics-partition-org-sections sections)))
          (if (not anchor)
            (make-ics-emmu-kv-turn-plan
              'missing-stratum-zero-anchor #f 'missing-stratum-zero-anchor "" #f '() '() '() 0 0 egraph prog-rec)
            (let* ((anc-dig    (ics-org-section-slice-content-digest anchor))
                   (n-sib      (length siblings))
                   (canon      (if (fx>= n-sib 2) (ics-canonical-sort-sections siblings) siblings))
                   (reordered? (and (fx>= n-sib 2)
                                    (not (equal? (map ics-org-section-slice-id siblings)
                                                 (map ics-org-section-slice-id canon))))))
              (if (and (fx>= n-sib 2)
                       (not (ics-mode-two-reorder-admissible? e.verify-track has-gdn?)))
                (begin
                  (epistemic-chat-emmu-kv-bump-counter! ekv 7 1)
                  (make-ics-emmu-kv-turn-plan
                    'strict-gdn-non-commutative-rejected #f 'strict-gdn-non-commutative-rejected
                    anc-dig #f siblings '() (map ics-org-section-slice-id siblings) 0 0 egraph prog-rec))
                (if (and has-gdn? (fx>= n-sib 2))
                  (epistemic-chat-emmu-kv-plan-gdn-prefix-chain
                    ekv anchor siblings tenant egraph prog-rec)
                  (let-values (((anc-hit anc-tr anc-dr)
                                (epistemic-chat-emmu-kv-lookup-certified
                                  e.arena bindings tenant anc-dig anc-dig
                                  'mode-0-prefix e.verify-track has-gdn?)))
                    (let lp ((xs canon) (hits '()) (misses '()) (trejs anc-tr) (drejs anc-dr))
                      (if (null? xs)
                        (let* ((h-ids (reverse hits))
                               (m-ids (reverse misses))
                               (mode  (cond
                                        ((and (fx= n-sib 1) (pair? h-ids)) 'mode-1a-star)
                                        ((and (fx>= n-sib 2) (null? m-ids))
                                         (if reordered? 'mode-2-reorder 'mode-1a-star))
                                        ((and (fx>= n-sib 2) (pair? h-ids) (pair? m-ids)) 'mode-3-diff)
                                        (anc-hit 'mode-0-prefix)
                                        (else 'cold-prefill))))
                          (epistemic-chat-emmu-kv-bump-counter! ekv 5 trejs)
                          (make-ics-emmu-kv-turn-plan
                            mode #t mode anc-dig (and anc-hit #t) canon h-ids m-ids trejs drejs egraph prog-rec))
                        (let* ((sec   (car xs))
                               (hmode (if (fx>= n-sib 2) 'mode-2-sibling 'mode-1-star)))
                          (let-values (((hit-b tr dr)
                                        (epistemic-chat-emmu-kv-lookup-certified
                                          e.arena bindings tenant anc-dig
                                          (ics-org-section-slice-content-digest sec)
                                          hmode e.verify-track has-gdn?)))
                            (if hit-b
                              (lp (cdr xs) (cons (ics-org-section-slice-id sec) hits) misses
                                  (fx+ trejs tr) (fx+ drejs dr))
                              (lp (cdr xs) hits (cons (ics-org-section-slice-id sec) misses)
                                  (fx+ trejs tr) (fx+ drejs dr)))))))))))))))))

;; Compose ALL `'document` cuts in a resolved `OrgContextLayer.` DAG into ONE
;; multi-cut `OrgElementGraph`, optionally executing live ISO GQL multi-hop wake-up
;; and Shannon-Entropy `L0..L3` progressive disclosure (`funs-org-progressive-render` SSOT).
(def (%compose-layer-sections-and-graph
       (res : ics-org-layer-resolution)
       (progressive? : :boolean)
       (wake-ids : :list)
       (k-cap : :fixnum)
       (gql-seed-ids : :list)
       (gql-relations : :t)
       (gql-max-hops : :fixnum))
  (let* ((lg     (ics-org-layer-resolution-layer-graph-opt res))
         (cuts   (if lg (.ref lg 'ordered-cuts) '()))
         (egraph (and (pair? cuts)
                      ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                       'kontinuum/live-emmu-kv cuts #t)))
         (specs  (append (ics-org-layer-resolution-anchor-sections res)
                         (ics-org-layer-resolution-sibling-sections res)
                         (ics-org-layer-resolution-ephemeral-sections res)))
         (gql-wake
          (if (and egraph (pair? gql-seed-ids))
            (ics-resolve-gql-wake-property-ids
              egraph
              ((.@ OrgGqlJumpMaterializer. org-graph-hop-reachable)
               egraph gql-seed-ids gql-relations gql-max-hops))
            '()))
         (eff-wake (append wake-ids gql-wake)))
    (if progressive?
      (let ((prec (ics-project-progressive-org-sections
                    egraph specs wake-ids: eff-wake k-cap: k-cap progressive?: #t)))
        (values (map ics-org-element-spec->section-slice
                     (ics-progressive-projection-receipt-sections prec))
                egraph prec))
      (values (map ics-org-element-spec->section-slice specs) egraph #f))))

(def (epistemic-chat-emmu-kv-plan-org-turn
       (ekv : epistemic-chat-ics-emmu-kv)
       (org-doc-text : :string)
       tenant: (tenant (make-default-ics-tenant-scope))
       source-id: (source-id "session/org-live.org")
       has-gdn-override?: (has-gdn-ov 'auto)) => ics-emmu-kv-turn-plan
  (using (e ekv :- epistemic-chat-ics-emmu-kv)
    (let* ((sections (ics-parse-org-sections-lossless e.plugin-reg org-doc-text))
           (cut      ((.@ OrgGqlJumpMaterializer. parse-org-document) source-id 1 org-doc-text))
           (egraph   ((.@ OrgGqlJumpMaterializer. build-org-element-graph)
                      'kontinuum/live-emmu-kv (list cut) #t)))
      (%plan-org-sections ekv sections egraph #f tenant has-gdn-ov))))

;; Plan directly from a single- or multi-document POO / L1-JSON `OrgContextLayer.` DAG:
;; enforces `InferenceContextEmmuKvContractSchema.` + `InferenceContextEmmuKvChildContractSchema.`
;; + inherited inline `:org-contract` rules FAIL-CLOSED BEFORE any Metal 3 `EMUU-KV` slab blit,
;; composes ALL `ordered-cuts` for zero-copy cross-session ancestor slab inheritance, and
;; optionally applies Shannon-Entropy `L0..L3` progressive disclosure + ISO GQL wake-up.
;; Returns `(values turn-plan layer-resolution)`.
(def (epistemic-chat-emmu-kv-plan-org-layer
       (ekv : epistemic-chat-ics-emmu-kv)
       entry-spec
       (read-source-fn #f)
       tenant: (tenant (make-default-ics-tenant-scope))
       has-gdn-override?: (has-gdn-ov 'auto)
       progressive?: (progressive? #f)
       wake-ids: (wake-ids '())
       k-cap: (k-cap 8)
       gql-seed-ids: (gql-seed-ids '())
       gql-relations: (gql-relations '(AFTER DEPENDS_ON SUPPORTS))
       gql-max-hops: (gql-max-hops 1))
  (let ((res (ics-resolve-org-contract-layer-dag entry-spec read-source-fn)))
    (if (not (ics-org-layer-resolution-admitted? res))
      (values (make-ics-emmu-kv-turn-plan
                'org-contract-violation-rejected #f (ics-org-layer-resolution-reason res)
                "" #f '() '() '() 0 0 #f #f)
              res)
      (let-values (((sections egraph prog-rec)
                    (%compose-layer-sections-and-graph
                      res progressive? wake-ids k-cap gql-seed-ids gql-relations gql-max-hops)))
        (values (%plan-org-sections ekv sections egraph prog-rec tenant has-gdn-ov) res)))))
