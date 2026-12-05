;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lever M8 + M11 — Apple M-Series 3-Engine Triple-Overlap Wave Coordinator
;;; with Zero-Spawn Persistent P/E Dispatchers & `16 KiB` Double-Buffered Unified
;;; Staging Ring (`server/actor-protocol/triple-overlap-scheduler.ss`).
;;;
;;; Overlaps all three distinct execution resources on Apple Silicon simultaneously:
;;;   - Lane 0 (GPU / AMX Wave `t`, reads `staging[t & 1]`): caller / Metal stream
;;;   - Lane 1 (P-Core `HOT_P_CORE` persistent dispatcher + `M7` 16 KiB SPSC ring,
;;;     writes `staging[(t + 1) & 1]`): Wave `t+1` prefix hash / `Byte-DFA x H19`
;;;   - Lane 2 (E-Core `BG_E_CORE` persistent `QOS_CLASS_BACKGROUND` worker):
;;;     Wave `t` async Ascent Datalog / TMS retraction / cold `F_RDADVISE` prefetch
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane` and
;;; `silicon-concurrency`).
;;; Grounded in `SingleHostSpscRingAndTripleOverlapSafety.lean` (10/10) &
;;; `SingleHostAdaptiveSubwakeAndStagingSafety.lean` (10/10 -> 120/120).

(import :std/sync/atomic
        :std/sync/completion
        :std/sync/threads
        :std/time/time
        :tao3k/kontinuum/server/actor-protocol/offheap-data-lane
        :tao3k/kontinuum/server/actor-protocol/silicon-concurrency)

(export triple-overlap-coordinator
        triple-overlap-coordinator?
        open-triple-overlap-coordinator!
        close-triple-overlap-coordinator!
        triple-overlap-p-pool
        triple-overlap-staging-slots
        triple-overlap-run-wave!
        triple-overlap-stats)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))

(defstruct triple-overlap-coordinator
  ((p-pool        : spsc-worker-pool)
   (p-thread      : :t)
   (e-thread      : :t)
   (staging-addrs : :u64vector)
   (staging-bytes : :fixnum)
   (closed-b      : :t)
   (waves-b       : :t)
   (saved-ns      : :t))
  final: #t)

(def (%spawn-persistent-lane name pin-fn)
  (let* ((rdy (make-completion name))
         (th  (spawn/name name
                (lambda ()
                  (pin-fn)
                  (completion-try-post! rdy #t)
                  (let lp ()
                    (let ((msg (thread-receive)))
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
                  (silicon-pin-all-async!)))))
    (completion-wait! rdy)
    th))

(def (open-triple-overlap-coordinator! p-workers: (pw : :fixnum := 4)
                                       spin-iters: (sp : :fixnum := 4096)
                                       staging-bytes: (sb : :fixnum := 16384))
  => triple-overlap-coordinator
  (let* ((pp  (open-spsc-worker-pool! pw lane-kind: +lane-hot-p-core+ spin-iters: sp))
         (addrs (make-u64vector 2 0))
         (eff-sb 0))
    (when (fx> sb 0)
      (let-values (((a0 sz0) (m5b-alloc-page-buf! sb))
                   ((a1 sz1) (m5b-alloc-page-buf! sb)))
        (u64vector-set! addrs 0 a0)
        (u64vector-set! addrs 1 a1)
        (set! eff-sb (:- (min sz0 sz1) :fixnum))))
    (let ((pth (%spawn-persistent-lane 'kont-m11-pcore-disp silicon-pin-hot-p-core!))
          (eth (%spawn-persistent-lane 'kont-m8-ecore-bg    silicon-pin-bg-e-core!)))
      (make-triple-overlap-coordinator pp pth eth addrs eff-sb
                                       (make-atomic-fxbox 0)
                                       (make-atomic-fxbox 0)
                                       (make-atomic-fxbox 0)))))

(def (close-triple-overlap-coordinator! (c : triple-overlap-coordinator)) => :void
  (when (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)
    (with-catch void (lambda () (thread-send c.p-thread 'stop)))
    (with-catch void (lambda () (thread-send c.e-thread 'stop)))
    (with-catch void (lambda () (thread-join! c.p-thread 2.0)))
    (with-catch void (lambda () (thread-join! c.e-thread 2.0)))
    (close-spsc-worker-pool! c.p-pool)
    (let ((a0 (u64vector-ref c.staging-addrs 0))
          (a1 (u64vector-ref c.staging-addrs 1)))
      (u64vector-set! c.staging-addrs 0 0)
      (u64vector-set! c.staging-addrs 1 0)
      (when (> a0 0) (m5b-free-page-buf! a0))
      (when (> a1 0) (m5b-free-page-buf! a1))))
  (void))

(def (triple-overlap-p-pool (c : triple-overlap-coordinator)) => spsc-worker-pool
  c.p-pool)

;; M11: Return `((gpu-slot . s0) (gpu-addr . a0) (pcore-slot . s1) (pcore-addr . a1) (slot-bytes . sz))`
;; for wave `wave-id` (strictly disjoint: `s0 != s1`, both `16 KiB` aligned!).
(def (triple-overlap-staging-slots (c : triple-overlap-coordinator) (wave-id : :fixnum)) => :list
  (let* ((s0 (m11-staging-slot wave-id))
         (s1 (m11-staging-slot (fx+ wave-id 1))))
    `((gpu-slot . ,s0)
      (gpu-addr . ,(u64vector-ref c.staging-addrs s0))
      (pcore-slot . ,s1)
      (pcore-addr . ,(u64vector-ref c.staging-addrs s1))
      (slot-bytes . ,c.staging-bytes))))

;; Execute one 3-engine overlapped wave concurrently with ZERO per-wave thread spawn:
;;   - `gpu-thunk` runs inline on Lane 0 (caller, reading `staging[wave & 1]`)
;;   - `pcore-fn` receives `(p-pool)` on persistent `HOT_P_CORE` dispatcher (writing `staging[(wave+1) & 1]`)
;;   - `ecore-thunk` runs on persistent `QOS_CLASS_BACKGROUND` E-core worker
;; Returns `(values gpu-res pcore-res ecore-res metrics-alist)`.
(def (triple-overlap-run-wave! (c : triple-overlap-coordinator)
                               gpu-thunk pcore-fn ecore-thunk)
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "triple-overlap-coordinator already closed"))
  (let* ((wave-id (atomic-fxbox-ref c.waves-b (memory-order relaxed)))
         (gpu-slot (m11-staging-slot wave-id))
         (pcore-slot (m11-staging-slot (fx+ wave-id 1)))
         (t-wall0 (%now-ns))
         (e-done (make-completion 'm8-e-done))
         (p-done (make-completion 'm11-p-done)))
    ;; 1. Dispatch E-core & P-core lanes concurrently to persistent workers (0 spawn!)
    (thread-send c.e-thread (cons ecore-thunk e-done))
    (thread-send c.p-thread (cons (lambda () (pcore-fn c.p-pool)) p-done))
    ;; 2. Execute GPU/primary stage inline on Lane 0 while P-core & E-core run!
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
                  (gpu-slot . ,gpu-slot)
                  (pcore-slot . ,pcore-slot)))))))

(def (triple-overlap-stats (c : triple-overlap-coordinator)) => :list
  `((waves . ,(atomic-fxbox-ref c.waves-b (memory-order acquire)))
    (theoretical-saved-ns . ,(atomic-fxbox-ref c.saved-ns (memory-order acquire)))
    (staging-bytes . ,c.staging-bytes)
    (p-pool . ,(spsc-pool-stats-ex c.p-pool))))
