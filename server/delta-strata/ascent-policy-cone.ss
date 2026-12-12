;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Embedded `:gerbil-ascent` Semi-Naive Datalog Policy Dirty-Cone,
;;; Cycle-Detection & Stratified Cross-Tenant Isolation Oracle
;;; (`server/delta-strata/ascent-policy-cone.ss`, ADR-0173, REQ-JPROTO-83).
;;;
;;; Pure Scheme (ZERO C/FFI imports): runs a compiled, lazily mutex-cached
;;; `:gerbil-ascent/program/api` stratified Datalog fixpoint over policy
;;; timeline DAGs and verifies 1:1 parity against `:std/algorithm/graph` CSR
;;; `compact-graph-dirty-cone` (failing closed on cycle, leak, or divergence).

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 make-completion-fifo-gate with-completion-fifo-gate)
        :gerbil-ascent/program/api
        :tao3k/kontinuum/server/http-plane/route-contract
        :tao3k/kontinuum/runtime/emmu-kv/features/dag-sealing/sealing)

(export ascent-compute-policy-dirty-cone
        ascent-verify-dirty-cone-parity)

(def (%make-policy-dirty-cone-program)
  (relational-program
    ;; Base EDB relations (integer-interned node & u32 domain IDs)
    (relation all_node (n) '())
    (relation seed_node (n) '())
    (relation dep_edge (parent child) '())
    (relation node_domain (n dom) '())
    (relation req_domain (dom) '())
    (relation domain_delegates (owner reader) '())

    ;; Derived IDB relations (semi-naive transitive closure + stratified negation)
    (relation reach (u v))
    (relation cycle_node (n))
    (relation dirty (n))
    (relation authorized_dom (dom))
    (relation tenant_leak (n dom))
    (relation clean (n))

    ;; 1. Transitive reachability & exact cycle detection
    (rule (reach ?u ?v)
      (dep_edge ?u ?v))
    (rule (reach ?u ?w)
      (reach ?u ?v)
      (dep_edge ?v ?w))
    (rule (cycle_node ?n)
      (reach ?n ?n))

    ;; 2. Transitive semi-naive dirty-cone propagation (parent -> dependent child)
    (rule (dirty ?n)
      (seed_node ?n))
    (rule (dirty ?c)
      (dirty ?p)
      (dep_edge ?p ?c))

    ;; 3. Transitive tenant authorization closure
    (rule (authorized_dom ?d)
      (req_domain ?d))
    (rule (authorized_dom ?owner)
      (domain_delegates ?owner ?reader)
      (authorized_dom ?reader))

    ;; 4. Stratified negation: cross-tenant dirty-cone leak & clean partition
    (rule (tenant_leak ?n ?d)
      (dirty ?n)
      (node_domain ?n ?d)
      (req_domain ?req)
      (not (authorized_dom ?d)))
    (rule (clean ?n)
      (all_node ?n)
      (not (dirty ?n)))

    (limits 4096 32768 131072)))

(def %policy-cone-mu (make-completion-fifo-gate 'kont-ascent-policy-cone))
(def %policy-cone-prog (make-atomic-box #f))

(def (%get-policy-dirty-cone-program)
  (or (atomic-box-ref %policy-cone-prog (memory-order acquire))
      (with-completion-fifo-gate %policy-cone-mu
        (or (atomic-box-ref %policy-cone-prog (memory-order acquire))
            (let ((prog (%make-policy-dirty-cone-program)))
              (atomic-box-set! %policy-cone-prog prog (memory-order release))
              prog)))))

(def (%valid-u32-dom? x) => :boolean
  (and (integer? x) (exact? x) (>= x 1) (<= x +rc-max-u32+)))

(def (%valid-node-list? xs) => :boolean
  (and (list? xs) (andmap string? xs)))

(def (%valid-edge-list? xs) => :boolean
  (and (list? xs)
       (andmap (lambda (e) (and (pair? e) (string? (car e)) (string? (cdr e)))) xs)))

(def (%valid-node-doms? xs) => :boolean
  (and (list? xs)
       (andmap (lambda (e) (and (pair? e) (string? (car e)) (%valid-u32-dom? (cdr e)))) xs)))

(def (%valid-delegations? xs) => :boolean
  (and (list? xs)
       (andmap (lambda (e) (and (pair? e) (%valid-u32-dom? (car e)) (%valid-u32-dom? (cdr e)))) xs)))

;; Run compiled `:gerbil-ascent` Semi-Naive Datalog over `(nodes, dep-edges, seeds, node-doms)`.
;;   - `dep-edges` is a list of `(parent-key . child-key)` invalidation edges.
;;   - `node-doms` is a list of `(node-key . u32-domain-tag)` pairs.
;;   - `domain-tag:` is `#f` (all tenants) or exact integer in `[1, 2^32-1]`.
;;   - `delegations:` is an optional list of `(owner-dom . reader-dom)` tenant delegations.
;; Fails closed:
;;   - `400` on malformed nodes/edges/seeds/domains/delegations,
;;   - `422` if `cycle_node` is non-empty (cyclic dependency DAG),
;;   - `403` if stratified `tenant_leak` is non-empty (cross-tenant dirty-cone escape).
(def (ascent-compute-policy-dirty-cone nodes dep-edges seeds node-doms
                                       domain-tag: (dtag #f)
                                       delegations: (dels '()))
  (cond
   ((not (%valid-node-list? nodes))
    (values #f 400 (hash ("error" "invalid-ascent-node-list"))))
   ((not (%valid-edge-list? dep-edges))
    (values #f 400 (hash ("error" "invalid-ascent-edge-list"))))
   ((not (%valid-node-list? seeds))
    (values #f 400 (hash ("error" "invalid-ascent-seed-list"))))
   ((not (%valid-node-doms? node-doms))
    (values #f 400 (hash ("error" "invalid-ascent-node-domains"))))
   ((and dtag (not (%valid-u32-dom? dtag)))
    (values #f 400 (hash ("error" "invalid-ascent-domain-tag"))))
   ((not (%valid-delegations? dels))
    (values #f 400 (hash ("error" "invalid-ascent-delegations"))))
   (else
    (let* ((key->id (make-hash-table))
           (id->key (make-hash-table))
           (next-id 1)
           (intern! (lambda (k)
                      (or (hash-get key->id k)
                          (let ((id next-id))
                            (set! next-id (fx+ id 1))
                            (hash-put! key->id k id)
                            (hash-put! id->key id k)
                            id))))
           (all-rows  (map (lambda (k) (list (intern! k))) nodes))
           (edge-rows (let lp ((es dep-edges) (acc '()))
                        (if (null? es)
                          (reverse acc)
                          (let* ((p (caar es))
                                 (c (cdar es))
                                 (pid (hash-get key->id p))
                                 (cid (hash-get key->id c)))
                            (if (and pid cid)
                              (lp (cdr es) (cons (list pid cid) acc))
                              (lp (cdr es) acc))))))
           (seed-rows (let lp ((ss seeds) (acc '()))
                        (if (null? ss)
                          (reverse acc)
                          (let ((sid (hash-get key->id (car ss))))
                            (if sid
                              (lp (cdr ss) (cons (list sid) acc))
                              (lp (cdr ss) acc))))))
           (ndom-rows (let lp ((ds node-doms) (acc '()))
                        (if (null? ds)
                          (reverse acc)
                          (let ((nid (hash-get key->id (caar ds))))
                            (if nid
                              (lp (cdr ds) (cons (list nid (cdar ds)) acc))
                              (lp (cdr ds) acc))))))
           (req-rows  (if dtag (list (list dtag)) '()))
           (del-rows  (map (lambda (e) (list (car e) (cdr e))) dels))
           (prog      (%get-policy-dirty-cone-program))
           (sess      (relational-open-program-session prog)))
      (relational-program-transaction!
        sess
        `((all_node         . ,all-rows)
          (seed_node        . ,seed-rows)
          (dep_edge         . ,edge-rows)
          (node_domain      . ,ndom-rows)
          (req_domain       . ,req-rows)
          (domain_delegates . ,del-rows)))
      (let* ((res    (relational-program-session-run sess))
             (cycs   (tl-sort-strings
                       (map (lambda (r) (hash-get id->key (car r)))
                            (relational-program-query res 'cycle_node))))
             (dirty  (tl-sort-strings
                       (map (lambda (r) (hash-get id->key (car r)))
                            (relational-program-query res 'dirty))))
             (clean  (tl-sort-strings
                       (map (lambda (r) (hash-get id->key (car r)))
                            (relational-program-query res 'clean))))
             (leaks  (tl-sort-strings
                       (map (lambda (r) (hash-get id->key (car r)))
                            (relational-program-query res 'tenant_leak))))
             (auths  (map car (relational-program-query res 'authorized_dom)))
             (acyc?  (null? cycs))
             (iso?   (null? leaks))
             (rep    (hash ("engine"            "gerbil-ascent-semi-naive")
                           ("total_nodes"       (length nodes))
                           ("seed_count"        (length seed-rows))
                           ("dirty_count"       (length dirty))
                           ("clean_count"       (length clean))
                           ("acyclic"           acyc?)
                           ("cycle_nodes"       cycs)
                           ("dirty_cone_nodes"  dirty)
                           ("clean_nodes"       clean)
                           ("tenant_isolated"   iso?)
                           ("tenant_leak_nodes" leaks)
                           ("authorized_doms"   auths)
                           ("domain_tag"        (or dtag "all")))))
        (cond
         ((not acyc?)
          (hash-put! rep "error" "ascent-cyclic-policy-dag")
          (values #f 422 rep))
         ((not iso?)
          (hash-put! rep "error" "ascent-cross-tenant-dirty-cone-leak")
          (values #f 403 rep))
         (else
          (values #t 200 rep))))))))

;; Dual-engine cross-check: runs live `:gerbil-ascent` Semi-Naive Datalog dirty-cone
;; and enforces exact 1:1 set equality with `:std/algorithm/graph` CSR `csr-dirty`.
;; Fails closed with `422` if any dual-engine divergence or cycle is observed, or `403`
;; if the Datalog fixpoint derives any `tenant_leak`.
(def (ascent-verify-dirty-cone-parity nodes dep-edges seeds node-doms dtag csr-dirty
                                      delegations: (dels '()))
  (let-values (((ok? code rep)
                (ascent-compute-policy-dirty-cone nodes dep-edges seeds node-doms
                                                  domain-tag: dtag
                                                  delegations: dels)))
    (if (not ok?)
      (values #f code rep)
      (let* ((asc-dirty (hash-get rep "dirty_cone_nodes"))
             (csr-norm  (if (list? csr-dirty) (tl-sort-strings csr-dirty) '()))
             (match?    (equal? asc-dirty csr-norm)))
        (hash-put! rep "csr_parity" match?)
        (if match?
          (values #t 200 rep)
          (begin
            (hash-put! rep "error" "ascent-csr-dirty-cone-divergence")
            (values #f 422 rep)))))))
