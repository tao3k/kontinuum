;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Runtime Embedded `:gerbil-ascent` Stratified Semi-Naive Datalog
;;; Disaggregated Federation Peer-Eligibility & UCAN Tenant-Quota Governance
;;; Oracle (`runtime/evolution/ascent-evolution-federation-oracle.ss`,
;;; ADR-0184, REQ-JPROTO-111).
;;;
;;; Strictly ZERO `:tao3k/kontinuum/server/` imports (`rt_srv == 0`) and ZERO
;;; C/FFI imports (`C == 0`). Compiles and gate-caches two strictly stratified
;;; `:gerbil-ascent/program/api` Datalog fixpoint kernels shared across all four
;;; disaggregated evolution controllers (`failover-migration.ss`,
;;; `capacity-rebalance.ss`, `prefix-directory.ss`, and `speculative-mesh.ss`):
;;;   1. `ascent-verify-federation-peer-eligibility`:
;;;      - Evaluates candidate peers against role match, exclusion, fencing,
;;;        UCAN DID revocation, GossipSub quarantine, load/RTT ceilings,
;;;        multi-tenant isolation, bridge membership, and
;;;        `defederated-sovereign` local sovereignty.
;;;      - Derives `eligible_peer(n)` via stratified negation across four
;;;        strata, plus deterministic sovereignty and cross-tenant block signals.
;;;   2. `ascent-verify-tenant-quota-admission`:
;;;      - Evaluates UCAN tenant stream admission across registration,
;;;        revocation, subject DID parity, subcluster/sovereign scope, and
;;;        burst/slab-byte backpressure quotas in strict priority order.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/completion-gate
        :gerbil-ascent/program/api)

(export ascent-verify-federation-peer-eligibility
        ascent-verify-tenant-quota-admission
        ascent-federation-index-member?)

