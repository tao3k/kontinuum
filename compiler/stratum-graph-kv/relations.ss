;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Gerbil-Ascent Relational Graph Engine for ADR-0007 2.0.
;;; Amplifies Agent-Core Graph/DAG KV optimization via semi-naive Datalog rules:
;;;   1. Recursive ancestor reachability & cycle detection (`cycle_node`)
;;;   2. Certified transitive invalidation (`LeanPoo` `CertifiedInvalidation`)
;;;   3. Stratified-negation Tier-2 PIC causal-independence gate (`pic_eligible`)
;;;   4. Per-view dead `overrideBy` detection (`dead_override_in_view`)
;;;   5. Multi-branch selective impact (`affected_view` vs `unaffected_view`)
;;;   6. Cross-session global content-addressed Spine sharing (`shared_spine_pair`)
;;; Strictly ZERO `Any` / `:t` types.
(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :gerbil-ascent/program/api
        "types.ss")
(export c4-ascent-analyze-graph)

(def (rel-id->str x)
  => :string
  (cond
   ((string? x) x)
   ((symbol? x) (symbol->string x))
   ((number? x) (number->string x))
   (else "")))

(def (rel-stable-sort xs less?)
  (def (merge a b)
    (cond
     ((null? a) b)
     ((null? b) a)
     ((less? (car b) (car a)) (cons (car b) (merge a (cdr b))))
     (else (cons (car a) (merge (cdr a) b)))))
  (let ((n (length xs)))
    (if (fx<= n 1)
      xs
      (let* ((half (fxquotient n 2))
             (left (let lp ((k half) (cur xs) (acc '()))
                     (if (fx<= k 0) (reverse acc) (lp (fx- k 1) (cdr cur) (cons (car cur) acc)))))
             (right (list-tail xs half)))
        (merge (rel-stable-sort left less?) (rel-stable-sort right less?))))))

(def (make-c4-relational-program)
  (relational-program
   ;; Base EDB facts populated from `c4-ctx-graph`, active views & concurrent sessions:
   (relation node_meta (nid stratum is_suffix) '())
   (relation parent_edge (child parent) '())
   (relation dep_edge (node dep) '())
   (relation supersedes_edge (newer older) '())
   (relation mutated_node (nid) '())
   (relation view_member (vid nid) '())
   (relation session_spine (sid spine_hash) '())

   ;; Derived IDB graph relations:
   (relation ancestor (child anc))
   (relation causal_reach (src dst))
   (relation supersedes_trans (newer older))
   (relation cycle_node (nid))
   (relation invalidated (nid))
   (relation coupled (nid))
   (relation pic_eligible (nid))
   (relation dead_override (nid))
   (relation affected_view (vid))
   (relation unaffected_view (vid))
   (relation shared_spine_pair (s1 s2 spine_hash))

   ;; 1. Transitive causal reachability & cycle detection across parent/dep/supersedes edges
   (rule (ancestor ?c ?p)
     (parent_edge ?c ?p))
   (rule (ancestor ?c ?a)
     (parent_edge ?c ?m)
     (ancestor ?m ?a))
   (rule (causal_reach ?a ?b) (parent_edge ?a ?b))
   (rule (causal_reach ?a ?b) (dep_edge ?a ?b))
   (rule (causal_reach ?a ?b) (supersedes_edge ?a ?b))
   (rule (causal_reach ?a ?c)
     (causal_reach ?a ?b)
     (causal_reach ?b ?c))
   (rule (cycle_node ?n)
     (causal_reach ?n ?n))

   ;; 2. Certified transitive invalidation (`LeanPoo` `CertifiedInvalidation` in Datalog)
   (rule (invalidated ?n)
     (mutated_node ?n))
   (rule (invalidated ?n)
     (dep_edge ?n ?d)
     (invalidated ?d))
   (rule (invalidated ?n)
     (supersedes_edge ?n ?old)
     (invalidated ?old))

   ;; 3. Static Tier-2 PIC causal-independence gate via stratified negation
   (rule (coupled ?n) (dep_edge ?n ?d))
   (rule (coupled ?n) (dep_edge ?other ?n))
   (rule (coupled ?n) (supersedes_edge ?n ?old))
   (rule (coupled ?n) (supersedes_edge ?newer ?n))
   (rule (pic_eligible ?n)
     (node_meta ?n ?s 0)
     (where (< 2 ?s))
     (not (coupled ?n)))

   ;; 4. Transitive dead superseded nodes present inside active views
   (rule (supersedes_trans ?newer ?older)
     (supersedes_edge ?newer ?older))
   (rule (supersedes_trans ?newer ?older)
     (supersedes_edge ?newer ?mid)
     (supersedes_trans ?mid ?older))
   (rule (dead_override ?old)
     (view_member ?v ?newer)
     (view_member ?v ?old)
     (supersedes_trans ?newer ?old))

   ;; 5. Multi-branch selective rollback impact vs unaffected sibling branches
   (rule (affected_view ?v)
     (view_member ?v ?n)
     (invalidated ?n))
   (rule (unaffected_view ?v)
     (view_member ?v ?n)
     (not (affected_view ?v)))

   ;; 6. Cross-session global content-addressed Spine COW sharing discovery
   (rule (shared_spine_pair ?s1 ?s2 ?sh)
     (session_spine ?s1 ?sh)
     (session_spine ?s2 ?sh)
     (where (< ?s1 ?s2)))

   (limits 2048 16384 65536)))

(def %c4-rel-prog-gate (make-completion-fifo-gate 'c4-rel-datalog-prog))
(def %c4-rel-prog-box (make-atomic-box #f))

(def (%open-cached-c4-relational-session)
  (with-completion-fifo-gate %c4-rel-prog-gate
    (let ((prog (or (atomic-box-ref %c4-rel-prog-box (memory-order acquire))
                    (let ((p (make-c4-relational-program)))
                      (atomic-box-set! %c4-rel-prog-box p (memory-order release))
                      p))))
      (relational-open-program-session prog))))

(def (c4-ascent-analyze-graph (g : c4-ctx-graph)
                              (mutated-ids : :list)
                              (view-bindings : :list)
                              (session-spines : :list))
  => c4-relational-report
  (using (gr g :- c4-ctx-graph)
    (let* ((id->num (make-hash-table))
           (num->id (make-hash-table))
           (next-num 1)
           (intern-id!
            (lambda (id)
              (or (hash-get id->num id)
                  (let ((n next-num))
                    (set! next-num (fx+ n 1))
                    (hash-put! id->num id n)
                    (hash-put! num->id n id)
                    n))))
           (vid->num (make-hash-table))
           (num->vid (make-hash-table))
           (next-vid 1)
           (intern-vid!
            (lambda (vid)
              (or (hash-get vid->num vid)
                  (let ((n next-vid))
                    (set! next-vid (fx+ n 1))
                    (hash-put! vid->num vid n)
                    (hash-put! num->vid n vid)
                    n))))
           (sid->num (make-hash-table))
           (num->sid (make-hash-table))
           (next-sid 1)
           (intern-sid!
            (lambda (sid)
              (or (hash-get sid->num sid)
                  (let ((n next-sid))
                    (set! next-sid (fx+ n 1))
                    (hash-put! sid->num sid n)
                    (hash-put! num->sid n sid)
                    n))))
           (meta-rows '())
           (parent-rows '())
           (dep-rows '())
           (sup-rows '())
           (mut-rows '())
           (view-rows '())
           (spine-rows '()))
      ;; Populate EDB rows from `c4-ctx-graph`
      (hash-for-each
        (lambda (nid nd)
          (using (n nd :- c4-ctx-node)
            (let ((ni (intern-id! nid)))
              (set! meta-rows (cons (list ni n.stratum (if n.suffix? 1 0)) meta-rows))
              (for-each (lambda (p) (set! parent-rows (cons (list ni (intern-id! p)) parent-rows))) n.parents)
              (for-each (lambda (d) (set! dep-rows (cons (list ni (intern-id! d)) dep-rows))) n.deps)
              (when n.supersedes
                (set! sup-rows (cons (list ni (intern-id! n.supersedes)) sup-rows))))))
        gr.nodes)
      (for-each (lambda (mid) (set! mut-rows (cons (list (intern-id! mid)) mut-rows))) mutated-ids)
      (for-each
        (lambda (vb)
          (let ((vi (intern-vid! (car vb))))
            (for-each (lambda (nid) (set! view-rows (cons (list vi (intern-id! nid)) view-rows))) (cdr vb))))
        view-bindings)
      (for-each
        (lambda (sp)
          (set! spine-rows (cons (list (intern-sid! (car sp)) (cdr sp)) spine-rows)))
        session-spines)

      (let* ((sess (%open-cached-c4-relational-session)))
        (relational-program-transaction!
          sess
          `((node_meta . ,meta-rows)
            (parent_edge . ,parent-rows)
            (dep_edge . ,dep-rows)
            (supersedes_edge . ,sup-rows)
            (mutated_node . ,mut-rows)
            (view_member . ,view-rows)
            (session_spine . ,spine-rows)))
        (let* ((res (relational-program-session-run sess))
               (decode-ids
                (lambda (rel-name tbl)
                  (let ((out '()))
                    (for-each
                      (lambda (row)
                        (let ((sym (hash-get tbl (car row))))
                          (when sym (set! out (cons sym out)))))
                      (relational-program-query res rel-name))
                    (rel-stable-sort out (lambda (a b) (string<? (rel-id->str a) (rel-id->str b)))))))
               (cycles (decode-ids 'cycle_node num->id))
               (invs   (decode-ids 'invalidated num->id))
               (pics   (decode-ids 'pic_eligible num->id))
               (deads  (decode-ids 'dead_override num->id))
               (aff-vs (decode-ids 'affected_view num->vid))
               (ok-vs  (decode-ids 'unaffected_view num->vid))
               (shared
                (let ((acc '()))
                  (for-each
                    (lambda (row)
                      (let ((a (hash-get num->sid (car row)))
                            (b (hash-get num->sid (cadr row)))
                            (sh (caddr row)))
                        (when (and a b)
                          (set! acc (cons (list a b sh) acc)))))
                    (relational-program-query res 'shared_spine_pair))
                  (rel-stable-sort acc (lambda (x y) (string<? (rel-id->str (car x)) (rel-id->str (car y))))))))
          (c4-relational-report cycles invs pics deads aff-vs ok-vs shared))))))
