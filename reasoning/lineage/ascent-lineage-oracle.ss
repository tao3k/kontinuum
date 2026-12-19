;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Embedded `:gerbil-ascent` Stratified Semi-Naive Datalog
;;; Federated Lineage-DAG & Ensemble Governance Cross-Oracle
;;; (`runtime/evolution/ascent-lineage-oracle.ss`, ADR-0177, REQ-JPROTO-91..93).
;;;
;;; ZERO `server/` imports (`rt_srv == 0`) and ZERO C/FFI imports (`C == 0`).
;;; Compiles and mutex-caches two strictly stratified `:gerbil-ascent` Datalog
;;; fixpoint kernels:
;;;   1. Lineage DAG & Rollback Eligibility Kernel (`ascent-verify-lineage-dag`):
;;;      - Computes transitive ancestor reachability (`anc_reach`), exact cycle
;;;        membership (`gen_cycle`), and root-0 connectivity (`root_connected`).
;;;      - Flags duplicate generations (`gen_dup`), negative generations
;;;        (`gen_negative`), unresolved parent references (`gen_parent_unresolved`),
;;;        forward temporal parent inversions (`gen_forward_parent`), and
;;;        detached lineage islands (`disconnected_gen`) via stratified negation.
;;;      - Proves `active_generation` presence & invariant health (`active_missing`,
;;;        `active_invalid`) and exact `rollback_eligible` / `rollback_rejected`
;;;        verdicts for SRFI-226 zero-byte rollback gates.
;;;   2. Ensemble Overlay Sovereignty, 1-Hop Bridge Isolation & Anti-Smuggling
;;;      Quarantine Kernel (`ascent-verify-ensemble-governance`):
;;;      - Enforces Stage 0a sovereign de-federation (`sovereign_blocked`) and
;;;        Stage 0b strict 1-hop non-transitive bridge isolation (`partition_blocked`,
;;;        `multi_hop_denied` via transitive `indirect_reach`).
;;;      - Enforces Stage -1 Byzantine quarantine across BOTH outer transport
;;;        `source_peer_id` (`outer_quarantine_blocked`) AND every inner bundle /
;;;        envelope `source_peer_id` (`inner_quarantine_blocked`), neutralizing
;;;        quarantined-peer identity-spoofing smuggling before JSON/digest/oracle work.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        (only-in :clan/poo/object .ref .slot?)
        :gerbil-ascent/program/api)

(export ascent-verify-lineage-dag
        ascent-verify-ensemble-governance)

