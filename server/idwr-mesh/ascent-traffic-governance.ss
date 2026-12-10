;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Embedded `:gerbil-ascent` Stratified Semi-Naive Datalog
;;; Cluster Traffic Governance, Priority/Fairness Admission & Canary Target
;;; Eligibility Cross-Oracle (`server/idwr-mesh/ascent-traffic-governance.ss`,
;;; ADR-0182, REQ-JPROTO-106).
;;;
;;; ZERO C/FFI imports (`C == 0`). Compiles and mutex-caches two strictly
;;; stratified `:gerbil-ascent/program/api` Datalog fixpoint kernels:
;;;   1. Canary Target Eligibility & Lane Governance Kernel
;;;      (`ascent-verify-traffic-canary-plan`):
;;;      - Evaluates every candidate backend against `draining`, `drained`,
;;;        `sleeping`, `quarantined`, and `probe_unhealthy` sets.
;;;      - Derives `canary_blocked(idx)` (Stratum 0), `canary_eligible(idx)` via
;;;        stratified negation `(not (canary_blocked idx))` (Stratum 1), and
;;;        deterministic mutually-exclusive lane classification:
;;;        `"stable"`, `"affinity-pinned"`, `"canary-ready"`, or
;;;        `"stable-canary-fallback"` (Stratum 2).
;;;   2. Priority / Fairness Admission Kernel (`ascent-verify-traffic-admission`):
;;;      - Evaluates governance bounds, per-tenant token bucket availability,
;;;        request priority (`"critical"`, `"standard"`, `"sheddable"`), cluster
;;;        in-flight depth vs `sheddable-max-cluster-inflight`, and
;;;        `forbid-shed-critical`.
;;;      - Guarantees `"critical"` requests are NEVER priority-shed when
;;;        `forbid-shed-critical` is enabled, rate-limited requests reject with
;;;        `429` (`rate_limited`), sheddable overload rejects with `503`
;;;        (`priority_load_shed`), and invalid bounds fail closed (`400`).

(import :gerbil-ascent/program/api
        :std/sync/atomic
        :std/sync/mutex-guard)

(export ascent-verify-traffic-canary-plan
        ascent-verify-traffic-admission
        traffic-safe-target-string?)

