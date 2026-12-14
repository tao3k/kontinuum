;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.InferenceContext.Features.OrgGqlJumpMaterializer
;;; Module:    `runtime/inference-context/features/org-gql-jump-materializer/materializer.ss`
;;;
;;; Dedicated Scale-Free Inference Algorithm `OrgGqlJumpMaterializer.` (RFC-0006, F6, F9-F12):
;;;   - Reuses native AI Agentic Lab / `:gerbil-parser` ISO GQL parsed query
;;;     descriptors (ZERO ISO GQL parser reinvention — Rule 4d).
;;;   - F6: Two-Stage Thermodynamic Anti-Dilution Top-M Router & strict track honesty.
;;;   - F9: Dual-Channel Graph Jump (`ISO GQL + ASCENT` ∪ Pyramidal Centroid-Ball
;;;     semantic wake-up) + `C4`-rank-certified `RESONATED_WITH` edge writeback (`SCC=0`).
;;;   - F11: Zero-LLM Maxwell's Demon Observer Tax gate (`extra-llm-calls == 0`).
;;;   - F12: Entropy-Gated Hot-Turn `R1`/AST Trigger Proposal Endorser (`Proposer != Endorser`).
;;;   - ICS-4: Strict deadband hysteresis Context <-> Decode resonance controller.
;;;   - Hardware-Adaptive Scale-Free Budgets (LowSpecWorkstation vs HighSpecCluster).

(import (only-in :clan/poo/object .@ .def)
        (only-in :tao3k/kontinuum/compiler/stratum-graph-kv/core c4-stable-sort)
        "../../types.ss"
        "../../objects.ss"
        "../structural-kv-hit-lattice/lattice.ss")

(export
  thermodynamic-routing-drop-admissible?
  thermodynamic-select-top-m
  org-gql-symbolic-hop-reachable
  org-gql-execute-dual-channel-jump
  org-indexing-satisfies-maxwell?
  org-gql-endorse-hot-trigger-proposal
  org-ics-resonance-step
  LowSpecWorkstationBudget.
  HighSpecClusterBudget.
  OrgGqlJumpMaterializer.)

(declare (block) (standard-bindings) (extended-bindings))

