;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/scheduler-plane/scheduler-ingress-admit
;;; Feature: Native `:std/sync/mutex-guard` queue ingress, unwind-safe idle
;;;            and micro-coalescing wait, unwind-guaranteed `:std/sync/completion`
;;;            release-waiter posting, outside-lock exclusive and Continuation-VM
;;;            quantum draining, O(N) credit-conserved pending admission with
;;;            exception rollback, and abnormal-exit teardown draining.
;;;
;;; Converges directly onto Gerbil Scheme's native `:std/sync/*` primitives
;;; (`:std/sync/mutex-guard`, `:std/sync/completion`, `:std/sync/atomic`) with
;;; zero custom fan-out lock abstraction layer, zero `Any`/`:t`, and zero FFI.

(import :std/sync/atomic
        :std/sync/completion
        (only-in :tao3k/kontinuum/runtime/concurrency/features/adaptive-actor-supervisor/actor-types
                 with-completion-fifo-gate)
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/inference-engine/engine-runtime
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/residency/features/wave-arbiter/arbiter
        :tao3k/kontinuum/server/wire/http-json
        :tao3k/kontinuum/runtime/residency/features/serving-session-records/prefix-spines
        :tao3k/kontinuum/runtime/residency/features/scheduler-credit/credit
        :tao3k/kontinuum/server/scheduler-plane/scheduler-admission
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/prefill-coalescer
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/mode-selector
        :tao3k/kontinuum/server/scheduler-plane/online-profile-tuner
        :tao3k/kontinuum/runtime/residency/features/kv-tiering/tiering
        :tao3k/kontinuum/runtime/residency/features/memory-governor/governor
        :tao3k/kontinuum/server/wire/spec-pipeline
        :tao3k/kontinuum/server/scheduler-plane/features/continuation-session/rollback-engine
        :tao3k/kontinuum/runtime/concurrency/features/actor-executor/executor
        :tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/actor)

(export scheduler-complete-release-waiters!
        scheduler-admit-single-req-with-credit!
        scheduler-ingress-and-admit-step!
        scheduler-drain-pending-on-teardown!
        scheduler-ingress-guard-telemetry scheduler-ingress-admit-fault-count reset-scheduler-ingress-admit-fault-count!)

(def *scheduler-ingress-admit-fault-count* (make-atomic-fxbox 0))
(def (scheduler-ingress-admit-fault-count) => :fixnum (atomic-fxbox-ref *scheduler-ingress-admit-fault-count* (memory-order acquire)))
(def (reset-scheduler-ingress-admit-fault-count!) => :void (atomic-fxbox-set! *scheduler-ingress-admit-fault-count* 0 (memory-order release)) (void))
(def (%scheduler-ingress-admit-record-fault! _e) (atomic-fxbox-fetch-add! *scheduler-ingress-admit-fault-count* 1 (memory-order relaxed)) (void))

(def %ing-waiters-posted          (make-atomic-fxbox 0))
(def %ing-credit-rollbacks        (make-atomic-fxbox 0))
(def %ing-exclusive-outside-lock  (make-atomic-fxbox 0))
(def %ing-teardown-drains         (make-atomic-fxbox 0))

