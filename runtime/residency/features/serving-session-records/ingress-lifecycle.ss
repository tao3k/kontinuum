;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Server.SchedulerPlane
;;; Feature:   ActorServingPlaneProtocol
;;;
;;; Zero-condvar server ingress lifecycle, bounded FIFO ingress registry,
;;; fail-closed shutdown admission gate, and 100% lock-free 3-state
;;; `Completion`-slot wakeup (`IDLE | WAKE_PENDING | SLEEPING(comp)`) built
;;; directly on Gerbil-Actor's native `:std/sync/atomic` inline MOP slots
;;; (`struct-atomic-*`, 128-byte cache-line isolated) and 4-state
;;; `:std/sync/completion` (`%completion-wait-deadline!`).
;;; Pure-Scheme, ZERO raw `mutex-lock!`, ZERO condition variables, ZERO `Any`/`:t`.

(import :std/sync/atomic
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        :std/sync/completion
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/concurrency/micro-stream
        ./records.ss
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export +serve-ingress-default-max-entries+
        enqueue-request!
        drain-server-ingress!
        server-ingress-pending?
        server-ingress-sleeping?
        server-ingress-set-sleeping!
        server-ingress-notify!
        server-ingress-wait!
        server-ingress-stats
        server-ingress-detach!
        server-ingress-configure-max-entries!
        server-ingress-registry-size
        server-shutting-down?
        request-server-shutdown!
        reset-server-shutdown!
        server-ingress-telemetry-snapshot)

(def +serve-ingress-default-max-entries+ 64)

