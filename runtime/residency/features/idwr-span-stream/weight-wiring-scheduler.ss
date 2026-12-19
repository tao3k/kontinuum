;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generation-Guarded Resumable Quiescent Weight PTE-Wiring Scheduler
;;; (`runtime/residency/features/idwr-span-stream/weight-wiring-scheduler.ss`).
;;;
;;; Drives off-lock MAP_SHARED MADV_WILLNEED pre-wiring in 32 MiB slices,
;;; pausing cleanly on active inference turns while retaining its cursor so
;;; post-turn quiescent idle gaps resume wiring until 100% resident.
;;; Strictly cancels and drains active threads before slot swap or close.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/runtime/residency/features/prompt-prefix-cache/prefix-lifecycle
                 full-rt-compute-async-prefetch-budget-mb)
        (only-in :tao3k/kontinuum/std/algorithms/weight-wiring-and-attention-cert-policy
                 +weight-advise-default-slice-mb+
                 prefetch-slice-admissible?
                 session-close-admissible?)
        (only-in :tao3k/kontinuum/std/algorithms/entropy-feedback-telemetry-policy
                 wiring-progress-clamp-advised)
        (only-in :tao3k/kontinuum/std/algorithms/resumable-wiring-and-holographic-moe-policy
                 wiring-resume-admissible?
                 wiring-cursor-advance)
        (only-in :tao3k/kontinuum/std/algorithms/certificate-morph-and-swap-guard-policy
                 swap-guard-admit-wiring?)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-advise-file-range!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-file-exists? host-storage-file-size)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability
                 host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability
                 host-thread-join! host-thread-spawn/name)
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-fxbox-update!))

(export
  (struct-out weight-wiring-state)
  create-weight-wiring-state
  weight-wiring-cancel-and-drain!
  weight-wiring-start!
  weight-wiring-resume!
  weight-wiring-stats
  weight-wiring-fault-count
  reset-weight-wiring-fault-count!)

(def %weight-wiring-faults (make-atomic-fxbox 0))
(def (weight-wiring-fault-count) => :fixnum
  (atomic-fxbox-ref %weight-wiring-faults (memory-order acquire)))
(def (reset-weight-wiring-fault-count!) => :void
  (atomic-fxbox-set! %weight-wiring-faults 0 (memory-order release))
  (void))

(def (%wiring-step! (label : :string) thunk) => :void
  (with-catch
    (lambda (e)
      (atomic-fxbox-fetch-add! %weight-wiring-faults 1 (memory-order acquire-release))
      (display (string-append "[weight-wiring] " label " fault: ") (host-console-error-port))
      (display-exception e (host-console-error-port))
      (void))
    (lambda () (thunk) (void))))

