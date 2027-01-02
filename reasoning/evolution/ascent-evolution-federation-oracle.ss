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
        ascent-federation-index-member?
        ascent-peer-fact-valid?
        ascent-quota-state-index)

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
(def %fed-quota-lut-box (make-atomic-box #f))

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

;; Canonical 5-bit truth-table index in `[0, 31]` for UCAN tenant admission.
(def (ascent-quota-state-index registered? revoked? subject-mismatch? scope-blocked? quota-exceeded?) => :fixnum
  (fxior (if registered? 16 0)
         (if revoked? 8 0)
         (if subject-mismatch? 4 0)
         (if scope-blocked? 2 0)
         (if quota-exceeded? 1 0)))

;; Materialize the 32-entry immutable decision table directly from the compiled
;; `:gerbil-ascent` stratified Datalog kernel ONCE per process, turning hot-path
;; `ascent-verify-tenant-quota-admission` into an O(1) zero-allocation lookup
;; that remains 100% certified by the live Datalog program.
(def (%eval-quota-datalog-state prog reg? rev? subj? scope? quota?)
  (let ((sess (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((flag_token        . ((1)))
        (tenant_registered . ,(if reg? '((1)) '()))
        (tenant_revoked    . ,(if rev? '((1)) '()))
        (subject_mismatch  . ,(if subj? '((1)) '()))
        (scope_blocked     . ,(if scope? '((1)) '()))
        (quota_exceeded    . ,(if quota? '((1)) '()))))
    (let ((res (relational-program-session-run sess)))
      (cond
        ((pair? (relational-program-query res 'deny_unregistered))
         (vector #f "tenant-not-registered" #f))
        ((pair? (relational-program-query res 'deny_revoked))
         (vector #f "tenant-ucan-revoked" #f))
        ((pair? (relational-program-query res 'deny_subject))
         (vector #f "tenant-ucan-subject-mismatch" #f))
        ((pair? (relational-program-query res 'deny_scope))
         (vector #f "tenant-subcluster-scope-blocked" #f))
        ((pair? (relational-program-query res 'deny_quota))
         (vector #f "tenant-quota-backpressure" #t))
        ((pair? (relational-program-query res 'admit_stream))
         (vector #t "admitted" #f))
        (else
         (vector #f "tenant-quota-oracle-fail-closed" #f))))))

(def (%get-fed-quota-lut!)
  (or (atomic-box-ref %fed-quota-lut-box (memory-order acquire))
      (with-completion-fifo-gate %fed-quota-mu
        (or (atomic-box-ref %fed-quota-lut-box (memory-order acquire))
            (let ((prog (or (atomic-box-ref %fed-quota-box (memory-order acquire))
                            (let ((p (%make-tenant-quota-program)))
                              (atomic-box-set! %fed-quota-box p (memory-order release))
                              p)))
                  (tbl (make-vector 32 #f)))
              (let lp ((bits 0))
                (when (fx< bits 32)
                  (vector-set! tbl bits
                    (%eval-quota-datalog-state
                      prog
                      (not (fx= (fxand bits 16) 0))
                      (not (fx= (fxand bits 8) 0))
                      (not (fx= (fxand bits 4) 0))
                      (not (fx= (fxand bits 2) 0))
                      (not (fx= (fxand bits 1) 0))))
                  (lp (fx+ bits 1))))
              (atomic-box-set! %fed-quota-lut-box tbl (memory-order release))
              tbl)))))

;; O(N) direct-indexed bucket sort for bounded peer indices in `[0, n-peers)`.
;; Replaces the O(N^2) recursive insertion sort with zero-comparison bit-bucketing.
(def (%sort-bounded-indices rows (n-peers : :fixnum))
  (if (or (null? rows) (fx<= n-peers 0))
    '()
    (let ((seen (make-u8vector n-peers 0)))
      (let mark ((cur rows))
        (when (pair? cur)
          (let ((idx (caar cur)))
            (when (and (fixnum? idx) (fx>= idx 0) (fx< idx n-peers))
              (u8vector-set! seen idx 1)))
          (mark (cdr cur))))
      (let collect ((i (fx- n-peers 1)) (acc '()))
        (if (fx< i 0)
          acc
          (collect (fx- i 1)
                   (if (fx= (u8vector-ref seen i) 1) (cons i acc) acc)))))))

;; Fail-closed structural validator for a peer fact alist:
;; rejects non-lists, improper pairs, and non-(symbol . value) cells so malformed
;; records never fail open through default-true flags.
(def (ascent-peer-fact-valid? rec) => :boolean
  (if (let lp ((xs rec))
        (cond
         ((null? xs) #t)
         ((not (pair? xs)) #f)
         ((and (pair? (car xs)) (symbol? (caar xs))) (lp (cdr xs)))
         (else #f)))
    #t #f))

;; Single-pass bitmask extractor over a validated peer fact alist (eliminates 9
;; separate `assq` scans per peer).
;; Bits: 0=excluded, 1=role-mismatch, 2=fenced, 3=revoked, 4=quarantined,
;;       5=over-limit, 6=tenant-denied, 7=same-subcluster, 8=bridged.
;; Defaults match schema: role-ok?=#t, tenant-ok?=#t, same-subcluster?=#t (bit 7=1).
(def (%scan-peer-fact-mask rec) => :fixnum
  (fxand 511
    (let lp ((xs rec) (mask 128) (seen 0))
    (if (null? xs)
      mask
      (let* ((cell (car xs))
             (k    (car cell))
             (v?   (and (cdr cell) #t)))
        (case k
          ((excluded?)
           (if (fx= (fxand seen 1) 0)
             (lp (cdr xs) (if v? (fxior mask 1) mask) (fxior seen 1))
             (lp (cdr xs) mask seen)))
          ((role-ok?)
           (if (fx= (fxand seen 2) 0)
             (lp (cdr xs) (if v? mask (fxior mask 2)) (fxior seen 2))
             (lp (cdr xs) mask seen)))
          ((fenced?)
           (if (fx= (fxand seen 4) 0)
             (lp (cdr xs) (if v? (fxior mask 4) mask) (fxior seen 4))
             (lp (cdr xs) mask seen)))
          ((revoked?)
           (if (fx= (fxand seen 8) 0)
             (lp (cdr xs) (if v? (fxior mask 8) mask) (fxior seen 8))
             (lp (cdr xs) mask seen)))
          ((quarantined?)
           (if (fx= (fxand seen 16) 0)
             (lp (cdr xs) (if v? (fxior mask 16) mask) (fxior seen 16))
             (lp (cdr xs) mask seen)))
          ((over-limit?)
           (if (fx= (fxand seen 32) 0)
             (lp (cdr xs) (if v? (fxior mask 32) mask) (fxior seen 32))
             (lp (cdr xs) mask seen)))
          ((tenant-ok?)
           (if (fx= (fxand seen 64) 0)
             (lp (cdr xs) (if v? mask (fxior mask 64)) (fxior seen 64))
             (lp (cdr xs) mask seen)))
          ((same-subcluster?)
           (if (fx= (fxand seen 128) 0)
             (lp (cdr xs) (if v? (fxior mask 128) (fxand mask (fxnot 128))) (fxior seen 128))
             (lp (cdr xs) mask seen)))
          ((bridged?)
           (if (fx= (fxand seen 256) 0)
             (lp (cdr xs) (if v? (fxior mask 256) mask) (fxior seen 256))
             (lp (cdr xs) mask seen)))
          (else (lp (cdr xs) mask seen))))))))

(def (ascent-federation-index-member? idx sorted-indices) => :boolean
  (if (and (fixnum? idx) (fx>= idx 0) (list? sorted-indices))
    (if (let lp ((xs sorted-indices))
          (cond
            ((null? xs) #f)
            ((not (fixnum? (car xs))) #f)
            ((fx= (car xs) idx) #t)
            ((fx> (car xs) idx) #f)
            (else (lp (cdr xs)))))
      #t #f)
    #f))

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
  (if (not (list? peer-facts))
    `((eligible-indices       . ())
      (defederated-blocked?   . #f)
      (cross-tenant-blocked?  . #f)
      (quarantined-or-revoked . 0)
      (engine                 . gerbil-ascent))
    (let ((nodes '()) (excl '()) (rmis '()) (fenc '()) (rev '()) (quar '())
          (over '()) (tden '()) (same '()) (brdg '()) (qr-cnt 0) (n-peers 0))
      (let lp ((xs peer-facts) (idx 0))
        (if (pair? xs)
          (let ((f (car xs))
                (row (list idx)))
            (set! nodes (cons row nodes))
            (if (not (ascent-peer-fact-valid? f))
              ;; Fail-closed: malformed fact records are hard-blocked (excluded).
              (set! excl (cons row excl))
              (let ((mask (%scan-peer-fact-mask f)))
                (when (not (fx= (fxand mask 1) 0))   (set! excl (cons row excl)))
                (when (not (fx= (fxand mask 2) 0))   (set! rmis (cons row rmis)))
                (when (not (fx= (fxand mask 4) 0))   (set! fenc (cons row fenc)))
                (let ((r? (not (fx= (fxand mask 8) 0)))
                      (q? (not (fx= (fxand mask 16) 0))))
                  (when r?                           (set! rev  (cons row rev)))
                  (when q?                           (set! quar (cons row quar)))
                  (when (or q? r?)                   (set! qr-cnt (fx+ qr-cnt 1))))
                (when (not (fx= (fxand mask 32) 0))  (set! over (cons row over)))
                (when (not (fx= (fxand mask 64) 0))  (set! tden (cons row tden)))
                (when (not (fx= (fxand mask 128) 0)) (set! same (cons row same)))
                (when (not (fx= (fxand mask 256) 0)) (set! brdg (cons row brdg)))))
            (lp (cdr xs) (fx+ idx 1)))
          (set! n-peers idx)))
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
               (elig-idxs  (%sort-bounded-indices elig-rows n-peers)))
          `((eligible-indices       . ,elig-idxs)
            (defederated-blocked?   . ,(and (pair? defed-rows) #t))
            (cross-tenant-blocked?  . ,(and (pair? xt-rows) #t))
            (quarantined-or-revoked . ,qr-cnt)
            (engine                 . gerbil-ascent)))))))

;; Stratified UCAN tenant quota admission oracle (O(1) lookup backed by the
;; compiled `:gerbil-ascent` Datalog fixpoint truth table).
;; Returns `(values admitted? reason-str backpressure?)`.
(def (ascent-verify-tenant-quota-admission registered?
                                           revoked?
                                           subject-mismatch?
                                           scope-blocked?
                                           quota-exceeded?)
  (let* ((lut (or (atomic-box-ref %fed-quota-lut-box (memory-order acquire))
                  (%get-fed-quota-lut!)))
         (idx (ascent-quota-state-index registered? revoked? subject-mismatch? scope-blocked? quota-exceeded?))
         (row (vector-ref lut idx)))
    (values (vector-ref row 0) (vector-ref row 1) (vector-ref row 2))))
