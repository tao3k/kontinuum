;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Lever M8 — Apple M-Series 3-Engine Triple-Overlap Wave Coordinator
;;; (`server/actor-protocol/triple-overlap-scheduler.ss`).
;;;
;;; Overlaps all three distinct execution resources on Apple Silicon simultaneously:
;;;   - Lane 0 (GPU / AMX Wave `t`): caller / Metal stream
;;;   - Lane 1 (P-Core Cluster `HOT_P_CORE`, `M7` 16 KiB SPSC ring): Wave `t+1`
;;;     parallel prefix hashing / `Byte-DFA x H19` batched draft grafting
;;;   - Lane 2 (E-Core Cluster `BG_E_CORE`, `QOS_CLASS_BACKGROUND`): Wave `t`
;;;     async Ascent Datalog / TMS retraction / cold `F_RDADVISE` prefetch
;;;
;;; Zero direct FFI imports (layers cleanly over `offheap-data-lane` and
;;; `silicon-concurrency`).
;;; Grounded in `SingleHostSpscRingAndTripleOverlapSafety.lean` (10/10 -> 110/110).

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
        triple-overlap-run-wave!
        triple-overlap-stats)

(def (%now-ns) (inexact->exact (floor (* (time->seconds (current-time)) 1e9))))

(defstruct triple-overlap-coordinator
  ((p-pool    : spsc-worker-pool)
   (e-thread  : :t)
   (closed-b  : :t)
   (waves-b   : :t)
   (saved-ns  : :t))
  final: #t)

(def (open-triple-overlap-coordinator! p-workers: (pw : :fixnum := 4)
                                       spin-iters: (sp : :fixnum := 2048))
  => triple-overlap-coordinator
  (let* ((pp  (open-spsc-worker-pool! pw lane-kind: +lane-hot-p-core+ spin-iters: sp))
         (rdy (make-completion 'm8-ecore-rdy))
         (eth (spawn/name 'kont-m8-ecore-bg
                (lambda ()
                  (silicon-pin-bg-e-core!)
                  (completion-try-post! rdy #t)
                  (let lp ()
                    (let ((msg (thread-receive)))
                      (unless (eq? msg 'stop)
                        (let ((thunk (car msg))
                              (done-c (cdr msg)))
                          (let ((t0 (%now-ns)))
                            (with-catch
                              (lambda (err)
                                (completion-try-post! done-c (vector 'err err (- (%now-ns) t0))))
                              (lambda ()
                                (let ((res (thunk)))
                                  (completion-try-post! done-c (vector 'ok res (- (%now-ns) t0))))))))
                        (lp))))
                  ;; Restore VP QoS on clean shutdown.
                  (silicon-pin-all-async!)))))
    (completion-wait! rdy)
    (make-triple-overlap-coordinator pp eth (make-atomic-fxbox 0)
                                     (make-atomic-fxbox 0) (make-atomic-fxbox 0))))

(def (close-triple-overlap-coordinator! (c : triple-overlap-coordinator)) => :void
  (when (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)
    (with-catch void (lambda () (thread-send c.e-thread 'stop)))
    (with-catch void (lambda () (thread-join! c.e-thread 2.0)))
    (close-spsc-worker-pool! c.p-pool))
  (void))

(def (triple-overlap-p-pool (c : triple-overlap-coordinator)) => spsc-worker-pool
  c.p-pool)

;; Execute one 3-engine overlapped wave concurrently:
;;   - `gpu-thunk` runs on Lane 0 (caller)
;;   - `pcore-fn` receives `(p-pool)` on a spawned hot-P-core coordinator thread
;;   - `ecore-thunk` runs on the persistent `QOS_CLASS_BACKGROUND` E-core worker
;; Returns `(values gpu-res pcore-res ecore-res metrics-alist)`.
(def (triple-overlap-run-wave! (c : triple-overlap-coordinator)
                               gpu-thunk pcore-fn ecore-thunk)
  (when (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 1)
    (error "triple-overlap-coordinator already closed"))
  (let* ((t-wall0 (%now-ns))
         (e-done (make-completion 'm8-e-done))
         (p-done (make-completion 'm8-p-done)))
    ;; 1. Launch E-core async work (non-blocking thread-send)
    (thread-send c.e-thread (cons ecore-thunk e-done))
    ;; 2. Launch P-core SPSC wave concurrently
    (spawn/name 'kont-m8-p-disp
      (lambda ()
        (silicon-pin-hot-p-core!)
        (let ((t0 (%now-ns)))
          (with-catch
            (lambda (err) (completion-try-post! p-done (vector 'err err (- (%now-ns) t0))))
            (lambda ()
              (let ((res (pcore-fn c.p-pool)))
                (completion-try-post! p-done (vector 'ok res (- (%now-ns) t0)))))))))
    ;; 3. Execute GPU/primary stage inline on Lane 0 while P-core & E-core run!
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
                  (actual-saved-ns . ,(max 0 (- serial-ns wall-ns)))))))))

(def (triple-overlap-stats (c : triple-overlap-coordinator)) => :list
  `((waves . ,(atomic-fxbox-ref c.waves-b (memory-order acquire)))
    (theoretical-saved-ns . ,(atomic-fxbox-ref c.saved-ns (memory-order acquire)))
    (p-pool . ,(spsc-pool-stats c.p-pool))))