(def %ingress-wake-pending    '#(kont-ingress-wake-pending))
(def %ingress-timeout-sentinel '#(kont-ingress-timeout))

;; 128-byte cache-line isolation separates producer/signaler counters from
;; the scheduler's 3-state `wake-comp-slot` and `sleeping?` indicator.
(defstruct %server-ingress
  ((merger        : two-queue-merger)
   (wake-sent     :- :fixnum)
   (wake-skipped  :- :fixnum)
   (rejected-sd   :- :fixnum)
   (_p01 : :fixnum) (_p02 : :fixnum) (_p03 : :fixnum) (_p04 : :fixnum)
   (_p05 : :fixnum) (_p06 : :fixnum) (_p07 : :fixnum) (_p08 : :fixnum)
   (_p09 : :fixnum) (_p10 : :fixnum) (_p11 : :fixnum) (_p12 : :fixnum)
   (_p13 : :fixnum) (_p14 : :fixnum) (_p15 : :fixnum) (_p16 : :fixnum)
   (sleeping?     :- :fixnum)
   (wake-comp-slot :- :object))
  final: #t
  id: tao3k/kontinuum#serve-ingress-state)

(def %server-shutting-down   (make-atomic-fxbox 0))
(def %server-shutdown-epoch  (make-atomic-fxbox 0))
(def %ingress-rejected-sd    (make-atomic-fxbox 0))
(def %ingress-evicted-total  (make-atomic-fxbox 0))
(def %ingress-max-entries    (make-atomic-fxbox +serve-ingress-default-max-entries+))

;; Bounded FIFO registry mapping `server-state` (eq? identity) -> `%server-ingress`.
;; Hot-path reads (`%lookup-server-ingress`, `%get-server-ingress`) hit a wait-free
;; `eq?` `ConcurrentTable` (`%ingress-reg-ct`) with ZERO global mutex contention;
;; `%ingress-reg-mu` is acquired ONLY on cold first-insert, eviction, or detach.
(defstruct %ingress-fifo-q (hd tl) final: #t)
(def %ingress-reg-ct    (new-eq-concurrent-table 64))
(def %ingress-reg-mu    (make-completion-fifo-gate 'serve-ingress-registry))
(def %ingress-reg-tbl   (make-table test: eq?))
(def %ingress-fifo-box  (make-atomic-box (make-%ingress-fifo-q '() '())))

(def (%ig-inc-wake-sent! (ig : %server-ingress)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %server-ingress ig wake-sent relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! %server-ingress ig wake-sent cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ig-inc-wake-skipped! (ig : %server-ingress)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %server-ingress ig wake-skipped relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! %server-ingress ig wake-skipped cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%ig-inc-rejected-sd! (ig : %server-ingress)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref %server-ingress ig rejected-sd relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! %server-ingress ig rejected-sd cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%fifo-push! key) => :void
  (atomic-box-update! %ingress-fifo-box
    (lambda (q)
      (let ((q (:- q %ingress-fifo-q)))
        (make-%ingress-fifo-q (%ingress-fifo-q-hd q) (cons key (%ingress-fifo-q-tl q))))))
  (void))

(def (%fifo-pop-live!)
  (let retry ()
    (let ((q0 (:- (atomic-box-ref %ingress-fifo-box (memory-order acquire)) %ingress-fifo-q)))
      (let lp ((hd (%ingress-fifo-q-hd q0))
               (tl (%ingress-fifo-q-tl q0)))
        (let-values (((f b) (if (and (null? hd) (pair? tl))
                              (values (reverse tl) '())
                              (values hd tl))))
          (if (null? f)
            (if (eq? (atomic-box-compare-and-swap! %ingress-fifo-box q0
                       (make-%ingress-fifo-q '() '()) (memory-order acquire-release))
                     q0)
              #f
              (retry))
            (let ((k (car f))
                  (rest (cdr f)))
              (if (table-ref %ingress-reg-tbl k #f)
                (if (eq? (atomic-box-compare-and-swap! %ingress-fifo-box q0
                           (make-%ingress-fifo-q rest b) (memory-order acquire-release))
                         q0)
                  k
                  (retry))
                (lp rest b)))))))))

(def (%evict-to-limit-locked! (cap : :fixnum)) => :void
  (let lp ()
    (when (fx> (table-length %ingress-reg-tbl) cap)
      (let ((oldest (%fifo-pop-live!)))
        (when oldest
          (table-set! %ingress-reg-tbl oldest)
          (concurrent-table-delete! %ingress-reg-ct oldest)
          (atomic-fxbox-fetch-add! %ingress-evicted-total 1 (memory-order relaxed))
          (lp)))))
  (void))

(def (%lookup-server-ingress (st : server-state))
  (eq-ct-ref %ingress-reg-ct st))

(def (%get-server-ingress (st : server-state)) => %server-ingress
  (let ((fast (eq-ct-ref %ingress-reg-ct st)))
    (if (%server-ingress? fast)
      (:- fast %server-ingress)
      (:- (with-completion-fifo-gate %ingress-reg-mu
            (let ((existing (table-ref %ingress-reg-tbl st #f)))
              (if (%server-ingress? existing)
                (begin
                  (concurrent-table-set! %ingress-reg-ct st existing)
                  existing)
                (let* ((cap (fxmax 1 (atomic-fxbox-ref %ingress-max-entries (memory-order acquire))))
                       (fresh (make-%server-ingress (new-two-queue-merger)
                                                    0 0 0
                                                    0 0 0 0 0 0 0 0
                                                    0 0 0 0 0 0 0 0
                                                    0 #f)))
                  (when (fx>= (table-length %ingress-reg-tbl) cap)
                    (%evict-to-limit-locked! (fx- cap 1)))
                  (table-set! %ingress-reg-tbl st fresh)
                  (concurrent-table-set! %ingress-reg-ct st fresh)
                  (%fifo-push! st)
                  fresh))))
          %server-ingress))))

;; 100% lock-free 3-state wake notification (`IDLE | WAKE_PENDING | SLEEPING(comp)`):
;; - Under busy load where `WAKE_PENDING` is already latched, a single read-only
;;   `seq_cst` load skips atomic RMW completely (zero cache-line write bounce).
;; - Otherwise exchanges `wake-comp-slot` to `WAKE_PENDING` (`seq_cst`) and posts
;;   any parked `Completion` directly via `(completion-try-post! prev #t)`.
(def (%ingress-notify-raw! (ig : %server-ingress)) => :void
  (let ((cur (struct-atomic-ref %server-ingress ig wake-comp-slot sequentially-consistent)))
    (if (eq? cur %ingress-wake-pending)
      (%ig-inc-wake-skipped! ig)
      (let ((prev (struct-atomic-swap! %server-ingress ig wake-comp-slot
                                       %ingress-wake-pending sequentially-consistent)))
        (if (Completion? prev)
          (begin
            (%ig-inc-wake-sent! ig)
            (completion-try-post! (:- prev Completion) #t))
          (%ig-inc-wake-skipped! ig)))))
  (void))

(def (server-ingress-notify! (st : server-state)) => :void
  (%ingress-notify-raw! (%get-server-ingress st))
  (void))

;; Single-consumer outside-lock wait on the 3-state `Completion` gate.
;; Guarantees `s.q-mutex` is NEVER held while sleeping, `sleeping?` is always
;; cleared on exit or exception, and NO concurrent signaler wake can be lost.
;; Returns `#t` if woken/ready, `#f` if timed out.
(def (server-ingress-wait! (st : server-state) deadline-opt (ready?-thunk : :procedure)) => :boolean
  (using (ig (%get-server-ingress st) :- %server-ingress)
    ;; Fast check: if WAKE_PENDING was already latched, consume it and return immediately.
    (if (eq? (struct-atomic-cas! %server-ingress ig wake-comp-slot
                                 %ingress-wake-pending #f sequentially-consistent)
             %ingress-wake-pending)
      #t
      (let ((comp (make-completion 'kont-ingress-wake)))
        (struct-atomic-set! %server-ingress ig sleeping? 1 sequentially-consistent)
        (let ((res
               (with-unwind-protect
                 (lambda ()
                   (let ((prev (struct-atomic-cas! %server-ingress ig wake-comp-slot
                                                   #f comp sequentially-consistent)))
                     (cond
                      ((eq? prev %ingress-wake-pending)
                       (struct-atomic-cas! %server-ingress ig wake-comp-slot
                                           %ingress-wake-pending #f sequentially-consistent)
                       #t)
                      ((not (eq? prev #f))
                       ;; Unexpected pre-armed slot: do not park.
                       #t)
                      ((ready?-thunk)
                       (struct-atomic-cas! %server-ingress ig wake-comp-slot
                                           comp #f sequentially-consistent)
                       #t)
                      (else
                       (let ((dl (if (flonum? deadline-opt)
                                   (##fl+ (host-clock-now-s) (:- deadline-opt :flonum))
                                   #f)))
                         (not (eq? (%completion-wait-deadline! comp dl %ingress-timeout-sentinel)
                                   %ingress-timeout-sentinel)))))))
                 (lambda ()
                   ;; Cancel our `comp` only if still installed; preserve any concurrent `WAKE_PENDING`!
                   (struct-atomic-cas! %server-ingress ig wake-comp-slot
                                       comp #f sequentially-consistent)
                   (struct-atomic-set! %server-ingress ig sleeping? 0 sequentially-consistent)))))
          (and res #t))))))

(def (server-ingress-configure-max-entries! (max-entries : :fixnum)) => :fixnum
  (let ((clamped (fxmax 1 max-entries)))
    (atomic-fxbox-set! %ingress-max-entries clamped (memory-order release))
    (with-completion-fifo-gate %ingress-reg-mu
      (%evict-to-limit-locked! clamped))
    clamped))

(def (server-ingress-registry-size) => :fixnum
  (:- (with-completion-fifo-gate %ingress-reg-mu
        (table-length %ingress-reg-tbl))
      :fixnum))

(def (server-ingress-detach! (st : server-state)) => :boolean
  (and (with-completion-fifo-gate %ingress-reg-mu
         (if (table-ref %ingress-reg-tbl st #f)
           (begin
             (table-set! %ingress-reg-tbl st)
             (concurrent-table-delete! %ingress-reg-ct st)
             #t)
           #f))
       #t))

(def (server-shutting-down?) => :boolean
  (fx> (atomic-fxbox-ref %server-shutting-down (memory-order acquire)) 0))

(def (reset-server-shutdown!) => :void
  (atomic-fxbox-set! %server-shutting-down 0 (memory-order release))
  (void))

(def (request-server-shutdown! (st : server-state)) => :void
  (when (fx= (atomic-fxbox-compare-and-swap! %server-shutting-down 0 1
                                             (memory-order sequentially-consistent))
             0)
    (atomic-fxbox-fetch-add! %server-shutdown-epoch 1 (memory-order relaxed))
    (server-ingress-notify! st))
  (void))

(def (server-ingress-set-sleeping! (st : server-state) (sleeping? : :boolean)) => :void
  (using (ig (%get-server-ingress st) :- %server-ingress)
    (struct-atomic-set! %server-ingress ig sleeping? (if sleeping? 1 0) sequentially-consistent))
  (void))

(def (server-ingress-sleeping? (st : server-state)) => :boolean
  (let ((raw (%lookup-server-ingress st)))
    (and (%server-ingress? raw)
         (fx= (:- (struct-atomic-ref %server-ingress (:- raw %server-ingress) sleeping? sequentially-consistent) :fixnum)
              1))))

(def (server-ingress-pending? (st : server-state)) => :boolean
  (let ((raw (%lookup-server-ingress st)))
    (and (%server-ingress? raw)
         (not (two-queue-empty? (%server-ingress-merger (:- raw %server-ingress)))))))

;; Single-owner batch drain called by `scheduler-loop!` under `s.q-mutex`.
;; Moves currently enqueued lock-free `LFQueue` items into `s.pending-reqs`.
(def (drain-server-ingress! (st : server-state) (max-items : :fixnum := 0)) => :fixnum
  (let ((raw (%lookup-server-ingress st))
        (clamped-max (if (fx< max-items 0) 0 max-items)))
    (if (not (%server-ingress? raw))
      0
      (let ((batch (two-queue-drain-batch!
                     (%server-ingress-merger (:- raw %server-ingress))
                     clamped-max)))
        (if (null? batch)
          0
          (using (s st :- server-state)
            (set! s.pending-reqs
                  (if (null? s.pending-reqs)
                    batch
                    (append s.pending-reqs batch)))
            (length batch)))))))

(def (server-ingress-stats (st : server-state)) => :list
  (let ((raw (%lookup-server-ingress st)))
    (if (not (%server-ingress? raw))
      '()
      (using (ig (:- raw %server-ingress) :- %server-ingress)
        (append (two-queue-stats ig.merger)
                `((wake_signals . ,(:- (struct-atomic-ref %server-ingress ig wake-sent acquire) :fixnum))
                  (wake_skipped_active . ,(:- (struct-atomic-ref %server-ingress ig wake-skipped acquire) :fixnum))
                  (rejected_shutdown . ,(:- (struct-atomic-ref %server-ingress ig rejected-sd acquire) :fixnum))))))))

(def (server-ingress-telemetry-snapshot) => :list
  `((shutting-down . ,(server-shutting-down?))
    (shutdown-epoch . ,(atomic-fxbox-ref %server-shutdown-epoch (memory-order acquire)))
    (registry-size . ,(server-ingress-registry-size))
    (registry-limit . ,(atomic-fxbox-ref %ingress-max-entries (memory-order acquire)))
    (registry-evicted . ,(atomic-fxbox-ref %ingress-evicted-total (memory-order acquire)))
    (rejected-shutdown . ,(atomic-fxbox-ref %ingress-rejected-sd (memory-order acquire)))))

;; Fail-closed shutdown gate: rejects late enqueues once shutdown is active
;; without mutating the ingress queue or inflating `s.queued-reqs`.
;; Zero `s.q-mutex` acquisition on BOTH busy direct path AND sleeping wakeup!
(def (enqueue-request! (st : server-state) (req : gen-req) (lane : :symbol := 'peer))
  => :void
  (using (s st :- server-state)
    (using (ig (%get-server-ingress st) :- %server-ingress)
      (if (server-shutting-down?)
        (begin
          (%ig-inc-rejected-sd! ig)
          (atomic-fxbox-fetch-add! %ingress-rejected-sd 1 (memory-order relaxed))
          (void))
        (begin
          (two-queue-enqueue! ig.merger lane req)
          (atomic-fxbox-fetch-add! s.queued-reqs 1 (memory-order sequentially-consistent))
          (%ingress-notify-raw! ig)
          (void))))))