(def (scheduler-ingress-guard-telemetry) => :list
  (list (cons 'waiters-posted (atomic-fxbox-ref %ing-waiters-posted (memory-order acquire)))
        (cons 'credit-rollbacks (atomic-fxbox-ref %ing-credit-rollbacks (memory-order acquire)))
        (cons 'exclusive-drains-outside-lock
              (atomic-fxbox-ref %ing-exclusive-outside-lock (memory-order acquire)))
        (cons 'teardown-drains (atomic-fxbox-ref %ing-teardown-drains (memory-order acquire)))))

;; Unwind-guaranteed completion posting: runs `sweep-thunk` and ALWAYS posts
;; every popped `:std/sync/completion` waiter in `waiters`, even if sweeping
;; raises an exception, so callers blocked in `release-sessions-and-await!`
;; can never hang.
(def (scheduler-complete-release-waiters! (st : server-state)
                                          (waiters : :list)
                                          sweep-thunk)
  (let ((posted? #f))
    (with-unwind-protect
      (lambda ()
        (sweep-thunk))
      (lambda ()
        (when (and (not posted?) (pair? waiters))
          (set! posted? #t)
          (let ((n (length waiters)))
            (using (s st :- server-state)
              (atomic-fxbox-fetch-add! s.zero-sleep-reclaims n (memory-order relaxed)))
            (atomic-fxbox-fetch-add! %ing-waiters-posted n (memory-order relaxed))
            (for-each (lambda (c) (completion-try-post! c #t)) waiters)))))))

;; Credit-conserved single-request admission: debits conserved 4D `Std.Lease`
;; credit via `server-credit-admit-req!`, invokes `admit-fn`, and rolls back
;; both credit and request completion immediately if `admit-fn` raises an error.
;; Returns `(values admitted? rolled-back?)`.
(def (scheduler-admit-single-req-with-credit! (st : server-state)
                                              (req : gen-req)
                                              admit-fn
                                              finish-fn)
  (using ((s st :- server-state)
          (r req :- gen-req))
    (let-values (((cred-ok? _hibs) (server-credit-admit-req! s r)))
      (if (not cred-ok?)
        (values #f #f)
        (with-catch
          (lambda (_err)
            (server-credit-release-req! s r.id)
            (atomic-fxbox-fetch-add! %ing-credit-rollbacks 1 (memory-order relaxed))
            (finish-fn s r 'oom)
            (values #f #t))
          (lambda ()
            (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
            (admit-fn s r)
            (values #t #f)))))))

;; Unwind-safe outside-lock idle / micro-coalescing wait on the 3-state
;; lock-free `Completion` ingress gate (`server-ingress-wait!`). Zero condvars
;; and zero `s.q-mutex` held while sleeping.
(def (%ingress-idle-ready? (s : server-state)) => :boolean
  (or (server-ingress-pending? s)
      (pair? s.pending-reqs)
      (has-scheduler-exclusive? s)
      (has-scheduler-wave-quantum? s)
      (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
      (fx> (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
      (and (server-shutting-down?)
           (not (has-active-vm-programs? s)))))

(def (%ingress-coalesce-ready? (s : server-state)) => :boolean
  (or (server-ingress-pending? s)
      (has-scheduler-exclusive? s)
      (has-scheduler-wave-quantum? s)
      (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
      (fx> (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
      (server-shutting-down?)))

;; Drains exclusive maintenance tasks and cooperative Continuation-VM quanta
;; strictly OUTSIDE `s.q-mutex` (zero unlock-inside-lock gymnastics).
(def (%drain-outside-lock-quanta! (s : server-state) (active : :list)) => :void
  (when (and (null? active) (has-scheduler-exclusive? s))
    (atomic-fxbox-fetch-add! %ing-exclusive-outside-lock 1 (memory-order relaxed))
    (drain-scheduler-exclusive! s))
  (when (has-scheduler-wave-quantum? s)
    (let ((qmax (actor-exec-cont-vm-quanta)))
      (let qlp ((qi 0 :- :fixnum))
        (when (and (fx< qi qmax) (has-scheduler-wave-quantum? s))
          (drain-scheduler-wave-quantum-one! s)
          (qlp (fx+ qi 1))))))
  (void))

;; O(N) admission pass over `s.pending-reqs` executed inside `with-completion-fifo-gate`.
(def (%admit-pending-batch-locked! (s : server-state)
                                   (active : :list)
                                   (ssm-decoupled? : :boolean))
  => :list
  (if (server-shutting-down?)
    (begin
      (drain-preempted-reqs-on-shutdown! s finish-req!)
      (for-each
        (lambda ((r :- gen-req))
          (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
          (finish-req! s r 'cancelled))
        s.pending-reqs)
      (set! s.pending-reqs '())
      active)
    (if (not (pair? s.pending-reqs))
      active
      (let* ((now (now-ms))
             (pending-ordered (scheduler-order-pending-requests s now))
             (admitted-rev '())
             (still-pending-rev '())
             (cur-active-n (length active)))
        (for-each
          (lambda ((r :- gen-req))
            (let ((dl r.deadline-ms))
              (cond
               ((req-cancelled-now? r)
                (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                (finish-req! s r 'cancelled))
               ((and dl (>= now dl))
                (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                (finish-req! s r 'timeout))
               ((fx>= r.plen s.max-seq-len)
                (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                (finish-req! s r 'oom))
               ((fx< cur-active-n s.max-batch)
                (let* ((live-active (if (null? admitted-rev)
                                      active
                                      (append active (reverse admitted-rev))))
                       (ssm-ok?
                        (if (and (pair? live-active) ssm-decoupled?)
                          (let ((hr (memory-governor-hard-headroom-mb)))
                            (if (not hr)
                              #t
                              (let* ((slot-b (c-kont-model-ssm-pool-slot-bytes s.model))
                                     (slot-mb (fxquotient slot-b 1048576))
                                     (unmat
                                      (let ulp ((xs live-active :- :list) (acc 0 :- :fixnum))
                                        (if (null? xs)
                                          acc
                                          (let ((sq (using (ar (car xs) :- gen-req) ar.seq)))
                                            (ulp (cdr xs)
                                                 (if (and sq (fx= (emmu-seq-ssm-is-sole-owner sq) 1))
                                                   acc
                                                   (fx+ acc 1))))))))
                                (decoupled-ssm-admission-fits?
                                  cur-active-n unmat slot-mb hr #f))))
                          #t))
                       (decision (if ssm-ok?
                                   (admit-headroom-check! s r live-active now
                                     (current-active-wave-ms cur-active-n)
                                     (current-itl-budget-ms))
                                   'defer)))
                  (cond
                   ((eq? decision 'admit)
                    (let-values (((ok? rolled-back?)
                                  (scheduler-admit-single-req-with-credit!
                                    s r admit-req-single-flight! finish-req!)))
                      (cond
                       (ok?
                        (set! admitted-rev (cons r admitted-rev))
                        (set! cur-active-n (fx+ cur-active-n 1)))
                       ((not rolled-back?)
                        (set! still-pending-rev (cons r still-pending-rev))))))
                   ((eq? decision 'oom)
                    (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                    (finish-req! s r 'oom))
                   (else
                    (set! still-pending-rev (cons r still-pending-rev))))))
               (else
                (set! still-pending-rev (cons r still-pending-rev))))))
          pending-ordered)
        (set! s.pending-reqs (reverse still-pending-rev))
        (if (null? admitted-rev)
          active
          (append active (reverse admitted-rev)))))))

;; Complete ingress wait, session sweep, outside-lock exclusive/VM drain, and
;; pending request admission step for one scheduler iteration.
;; Returns `(values next-active next-sweep-ms step-t0-s now-step-ms coalesced-this-idle?)`.
(def (scheduler-ingress-and-admit-step! (st : server-state)
                                        (active : :list)
                                        (next-sweep-ms : :integer)
                                        (step-t0-s : :flonum)
                                        (now-step-ms : :integer)
                                        (coalesced-this-idle? : :boolean)
                                        (ssm-decoupled? : :boolean))
  (using (s st :- server-state)
    (let* ((sweep-due? (>= now-step-ms next-sweep-ms))
           (skip-q-lock?
            (and (pair? active)
                 (null? s.pending-reqs)
                 (not (server-ingress-pending? s))
                 (not (.call (default-wave-residency-arbiter) consume-deny-drain-latch!))
                 (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                 (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
                 (not (has-scheduler-exclusive? s))
                 (not (has-scheduler-wave-quantum? s))
                 (not (server-shutting-down?))
                 (not sweep-due?))))
      (if skip-q-lock?
        (begin
          (scheduler-steady-lane-record-mutex! #t)
          (scheduler-steady-lane-record-sweep! #t)
          (values active next-sweep-ms step-t0-s now-step-ms coalesced-this-idle?))
        (let ((cur-t0 step-t0-s)
              (cur-ms now-step-ms)
              (cur-next-sw next-sweep-ms)
              (cur-coal coalesced-this-idle?)
              (cur-active active)
              (need-outside-drain? #f))
          (scheduler-steady-lane-record-mutex! #f)
          ;; Stage 1: Drain ingress and check whether idle sleep is needed (outside `s.q-mutex`!).
          (let ((need-idle-wait? #f))
            (with-completion-fifo-gate s.q-mutex
              (drain-server-ingress! s)
              (when (and (null? cur-active)
                         (null? s.pending-reqs)
                         (not (has-scheduler-exclusive? s))
                         (not (has-scheduler-wave-quantum? s))
                         (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                         (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0)
                         (or (not (server-shutting-down?))
                             (has-active-vm-programs? s)))
                (set! need-idle-wait? #t)))
            (when need-idle-wait?
              (set! cur-coal #f)
              (server-ingress-wait!
                s
                (if (or (server-shutting-down?) (fx> (online-tuner-preempted-count) 0))
                  0.05
                  #f)
                (lambda () (%ingress-idle-ready? s)))
              (set! cur-t0 (now-s))
              (set! cur-ms (inexact->exact (floor (* cur-t0 1000.0))))))
          ;; Stage 2: Bounded outside-lock micro-coalescing (<= 8 ms, zero condvar, zero thread-sleep!)
          (let ((do-coalesce? #f))
            (with-completion-fifo-gate s.q-mutex
              (drain-server-ingress! s)
              (when (and (not cur-coal)
                         (null? cur-active)
                         (pair? s.pending-reqs)
                         ssm-decoupled?
                         (not (has-scheduler-exclusive? s))
                         (not (has-scheduler-wave-quantum? s))
                         (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                         (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                (set! do-coalesce? #t)))
            (when do-coalesce?
              (set! cur-coal #t)
              (let* ((target (compute-idle-coalesce-target (memory-governor-budget-mb) s.max-batch))
                     (deadline (+ (now-s) 0.008)))
                (let clp ()
                  (let ((pend-n
                         (:- (with-completion-fifo-gate s.q-mutex
                               (drain-server-ingress! s)
                               (length s.pending-reqs))
                             :fixnum)))
                    (let ((rem (compute-idle-coalesce-wait-s
                                 #t 0 pend-n target
                                 (server-shutting-down?) (- deadline (now-s)))))
                      (when (and (> rem 0.0)
                                 (not (has-scheduler-exclusive? s))
                                 (not (has-scheduler-wave-quantum? s))
                                 (fx= (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0)
                                 (fx= (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                        (server-ingress-wait! s rem (lambda () (%ingress-coalesce-ready? s)))
                        (clp))))))))
          ;; Stage 3: Queue critical section: unwind-safe waiter sweep & O(N) pending admission.
          (with-completion-fifo-gate s.q-mutex
            (drain-server-ingress! s)
            (let* ((force-clear? (fx> (atomic-fxbox-ref s.clear-sessions? (memory-order acquire)) 0))
                   (sweep-req?   (fx> (atomic-fxbox-ref s.sweep-needed? (memory-order acquire)) 0))
                   (pending-rel s.pending-session-releases)
                   (pending-waiters s.pending-release-waiters)
                   (now-sw (now-ms))
                   (run-sweep? (or force-clear? sweep-req? (pair? pending-rel) (>= now-sw cur-next-sw))))
              (when (pair? pending-rel)
                (set! s.pending-session-releases '()))
              (when (pair? pending-waiters)
                (set! s.pending-release-waiters '()))
              (when force-clear?
                (atomic-fxbox-set! s.clear-sessions? 0 (memory-order release))
                (when (null? cur-active) (reset-prefill-coalescer-state!)))
              (when sweep-req?
                (atomic-fxbox-set! s.sweep-needed? 0 (memory-order release)))
              (for-each
                (lambda (sid)
                  (when (string? sid)
                    (let ((entry (hash-get s.session-seqs sid)))
                      (when entry
                        (using (ps entry :- pinned-session)
                          (set! ps.expire-ms 0))))))
                pending-rel)
              (scheduler-complete-release-waiters!
                s pending-waiters
                (lambda ()
                  (if run-sweep?
                    (begin
                      (sweep-expired-sessions! s force-clear?)
                      (set! cur-next-sw
                            (+ now-sw (if (and (fx= (hash-length s.session-seqs) 0)
                                               (fx= (hash-length s.spine-seqs) 0)) 500 250)))
                      (scheduler-steady-lane-record-sweep! #f))
                    (scheduler-steady-lane-record-sweep! #t)))))
            (set! need-outside-drain?
                  (or (and (null? cur-active) (has-scheduler-exclusive? s))
                      (has-scheduler-wave-quantum? s)))
            (unless need-outside-drain?
              (set! cur-active (%admit-pending-batch-locked! s cur-active ssm-decoupled?))))
          ;; Outside-lock maintenance: exclusive & Continuation-VM quanta execute strictly outside `s.q-mutex`.
          (when need-outside-drain?
            (%drain-outside-lock-quanta! s cur-active)
            (with-completion-fifo-gate s.q-mutex
              (drain-server-ingress! s)
              (set! cur-active (%admit-pending-batch-locked! s cur-active ssm-decoupled?))))
          (values cur-active cur-next-sw cur-t0 cur-ms cur-coal))))))

;; Abnormal-exit & shutdown teardown drain: guarantees no active requests,
;; pending queue entries, or `:std/sync/completion` release waiters are left
;; stranded if `scheduler-loop!` exits via shutdown or exception.
(def (scheduler-drain-pending-on-teardown! (st : server-state) (active : :list)) => :void
  (using (s st :- server-state)
    (atomic-fxbox-fetch-add! %ing-teardown-drains 1 (memory-order relaxed))
    (for-each
      (lambda ((r :- gen-req))
        (with-catch %scheduler-ingress-admit-record-fault!
          (lambda () (finish-req! s r 'cancelled))))
      active)
    (with-catch %scheduler-ingress-admit-record-fault!
      (lambda ()
        (with-completion-fifo-gate s.q-mutex
          (drain-server-ingress! s)
          (drain-preempted-reqs-on-shutdown! s finish-req!)
          (let ((pend s.pending-reqs)
                (waiters s.pending-release-waiters))
            (set! s.pending-reqs '())
            (set! s.pending-release-waiters '())
            (for-each
              (lambda ((r :- gen-req))
                (atomic-fxbox-fetch-add! s.queued-reqs -1 (memory-order relaxed))
                (with-catch %scheduler-ingress-admit-record-fault!
                  (lambda () (finish-req! s r 'cancelled))))
              pend)
            (scheduler-complete-release-waiters! s waiters void)))))
    (atomic-fxbox-set! s.active-reqs 0 (memory-order release))
    (void)))
