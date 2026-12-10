;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Embedded `:gerbil-ascent` Stratified Semi-Naive Datalog
;;; Multi-Tenant RBAC Policy Consistency & Cluster Health/Rebalance Governance
;;; Cross-Oracle (`server/idwr-mesh/ascent-tenant-health-governance.ss`,
;;; ADR-0181, REQ-JPROTO-101..102).
;;;
;;; ZERO C/FFI imports (`C == 0`). Compiles and mutex-caches two strictly
;;; stratified `:gerbil-ascent/program/api` Datalog fixpoint kernels:
;;;   1. Multi-Tenant RBAC Policy Consistency Kernel (`ascent-verify-tenant-auth-policy`):
;;;      - Interns `admin_token` and all tenant bearer tokens into integer IDs and
;;;        verifies strict privilege separation (`admin_tenant_collision(t)`),
;;;        strictly positive exact tenant domains (`bad_domain_tok(t)`), zero
;;;        duplicate domains per token (`dup_domain_tok(t)`), non-empty domain
;;;        grants (`empty_domain_tok(t)`), non-negative exact quotas
;;;        (`bad_quota_tok(t)`), valid policy version (`bad_version_flag`), and
;;;        stratified `domain_grant(t, d)` / `policy_admitted(1)` derivation.
;;;   2. Cluster Health Quarantine & Skew-Rebalance Governance Kernel
;;;      (`ascent-verify-cluster-health-rebalance`):
;;;      - Evaluates backend readiness, draining/drained/sleeping/quarantined
;;;        states, recovery eligibility (`eligible_recover(n)`), post-recovery
;;;        `still_quarantined(n)` and `effective_healthy(n)` via stratified
;;;        negation so still-quarantined nodes (`ok_count < recovery_threshold`)
;;;        can NEVER falsely satisfy `forbid_quarantine_last_healthy`.
;;;      - Derives `quarantine_blocked_last_healthy(n)`, `quarantine_admitted(n)`,
;;;        and strictly `rebalance_eligible(n)` (excluding draining, drained,
;;;        sleeping, and quarantined backends from rebalance plans).

(import :gerbil-ascent/program/api
        :std/sync/atomic
        :std/sync/mutex-guard)

(export ascent-verify-tenant-auth-policy
        ascent-verify-cluster-health-rebalance)

