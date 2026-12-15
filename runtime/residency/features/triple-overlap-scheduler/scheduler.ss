;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple Silicon 3-Engine Triple-Overlap Wave Coordinator directly on Gerbil's
;;; Unified Native Thread / Actor Scheduler (`runtime/residency/features/triple-overlap-scheduler/scheduler.ss`,
;;; ADR-0187 Wave-8).
;;;
;;; Overlaps all three distinct execution resources on Apple Silicon simultaneously:
;;;   - Lane 0 (GPU / AMX Wave `t`, reads `staging[t & 1]`): caller / Metal stream
;;;   - Lane 1 (P-Core `HOT_P_CORE` persistent Gerbil thread, writes `staging[(t + 1) & 1]`):
;;;     receives `p-workers` concurrency budget for native `runtime/concurrency/nursery` dispatch
;;;   - Lane 2 (E-Core `BG_E_CORE` persistent `QOS_CLASS_BACKGROUND` Gerbil thread):
;;;     Wave `t` async Ascent Datalog / TMS retraction / cold `F_RDADVISE` prefetch
;;;
;;; ZERO C pthread worker pools and ZERO redundant fan-out pool wrappers.

(import :gerbil/runtime/thread
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/runtime/residency/mesh-residency-governor
        :tao3k/kontinuum/runtime/residency/features/offheap-data-lane/lane
        :tao3k/kontinuum/runtime/residency/features/silicon-concurrency/topology
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join!))

(export triple-overlap-coordinator
        triple-overlap-coordinator?
        open-triple-overlap-coordinator!
        close-triple-overlap-coordinator!
        triple-overlap-p-workers
        triple-overlap-staging-slots
        triple-overlap-run-wave!
        triple-overlap-stats
        triple-overlap-teardown-fault-count
        reset-triple-overlap-teardown-fault-count!)

(def (%now-ns) (inexact->exact (floor (* (host-clock-now-s) 1e9))))
(def %triple-overlap-teardown-faults (make-atomic-fxbox 0))
(def (triple-overlap-teardown-fault-count) => :fixnum
  (atomic-fxbox-ref %triple-overlap-teardown-faults (memory-order acquire)))
(def (reset-triple-overlap-teardown-fault-count!) => :void
  (atomic-fxbox-set! %triple-overlap-teardown-faults 0 (memory-order release)) (void))
(def (%triple-overlap-teardown-step! thunk) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %triple-overlap-teardown-faults 1 (memory-order relaxed))
      (void))
    (lambda () (thunk) (void))))

