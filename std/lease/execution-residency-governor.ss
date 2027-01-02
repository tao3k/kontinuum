;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/std/lease/execution-residency-governor
;;; Feature: ExecutionResidencyGovernor (`REQ-DELC-57`)
;;;
;;; Pure-Scheme `:clan/poo` + tracked CLOS-MOP execution residency governor
;;; unifying decode, blind actuator, inference engine, Tier-2 DRAM bank,
;;; Epistemic Arena, and `ADR-0244` super-physical drivers under one
;;; C4-linearized 5-mode hierarchy:
;;;   `zero-gpu-reclaim-bypass > fail-closed-breaker-deny >
;;;    pressure-contracted-execution > platform-bounded-execution >
;;;    full-platform-execution`
;;;
;;; Also provides a multi-platform generational logical device handle ledger
;;; (`device-handle-pool`) tracking buffer/weight/PSO handles against the
;;; active `ExecutionPlatformBase.` ceilings with ABA/UAF generation fencing
;;; and deterministic free-list recycling (ZERO new C/FFI bindings).
;;;
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw `mutex-lock!`,
;;; ZERO `server/` imports, ZERO `thread-sleep!`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ .o .call)
        (only-in :clan/poo/mop .defgeneric prototype)
        (only-in :tao3k/kontinuum/std/protocols/objects defmethod/tracked)
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-dual-channel-guard
                 clos-dispatch-guard-coherent?)
        (only-in "slice-residency-governor.ss"
                 slice-residency-state)
        :tao3k/kontinuum/std/contracts/execution-platform-port-capability)

(export
  ;; C4-linearized `:clan/poo` policy hierarchy
  ExecutionResidencyBase.
  ExecutionResidencyPolicy.
  DefaultExecutionResidencyPolicy.
  ;; Tracked CLOS-MOP generic operations
  exec-residency-mode exec-residency-mode$clos-generic
  exec-residency-decode-wave-admit? exec-residency-decode-wave-admit?$clos-generic
  exec-residency-decode-gamma exec-residency-decode-gamma$clos-generic
  exec-residency-prewarm-admit? exec-residency-prewarm-admit?$clos-generic
  exec-residency-engine-batch-admit? exec-residency-engine-batch-admit?$clos-generic
  exec-residency-dram-restore-admit? exec-residency-dram-restore-admit?$clos-generic
  exec-residency-dram-reclaim-admit? exec-residency-dram-reclaim-admit?$clos-generic
  exec-residency-mcone-stratum-width exec-residency-mcone-stratum-width$clos-generic
  exec-residency-think-step-budget exec-residency-think-step-budget$clos-generic
  exec-residency-ticket-wait-continue? exec-residency-ticket-wait-continue?$clos-generic
  ;; Live state adapter & dual-channel guarded dispatch helpers
  execution-residency-state
  exec-residency-mode-guarded
  exec-residency-dram-reclaim-admit-guarded?
  exec-residency-current-decode-wave-admit?
  exec-residency-current-decode-gamma
  exec-residency-current-prewarm-admit?
  exec-residency-current-engine-batch-admit?
  exec-residency-current-dram-restore-admit?
  exec-residency-current-mcone-stratum-width
  exec-residency-current-think-step-budget
  exec-residency-current-ticket-wait-continue?
  ;; Multi-platform generational device handle pool (pure Scheme, 0 FFI)
  (struct-out device-handle-token)
  (struct-out device-handle-pool)
  new-device-handle-pool
  device-handle-pool-acquire-buf!
  device-handle-pool-release-buf!
  device-handle-pool-valid-token?
  device-handle-pool-bind-weight!
  device-handle-pool-resolve-pso!
  device-handle-pool-stats
  ;; Lock-free atomic telemetry & prototype
  execution-residency-telemetry-snapshot
  execution-residency-telemetry-reset!
  ExecutionResidencyGovernorProto.)

(declare (block) (standard-bindings) (extended-bindings))

;; ============================================================================
;; 1. Lock-Free Telemetry Counters (`:std/sync/atomic`)
;; ============================================================================