;; ============================================================================
;; 1. Compiled Stratified Datalog Kernel: Federation Peer Eligibility
;; ============================================================================
(def (%make-federation-peer-program)
  (relational-program
    ;; Base EDB relations (scalar fixnum indices and sentinel token 1)
    (relation peer_node (n) '())
    (relation excluded_peer (n) '())
    (relation role_mismatch (n) '())
    (relation fenced_peer (n) '())
    (relation revoked_peer (n) '())
    (relation quarantined_peer (n) '())
    (relation over_limit_peer (n) '())
    (relation tenant_denied (n) '())
    (relation same_subcluster (n) '())
    (relation bridged_peer (n) '())
    (relation defederated_mode (f) '())

    ;; Derived IDB relations (4 strictly stratified fixpoint levels)
    (relation hard_blocked (n))
    (relation foreign_peer (n))
    (relation defederated_blocked (n))
    (relation unbridged_blocked (n))
    (relation cross_tenant_blocked (n))
    (relation any_blocked (n))
    (relation eligible_peer (n))
    (relation saw_defederated_block (f))
    (relation saw_cross_tenant_block (f))

    ;; Stratum 0: hard operational / safety disqualifiers
    (rule (hard_blocked ?n) (excluded_peer ?n))
    (rule (hard_blocked ?n) (role_mismatch ?n))
    (rule (hard_blocked ?n) (fenced_peer ?n))
    (rule (hard_blocked ?n) (revoked_peer ?n))
    (rule (hard_blocked ?n) (quarantined_peer ?n))
    (rule (hard_blocked ?n) (over_limit_peer ?n))

    ;; Stratum 1: foreign subcluster & policy-specific block attribution
    (rule (foreign_peer ?n)
      (peer_node ?n)
      (not (same_subcluster ?n)))

    (rule (cross_tenant_blocked ?n)
      (peer_node ?n)
      (tenant_denied ?n)
      (not (hard_blocked ?n)))

    ;; Stratum 2: sovereignty and bridge checks over foreign peers
    (rule (defederated_blocked ?n)
      (foreign_peer ?n)
      (defederated_mode 1)
      (not (hard_blocked ?n))
      (not (tenant_denied ?n)))

    (rule (unbridged_blocked ?n)
      (foreign_peer ?n)
      (not (bridged_peer ?n)))

    ;; Stratum 3: unified block closure & diagnostic flags
    (rule (any_blocked ?n) (hard_blocked ?n))
    (rule (any_blocked ?n) (tenant_denied ?n))
    (rule (any_blocked ?n) (defederated_blocked ?n))
    (rule (any_blocked ?n) (unbridged_blocked ?n))

    (rule (saw_defederated_block 1) (defederated_blocked ?n))
    (rule (saw_cross_tenant_block 1) (cross_tenant_blocked ?n))

    ;; Stratum 4: strictly eligible peers via stratified negation
    (rule (eligible_peer ?n)
      (peer_node ?n)
      (not (any_blocked ?n)))

    (limits 4096 32768 131072)))

;; ============================================================================
;; 2. Compiled Stratified Datalog Kernel: UCAN Tenant Quota Admission
;; ============================================================================
(def (%make-tenant-quota-program)
  (relational-program
    (relation flag_token (f) '())
    (relation tenant_registered (f) '())
    (relation tenant_revoked (f) '())
    (relation subject_mismatch (f) '())
    (relation scope_blocked (f) '())
    (relation quota_exceeded (f) '())

    (relation deny_unregistered (f))
    (relation deny_revoked (f))
    (relation deny_subject (f))
    (relation deny_scope (f))
    (relation deny_quota (f))
    (relation admit_stream (f))

    ;; Strict priority-ordered mutually exclusive decision strata
    (rule (deny_unregistered 1)
      (flag_token 1)
      (not (tenant_registered 1)))

    (rule (deny_revoked 1)
      (tenant_registered 1)
      (tenant_revoked 1))

    (rule (deny_subject 1)
      (tenant_registered 1)
      (not (tenant_revoked 1))
      (subject_mismatch 1))

    (rule (deny_scope 1)
      (tenant_registered 1)
      (not (tenant_revoked 1))
      (not (subject_mismatch 1))
      (scope_blocked 1))

    (rule (deny_quota 1)
      (tenant_registered 1)
      (not (tenant_revoked 1))
      (not (subject_mismatch 1))
      (not (scope_blocked 1))
      (quota_exceeded 1))

    (rule (admit_stream 1)
      (tenant_registered 1)
      (not (tenant_revoked 1))
      (not (subject_mismatch 1))
      (not (scope_blocked 1))
      (not (quota_exceeded 1)))

    (limits 4096 32768 131072)))

(def %fed-peer-mu (make-completion-fifo-gate 'ascent-federation-peer-oracle))
(def %fed-peer-box (make-atomic-box #f))
(def %fed-quota-mu (make-completion-fifo-gate 'ascent-federation-quota-oracle))
(def %fed-quota-box (make-atomic-box #f))

(def (%get-fed-peer-prog!)
  (or (atomic-box-ref %fed-peer-box (memory-order acquire))
      (with-completion-fifo-gate %fed-peer-mu
        (or (atomic-box-ref %fed-peer-box (memory-order acquire))
            (let ((p (%make-federation-peer-program)))
              (atomic-box-set! %fed-peer-box p (memory-order release))
              p)))))

(def (%get-fed-quota-prog!)
  (or (atomic-box-ref %fed-quota-box (memory-order acquire))
      (with-completion-fifo-gate %fed-quota-mu
        (or (atomic-box-ref %fed-quota-box (memory-order acquire))
            (let ((p (%make-tenant-quota-program)))
              (atomic-box-set! %fed-quota-box p (memory-order release))
              p)))))

(def (%insert-int-sorted x acc)
  (cond
    ((null? acc) (list x))
    ((fx< x (car acc)) (cons x acc))
    ((fx= x (car acc)) acc)
    (else (cons (car acc) (%insert-int-sorted x (cdr acc))))))

(def (%sort-ints xs)
  (let lp ((cur xs) (acc '()))
    (if (null? cur)
      acc
      (lp (cdr cur) (%insert-int-sorted (car cur) acc)))))

(def (%fact-bool rec key default-val)
  (let ((cell (assq key rec)))
    (if cell (and (cdr cell) #t) default-val)))

(def (ascent-federation-index-member? idx sorted-indices)
  (let lp ((xs sorted-indices))
    (cond
      ((null? xs) #f)
      ((fx= (car xs) idx) #t)
      ((fx> (car xs) idx) #f)
      (else (lp (cdr xs))))))

;; Peer fact schema (list of alists, one per candidate index `0..N-1`):
;;   role-ok?         (default #t)
;;   excluded?        (default #f)
;;   fenced?          (default #f)
;;   revoked?         (default #f)
;;   quarantined?     (default #f)
;;   over-limit?      (default #f)
;;   tenant-ok?       (default #t)
;;   same-subcluster? (default #t)
;;   bridged?         (default #f)
(def (ascent-verify-federation-peer-eligibility peer-facts
                                                defederated-sovereign?: (defed? #f))
  (let ((nodes '()) (excl '()) (rmis '()) (fenc '()) (rev '()) (quar '())
        (over '()) (tden '()) (same '()) (brdg '()) (qr-cnt 0))
    (let lp ((xs peer-facts) (idx 0))
      (when (pair? xs)
        (let* ((f     (car xs))
               (row   (list idx))
               (q?    (%fact-bool f 'quarantined? #f))
               (r?    (%fact-bool f 'revoked? #f)))
          (set! nodes (cons row nodes))
          (when (%fact-bool f 'excluded? #f)          (set! excl (cons row excl)))
          (when (not (%fact-bool f 'role-ok? #t))     (set! rmis (cons row rmis)))
          (when (%fact-bool f 'fenced? #f)            (set! fenc (cons row fenc)))
          (when r?                                    (set! rev  (cons row rev)))
          (when q?                                    (set! quar (cons row quar)))
          (when (or q? r?)                            (set! qr-cnt (fx+ qr-cnt 1)))
          (when (%fact-bool f 'over-limit? #f)        (set! over (cons row over)))
          (when (not (%fact-bool f 'tenant-ok? #t))   (set! tden (cons row tden)))
          (when (%fact-bool f 'same-subcluster? #t)   (set! same (cons row same)))
          (when (%fact-bool f 'bridged? #f)           (set! brdg (cons row brdg)))
          (lp (cdr xs) (fx+ idx 1)))))
    (let ((sess (relational-open-program-session (%get-fed-peer-prog!))))
      (relational-program-transaction!
        sess
        `((peer_node        . ,nodes)
          (excluded_peer    . ,excl)
          (role_mismatch    . ,rmis)
          (fenced_peer      . ,fenc)
          (revoked_peer     . ,rev)
          (quarantined_peer . ,quar)
          (over_limit_peer  . ,over)
          (tenant_denied    . ,tden)
          (same_subcluster  . ,same)
          (bridged_peer     . ,brdg)
          (defederated_mode . ,(if defed? '((1)) '()))))
      (let* ((res        (relational-program-session-run sess))
             (elig-rows  (relational-program-query res 'eligible_peer))
             (defed-rows (relational-program-query res 'saw_defederated_block))
             (xt-rows    (relational-program-query res 'saw_cross_tenant_block))
             (elig-idxs  (%sort-ints (map car elig-rows))))
        `((eligible-indices       . ,elig-idxs)
          (defederated-blocked?   . ,(and (pair? defed-rows) #t))
          (cross-tenant-blocked?  . ,(and (pair? xt-rows) #t))
          (quarantined-or-revoked . ,qr-cnt)
          (engine                 . gerbil-ascent))))))

;; Stratified UCAN tenant quota admission oracle.
;; Returns `(values admitted? reason-str backpressure?)`.
(def (ascent-verify-tenant-quota-admission registered?
                                           revoked?
                                           subject-mismatch?
                                           scope-blocked?
                                           quota-exceeded?)
  (let ((sess (relational-open-program-session (%get-fed-quota-prog!))))
    (relational-program-transaction!
      sess
      `((flag_token        . ((1)))
        (tenant_registered . ,(if registered? '((1)) '()))
        (tenant_revoked    . ,(if revoked? '((1)) '()))
        (subject_mismatch  . ,(if subject-mismatch? '((1)) '()))
        (scope_blocked     . ,(if scope-blocked? '((1)) '()))
        (quota_exceeded    . ,(if quota-exceeded? '((1)) '()))))
    (let ((res (relational-program-session-run sess)))
      (cond
        ((pair? (relational-program-query res 'deny_unregistered))
         (values #f "tenant-not-registered" #f))
        ((pair? (relational-program-query res 'deny_revoked))
         (values #f "tenant-ucan-revoked" #f))
        ((pair? (relational-program-query res 'deny_subject))
         (values #f "tenant-ucan-subject-mismatch" #f))
        ((pair? (relational-program-query res 'deny_scope))
         (values #f "tenant-subcluster-scope-blocked" #f))
        ((pair? (relational-program-query res 'deny_quota))
         (values #f "tenant-quota-backpressure" #t))
        ((pair? (relational-program-query res 'admit_stream))
         (values #t "admitted" #f))
        (else
         (values #f "tenant-quota-oracle-fail-closed" #f))))))