(defstruct triple-overlap-coordinator
  ((p-workers      : :fixnum)
   (p-thread       : :t)
   (e-thread       : :t)
   (staging-addrs  : :u64vector)
   (staging-bytes  : :fixnum)
   (closed-b       : :t)
   (waves-b        : :t)
   (saved-ns       : :t)
   (suppressions-b : :t))
  final: #t)

(def (%spawn-persistent-lane name pin-fn)
  (let* ((rdy (make-completion name))
         (th  (spawn-actor
                (lambda ()
                  (actor-local-state)
                  (pin-fn)
                  (completion-try-post! rdy #t)
                  (let lp ()
                    (let ((msg (mailbox-take-deadline! #f)))
                      (unless (eq? msg 'stop)
                        (let ((thunk  (car msg))
                              (done-c (cdr msg))
                              (t0     (%now-ns)))
                          (with-catch
                            (lambda (err)
                              (completion-try-post! done-c (vector 'err err (- (%now-ns) t0))))
                            (lambda ()
                              (let ((res (thunk)))
                                (completion-try-post! done-c (vector 'ok res (- (%now-ns) t0)))))))
                        (lp))))
                  (silicon-pin-all-async!))
                '() name #f)))
    (completion-wait! rdy)
    th))

(def (open-triple-overlap-coordinator! p-workers: (pw : :fixnum := 4)
                                       staging-bytes: (sb : :fixnum := 16384))
  => triple-overlap-coordinator
  (let* ((addrs (make-u64vector 2 0))
         (eff-sb 0))
    (when (fx> sb 0)
      (let-values (((a0 sz0) (m5b-alloc-page-buf! sb))
                   ((a1 sz1) (m5b-alloc-page-buf! sb)))
        (u64vector-set! addrs 0 a0)
        (u64vector-set! addrs 1 a1)
        (set! eff-sb (:- (min sz0 sz1) :fixnum))))
    (let ((pth (%spawn-persistent-lane 'kont-pcore-disp silicon-pin-hot-p-core!))
          (eth (%spawn-persistent-lane 'kont-ecore-bg   silicon-pin-bg-e-core!)))
      (make-triple-overlap-coordinator (fxmax 1 pw) pth eth addrs eff-sb
                                       (make-atomic-fxbox 0)
                                       (make-atomic-fxbox 0)
                                       (make-atomic-fxbox 0)
                                       (make-atomic-fxbox 0)))))

(def (close-triple-overlap-coordinator! (c : triple-overlap-coordinator)) => :void
  (when (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)
    (%triple-overlap-teardown-step! (lambda () (thread-send-fast! c.p-thread 'stop)))
    (%triple-overlap-teardown-step! (lambda () (thread-send-fast! c.e-thread 'stop)))
    (%triple-overlap-teardown-step! (lambda () (host-thread-join! c.p-thread 2.0)))
    (%triple-overlap-teardown-step! (lambda () (host-thread-join! c.e-thread 2.0)))
    (let ((a0 (u64vector-ref c.staging-addrs 0))
          (a1 (u64vector-ref c.staging-addrs 1)))
      (u64vector-set! c.staging-addrs 0 0)
      (u64vector-set! c.staging-addrs 1 0)
      (when (> a0 0) (m5b-free-page-buf! a0))
      (when (> a1 0) (m5b-free-page-buf! a1))))
  (void))

(def (triple-overlap-p-workers (c : triple-overlap-coordinator)) => :fixnum
  c.p-workers)

(def (triple-overlap-staging-slots (c : triple-overlap-coordinator) (wave-id : :fixnum)) => :list
  (let* ((s0 (m11-staging-slot wave-id))
         (s1 (m11-staging-slot (fx+ wave-id 1))))
    `((gpu-slot . ,s0)
      (gpu-addr . ,(u64vector-ref c.staging-addrs s0))
      (pcore-slot . ,s1)
      (pcore-addr . ,(u64vector-ref c.staging-addrs s1))
      (slot-bytes . ,c.staging-bytes))))

(def (triple-overlap-run-wave! (c : triple-overlap-coordinator)
                               gpu-thunk pcore-fn ecore-thunk)
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "triple-overlap-coordinator already closed"))
  (let-values (((adm? madm? plvl) (mesh-residency-state)))
    (if (not (mesh-residency-triple-overlap-admissible? adm? madm? plvl))
      (begin
        (atomic-fxbox-fetch-add! c.suppressions-b 1 (memory-order relaxed))
        (mesh-residency-governor-record-triple-overlap-suppression!)
        (values 'residency-breaker-open #f #f
                `((residency-suppressed . #t)
                  (effective-p-workers . 1)
                  (wall-ns . 0)
                  (gpu-ns . 0)
                  (pcore-ns . 0)
                  (ecore-ns . 0)
                  (serial-ns . 0)
                  (theoretical-saved-ns . 0)
                  (actual-saved-ns . 0))))
      (let* ((eff-pw (mesh-residency-effective-p-workers c.p-workers adm? madm? plvl))
             (wave-id (atomic-fxbox-ref c.waves-b (memory-order relaxed)))
             (gpu-slot (m11-staging-slot wave-id))
             (pcore-slot (m11-staging-slot (fx+ wave-id 1)))
             (t-wall0 (%now-ns))
             (e-done (make-completion 'm8-e-done))
             (p-done (make-completion 'm11-p-done)))
        (thread-send-fast! c.e-thread (cons ecore-thunk e-done))
        (thread-send-fast! c.p-thread (cons (lambda () (pcore-fn eff-pw)) p-done))
        (let* ((tg0 (%now-ns))
               (g-res (gpu-thunk))
               (g-ns (max 1 (- (%now-ns) tg0)))
               (p-pkt (:- (completion-wait! p-done) :vector))
               (e-pkt (:- (completion-wait! e-done) :vector))
               (wall-ns (max 1 (- (%now-ns) t-wall0))))
          (when (eq? (vector-ref p-pkt 0) 'err) (raise (vector-ref p-pkt 1)))
          (when (eq? (vector-ref e-pkt 0) 'err) (raise (vector-ref e-pkt 1)))
          (let* ((p-ns (max 1 (vector-ref p-pkt 2)))
                 (e-ns (max 1 (vector-ref e-pkt 2)))
                 (serial-ns (+ g-ns p-ns e-ns))
                 (saved-ns (m8-overlap-saved-ns g-ns p-ns e-ns)))
            (atomic-fxbox-fetch-add! c.waves-b 1 (memory-order relaxed))
            (atomic-fxbox-fetch-add! c.saved-ns saved-ns (memory-order relaxed))
            (values g-res (vector-ref p-pkt 1) (vector-ref e-pkt 1)
                    `((wall-ns . ,wall-ns)
                      (gpu-ns . ,g-ns)
                      (pcore-ns . ,p-ns)
                      (ecore-ns . ,e-ns)
                      (serial-ns . ,serial-ns)
                      (theoretical-saved-ns . ,saved-ns)
                      (actual-saved-ns . ,(max 0 (- serial-ns wall-ns)))
                      (effective-p-workers . ,eff-pw)
                      (gpu-slot . ,gpu-slot)
                      (pcore-slot . ,pcore-slot)))))))))

(def (triple-overlap-stats (c : triple-overlap-coordinator)) => :list
  `((waves . ,(atomic-fxbox-ref c.waves-b (memory-order acquire)))
    (theoretical-saved-ns . ,(atomic-fxbox-ref c.saved-ns (memory-order acquire)))
    (pressure-suppressions . ,(atomic-fxbox-ref c.suppressions-b (memory-order acquire)))
    (staging-bytes . ,c.staging-bytes)
    (p-workers . ,c.p-workers)))