;; ============================================================================
;; 1. Compiled Stratified Datalog Kernel: Multi-Tenant RBAC Policy Consistency
;; ============================================================================
(def (%make-tenant-auth-policy-program)
  (relational-program
    ;; Base EDB relations (all scalar integers)
    (relation flag_token (f) '())
    (relation admin_tok (t) '())
    (relation tenant_tok (t) '())
    (relation tok_domain (t d) '())
    (relation dup_domain_tok (t) '())
    (relation bad_domain_tok (t) '())
    (relation empty_domain_tok (t) '())
    (relation bad_quota_tok (t) '())
    (relation bad_version_flag (f) '())

    ;; Derived IDB relations (stratified semi-naive fixpoint)
    (relation has_admin_tok (f))
    (relation has_tenant_tok (f))
    (relation admin_tenant_collision (t))
    (relation policy_violation (f))
    (relation domain_grant (t d))
    (relation policy_admitted (f))

    ;; Stratum 0: presence & direct collision
    (rule (has_admin_tok 1)
      (admin_tok ?t))

    (rule (has_tenant_tok 1)
      (tenant_tok ?t))

    (rule (admin_tenant_collision ?t)
      (admin_tok ?t)
      (tenant_tok ?t))

    ;; Stratum 1: aggregate policy violations (including missing admin/tenant via stratified negation)
    (rule (policy_violation 1)
      (admin_tenant_collision ?t))
    (rule (policy_violation 1)
      (dup_domain_tok ?t))
    (rule (policy_violation 1)
      (bad_domain_tok ?t))
    (rule (policy_violation 1)
      (empty_domain_tok ?t))
    (rule (policy_violation 1)
      (bad_quota_tok ?t))
    (rule (policy_violation 1)
      (bad_version_flag ?f))
    (rule (policy_violation 1)
      (flag_token 1)
      (not (has_admin_tok 1)))
    (rule (policy_violation 1)
      (flag_token 1)
      (not (has_tenant_tok 1)))

    (rule (domain_grant ?t ?d)
      (tenant_tok ?t)
      (tok_domain ?t ?d)
      (not (admin_tenant_collision ?t))
      (not (bad_domain_tok ?t))
      (not (dup_domain_tok ?t)))

    ;; Stratum 2: final admission iff zero policy violations
    (rule (policy_admitted 1)
      (flag_token 1)
      (not (policy_violation 1)))

    (limits 4096 32768 131072)))

(def %tenant-auth-prog-mu (make-mutex 'ascent-tenant-auth-policy-prog))
(def %tenant-auth-prog-box (make-atomic-box #f))

(def (%get-tenant-auth-program)
  (or (atomic-box-ref %tenant-auth-prog-box (memory-order acquire))
      (with-owned-mutex-wait %tenant-auth-prog-mu
        (or (atomic-box-ref %tenant-auth-prog-box (memory-order acquire))
            (let ((p (%make-tenant-auth-policy-program)))
              (atomic-box-set! %tenant-auth-prog-box p (memory-order release))
              p)))))

;; Helper: strict exact integer predicate within [lo, hi].
(def (%exact-int-range? x lo hi)
  (and (integer? x) (exact? x) (>= x lo) (<= x hi)))

;; Verify a parsed candidate tenant auth policy before activation.
;;   `admin-tok`  : string (non-empty)
;;   `version`    : exact integer >= 1 (or #f)
;;   `def-quota`  : exact integer >= 0 (or #f)
;;   `token-specs`: list of `(tok-str allowed-domains-list mq rpm burst max-inflight)`
;; Returns an alist:
;;   `((admitted . #t/#f) (admin-collisions . (...)) (dup-domain-tokens . (...))
;;     (bad-domain-tokens . (...)) (empty-domain-tokens . (...))
;;     (bad-quota-tokens . (...)) (grant-count . N))`
(def (ascent-verify-tenant-auth-policy admin-tok version def-quota token-specs)
  (let* ((tok->id     (make-hash-table))
         (id->tok     (make-hash-table))
         (next-id     1)
         (intern-tok! (lambda (s)
                        (let ((existing (hash-get tok->id s)))
                          (if existing
                            existing
                            (let ((id next-id))
                              (set! next-id (fx+ next-id 1))
                              (hash-put! tok->id s id)
                              (hash-put! id->tok id s)
                              id)))))
         (admin-rows  (if (and (string? admin-tok) (fx> (string-length admin-tok) 0))
                        (list (list (intern-tok! admin-tok)))
                        '()))
         (bad-ver-rows (if (and (%exact-int-range? version 1 #x7FFFFFFF)
                                (%exact-int-range? def-quota 0 #x7FFFFFFF))
                         '()
                         '((1))))
         (tenant-rows '())
         (dom-rows    '())
         (dup-rows    '())
         (bad-d-rows  '())
         (emp-d-rows  '())
         (bad-q-rows  '()))
    (when (list? token-specs)
      (for-each
        (lambda (spec)
          (if (not (and (list? spec) (fx= (length spec) 6)))
            (set! bad-ver-rows '((1)))
            (let* ((tstr (list-ref spec 0))
                   (doms (list-ref spec 1))
                   (mq   (list-ref spec 2))
                   (rpm  (list-ref spec 3))
                   (bst  (list-ref spec 4))
                   (mi   (list-ref spec 5)))
              (if (not (and (string? tstr) (fx> (string-length tstr) 0)))
                (set! bad-ver-rows '((1)))
                (let ((tid (intern-tok! tstr)))
                  (set! tenant-rows (cons (list tid) tenant-rows))
                  (when (not (and (%exact-int-range? mq 0 #x7FFFFFFF)
                                  (%exact-int-range? rpm 0 #x7FFFFFFF)
                                  (%exact-int-range? bst 0 #x7FFFFFFF)
                                  (%exact-int-range? mi 0 #x7FFFFFFF)))
                    (set! bad-q-rows (cons (list tid) bad-q-rows)))
                  (if (not (and (list? doms) (pair? doms)))
                    (set! emp-d-rows (cons (list tid) emp-d-rows))
                    (let ((seen (make-hash-table)))
                      (for-each
                        (lambda (d)
                          (if (not (%exact-int-range? d 1 #xFFFFFFFF))
                            (set! bad-d-rows (cons (list tid) bad-d-rows))
                            (if (hash-get seen d)
                              (set! dup-rows (cons (list tid) dup-rows))
                              (begin
                                (hash-put! seen d #t)
                                (set! dom-rows (cons (list tid d) dom-rows))))))
                        doms))))))))
        token-specs))
    (let* ((prog (%get-tenant-auth-program))
           (sess (relational-open-program-session prog)))
      (relational-program-transaction! sess
        `((flag_token       . ((1)))
          (admin_tok        . ,admin-rows)
          (tenant_tok       . ,tenant-rows)
          (tok_domain       . ,dom-rows)
          (dup_domain_tok   . ,dup-rows)
          (bad_domain_tok   . ,bad-d-rows)
          (empty_domain_tok . ,emp-d-rows)
          (bad_quota_tok    . ,bad-q-rows)
          (bad_version_flag . ,bad-ver-rows)))
      (let* ((res        (relational-program-session-run sess))
             (admitted?  (pair? (relational-program-query res 'policy_admitted)))
             (col-ids    (map car (relational-program-query res 'admin_tenant_collision)))
             (dup-ids    (map car (relational-program-query res 'dup_domain_tok)))
             (badd-ids   (map car (relational-program-query res 'bad_domain_tok)))
             (empd-ids   (map car (relational-program-query res 'empty_domain_tok)))
             (badq-ids   (map car (relational-program-query res 'bad_quota_tok)))
             (grants     (relational-program-query res 'domain_grant))
             (decode     (lambda (ids)
                           (map (lambda (i) (or (hash-get id->tok i) "")) ids))))
        `((admitted            . ,admitted?)
          (admin-collisions    . ,(decode col-ids))
          (dup-domain-tokens   . ,(decode dup-ids))
          (bad-domain-tokens   . ,(decode badd-ids))
          (empty-domain-tokens . ,(decode empd-ids))
          (bad-quota-tokens    . ,(decode badq-ids))
          (grant-count         . ,(length grants)))))))

;; ============================================================================
;; 2. Compiled Stratified Datalog Kernel: Health Quarantine & Skew Rebalance
;; ============================================================================
(def (%make-cluster-health-rebalance-program)
  (relational-program
    ;; Base EDB relations
    (relation flag_token (f) '())
    (relation backend (n) '())
    (relation ready_node (n) '())
    (relation draining_node (n) '())
    (relation drained_node (n) '())
    (relation sleeping_node (n) '())
    (relation quarantined_node (n) '())
    (relation recover_ready (n) '())
    (relation fail_breached (n) '())
    (relation forbid_last_healthy (f) '())

    ;; Derived IDB relations (3-stratum stratified fixpoint)
    (relation unavailable_rebalance (n))
    (relation eligible_recover (n))
    (relation still_quarantined (n))
    (relation effective_healthy (n))
    (relation has_effective_healthy (f))
    (relation quarantine_blocked_last_healthy (n))
    (relation quarantine_admitted (n))
    (relation rebalance_eligible (n))

    ;; Stratum 0: direct unavailability for rebalance
    (rule (unavailable_rebalance ?n)
      (draining_node ?n))
    (rule (unavailable_rebalance ?n)
      (drained_node ?n))
    (rule (unavailable_rebalance ?n)
      (sleeping_node ?n))
    (rule (unavailable_rebalance ?n)
      (quarantined_node ?n))

    ;; Stratum 1: recovery eligibility & rebalance eligibility
    (rule (eligible_recover ?n)
      (backend ?n)
      (quarantined_node ?n)
      (recover_ready ?n)
      (not (draining_node ?n))
      (not (drained_node ?n)))

    (rule (rebalance_eligible ?n)
      (backend ?n)
      (ready_node ?n)
      (not (unavailable_rebalance ?n)))

    ;; Stratum 2: nodes still quarantined after this sweep's recoveries
    (rule (still_quarantined ?n)
      (backend ?n)
      (quarantined_node ?n)
      (not (eligible_recover ?n)))

    ;; Stratum 3: true post-recovery effective healthy nodes (excludes still-quarantined!)
    (rule (effective_healthy ?n)
      (backend ?n)
      (ready_node ?n)
      (not (draining_node ?n))
      (not (drained_node ?n))
      (not (sleeping_node ?n))
      (not (still_quarantined ?n)))

    (rule (has_effective_healthy 1)
      (effective_healthy ?n))

    ;; Stratum 4: last-healthy quarantine guard & admitted quarantine decisions
    (rule (quarantine_blocked_last_healthy ?n)
      (backend ?n)
      (fail_breached ?n)
      (forbid_last_healthy 1)
      (not (draining_node ?n))
      (not (drained_node ?n))
      (not (quarantined_node ?n))
      (not (has_effective_healthy 1)))

    (rule (quarantine_admitted ?n)
      (backend ?n)
      (fail_breached ?n)
      (not (draining_node ?n))
      (not (drained_node ?n))
      (not (quarantined_node ?n))
      (not (quarantine_blocked_last_healthy ?n)))

    (limits 4096 32768 131072)))

(def %health-rebal-prog-mu (make-mutex 'ascent-cluster-health-rebalance-prog))
(def %health-rebal-prog-box (make-atomic-box #f))

(def (%get-health-rebalance-program)
  (or (atomic-box-ref %health-rebal-prog-box (memory-order acquire))
      (with-owned-mutex-wait %health-rebal-prog-mu
        (or (atomic-box-ref %health-rebal-prog-box (memory-order acquire))
            (let ((p (%make-cluster-health-rebalance-program)))
              (atomic-box-set! %health-rebal-prog-box p (memory-order release))
              p)))))

(def (%int-list->rows xs)
  (if (list? xs)
    (let lp ((cur xs) (acc '()))
      (if (null? cur)
        (reverse acc)
        (let ((v (car cur)))
          (if (and (integer? v) (exact? v))
            (lp (cdr cur) (cons (list v) acc))
            (lp (cdr cur) acc)))))
    '()))

;; Evaluate health sweep quarantine/recovery decisions & rebalance eligibility.
;; Returns an alist:
;;   `((effective-healthy   . (idx ...))
;;     (eligible-recover    . (idx ...))
;;     (quarantine-admitted . (idx ...))
;;     (quarantine-blocked  . (idx ...))
;;     (rebalance-eligible  . (idx ...)))`
(def (ascent-verify-cluster-health-rebalance
       backend-ids ready-ids draining-ids drained-ids sleeping-ids
       quarantined-ids recover-ready-ids fail-breached-ids forbid-last-healthy?)
  (let* ((prog (%get-health-rebalance-program))
         (sess (relational-open-program-session prog)))
    (relational-program-transaction! sess
      `((flag_token          . ((1)))
        (backend             . ,(%int-list->rows backend-ids))
        (ready_node          . ,(%int-list->rows ready-ids))
        (draining_node       . ,(%int-list->rows draining-ids))
        (drained_node        . ,(%int-list->rows drained-ids))
        (sleeping_node       . ,(%int-list->rows sleeping-ids))
        (quarantined_node    . ,(%int-list->rows quarantined-ids))
        (recover_ready       . ,(%int-list->rows recover-ready-ids))
        (fail_breached       . ,(%int-list->rows fail-breached-ids))
        (forbid_last_healthy . ,(if forbid-last-healthy? '((1)) '()))))
    (let* ((res   (relational-program-session-run sess))
           (eff   (map car (relational-program-query res 'effective_healthy)))
           (rec   (map car (relational-program-query res 'eligible_recover)))
           (qadm  (map car (relational-program-query res 'quarantine_admitted)))
           (qblk  (map car (relational-program-query res 'quarantine_blocked_last_healthy)))
           (rebal (map car (relational-program-query res 'rebalance_eligible))))
      `((effective-healthy   . ,eff)
        (eligible-recover    . ,rec)
        (quarantine-admitted . ,qadm)
        (quarantine-blocked  . ,qblk)
        (rebalance-eligible  . ,rebal)))))