;; ============================================================================
;; 1. Compiled Stratified Datalog Kernel: Canary Target Eligibility & Lane
;; ============================================================================
(def (%make-traffic-canary-program)
  (relational-program
    ;; Base EDB relations (all scalar integers)
    (relation flag_token (f) '())
    (relation backend_node (n) '())
    (relation target_match (n) '())
    (relation draining_node (n) '())
    (relation drained_node (n) '())
    (relation sleeping_node (n) '())
    (relation quarantined_node (n) '())
    (relation probe_unhealthy (n) '())
    (relation canary_active (f) '())
    (relation sticky_pinned (f) '())

    ;; Derived IDB relations (stratified semi-naive fixpoint)
    (relation canary_blocked (n))
    (relation canary_eligible (n))
    (relation has_eligible_canary (f))
    (relation lane_stable (f))
    (relation lane_affinity (f))
    (relation lane_canary_ready (f))
    (relation lane_canary_fallback (f))

    ;; Stratum 0: unavailable/unhealthy backend causes
    (rule (canary_blocked ?n) (draining_node ?n))
    (rule (canary_blocked ?n) (drained_node ?n))
    (rule (canary_blocked ?n) (sleeping_node ?n))
    (rule (canary_blocked ?n) (quarantined_node ?n))
    (rule (canary_blocked ?n) (probe_unhealthy ?n))

    ;; Stratum 1: strictly healthy, non-draining, non-quarantined canary match
    (rule (canary_eligible ?n)
      (backend_node ?n)
      (target_match ?n)
      (not (canary_blocked ?n)))

    (rule (has_eligible_canary 1)
      (canary_eligible ?n))

    ;; Stratum 2: deterministic mutually-exclusive lane decision
    (rule (lane_stable 1)
      (flag_token 1)
      (not (canary_active 1)))

    (rule (lane_affinity 1)
      (canary_active 1)
      (sticky_pinned 1))

    (rule (lane_canary_ready 1)
      (canary_active 1)
      (not (sticky_pinned 1))
      (has_eligible_canary 1))

    (rule (lane_canary_fallback 1)
      (canary_active 1)
      (not (sticky_pinned 1))
      (not (has_eligible_canary 1)))

    (limits 4096 32768 131072)))

(def %traffic-canary-prog-mu (make-mutex 'ascent-traffic-canary-prog))
(def %traffic-canary-prog-box (make-atomic-box #f))

(def (%get-traffic-canary-program)
  (or (atomic-box-ref %traffic-canary-prog-box (memory-order acquire))
      (with-owned-mutex-wait %traffic-canary-prog-mu
        (or (atomic-box-ref %traffic-canary-prog-box (memory-order acquire))
            (let ((p (%make-traffic-canary-program)))
              (atomic-box-set! %traffic-canary-prog-box p (memory-order release))
              p)))))

;; ============================================================================
;; 2. Compiled Stratified Datalog Kernel: Priority & Fairness Admission
;; ============================================================================
(def (%make-traffic-admission-program)
  (relational-program
    ;; Base EDB relations (scalar integers)
    (relation flag_token (f) '())
    (relation prio_critical (f) '())
    (relation prio_sheddable (f) '())
    (relation prio_standard (f) '())
    (relation has_token (f) '())
    (relation over_shed_limit (f) '())
    (relation forbid_shed_critical (f) '())
    (relation bad_bounds (f) '())

    ;; Derived IDB relations
    (relation reject_bounds (f))
    (relation reject_rate_limit (f))
    (relation reject_priority_shed (f))
    (relation critical_protected (f))
    (relation admit_request (f))

    ;; Stratum 0: bounds failure
    (rule (reject_bounds 1)
      (bad_bounds 1))

    ;; Stratum 1: rate-limit (429) & priority load-shed (503, sheddable ONLY!)
    (rule (reject_rate_limit 1)
      (flag_token 1)
      (not (bad_bounds 1))
      (not (has_token 1)))

    (rule (reject_priority_shed 1)
      (prio_sheddable 1)
      (over_shed_limit 1)
      (has_token 1)
      (not (bad_bounds 1)))

    (rule (critical_protected 1)
      (prio_critical 1)
      (forbid_shed_critical 1)
      (has_token 1)
      (not (bad_bounds 1)))

    ;; Stratum 2: final admission iff zero rejections
    (rule (admit_request 1)
      (flag_token 1)
      (not (reject_bounds 1))
      (not (reject_rate_limit 1))
      (not (reject_priority_shed 1)))

    (limits 4096 32768 131072)))

(def %traffic-admit-prog-mu (make-mutex 'ascent-traffic-admit-prog))
(def %traffic-admit-prog-box (make-atomic-box #f))

(def (%get-traffic-admission-program)
  (or (atomic-box-ref %traffic-admit-prog-box (memory-order acquire))
      (with-owned-mutex-wait %traffic-admit-prog-mu
        (or (atomic-box-ref %traffic-admit-prog-box (memory-order acquire))
            (let ((p (%make-traffic-admission-program)))
              (atomic-box-set! %traffic-admit-prog-box p (memory-order release))
              p)))))

;; ============================================================================
;; 3. Helpers & Public Pure-Scheme Ascent Cross-Oracles
;; ============================================================================
(def (%exact-int-in? x lo hi)
  (and (integer? x) (exact? x) (>= x lo) (<= x hi)))

;; Strict printable ASCII target string check: rejects CR, LF, NUL, or control chars
;; (prevents HTTP response header splitting / log injection via canary target names).
(def (traffic-safe-target-string? s)
  (and (string? s)
       (<= (string-length s) 256)
       (let ((len (string-length s)))
         (let lp ((i 0))
           (if (fx>= i len)
             #t
             (let ((c (char->integer (string-ref s i))))
               (if (and (fx>= c 33) (fx<= c 126))
                 (lp (fx+ i 1))
                 #f)))))))

(def (%ints->tuples xs)
  (let lp ((rest xs) (acc '()))
    (if (null? rest)
      (reverse acc)
      (let ((x (car rest)))
        (lp (cdr rest)
            (if (and (integer? x) (exact? x) (>= x 0))
              (cons (list x) acc)
              acc))))))

(def (%insert-int x sorted)
  (cond ((null? sorted) (list x))
        ((< x (car sorted)) (cons x sorted))
        ((= x (car sorted)) sorted)
        (else (cons (car sorted) (%insert-int x (cdr sorted))))))

(def (%query-int-col res rel)
  (let ((rows (relational-program-query res rel)))
    (let lp ((xs rows) (acc '()))
      (if (null? xs)
        acc
        (lp (cdr xs) (%insert-int (car (car xs)) acc))))))

(def (%query-nonempty? res rel)
  (pair? (relational-program-query res rel)))

;; Evaluate Canary Target Eligibility & Deterministic Lane Decision via Ascent.
;; Parameters:
;;   backend-idxs     : list of non-negative exact backend indices
;;   matched-idxs     : subset of backend indices matching the canary target
;;   draining-idxs    : draining backend indices
;;   drained-idxs     : drained backend indices
;;   sleeping-idxs    : sleeping backend indices
;;   quarantined-idxs : quarantined backend indices
;;   unhealthy-idxs   : probe-unhealthy backend indices
;;   weight           : integer canary weight in [0, 100]
;;   target-nonempty? : boolean
;;   sticky-pinned?   : boolean
(def (ascent-verify-traffic-canary-plan
       backend-idxs matched-idxs draining-idxs drained-idxs
       sleeping-idxs quarantined-idxs unhealthy-idxs
       weight target-nonempty? sticky-pinned?)
  (let* ((active? (and (%exact-int-in? weight 1 100) target-nonempty?))
         (prog    (%get-traffic-canary-program))
         (sess    (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((flag_token       . ((1)))
        (backend_node     . ,(%ints->tuples backend-idxs))
        (target_match     . ,(%ints->tuples matched-idxs))
        (draining_node    . ,(%ints->tuples draining-idxs))
        (drained_node     . ,(%ints->tuples drained-idxs))
        (sleeping_node    . ,(%ints->tuples sleeping-idxs))
        (quarantined_node . ,(%ints->tuples quarantined-idxs))
        (probe_unhealthy  . ,(%ints->tuples unhealthy-idxs))
        (canary_active    . ,(if active? '((1)) '()))
        (sticky_pinned    . ,(if sticky-pinned? '((1)) '()))))
    (let* ((res       (relational-program-session-run sess))
           (eligible  (%query-int-col res 'canary_eligible))
           (blocked   (%query-int-col res 'canary_blocked))
           (lane      (cond ((%query-nonempty? res 'lane_stable)          "stable")
                            ((%query-nonempty? res 'lane_affinity)        "affinity-pinned")
                            ((%query-nonempty? res 'lane_canary_ready)    "canary-ready")
                            (else                                         "stable-canary-fallback"))))
      `((lane            . ,lane)
        (canary-eligible . ,eligible)
        (canary-blocked  . ,blocked)
        (canary-ready    . ,(string=? lane "canary-ready"))))))

;; Evaluate Priority & Fairness Request Admission via Ascent.
;; Parameters:
;;   priority            : "critical" | "standard" | "sheddable"
;;   has-token?          : boolean (from per-tenant token bucket)
;;   cluster-inflight    : exact non-negative integer
;;   max-shed-inflight   : exact integer in [0, 1024]
;;   tenant-max-rpm      : exact integer in [1, 1000000]
;;   tenant-burst        : exact integer in [1, 10000]
;;   canary-weight       : exact integer in [0, 100]
;;   forbid-shed-crit?   : boolean
(def (ascent-verify-traffic-admission
       priority has-token? cluster-inflight max-shed-inflight
       tenant-max-rpm tenant-burst canary-weight forbid-shed-crit?)
  (let* ((bounds-ok? (and (%exact-int-in? canary-weight 0 100)
                          (%exact-int-in? max-shed-inflight 0 1024)
                          (%exact-int-in? tenant-max-rpm 1 1000000)
                          (%exact-int-in? tenant-burst 1 10000)
                          (integer? cluster-inflight) (exact? cluster-inflight)
                          (>= cluster-inflight 0)
                          (boolean? forbid-shed-crit?)))
         (p-crit?    (and (string? priority) (string=? priority "critical")))
         (p-shed?    (and (string? priority) (string=? priority "sheddable")))
         (p-std?     (not (or p-crit? p-shed?)))
         (over-shed? (and bounds-ok? (>= cluster-inflight max-shed-inflight)))
         (prog       (%get-traffic-admission-program))
         (sess       (relational-open-program-session prog)))
    (relational-program-transaction!
      sess
      `((flag_token           . ((1)))
        (prio_critical        . ,(if p-crit? '((1)) '()))
        (prio_sheddable       . ,(if p-shed? '((1)) '()))
        (prio_standard        . ,(if p-std?  '((1)) '()))
        (has_token            . ,(if has-token? '((1)) '()))
        (over_shed_limit      . ,(if over-shed? '((1)) '()))
        (forbid_shed_critical . ,(if forbid-shed-crit? '((1)) '()))
        (bad_bounds           . ,(if bounds-ok? '() '((1))))))
    (let* ((res       (relational-program-session-run sess))
           (admitted? (%query-nonempty? res 'admit_request))
           (rej-b?    (%query-nonempty? res 'reject_bounds))
           (rej-rl?   (%query-nonempty? res 'reject_rate_limit))
           (rej-sh?   (%query-nonempty? res 'reject_priority_shed))
           (crit-p?   (%query-nonempty? res 'critical_protected))
           (reason    (cond (rej-b?  "invalid_governance_bounds")
                            (rej-rl? "cluster_tenant_rate_limited")
                            (rej-sh? "priority_load_shed")
                            (else    "admitted")))
           (status    (cond (rej-b?  400)
                            (rej-rl? 429)
                            (rej-sh? 503)
                            (else    200))))
      `((admitted           . ,admitted?)
        (status             . ,status)
        (reason             . ,reason)
        (critical-protected . ,crit-p?)
        (rate-limited       . ,rej-rl?)
        (priority-shed      . ,rej-sh?)))))