(def *exec-res-decode-denials-b*   (make-atomic-fxbox 0))
(def *exec-res-prewarm-skips-b*    (make-atomic-fxbox 0))
(def *exec-res-engine-denials-b*   (make-atomic-fxbox 0))
(def *exec-res-restore-denials-b*  (make-atomic-fxbox 0))
(def *exec-res-mcone-denials-b*    (make-atomic-fxbox 0))
(def *exec-res-think-clamps-b*     (make-atomic-fxbox 0))
(def *exec-res-wait-aborts-b*      (make-atomic-fxbox 0))
(def *exec-res-reclaim-bypasses-b* (make-atomic-fxbox 0))

(def (%inc! bx)
  (atomic-fxbox-fetch-add! bx 1 (memory-order relaxed)))

(def (execution-residency-telemetry-snapshot)
  (list (cons 'decode-denials   (atomic-fxbox-ref *exec-res-decode-denials-b*   (memory-order acquire)))
        (cons 'prewarm-skips    (atomic-fxbox-ref *exec-res-prewarm-skips-b*    (memory-order acquire)))
        (cons 'engine-denials   (atomic-fxbox-ref *exec-res-engine-denials-b*   (memory-order acquire)))
        (cons 'restore-denials  (atomic-fxbox-ref *exec-res-restore-denials-b*  (memory-order acquire)))
        (cons 'mcone-denials    (atomic-fxbox-ref *exec-res-mcone-denials-b*    (memory-order acquire)))
        (cons 'think-clamps     (atomic-fxbox-ref *exec-res-think-clamps-b*     (memory-order acquire)))
        (cons 'wait-aborts      (atomic-fxbox-ref *exec-res-wait-aborts-b*      (memory-order acquire)))
        (cons 'reclaim-bypasses (atomic-fxbox-ref *exec-res-reclaim-bypasses-b* (memory-order acquire)))))

(def (execution-residency-telemetry-reset!)
  (atomic-fxbox-set! *exec-res-decode-denials-b*   0 (memory-order release))
  (atomic-fxbox-set! *exec-res-prewarm-skips-b*    0 (memory-order release))
  (atomic-fxbox-set! *exec-res-engine-denials-b*   0 (memory-order release))
  (atomic-fxbox-set! *exec-res-restore-denials-b*  0 (memory-order release))
  (atomic-fxbox-set! *exec-res-mcone-denials-b*    0 (memory-order release))
  (atomic-fxbox-set! *exec-res-think-clamps-b*     0 (memory-order release))
  (atomic-fxbox-set! *exec-res-wait-aborts-b*      0 (memory-order release))
  (atomic-fxbox-set! *exec-res-reclaim-bypasses-b* 0 (memory-order release))
  (void))

;; ============================================================================
;; 2. C4-Linearized `:clan/poo` Policy Hierarchy + Tracked CLOS-MOP Generics
;; ============================================================================

(.def (ExecutionResidencyBase. self [])
  l1-gamma-cap:        8
  l2-gamma-cap:        2
  l1-mcone-width-cap:  4
  l2-mcone-width-cap:  2
  l3-mcone-width-cap:  1
  l2-think-floor:      32
  l3-think-cap:        16
  max-coop-yields:     4096)

(.def (ExecutionResidencyPolicy. self [ExecutionResidencyBase.])
  policy-tag: 'execution-residency-policy)

(.def (DefaultExecutionResidencyPolicy. self [ExecutionResidencyPolicy.])
  policy-tag: 'default-execution-residency-policy)

(def (%clamp-lvl (lvl : :fixnum)) => :fixnum
  (cond ((fx<= lvl 0) 0)
        ((fx>= lvl 3) 3)
        (else lvl)))

(.defgeneric exec-residency-mode (policy admit-gpu? mem-admit? plvl zero-gpu?))
(.defgeneric exec-residency-decode-wave-admit? (policy admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-decode-gamma (policy req-gamma admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-prewarm-admit? (policy admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-engine-batch-admit? (policy admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-dram-restore-admit? (policy admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-dram-reclaim-admit? (policy admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-mcone-stratum-width (policy req-width admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-think-step-budget (policy req-steps admit-gpu? mem-admit? plvl))
(.defgeneric exec-residency-ticket-wait-continue? (policy admit-gpu? mem-admit? plvl yield-count max-yields))

(defmethod/tracked (exec-residency-mode (p (prototype ExecutionResidencyBase.))
                                        admit-gpu? mem-admit? plvl zero-gpu?)
  (let ((lvl (%clamp-lvl plvl)))
    (cond
      (zero-gpu?                               'zero-gpu-reclaim-bypass)
      ((or (not admit-gpu?) (not mem-admit?))  'fail-closed-breaker-deny)
      ((fx>= lvl 2)                            'pressure-contracted-execution)
      ((fx= lvl 1)                             'platform-bounded-execution)
      (else                                    'full-platform-execution))))

(defmethod/tracked (exec-residency-decode-wave-admit? (p (prototype ExecutionResidencyBase.))
                                                      admit-gpu? mem-admit? plvl)
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl plvl) 3)))

(defmethod/tracked (exec-residency-decode-gamma (p (prototype ExecutionResidencyBase.))
                                                req-gamma admit-gpu? mem-admit? plvl)
  (let* ((rg   (fxmax 0 req-gamma))
         (pg   (platform-max-gamma-cap))
         (base (fxmin rg pg))
         (lvl  (%clamp-lvl plvl)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?) (fx>= lvl 3)) 0)
      ((fx= lvl 2) (fxmin base (:- (.@ p l2-gamma-cap) :fixnum)))
      ((fx= lvl 1) (fxmin base (:- (.@ p l1-gamma-cap) :fixnum)))
      (else base))))

(defmethod/tracked (exec-residency-prewarm-admit? (p (prototype ExecutionResidencyBase.))
                                                  admit-gpu? mem-admit? plvl)
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl plvl) 2)))

(defmethod/tracked (exec-residency-engine-batch-admit? (p (prototype ExecutionResidencyBase.))
                                                       admit-gpu? mem-admit? plvl)
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl plvl) 3)))

(defmethod/tracked (exec-residency-dram-restore-admit? (p (prototype ExecutionResidencyBase.))
                                                       admit-gpu? mem-admit? plvl)
  (and admit-gpu? mem-admit? (fx< (%clamp-lvl plvl) 3)))

;; HBM -> DRAM offload, pool trim, sequence destroy, and arena free are
;; unconditionally breaker-immune so memory pressure can always drain safely.
(defmethod/tracked (exec-residency-dram-reclaim-admit? (p (prototype ExecutionResidencyBase.))
                                                       _admit-gpu? _mem-admit? _plvl)
  (%inc! *exec-res-reclaim-bypasses-b*)
  #t)

(defmethod/tracked (exec-residency-mcone-stratum-width (p (prototype ExecutionResidencyBase.))
                                                       req-width admit-gpu? mem-admit? plvl)
  (let ((rw  (fxmax 0 req-width))
        (lvl (%clamp-lvl plvl)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?)) 0)
      ((fx>= lvl 3) (fxmin rw (:- (.@ p l3-mcone-width-cap) :fixnum)))
      ((fx= lvl 2)  (fxmin rw (:- (.@ p l2-mcone-width-cap) :fixnum)))
      ((fx= lvl 1)  (fxmin rw (:- (.@ p l1-mcone-width-cap) :fixnum)))
      (else rw))))

(defmethod/tracked (exec-residency-think-step-budget (p (prototype ExecutionResidencyBase.))
                                                     req-steps admit-gpu? mem-admit? plvl)
  (let ((rs  (fxmax 0 req-steps))
        (lvl (%clamp-lvl plvl)))
    (cond
      ((or (not admit-gpu?) (not mem-admit?)) 0)
      ((fx>= lvl 3) (fxmin rs (:- (.@ p l3-think-cap) :fixnum)))
      ((fx= lvl 2)  (fxmin rs (fxmax (:- (.@ p l2-think-floor) :fixnum) (fxquotient rs 2))))
      (else rs))))

(defmethod/tracked (exec-residency-ticket-wait-continue? (p (prototype ExecutionResidencyBase.))
                                                         admit-gpu? mem-admit? plvl yield-count max-yields)
  (let* ((cap (if (and (fixnum? max-yields) (fx> max-yields 0))
                max-yields
                (:- (.@ p max-coop-yields) :fixnum)))
         (ok? (and admit-gpu? mem-admit? (fx< (%clamp-lvl plvl) 3) (fx< yield-count cap))))
    ok?))

;; ============================================================================
;; 3. Live Residency State Adapter & Dual-Channel `Std.Protocols.DispatchGuard`
;; ============================================================================

;; Dual-channel `(clos-epoch-box-for, object-revision)` guards over all 10
;; tracked CLOS-MOP generics: any custom policy, `defmethod/tracked`, OR raw
;; `.defmethod` extension immediately invalidates coherence and falls back to
;; full CLOS-MOP dispatch.
(def %er-guard-mode           (make-clos-dual-channel-guard 'exec-residency-mode exec-residency-mode$clos-generic))
(def %er-guard-decode-admit   (make-clos-dual-channel-guard 'exec-residency-decode-wave-admit? exec-residency-decode-wave-admit?$clos-generic))
(def %er-guard-decode-gamma   (make-clos-dual-channel-guard 'exec-residency-decode-gamma exec-residency-decode-gamma$clos-generic))
(def %er-guard-prewarm-admit  (make-clos-dual-channel-guard 'exec-residency-prewarm-admit? exec-residency-prewarm-admit?$clos-generic))
(def %er-guard-engine-admit   (make-clos-dual-channel-guard 'exec-residency-engine-batch-admit? exec-residency-engine-batch-admit?$clos-generic))
(def %er-guard-restore-admit  (make-clos-dual-channel-guard 'exec-residency-dram-restore-admit? exec-residency-dram-restore-admit?$clos-generic))
(def %er-guard-reclaim-admit  (make-clos-dual-channel-guard 'exec-residency-dram-reclaim-admit? exec-residency-dram-reclaim-admit?$clos-generic))
(def %er-guard-mcone-width    (make-clos-dual-channel-guard 'exec-residency-mcone-stratum-width exec-residency-mcone-stratum-width$clos-generic))
(def %er-guard-think-budget   (make-clos-dual-channel-guard 'exec-residency-think-step-budget exec-residency-think-step-budget$clos-generic))
(def %er-guard-wait-continue  (make-clos-dual-channel-guard 'exec-residency-ticket-wait-continue? exec-residency-ticket-wait-continue?$clos-generic))

(def (%er-default-guarded? pol guard) => :boolean
  (and (eq? pol DefaultExecutionResidencyPolicy.)
       (clos-dispatch-guard-coherent? guard)))

(def (exec-residency-mode-guarded pol admit-gpu? mem-admit? plvl zero-gpu?)
  (if (%er-default-guarded? pol %er-guard-mode)
    (let ((lvl (%clamp-lvl plvl)))
      (cond
        (zero-gpu?                               'zero-gpu-reclaim-bypass)
        ((or (not admit-gpu?) (not mem-admit?))  'fail-closed-breaker-deny)
        ((fx>= lvl 2)                            'pressure-contracted-execution)
        ((fx= lvl 1)                             'platform-bounded-execution)
        (else                                    'full-platform-execution)))
    (exec-residency-mode pol admit-gpu? mem-admit? plvl zero-gpu?)))

(def (exec-residency-dram-reclaim-admit-guarded? pol admit-gpu? mem-admit? plvl) => :boolean
  (if (%er-default-guarded? pol %er-guard-reclaim-admit)
    (begin (%inc! *exec-res-reclaim-bypasses-b*) #t)
    (if (exec-residency-dram-reclaim-admit? pol admit-gpu? mem-admit? plvl) #t #f)))

;; Adapts `slice-residency-state` (`(values admit-gpu? plvl mem-admit?)`)
;; into canonical `(values admit-gpu? mem-admit? plvl)`.
(def (execution-residency-state)
  (let-values (((admit-gpu? plvl mem-admit?) (slice-residency-state)))
    (values admit-gpu? mem-admit? plvl)))

(def (exec-residency-current-decode-wave-admit? (pol DefaultExecutionResidencyPolicy.)) => :boolean
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((ok? (if (%er-default-guarded? pol %er-guard-decode-admit)
                 (and ag? ma? (fx< (%clamp-lvl plvl) 3))
                 (if (exec-residency-decode-wave-admit? pol ag? ma? plvl) #t #f))))
      (unless ok? (%inc! *exec-res-decode-denials-b*))
      ok?)))

(def (exec-residency-current-decode-gamma (req-gamma : :fixnum)
                                       (pol DefaultExecutionResidencyPolicy.)) => :fixnum
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (if (%er-default-guarded? pol %er-guard-decode-gamma)
      (let* ((rg   (fxmax 0 req-gamma))
             (pg   (platform-max-gamma-cap))
             (base (fxmin rg pg))
             (lvl  (%clamp-lvl plvl)))
        (cond
          ((or (not ag?) (not ma?) (fx>= lvl 3)) 0)
          ((fx= lvl 2) (fxmin base (:- (.@ pol l2-gamma-cap) :fixnum)))
          ((fx= lvl 1) (fxmin base (:- (.@ pol l1-gamma-cap) :fixnum)))
          (else base)))
      (:- (exec-residency-decode-gamma pol req-gamma ag? ma? plvl) :fixnum))))

(def (exec-residency-current-prewarm-admit? (pol DefaultExecutionResidencyPolicy.)) => :boolean
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((ok? (if (%er-default-guarded? pol %er-guard-prewarm-admit)
                 (and ag? ma? (fx< (%clamp-lvl plvl) 2))
                 (if (exec-residency-prewarm-admit? pol ag? ma? plvl) #t #f))))
      (unless ok? (%inc! *exec-res-prewarm-skips-b*))
      ok?)))

(def (exec-residency-current-engine-batch-admit? (pol DefaultExecutionResidencyPolicy.)) => :boolean
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((ok? (if (%er-default-guarded? pol %er-guard-engine-admit)
                 (and ag? ma? (fx< (%clamp-lvl plvl) 3))
                 (if (exec-residency-engine-batch-admit? pol ag? ma? plvl) #t #f))))
      (unless ok? (%inc! *exec-res-engine-denials-b*))
      ok?)))

(def (exec-residency-current-dram-restore-admit? (pol DefaultExecutionResidencyPolicy.)) => :boolean
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((ok? (if (%er-default-guarded? pol %er-guard-restore-admit)
                 (and ag? ma? (fx< (%clamp-lvl plvl) 3))
                 (if (exec-residency-dram-restore-admit? pol ag? ma? plvl) #t #f))))
      (unless ok? (%inc! *exec-res-restore-denials-b*))
      ok?)))

(def (exec-residency-current-mcone-stratum-width (req-width : :fixnum)
                                              (pol DefaultExecutionResidencyPolicy.)) => :fixnum
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((w (if (%er-default-guarded? pol %er-guard-mcone-width)
               (let ((rw  (fxmax 0 req-width))
                     (lvl (%clamp-lvl plvl)))
                 (cond
                   ((or (not ag?) (not ma?)) 0)
                   ((fx>= lvl 3) (fxmin rw (:- (.@ pol l3-mcone-width-cap) :fixnum)))
                   ((fx= lvl 2)  (fxmin rw (:- (.@ pol l2-mcone-width-cap) :fixnum)))
                   ((fx= lvl 1)  (fxmin rw (:- (.@ pol l1-mcone-width-cap) :fixnum)))
                   (else rw)))
               (:- (exec-residency-mcone-stratum-width pol req-width ag? ma? plvl) :fixnum))))
      (when (and (fx> req-width 0) (fx= w 0))
        (%inc! *exec-res-mcone-denials-b*))
      w)))

(def (exec-residency-current-think-step-budget (req-steps : :fixnum)
                                            (pol DefaultExecutionResidencyPolicy.)) => :fixnum
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((b (if (%er-default-guarded? pol %er-guard-think-budget)
               (let ((rs  (fxmax 0 req-steps))
                     (lvl (%clamp-lvl plvl)))
                 (cond
                   ((or (not ag?) (not ma?)) 0)
                   ((fx>= lvl 3) (fxmin rs (:- (.@ pol l3-think-cap) :fixnum)))
                   ((fx= lvl 2)  (fxmin rs (fxmax (:- (.@ pol l2-think-floor) :fixnum) (fxquotient rs 2))))
                   (else rs)))
               (:- (exec-residency-think-step-budget pol req-steps ag? ma? plvl) :fixnum))))
      (when (fx< b req-steps)
        (%inc! *exec-res-think-clamps-b*))
      b)))

(def (exec-residency-current-ticket-wait-continue? (yield-count : :fixnum)
                                                (max-yields : :fixnum := 0)
                                                (pol DefaultExecutionResidencyPolicy.)) => :boolean
  (let-values (((ag? ma? plvl) (execution-residency-state)))
    (let ((ok? (if (%er-default-guarded? pol %er-guard-wait-continue)
                 (let ((cap (if (and (fixnum? max-yields) (fx> max-yields 0))
                              max-yields
                              (:- (.@ pol max-coop-yields) :fixnum))))
                   (and ag? ma? (fx< (%clamp-lvl plvl) 3) (fx< yield-count cap)))
                 (if (exec-residency-ticket-wait-continue? pol ag? ma? plvl yield-count max-yields) #t #f))))
      (unless ok? (%inc! *exec-res-wait-aborts-b*))
      ok?)))

;; ============================================================================
;; 4. Pure-Scheme Generational Logical Device Handle Pool (Zero C/FFI)
;; ============================================================================
;; Tracks logical buffer/weight/PSO allocations against the active platform's
;; POO capacity ceilings and provides lock-free COW generational recycling so
;; long-lived dual-track / MoE workloads recycle logical buffers with ABA/UAF
;; generation fencing instead of exhausting static actuator handle tables.

(defstruct device-handle-token
  ((slot-id    : :fixnum)
   (generation : :fixnum)
   (n-bytes    : :fixnum))
  transparent: #t
  final: #t)

(defstruct device-handle-pool
  ((platform        : :t)
   (state-b         : :t))     ;; atomic-box holding `#(next-buf free-list live-bufs live-w live-pso gen recycles denials slot-gens)`
  final: #t)

(def (%slot-gens-get (xs : :list) (sid : :fixnum)) => :fixnum
  (let lp ((cur xs))
    (cond
      ((null? cur) -1)
      ((fx= (:- (caar cur) :fixnum) sid) (:- (cdar cur) :fixnum))
      (else (lp (cdr cur))))))

(def (%slot-gens-put (xs : :list) (sid : :fixnum) (g : :fixnum)) => :list
  (let lp ((cur xs) (acc '()) (found? #f))
    (cond
      ((null? cur)
       (if found? (reverse acc) (cons (cons sid g) (reverse acc))))
      ((fx= (:- (caar cur) :fixnum) sid)
       (lp (cdr cur) (cons (cons sid g) acc) #t))
      (else
       (lp (cdr cur) (cons (car cur) acc) found?)))))

(def (new-device-handle-pool (plat #f))
  (let ((p (or plat (active-execution-platform))))
    (make-device-handle-pool
      p
      (make-atomic-box (vector 0 '() 0 0 0 1 0 0 '())))))

(def (%pool-record-denial! pool)
  (let ((sb (device-handle-pool-state-b pool)))
    (let lp ()
      (let* ((st  (atomic-box-ref sb (memory-order acquire)))
             (nxt (vector (vector-ref st 0) (vector-ref st 1) (vector-ref st 2)
                          (vector-ref st 3) (vector-ref st 4) (vector-ref st 5)
                          (vector-ref st 6) (fx+ (vector-ref st 7) 1)
                          (vector-ref st 8))))
        (unless (eq? (atomic-box-compare-and-swap! sb st nxt (memory-order acquire-release)) st)
          (lp))))))

;; Acquire a generational logical buffer token:
;;   - Fails closed (`#f`) under residency breaker OPEN / memory deny
;;   - Reuses recycled free-list slots matching `>= n-bytes` (with monotonic `gen + 1`)
;;   - Bounds fresh allocations strictly by `(platform-max-device-bufs plat)`
;;   - Updates `free-list`, `live-bufs`, `gen`, and `slot-gens` in ONE atomic CAS.
(def (device-handle-pool-acquire-buf! (pool : device-handle-pool) (n-bytes : :fixnum))
  (if (or (fx<= n-bytes 0) (not (exec-residency-current-decode-wave-admit?)))
    (begin (%pool-record-denial! pool) #f)
    (let* ((sb  (device-handle-pool-state-b pool))
           (cap (platform-max-device-bufs (device-handle-pool-platform pool))))
      (let lp ()
        (let* ((st    (atomic-box-ref sb (memory-order acquire)))
               (nextb (:- (vector-ref st 0) :fixnum))
               (flist (vector-ref st 1))
               (liveb (:- (vector-ref st 2) :fixnum))
               (livew (:- (vector-ref st 3) :fixnum))
               (livep (:- (vector-ref st 4) :fixnum))
               (gen   (:- (vector-ref st 5) :fixnum))
               (recyc (:- (vector-ref st 6) :fixnum))
               (den   (:- (vector-ref st 7) :fixnum))
               (sgens (:- (vector-ref st 8) :list)))
          (let find-fit ((xs flist) (acc '()))
            (cond
              ((pair? xs)
               (let* ((ent  (car xs))
                      (esid (:- (car ent) :fixnum))
                      (esz  (:- (cdr ent) :fixnum)))
                 (if (fx>= esz n-bytes)
                   (let* ((rem (append (reverse acc) (cdr xs)))
                          (ng  (fx+ gen 1))
                          (nxt (vector nextb rem (fx+ liveb 1) livew livep ng (fx+ recyc 1) den
                                       (%slot-gens-put sgens esid ng))))
                     (if (eq? (atomic-box-compare-and-swap! sb st nxt (memory-order acquire-release)) st)
                       (make-device-handle-token esid ng esz)
                       (lp)))
                   (find-fit (cdr xs) (cons ent acc)))))
              ((fx>= nextb cap)
               (%pool-record-denial! pool)
               #f)
              (else
               (let* ((ng  (fx+ gen 1))
                      (nxt (vector (fx+ nextb 1) flist (fx+ liveb 1) livew livep ng recyc den
                                   (%slot-gens-put sgens nextb ng))))
                 (if (eq? (atomic-box-compare-and-swap! sb st nxt (memory-order acquire-release)) st)
                   (make-device-handle-token nextb ng n-bytes)
                   (lp)))))))))))

;; Release a generational token back into the free list (100% breaker-immune!).
;; Verifies a strictly positive live generation (`tgen > 0 && cur == tgen`) and
;; clears `slot-gens[sid] := 0` (strict free-slot sentinel) inside the SAME
;; atomic CAS as `free-list` and `live-bufs`, closing concurrent double-release
;; and freed-generation forgery TOCTOU windows.
(def (device-handle-pool-release-buf! (pool : device-handle-pool) (tok : device-handle-token)) => :boolean
  (let ((sid  (device-handle-token-slot-id tok))
        (tgen (device-handle-token-generation tok))
        (sb   (device-handle-pool-state-b pool)))
    (if (fx<= tgen 0)
      #f
      (let lp ()
        (let* ((st    (atomic-box-ref sb (memory-order acquire)))
               (sgens (:- (vector-ref st 8) :list))
               (cur   (%slot-gens-get sgens sid)))
          (if (or (fx<= cur 0) (not (fx= cur tgen)))
            #f
            (let* ((nextb (:- (vector-ref st 0) :fixnum))
                   (flist (vector-ref st 1))
                   (liveb (:- (vector-ref st 2) :fixnum))
                   (livew (:- (vector-ref st 3) :fixnum))
                   (livep (:- (vector-ref st 4) :fixnum))
                   (gen   (:- (vector-ref st 5) :fixnum))
                   (recyc (:- (vector-ref st 6) :fixnum))
                   (den   (:- (vector-ref st 7) :fixnum))
                   (ng    (fx+ gen 1))
                   (nxt   (vector nextb
                                  (cons (cons sid (device-handle-token-n-bytes tok)) flist)
                                  (fxmax 0 (fx- liveb 1))
                                  livew livep ng recyc den
                                  (%slot-gens-put sgens sid 0))))
              (if (eq? (atomic-box-compare-and-swap! sb st nxt (memory-order acquire-release)) st)
                #t
                (lp)))))))))

(def (device-handle-pool-valid-token? (pool : device-handle-pool) (tok : device-handle-token)) => :boolean
  (let ((tgen (device-handle-token-generation tok)))
    (if (fx<= tgen 0)
      #f
      (let* ((st    (atomic-box-ref (device-handle-pool-state-b pool) (memory-order acquire)))
             (sgens (:- (vector-ref st 8) :list))
             (cur   (%slot-gens-get sgens (device-handle-token-slot-id tok))))
        (and (fx> cur 0) (fx= cur tgen))))))

(def (device-handle-pool-bind-weight! (pool : device-handle-pool)) => :fixnum
  (if (not (exec-residency-current-decode-wave-admit?))
    (begin (%pool-record-denial! pool) -1)
    (let* ((sb  (device-handle-pool-state-b pool))
           (cap (platform-max-weight-bindings (device-handle-pool-platform pool))))
      (let lp ()
        (let* ((st    (atomic-box-ref sb (memory-order acquire)))
               (livew (:- (vector-ref st 3) :fixnum)))
          (if (fx>= livew cap)
            (begin (%pool-record-denial! pool) -1)
            (let ((nxt (vector (vector-ref st 0) (vector-ref st 1) (vector-ref st 2)
                               (fx+ livew 1) (vector-ref st 4) (vector-ref st 5)
                               (vector-ref st 6) (vector-ref st 7) (vector-ref st 8))))
              (if (eq? (atomic-box-compare-and-swap! sb st nxt (memory-order acquire-release)) st)
                livew
                (lp)))))))))

(def (device-handle-pool-resolve-pso! (pool : device-handle-pool)) => :fixnum
  (if (not (exec-residency-current-decode-wave-admit?))
    (begin (%pool-record-denial! pool) -1)
    (let* ((sb  (device-handle-pool-state-b pool))
           (cap (platform-max-dyn-psos (device-handle-pool-platform pool))))
      (let lp ()
        (let* ((st    (atomic-box-ref sb (memory-order acquire)))
               (livep (:- (vector-ref st 4) :fixnum)))
          (if (fx>= livep cap)
            (begin (%pool-record-denial! pool) -1)
            (let ((nxt (vector (vector-ref st 0) (vector-ref st 1) (vector-ref st 2)
                               (vector-ref st 3) (fx+ livep 1) (vector-ref st 5)
                               (vector-ref st 6) (vector-ref st 7) (vector-ref st 8))))
              (if (eq? (atomic-box-compare-and-swap! sb st nxt (memory-order acquire-release)) st)
                livep
                (lp)))))))))

(def (device-handle-pool-stats (pool : device-handle-pool))
  (let ((st (atomic-box-ref (device-handle-pool-state-b pool) (memory-order acquire))))
    (list (cons 'allocated-bufs (vector-ref st 0))
          (cons 'free-bufs      (length (vector-ref st 1)))
          (cons 'live-bufs      (vector-ref st 2))
          (cons 'live-weights   (vector-ref st 3))
          (cons 'live-psos      (vector-ref st 4))
          (cons 'generation     (vector-ref st 5))
          (cons 'recycles       (vector-ref st 6))
          (cons 'denials        (vector-ref st 7)))))

;; ============================================================================
;; 5. Canonical POO Governor Prototype
;; ============================================================================

(.def ExecutionResidencyGovernorProto.
  feature-name:        'execution-residency-governor
  policy:              DefaultExecutionResidencyPolicy.
  live-state:          execution-residency-state
  mode:                exec-residency-mode-guarded
  decode-wave-admit?:  exec-residency-current-decode-wave-admit?
  decode-gamma:        exec-residency-current-decode-gamma
  prewarm-admit?:      exec-residency-current-prewarm-admit?
  engine-batch-admit?: exec-residency-current-engine-batch-admit?
  dram-restore-admit?: exec-residency-current-dram-restore-admit?
  mcone-stratum-width: exec-residency-current-mcone-stratum-width
  think-step-budget:   exec-residency-current-think-step-budget
  ticket-wait-cont?:   exec-residency-current-ticket-wait-continue?
  telemetry:           execution-residency-telemetry-snapshot
  reset-telemetry!:    execution-residency-telemetry-reset!)