;; F6 (Theorem ICS-9b): Strict track rejects non-quarter-ULP background drops fail-closed.
(def (thermodynamic-routing-drop-admissible? (track : :symbol)
                                             (dropped-mass : :real)
                                             (quarter-ulp-floor : :real))
  => :boolean
  (cond
    ((eq? track 'flat-strict-zero-ulp) (<= dropped-mass quarter-ulp-floor))
    ((eq? track 'star-causal-routed-top-m) #t)
    (else #f)))

;; F6 (Theorem ICS-9a): Deterministic Top-M selection bounding Stage-2 denominator noise
;; strictly by `(M - 1) * Z_bg`, 100% independent of total OrgContext cardinality `N`!
(def (thermodynamic-select-top-m (scored-pairs : :list) (top-m-cap : :fixnum))
  => :list
  (let ((sorted (c4-stable-sort
                  scored-pairs
                  (lambda (a b)
                    (or (> (cdr a) (cdr b))
                        (and (= (cdr a) (cdr b))
                             (string<? (car a) (car b))))))))
    (let lp ((rest sorted) (k top-m-cap :- :fixnum) (acc '() :- :list))
      => :list
      (if (or (null? rest) (fx<= k 0))
        (reverse acc)
        (lp (cdr rest) (fx- k 1) (cons (car rest) acc))))))

;; Deterministic multi-hop symbolic ISO GQL + ASCENT traversal obeying bi-temporal epoch fence.
(def (org-gql-symbolic-hop-reachable (snap : org-context-snapshot)
                                     (seed-ids : :list)
                                     (rel-filter : :symbol)
                                     (max-hops : :fixnum))
  => :list
  (using (s snap :- org-context-snapshot)
    (let ((dedup-add (lambda (id acc) (if (member id acc) acc (cons id acc)))))
      (let lp ((hop 0 :- :fixnum)
               (frontier seed-ids :- :list)
               (visited seed-ids :- :list))
        => :list
        (if (or (fx>= hop max-hops) (null? frontier))
          (c4-stable-sort visited string<?)
          (let ((next-frontier
                 (let lp-e ((es s.edges) (nf '() :- :list))
                   => :list
                   (if (null? es)
                     nf
                     (let ((e (car es)))
                       (using (eg e :- org-gql-edge)
                         (if (and (fx>= eg.fact-epoch s.min-valid-epoch)
                                  (or (eq? rel-filter '*) (eq? eg.rel-kind rel-filter))
                                  (member eg.src frontier)
                                  (not (member eg.dst visited)))
                           (lp-e (cdr es) (dedup-add eg.dst nf))
                           (lp-e (cdr es) nf))))))))
            (let ((next-visited
                   (let lp-v ((xs next-frontier) (acc visited :- :list))
                     => :list
                     (if (null? xs) acc (lp-v (cdr xs) (dedup-add (car xs) acc))))))
              (lp (fx+ hop 1) next-frontier next-visited))))))))

;; F9 (Theorems ICS-12a, ICS-13a/13b): Scale-Free Dual-Channel Graph Jump + Certified Feedback.
(def (org-gql-execute-dual-channel-jump (snap : org-context-snapshot)
                                        (query : gql-jump-query)
                                        (budget : hardware-context-budget))
  => gql-jump-plan
  (using ((s snap :- org-context-snapshot)
          (q query :- gql-jump-query)
          (b budget :- hardware-context-budget))
    (let* ((sym-ids (org-gql-symbolic-hop-reachable snap q.seed-ids q.rel-filter q.max-hops))
           (sem-scored
            (if (null? q.semantic-query)
              '()
              (let lp ((as s.atoms) (acc '() :- :list))
                => :list
                (if (null? as)
                  acc
                  (let* ((aid (caar as))
                         (at (cdar as)))
                    (using (a at :- org-context-atom)
                      (if (and (null? a.envelope-min) (null? a.envelope-centroid))
                        (lp (cdr as) acc)
                        (let* ((env (pyramidal-envelope a.envelope-min a.envelope-max
                                                        a.envelope-centroid a.envelope-radius
                                                        a.envelope-radial-max))
                               (ub (pyramidal-envelope-upper-bound env q.semantic-query q.fast-q-norm)))
                          (if (>= ub q.wake-threshold)
                            (lp (cdr as) (cons (cons aid ub) acc))
                            (lp (cdr as) acc))))))))))
           (wake-ids
            (let lp ((xs sem-scored) (acc '() :- :list))
              => :list
              (if (null? xs)
                (c4-stable-sort acc string<?)
                (let ((aid (caar xs)))
                  (if (member aid sym-ids)
                    (lp (cdr xs) acc)
                    (lp (cdr xs) (cons aid acc)))))))
           (union-scored
            (let ((sym-scored (map (lambda (id) (cons id 1000000.0)) sym-ids)))
              (append sym-scored
                      (filter (lambda (p) (not (member (car p) sym-ids))) sem-scored))))
           (mounted (map car (thermodynamic-select-top-m union-scored b.top-m-cap)))
           (anchor-seed (if (pair? q.seed-ids) (car q.seed-ids) #f)))
      (let lp-wb ((ws wake-ids) (cur-snap snap :- org-context-snapshot) (wb '() :- :list))
        => gql-jump-plan
        (if (or (null? ws) (not anchor-seed))
          (gql-jump-plan sym-ids wake-ids mounted (reverse wb) cur-snap)
          (let ((dst (car ws)))
            (let-values (((ok? why next-snap)
                          (org-context-add-certified-edge
                            cur-snap anchor-seed dst 'RESONATED_WITH
                            (org-context-snapshot-epoch cur-snap) 'resonated-writeback)))
              (if (and ok? (eq? why 'edge-admitted))
                (lp-wb (cdr ws) next-snap (cons (cons anchor-seed dst) wb))
                (lp-wb (cdr ws) cur-snap wb)))))))))

;; F11 (Theorem ICS-15a): Zero-LLM Maxwell's Demon Observer Tax Gate.
(def (org-indexing-satisfies-maxwell? (extra-llm-calls : :fixnum)
                                      (l0-cst-cost : :fixnum)
                                      (l1-piggyback-cost : :fixnum)
                                      (l2-dirty-cone-cost : :fixnum)
                                      (saved-work : :fixnum))
  => :boolean
  (and (fx= extra-llm-calls 0)
       (fx< (fx+ l0-cst-cost (fx+ l1-piggyback-cost l2-dirty-cone-cost))
            saved-work)))

;; F12 (Theorems ICS-16a/16b): Entropy-Gated Hot-Turn R1/AST Trigger Endorser (`Proposer != Endorser`).
(def (org-gql-endorse-hot-trigger-proposal (snap : org-context-snapshot)
                                           (proposal : hot-r1-trigger-proposal))
  (using (p proposal :- hot-r1-trigger-proposal)
    (cond
      ((not p.high-surprisal?)
       (values #f 'entropy-gate-skipped snap))
      ((fx> p.repair-choices 1)
       (values #f 'ambiguous-ast-repair-rejected snap))
      ((not p.ascent-consistent?)
       (values #f 'ascent-consistency-rejected snap))
      ((not p.side-channel-isolated?)
       (values #f 'primary-stream-contamination-rejected snap))
      ((not (fx< p.semantic-backbone-cost p.estimated-saved-work))
       (values #f 'maxwell-observer-bound-exceeded snap))
      (else
       (org-context-add-certified-edge
         snap p.src-id p.dst-id p.rel-kind
         (org-context-snapshot-epoch snap) 'hot-r1-endorsed)))))

;; ICS-4: Strict deadband hysteresis (`promote-threshold > fold-threshold`).
(def (org-ics-resonance-step (current-tier : :fixnum)
                             (heat : :real)
                             (fold-threshold : :real)
                             (promote-threshold : :real))
  => :fixnum
  (when (<= promote-threshold fold-threshold)
    (error "ICS hysteresis violated: promote-threshold must strictly exceed fold-threshold"
           promote-threshold fold-threshold))
  (cond
    ((and (>= heat promote-threshold) (fx> current-tier 1)) (fx- current-tier 1))
    ((and (<= heat fold-threshold) (fx< current-tier 3)) (fx+ current-tier 1))
    (else current-tier)))

;; Scale-Free Hardware-Adaptive Budget Presets (same algorithm runs on 16GB laptop & 8xGPU cluster!).
(.def LowSpecWorkstationBudget.
  budget: (hardware-context-budget 'low-spec-workstation 1024 8 512))

(.def HighSpecClusterBudget.
  budget: (hardware-context-budget 'high-spec-cluster 1024 64 8192))

(.def OrgGqlJumpMaterializer.
  reuses-native-iso-gql-parser?: #t
  symbolic-hop-reachable: org-gql-symbolic-hop-reachable
  execute-dual-channel-jump: org-gql-execute-dual-channel-jump
  endorse-hot-trigger-proposal: org-gql-endorse-hot-trigger-proposal
  routing-drop-admissible?: thermodynamic-routing-drop-admissible?
  select-top-m: thermodynamic-select-top-m
  indexing-satisfies-maxwell?: org-indexing-satisfies-maxwell?
  resonance-step: org-ics-resonance-step
  low-spec-budget: LowSpecWorkstationBudget.
  high-spec-budget: HighSpecClusterBudget.)