(defstruct weight-wiring-state
  (gen spawned-gen active advised-mb total-mb cursor-mb file-mb resumes thread gguf)
  final: #t)

(def (create-weight-wiring-state) => weight-wiring-state
  (make-weight-wiring-state
    (make-atomic-fxbox 1) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-fxbox 0) (make-atomic-fxbox 0)
    (make-atomic-box #f) (make-atomic-box #f)))

(def (weight-wiring-cancel-and-drain! (ws : weight-wiring-state)) => :boolean
  (using (w ws :- weight-wiring-state)
    (atomic-fxbox-fetch-add! w.gen 1 (memory-order acquire-release))
    (atomic-box-set! w.gguf #f (memory-order release))
    (let ((th (atomic-box-swap! w.thread #f (memory-order acquire-release))))
      (when th (%wiring-step! "join-weight-wiring" (lambda () (host-thread-join! th)))))
    (atomic-fxbox-set! w.cursor-mb 0 (memory-order release))
    (atomic-fxbox-set! w.advised-mb 0 (memory-order release))
    (atomic-fxbox-set! w.total-mb 0 (memory-order release))
    (atomic-fxbox-set! w.file-mb 0 (memory-order release))
    (session-close-admissible?
      (:- (atomic-fxbox-ref w.gen (memory-order acquire)) :fixnum)
      (:- (atomic-fxbox-ref w.spawned-gen (memory-order acquire)) :fixnum)
      (:- (atomic-fxbox-ref w.active (memory-order acquire)) :fixnum))))

(def (%spawn-wiring-from-cursor! (ws : weight-wiring-state) prog (gguf : :string)
                                 (fmb : :fixnum) (tot-mb : :fixnum) (start-mb : :fixnum)
                                 active-turns-fn avail-ram-fn (floor-mb : :fixnum)
                                 swap-pressure-fn) => :boolean
  (using (w ws :- weight-wiring-state)
    (let ((prev-th (atomic-box-swap! w.thread #f (memory-order acquire-release))))
      (when prev-th (%wiring-step! "reap-paused-wiring" (lambda () (host-thread-join! prev-th)))))
    (let ((my-gen (fx+ (:- (atomic-fxbox-fetch-add! w.gen 1 (memory-order acquire-release)) :fixnum) 1)))
      (atomic-fxbox-set! w.spawned-gen my-gen (memory-order release))
      (atomic-fxbox-fetch-add! w.active 1 (memory-order acquire-release))
      (atomic-box-set! w.thread
        (host-thread-spawn/name 'weight-pte-wiring
          (lambda ()
            (try
              (%wiring-step! "weight-pte-wiring"
                (lambda ()
                  (let lp ((off-mb start-mb))
                    (when (fx< off-mb tot-mb)
                      (let ((len-mb (fxmin +weight-advise-default-slice-mb+ (fxmax 0 (fx- tot-mb off-mb))))
                            (avail  (:- (avail-ram-fn) :fixnum)))
                        (let-values (((swp-mb pres) (swap-pressure-fn)))
                          (when (and (fx> len-mb 0)
                                     (swap-guard-admit-wiring? avail floor-mb swp-mb pres)
                                     (prefetch-slice-admissible?
                                       my-gen (:- (atomic-fxbox-ref w.gen (memory-order acquire)) :fixnum)
                                       (:- (active-turns-fn) :fixnum) avail
                                       floor-mb fmb off-mb len-mb))
                            (gpu-prog-advise-file-range! prog gguf (* off-mb 1048576) (* len-mb 1048576))
                            (let ((nxt (wiring-cursor-advance off-mb len-mb tot-mb)))
                              (atomic-fxbox-set! w.cursor-mb nxt (memory-order release))
                              (atomic-fxbox-update! w.advised-mb
                                (lambda (cur) (wiring-progress-clamp-advised cur len-mb tot-mb)))
                              (lp nxt)))))))))
              (finally (atomic-fxbox-fetch-sub! w.active 1 (memory-order acquire-release))))))
        (memory-order release))
      #t)))

(def (weight-wiring-start! (ws : weight-wiring-state) prog (gguf : :string)
                           active-turns-fn avail-ram-fn (floor-mb : :fixnum := 8192)
                           (swap-pressure-fn (lambda () (values 0 0)))) => :boolean
  (using (w ws :- weight-wiring-state)
    (weight-wiring-cancel-and-drain! w)
    (let* ((fbytes (if (and prog (host-storage-file-exists? gguf)) (host-storage-file-size gguf) 0))
           (fmb    (if (and (integer? fbytes) (> fbytes 0)) (:- (quotient fbytes 1048576) :fixnum) 0))
           (avail  (:- (avail-ram-fn) :fixnum))
           (bud-mb (full-rt-compute-async-prefetch-budget-mb avail floor-mb fmb))
           (tot-mb (fxmin fmb (fxmax 0 bud-mb))))
      (atomic-fxbox-set! w.file-mb fmb (memory-order release))
      (atomic-fxbox-set! w.total-mb tot-mb (memory-order release))
      (atomic-fxbox-set! w.cursor-mb 0 (memory-order release))
      (atomic-fxbox-set! w.advised-mb 0 (memory-order release))
      (atomic-fxbox-set! w.resumes 0 (memory-order release))
      (let-values (((swp-mb pres) (swap-pressure-fn)))
        (if (and prog (fx> tot-mb 0) (swap-guard-admit-wiring? avail floor-mb swp-mb pres))
          (begin
            (atomic-box-set! w.gguf gguf (memory-order release))
            (%spawn-wiring-from-cursor! w prog gguf fmb tot-mb 0 active-turns-fn avail-ram-fn floor-mb swap-pressure-fn))
          (begin
            (when (and prog (fx> tot-mb 0)) (atomic-box-set! w.gguf gguf (memory-order release)))
            #f))))))

(def (weight-wiring-resume! (ws : weight-wiring-state) prog
                            active-turns-fn avail-ram-fn (floor-mb : :fixnum := 8192)
                            (swap-pressure-fn (lambda () (values 0 0)))) => :boolean
  (using (w ws :- weight-wiring-state)
    (let* ((gguf   (atomic-box-ref w.gguf (memory-order acquire)))
           (act-th (:- (atomic-fxbox-ref w.active (memory-order acquire)) :fixnum))
           (act-tn (:- (active-turns-fn) :fixnum))
           (avail  (:- (avail-ram-fn) :fixnum))
           (cur-mb (:- (atomic-fxbox-ref w.cursor-mb (memory-order acquire)) :fixnum))
           (tot-mb (:- (atomic-fxbox-ref w.total-mb (memory-order acquire)) :fixnum))
           (fmb    (:- (atomic-fxbox-ref w.file-mb (memory-order acquire)) :fixnum)))
      (let-values (((swp-mb pres) (swap-pressure-fn)))
        (if (and prog
                 (swap-guard-admit-wiring? avail floor-mb swp-mb pres)
                 (wiring-resume-admissible? (string? gguf) act-th act-tn avail floor-mb cur-mb tot-mb))
          (begin
            (atomic-fxbox-fetch-add! w.resumes 1 (memory-order acquire-release))
            (%spawn-wiring-from-cursor! w prog (:- gguf :string) fmb tot-mb cur-mb active-turns-fn avail-ram-fn floor-mb swap-pressure-fn))
          #f)))))

(def (weight-wiring-stats (ws : weight-wiring-state))
  (using (w ws :- weight-wiring-state)
    (values (:- (atomic-fxbox-ref w.advised-mb (memory-order acquire)) :fixnum)
            (:- (atomic-fxbox-ref w.total-mb (memory-order acquire)) :fixnum)
            (:- (atomic-fxbox-ref w.cursor-mb (memory-order acquire)) :fixnum)
            (:- (atomic-fxbox-ref w.resumes (memory-order acquire)) :fixnum))))