;; ============================================================================
;; 1. Compiled Stratified Datalog Kernel: Lineage DAG & Rollback Eligibility
;; ============================================================================
(def (%make-lineage-dag-program)
  (relational-program
    ;; Base EDB relations (integer generation indices)
    (relation gen_node (g) '())
    (relation gen_root (g) '())
    (relation gen_parent_edge (child parent) '())
    (relation gen_parent_unresolved (g) '())
    (relation gen_forward_parent (g) '())
    (relation gen_dup (g) '())
    (relation gen_negative (g) '())
    (relation gen_invariant_ok (g) '())
    (relation active_req (g) '())
    (relation rollback_req (g) '())

    ;; Derived IDB relations (semi-naive fixpoint + stratified negation)
    (relation anc_reach (c a))
    (relation gen_cycle (g))
    (relation root_connected (g))
    (relation disconnected_gen (g))
    (relation bad_gen (g))
    (relation active_missing (g))
    (relation active_invalid (g))
    (relation rollback_eligible (g))
    (relation rollback_rejected (g))

    ;; Stratum 0: transitive ancestor closure, cycle detection, root connectivity
    (rule (anc_reach ?c ?a)
      (gen_parent_edge ?c ?a))
    (rule (anc_reach ?c ?a)
      (anc_reach ?c ?m)
      (gen_parent_edge ?m ?a))
    (rule (gen_cycle ?g)
      (anc_reach ?g ?g))
    (rule (root_connected ?g)
      (gen_root ?g))
    (rule (root_connected ?g)
      (anc_reach ?g ?r)
      (gen_root ?r))

    ;; Stratum 1: detached island detection, missing active gen, aggregate bad_gen
    (rule (disconnected_gen ?g)
      (gen_node ?g)
      (not (root_connected ?g)))
    (rule (active_missing ?g)
      (active_req ?g)
      (not (gen_node ?g)))
    (rule (bad_gen ?g)
      (gen_cycle ?g))
    (rule (bad_gen ?g)
      (gen_parent_unresolved ?g))
    (rule (bad_gen ?g)
      (gen_forward_parent ?g))
    (rule (bad_gen ?g)
      (gen_dup ?g))
    (rule (bad_gen ?g)
      (gen_negative ?g))
    (rule (bad_gen ?g)
      (disconnected_gen ?g))

    ;; Stratum 2: active-generation health & exact rollback eligibility
    (rule (active_invalid ?g)
      (active_req ?g)
      (bad_gen ?g))
    (rule (active_invalid ?g)
      (active_req ?g)
      (not (gen_invariant_ok ?g)))
    (rule (rollback_eligible ?g)
      (gen_node ?g)
      (gen_invariant_ok ?g)
      (root_connected ?g)
      (not (bad_gen ?g)))

    ;; Stratum 3: fail-closed rollback target rejection
    (rule (rollback_rejected ?g)
      (rollback_req ?g)
      (not (rollback_eligible ?g)))

    (limits 4096 32768 131072)))

;; ============================================================================
;; 2. Compiled Stratified Datalog Kernel: Ensemble Sovereignty & Quarantine
;; ============================================================================
(def (%make-ensemble-governance-program)
  (relational-program
    ;; Base EDB relations (integer-interned peer/cluster IDs + unit flag token)
    (relation flag_token (f) '())
    (relation local_cluster (c) '())
    (relation is_sovereign (f) '())
    (relation allow_defed_import (f) '())
    (relation direct_bridge (from_c to_c) '())
    (relation remote_bridge (from_c to_c) '())
    (relation quarantined_peer (p) '())
    (relation quarantine_enforced (f) '())
    (relation inbound_transfer (src_peer src_cluster) '())
    (relation inbound_env_peer (env_peer) '())

    ;; Derived IDB relations (strictly stratified, range-restricted)
    (relation sovereign_blocked (p))
    (relation same_cluster_ok (c))
    (relation direct_bridge_ok (c))
    (relation cluster_authorized (c))
    (relation partition_blocked (c))
    (relation indirect_reach (a b))
    (relation multi_hop_denied (c))
    (relation outer_quarantine_blocked (p))
    (relation inner_quarantine_blocked (ep))
    (relation any_quarantine_blocked (f))
    (relation admitted_transfer (p c))

    ;; Stratum 0: Stage 0a sovereignty, Stage 0b direct 1-hop authorization,
    ;;            multi-hop topology reachability, Stage -1 outer & inner quarantine
    (rule (sovereign_blocked ?p)
      (inbound_transfer ?p ?c)
      (is_sovereign ?f)
      (not (allow_defed_import ?f)))
    (rule (same_cluster_ok ?c)
      (local_cluster ?c))
    (rule (direct_bridge_ok ?c)
      (local_cluster ?l)
      (direct_bridge ?l ?c)
      (flag_token ?f)
      (not (is_sovereign ?f)))
    (rule (cluster_authorized ?c)
      (same_cluster_ok ?c))
    (rule (cluster_authorized ?c)
      (direct_bridge_ok ?c))
    (rule (indirect_reach ?a ?b)
      (direct_bridge ?a ?b))
    (rule (indirect_reach ?a ?b)
      (remote_bridge ?a ?b))
    (rule (indirect_reach ?a ?c)
      (indirect_reach ?a ?b)
      (direct_bridge ?b ?c))
    (rule (indirect_reach ?a ?c)
      (indirect_reach ?a ?b)
      (remote_bridge ?b ?c))
    (rule (outer_quarantine_blocked ?p)
      (inbound_transfer ?p ?c)
      (quarantined_peer ?p)
      (quarantine_enforced ?f))
    (rule (inner_quarantine_blocked ?ep)
      (inbound_env_peer ?ep)
      (quarantined_peer ?ep)
      (quarantine_enforced ?f))

    ;; Stratum 1: partition isolation & aggregate outer/inner quarantine flag
    (rule (partition_blocked ?c)
      (inbound_transfer ?p ?c)
      (not (cluster_authorized ?c)))
    (rule (any_quarantine_blocked ?f)
      (flag_token ?f)
      (outer_quarantine_blocked ?p))
    (rule (any_quarantine_blocked ?f)
      (flag_token ?f)
      (inner_quarantine_blocked ?ep))

    ;; Stratum 2: multi-hop non-transitivity witness & final transfer admission
    (rule (multi_hop_denied ?c)
      (local_cluster ?l)
      (indirect_reach ?l ?c)
      (partition_blocked ?c))
    (rule (admitted_transfer ?p ?c)
      (inbound_transfer ?p ?c)
      (flag_token ?f)
      (not (sovereign_blocked ?p))
      (not (partition_blocked ?c))
      (not (any_quarantine_blocked ?f)))

    (limits 4096 32768 131072)))

;; ============================================================================
;; Completion-Gate-Guarded Lazy Program Compilation Caches
;; ============================================================================
(def %lin-dag-mu (make-completion-fifo-gate 'kont-ascent-lineage-dag))
(def %lin-dag-prog-box (make-atomic-box #f))
(def %ens-gov-mu (make-completion-fifo-gate 'kont-ascent-ensemble-gov))
(def %ens-gov-prog-box (make-atomic-box #f))

(def (%get-lineage-dag-program)
  (or (atomic-box-ref %lin-dag-prog-box (memory-order acquire))
      (with-completion-fifo-gate %lin-dag-mu
        (or (atomic-box-ref %lin-dag-prog-box (memory-order acquire))
            (let ((p (%make-lineage-dag-program)))
              (atomic-box-set! %lin-dag-prog-box p (memory-order release))
              p)))))

(def (%get-ensemble-governance-program)
  (or (atomic-box-ref %ens-gov-prog-box (memory-order acquire))
      (with-completion-fifo-gate %ens-gov-mu
        (or (atomic-box-ref %ens-gov-prog-box (memory-order acquire))
            (let ((p (%make-ensemble-governance-program)))
              (atomic-box-set! %ens-gov-prog-box p (memory-order release))
              p)))))

;; ============================================================================
;; Helpers: Polymorphic Entry Extraction & Deterministic Interning
;; ============================================================================
(def (%entry-get entry sym-key str-key)
  (cond
   ((hash-table? entry)
    (if (hash-key? entry str-key)
      (hash-get entry str-key)
      (hash-get entry sym-key)))
   ((and (pair? entry) (pair? (car entry)))
    (let ((p (or (assq sym-key entry) (assoc str-key entry))))
      (and p (cdr p))))
   ((and (not (null? entry)) (not (string? entry)) (not (number? entry))
         (not (boolean? entry)) (.slot? entry sym-key))
    (.ref entry sym-key))
   (else #f)))

(def (%sort-ints xs)
  (let ((v (list->vector xs)))
    (let ((n (vector-length v)))
      (let outer ((i 1))
        (when (< i n)
          (let ((key (vector-ref v i)))
            (let inner ((j (- i 1)))
              (if (and (>= j 0) (> (vector-ref v j) key))
                (begin
                  (vector-set! v (+ j 1) (vector-ref v j))
                  (inner (- j 1)))
                (vector-set! v (+ j 1) key))))
          (outer (+ i 1)))))
    (vector->list v)))

(def (%rel-first-col res rel-sym)
  (let ((rows (relational-program-query res rel-sym)))
    (if (list? rows) (%sort-ints (map car rows)) '())))

(def (%dedup-strings xs)
  (let ((seen (make-hash-table)))
    (let lp ((rest xs) (acc '()))
      (if (null? rest)
        (reverse acc)
        (let ((s (car rest)))
          (if (or (not (string? s)) (= (string-length s) 0) (hash-key? seen s))
            (lp (cdr rest) acc)
            (begin
              (hash-put! seen s #t)
              (lp (cdr rest) (cons s acc)))))))))

(def (%make-interner)
  (let ((s->i (make-hash-table))
        (i->s (make-hash-table))
        (next 1))
    (values
      (lambda (s)
        (let ((cur (hash-get s->i s)))
          (if cur
            cur
            (let ((id next))
              (set! next (+ next 1))
              (hash-put! s->i s id)
              (hash-put! i->s id s)
              id))))
      (lambda (id)
        (or (hash-get i->s id) "")))))

;; ============================================================================
;; Public API 1: `ascent-verify-lineage-dag`
;; ============================================================================
(def (ascent-verify-lineage-dag entries active-gen
                                rollback-target: (rb-target #f))
  (cond
   ((or (not (list? entries)) (null? entries))
    `((valid? . #f)
      (engine . "gerbil-ascent-stratified-datalog")
      (reason . "empty-lineage-entries")
      (cycles . ()) (unresolved . ()) (forward-parents . ())
      (duplicates . ()) (negatives . ()) (disconnected . ())
      (active-missing . ,(if (integer? active-gen) (list active-gen) '()))
      (active-invalid . ()) (rollback-eligible . ())
      (rollback-rejected . ,(if (integer? rb-target) (list rb-target) '()))))
   ((or (not (integer? active-gen)) (not (exact? active-gen)))
    `((valid? . #f)
      (engine . "gerbil-ascent-stratified-datalog")
      (reason . "invalid-active-generation-type")
      (cycles . ()) (unresolved . ()) (forward-parents . ())
      (duplicates . ()) (negatives . ()) (disconnected . ())
      (active-missing . ()) (active-invalid . ())
      (rollback-eligible . ()) (rollback-rejected . ())))
   (else
    ;; Parse entries & index policy_name -> list of generation indices
    (let ((parsed '())
          (gen-seen (make-hash-table))
          (name->gens (make-hash-table))
          (bad-shape? #f))
      (for-each
        (lambda (e)
          (let ((g   (%entry-get e 'generation "generation"))
                (pn  (%entry-get e 'policy_name "policy_name"))
                (ppn (%entry-get e 'parent_policy_name "parent_policy_name"))
                (par (%entry-get e 'parity_pct "parity_pct"))
                (dr  (%entry-get e 'drift_ppm "drift_ppm")))
            (if (and (integer? g) (exact? g)
                     (string? pn) (> (string-length pn) 0)
                     (string? ppn) (> (string-length ppn) 0)
                     (integer? par) (exact? par)
                     (integer? dr) (exact? dr))
              (begin
                (set! parsed (cons (list g pn ppn par dr) parsed))
                (hash-put! name->gens pn (cons g (or (hash-get name->gens pn) '()))))
              (set! bad-shape? #t))))
        entries)
      (if bad-shape?
        `((valid? . #f)
          (engine . "gerbil-ascent-stratified-datalog")
          (reason . "malformed-lineage-entry")
          (cycles . ()) (unresolved . ()) (forward-parents . ())
          (duplicates . ()) (negatives . ()) (disconnected . ())
          (active-missing . ()) (active-invalid . ())
          (rollback-eligible . ()) (rollback-rejected . ()))
        (let ((e-nodes '())
              (e-roots '())
              (e-edges '())
              (e-unres '())
              (e-fwd   '())
              (e-dups  '())
              (e-negs  '())
              (e-invok '()))
          (for-each
            (lambda (row)
              (let ((g   (list-ref row 0))
                    (pn  (list-ref row 1))
                    (ppn (list-ref row 2))
                    (par (list-ref row 3))
                    (dr  (list-ref row 4)))
                (when (hash-key? gen-seen g)
                  (set! e-dups (cons (list g) e-dups)))
                (hash-put! gen-seen g #t)
                (set! e-nodes (cons (list g) e-nodes))
                (when (< g 0)
                  (set! e-negs (cons (list g) e-negs)))
                (when (and (= par 100) (= dr 0))
                  (set! e-invok (cons (list g) e-invok)))
                (if (= g 0)
                  (begin
                    (set! e-roots (cons (list 0) e-roots))
                    ;; Catch adversarial root tampering pointing into another generation
                    (when (not (string=? ppn "root"))
                      (let ((cands (or (hash-get name->gens ppn) '())))
                        (if (pair? cands)
                          (for-each (lambda (pg)
                                      (set! e-edges (cons (list 0 pg) e-edges))
                                      (when (> pg 0)
                                        (set! e-fwd (cons (list 0) e-fwd))))
                                    cands)
                          (set! e-unres (cons (list 0) e-unres))))))
                  ;; Non-root generation `g > 0`: prefer latest strictly earlier matching parent;
                  ;; otherwise record forward/self edge (for cycle/forward checks) or unresolved!
                  (let* ((cands   (or (hash-get name->gens ppn) '()))
                         (earlier (filter (lambda (pg) (< pg g)) cands)))
                    (cond
                     ((pair? earlier)
                      (let ((best (apply max earlier)))
                        (set! e-edges (cons (list g best) e-edges))))
                     ((pair? cands)
                      (for-each (lambda (pg)
                                  (set! e-edges (cons (list g pg) e-edges))
                                  (when (> pg g)
                                    (set! e-fwd (cons (list g) e-fwd))))
                                cands))
                     (else
                      (set! e-unres (cons (list g) e-unres))))))))
            (reverse parsed))
          (let* ((prog (%get-lineage-dag-program))
                 (sess (relational-open-program-session prog))
                 (_tx  (relational-program-transaction!
                         sess
                         `((gen_node . ,e-nodes)
                           (gen_root . ,e-roots)
                           (gen_parent_edge . ,e-edges)
                           (gen_parent_unresolved . ,e-unres)
                           (gen_forward_parent . ,e-fwd)
                           (gen_dup . ,e-dups)
                           (gen_negative . ,e-negs)
                           (gen_invariant_ok . ,e-invok)
                           (active_req . ((,active-gen)))
                           (rollback_req . ,(if (and (integer? rb-target) (exact? rb-target))
                                              (list (list rb-target))
                                              '())))))
                 (res  (relational-program-session-run sess))
                 (cycles  (%rel-first-col res 'gen_cycle))
                 (unres   (%rel-first-col res 'gen_parent_unresolved))
                 (fwds    (%rel-first-col res 'gen_forward_parent))
                 (dups    (%rel-first-col res 'gen_dup))
                 (negs    (%rel-first-col res 'gen_negative))
                 (discon  (%rel-first-col res 'disconnected_gen))
                 (amiss   (%rel-first-col res 'active_missing))
                 (ainv    (%rel-first-col res 'active_invalid))
                 (rbelig  (%rel-first-col res 'rollback_eligible))
                 (rbrej   (%rel-first-col res 'rollback_rejected))
                 (rb-bad? (and (not (eq? rb-target #f))
                               (or (not (integer? rb-target))
                                   (not (exact? rb-target))
                                   (pair? rbrej))))
                 (ok?     (and (null? cycles) (null? unres) (null? fwds)
                               (null? dups) (null? negs) (null? discon)
                               (null? amiss) (null? ainv) (not rb-bad?)))
                 (reason  (cond
                           ((pair? cycles)  "ascent-lineage-cycle-detected")
                           ((pair? dups)    "ascent-duplicate-generation")
                           ((pair? negs)    "ascent-negative-generation")
                           ((pair? fwds)    "ascent-forward-parent-inversion")
                           ((pair? unres)   "ascent-unresolved-parent")
                           ((pair? discon)  "ascent-disconnected-lineage")
                           ((pair? amiss)   "ascent-active-generation-missing")
                           ((pair? ainv)    "ascent-active-generation-invalid")
                           (rb-bad?         "ascent-rollback-target-ineligible")
                           (else            "ok"))))
            `((valid? . ,ok?)
              (engine . "gerbil-ascent-stratified-datalog")
              (reason . ,reason)
              (cycles . ,cycles)
              (unresolved . ,unres)
              (forward-parents . ,fwds)
              (duplicates . ,dups)
              (negatives . ,negs)
              (disconnected . ,discon)
              (active-missing . ,amiss)
              (active-invalid . ,ainv)
              (rollback-eligible . ,rbelig)
              (rollback-rejected . ,rbrej)))))))))

;; ============================================================================
;; Public API 2: `ascent-verify-ensemble-governance`
;; ============================================================================
(def (ascent-verify-ensemble-governance
       local-cluster-id
       lifecycle-state
       bridged-clusters
       source-peer-id
       source-cluster-id
       allow-defederated-import?: (allow-defed? #f)
       quarantined-peers: (q-peers '())
       quarantine-blocks-stage-zero?: (q-enforced? #t)
       envelope-peer-ids: (env-peers '())
       remote-bridges: (rem-bridges '()))
  (if (or (not (string? local-cluster-id)) (= (string-length local-cluster-id) 0)
          (not (string? lifecycle-state))  (= (string-length lifecycle-state) 0)
          (not (string? source-peer-id))   (= (string-length source-peer-id) 0)
          (not (string? source-cluster-id)) (= (string-length source-cluster-id) 0)
          (not (list? bridged-clusters))
          (not (list? q-peers))
          (not (list? env-peers))
          (not (list? rem-bridges)))
    `((admitted? . #f)
      (engine . "gerbil-ascent-stratified-datalog")
      (reason . "ascent-invalid-governance-input")
      (sovereign-blocked? . #f)
      (partition-blocked? . #t)
      (multi-hop-denied? . #f)
      (outer-quarantine-blocked? . #f)
      (inner-quarantine-blocked? . #f)
      (blocked-inner-peers . ()))
    (let-values (((intern-c _unintern-c) (%make-interner))
                 ((intern-p unintern-p)  (%make-interner)))
      (let* ((lcid   (intern-c local-cluster-id))
             (scid   (intern-c source-cluster-id))
             (spid   (intern-p source-peer-id))
             (sov?   (string=? lifecycle-state "defederated-sovereign"))
             (d-brs  (map (lambda (rc) (list lcid (intern-c rc)))
                          (%dedup-strings bridged-clusters)))
             (r-brs  (let lp ((xs rem-bridges) (acc '()))
                       (if (null? xs)
                         acc
                         (let ((e (car xs)))
                           (if (and (pair? e)
                                    (string? (car e)) (> (string-length (car e)) 0)
                                    (string? (cdr e)) (> (string-length (cdr e)) 0))
                             (lp (cdr xs)
                                 (cons (list (intern-c (car e)) (intern-c (cdr e))) acc))
                             (lp (cdr xs) acc))))))
             (q-rows (map (lambda (p) (list (intern-p p))) (%dedup-strings q-peers)))
             (e-rows (map (lambda (p) (list (intern-p p))) (%dedup-strings env-peers)))
             (prog   (%get-ensemble-governance-program))
             (sess   (relational-open-program-session prog))
             (_tx    (relational-program-transaction!
                       sess
                       `((flag_token . ((1)))
                         (local_cluster . ((,lcid)))
                         (is_sovereign . ,(if sov? '((1)) '()))
                         (allow_defed_import . ,(if allow-defed? '((1)) '()))
                         (direct_bridge . ,d-brs)
                         (remote_bridge . ,r-brs)
                         (quarantined_peer . ,q-rows)
                         (quarantine_enforced . ,(if q-enforced? '((1)) '()))
                         (inbound_transfer . ((,spid ,scid)))
                         (inbound_env_peer . ,e-rows))))
             (res    (relational-program-session-run sess))
             (sov-b? (pair? (relational-program-query res 'sovereign_blocked)))
             (prt-b? (pair? (relational-program-query res 'partition_blocked)))
             (mh-d?  (pair? (relational-program-query res 'multi_hop_denied)))
             (oq-b?  (pair? (relational-program-query res 'outer_quarantine_blocked)))
             (iq-rs  (relational-program-query res 'inner_quarantine_blocked))
             (iq-b?  (pair? iq-rs))
             (iq-ps  (if (list? iq-rs) (map (lambda (r) (unintern-p (car r))) iq-rs) '()))
             (adm?   (and (pair? (relational-program-query res 'admitted_transfer))
                          (not sov-b?) (not prt-b?) (not oq-b?) (not iq-b?)))
             (reason (cond
                      (oq-b?  "peer-quarantined")
                      (iq-b?  "inner-envelope-peer-quarantined")
                      (sov-b? "defederated-sovereign")
                      (prt-b? "subcluster-partition-blocked")
                      (adm?   (if (string=? source-cluster-id local-cluster-id)
                                "same-subcluster-admitted"
                                "explicit-bridge-admitted"))
                      (else   "ascent-governance-denied"))))
        `((admitted? . ,adm?)
          (engine . "gerbil-ascent-stratified-datalog")
          (reason . ,reason)
          (sovereign-blocked? . ,sov-b?)
          (partition-blocked? . ,prt-b?)
          (multi-hop-denied? . ,mh-d?)
          (outer-quarantine-blocked? . ,oq-b?)
          (inner-quarantine-blocked? . ,iq-b?)
          (blocked-inner-peers . ,iq-ps))))))
