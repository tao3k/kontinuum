;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/concurrency/features/worker-io-lane/lane
;;; Feature:   Lane B Drain-Safe Async IO & Memory-Tiering Pool
;;;
;;;   Provides the unified non-blocking `:std/sync/channel` + `:std/sync/completion`
;;;   pool for HBM<->DRAM sliced transfers, Tier-3 async disk jobs, and cold-layer
;;;   prefetch/eviction thunks with:
;;;     - Zero-closure `unwind-protect` locking (`with-io-lock`),
;;;     - Atomic channel publication only after all workers start (with partial
;;;       spawn rollback on exception),
;;;     - Atomic `io-closing-b` + `io-submit-in-flight-b` admission/drain barrier
;;;       guaranteeing every submitted completion is either executed before
;;;       worker exit or rejected fail-closed with `'(err . io-lane-shutdown)`.
;;;
;;; Strictly ZERO C/FFI imports, ZERO `Any`, ZERO `(thread-sleep!)`.

(import "./types.ss"
        :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/telemetry/objects
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-make host-thread-start!))

(export
        (interface-out WorkerIoLaneIface)
        make-worker-io-lane-iface
  with-io-lock
  io-lane-register-handler!
  io-lane-start!
  io-lane-channel
  io-lane-submit!
  io-lane-shutdown!
  io-lane-reset!
  io-lane-active-count
  io-lane-submitted-count
  io-lane-completed-count
  io-lane-error-count
  io-lane-rejected-count
  io-lane-completion-fault-count
  io-lane-teardown-fault-count
  io-lane-closing?
  io-lane-submit-in-flight-count
  io-lane-telemetry-entries)

(defrules with-io-lock ()
  ((_ mu body ...)
   (with-completion-fifo-gate mu body ...)))

(defstruct %io-lane-lifecycle-state (threads drain-comp shutdown-done-comp) final: #t)

(def %exec-io-mu                 (make-completion-fifo-gate 'kont-exec-io))
(def %exec-io-chan-box           (make-atomic-box #f))
(def %exec-io-lifecycle-box      (make-atomic-box (make-%io-lane-lifecycle-state '() #f #f)))
(def %exec-io-closing-b          (make-atomic-fxbox 0))
(def %exec-io-submit-in-flight-b (make-atomic-fxbox 0))
(def %exec-io-lanes-active-b     (make-atomic-fxbox 0))
(def %exec-io-handlers           (make-hash-table))

(def (%exec-io-lc) => %io-lane-lifecycle-state
  (:- (atomic-box-ref %exec-io-lifecycle-box (memory-order acquire)) %io-lane-lifecycle-state))

;; Compiled 128B cache-line-isolated `still-telemetry-sink` for Lane B counters.
(def %io-lane-tags
  '(lane-b-submitted lane-b-completed lane-b-errors lane-b-rejected
    lane-b-completion-faults lane-b-teardown-faults))
(def (%make-io-lane-sink) (make-still-telemetry-sink 6 %io-lane-tags))
(def %io-lane-sink-box (make-atomic-box (%make-io-lane-sink)))
(def (%io-lane-sink) (atomic-box-ref %io-lane-sink-box (memory-order acquire)))
(def %io-slot-submitted         0)
(def %io-slot-completed         1)
(def %io-slot-errors            2)
(def %io-slot-rejected          3)
(def %io-slot-completion-faults 4)
(def %io-slot-teardown-faults   5)

(def (%io-post-completion-accounted! comp val) => :void
  (when (Completion? comp)
    (with-catch
      (lambda (_e)
        (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-completion-faults 1))
      (lambda ()
        (unless (completion-try-post! comp val)
          (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-completion-faults 1)))))
  (void))

(def (%io-teardown-accounted! (thunk : :procedure)) => :void
  (with-catch
    (lambda (_e)
      (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-teardown-faults 1))
    thunk)
  (void))

(def (%io-slot-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot (%io-lane-sink) slot)))
    (fxmax 0 sum)))

(def (io-lane-active-count) => :fixnum
  (:- (atomic-fxbox-ref %exec-io-lanes-active-b (memory-order acquire)) :fixnum))

(def (io-lane-submitted-count) => :fixnum
  (%io-slot-sum %io-slot-submitted))

(def (io-lane-completed-count) => :fixnum
  (%io-slot-sum %io-slot-completed))

(def (io-lane-error-count) => :fixnum
  (%io-slot-sum %io-slot-errors))

(def (io-lane-rejected-count) => :fixnum
  (%io-slot-sum %io-slot-rejected))

(def (io-lane-completion-fault-count) => :fixnum
  (%io-slot-sum %io-slot-completion-faults))

(def (io-lane-teardown-fault-count) => :fixnum
  (%io-slot-sum %io-slot-teardown-faults))

(def (io-lane-telemetry-entries) => :list
  (telemetry-sink-snapshot (%io-lane-sink)))

(def (io-lane-closing?) => :boolean
  (fx= (:- (atomic-fxbox-ref %exec-io-closing-b (memory-order acquire)) :fixnum) 1))

(def (io-lane-submit-in-flight-count) => :fixnum
  (:- (atomic-fxbox-ref %exec-io-submit-in-flight-b (memory-order acquire)) :fixnum))

;; Wait-free acquire read of the currently active Lane B channel (`#f` if stopped).
(def (io-lane-channel)
  (atomic-box-ref %exec-io-chan-box (memory-order acquire)))

(def (io-lane-register-handler! (tag : :symbol) (handler-fn : :procedure))
  => :void
  (with-io-lock %exec-io-mu
    (hash-put! %exec-io-handlers tag handler-fn))
  (void))

(def (%io-lane-dispatch-msg! msg) => :void
  (when (vector? msg)
    (let ((tag (vector-ref msg 0)))
      (cond
       ((eq? tag 'io-thunk)
        (let ((thunk (vector-ref msg 2))
              (comp  (vector-ref msg 3)))
          (with-catch
            (lambda (err)
              (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-errors 1)
              (%io-post-completion-accounted! comp (cons 'err err)))
            (lambda ()
              (let ((res (thunk)))
                (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-completed 1)
                (%io-post-completion-accounted! comp (cons 'ok res)))))))
       ((symbol? tag)
        (let ((h (with-io-lock %exec-io-mu
                   (hash-get %exec-io-handlers tag))))
          (when (procedure? h)
            (with-catch
              (lambda (_err)
                (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-errors 1))
              (lambda ()
                (h msg)
                (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-completed 1)))))))))
  (void))

;; Must be called with `%exec-io-mu` held. Rolls back any partially spawned
;; workers if thread creation throws before publishing `%exec-io-chan-box`.
(def (%io-lane-start-locked! (n-lanes-req : :fixnum)) => :fixnum
  (cond
   ((io-lane-closing?) 0)
   ((atomic-box-ref %exec-io-chan-box (memory-order acquire))
    (io-lane-active-count))
   (else
    (let* ((n-lanes (fxmax 1 (fxmin 4 n-lanes-req)))
           (ch      (make-channel 256))
           (ths     '()))
      (:-
        (with-catch
          (lambda (e)
            (for-each (lambda (_th) (%io-teardown-accounted! (lambda () (channel-put ch 'shutdown)))) ths)
            (for-each (lambda (th) (%io-teardown-accounted! (lambda () (host-thread-join! th)))) ths)
            (%io-teardown-accounted! (lambda () (channel-close ch)))
            (raise e))
          (lambda ()
            (let lp ((i 0))
              (when (fx< i n-lanes)
                (let ((th (host-thread-make
                            (lambda ()
                              (let wloop ()
                                (let ((msg (channel-get ch)))
                                  (unless (or (eq? msg 'shutdown) (eof-object? msg))
                                    (%io-lane-dispatch-msg! msg)
                                    (wloop)))))
                            'kont-exec-io-worker)))
                  (host-thread-start! th)
                  (set! ths (cons th ths)))
                (lp (fx+ i 1))))
            (let ((lc (%exec-io-lc)))
              (atomic-box-set! %exec-io-lifecycle-box
                (make-%io-lane-lifecycle-state
                  (reverse ths)
                  (%io-lane-lifecycle-state-drain-comp lc)
                  (%io-lane-lifecycle-state-shutdown-done-comp lc))
                (memory-order release)))
            (atomic-fxbox-set! %exec-io-lanes-active-b n-lanes (memory-order release))
            (atomic-box-set! %exec-io-chan-box ch (memory-order release))
            n-lanes))
        :fixnum)))))

(def (io-lane-start! (n-lanes : :fixnum := 2)) => :fixnum
  (:- (with-io-lock %exec-io-mu
        (%io-lane-start-locked! n-lanes))
      :fixnum))

;; Drain-safe submit: serializes admission against shutdown so every admitted
;; message is enqueued BEFORE `'shutdown` sentinels are pushed, while rejected
;; submissions fail closed by posting `'(err . io-lane-shutdown)` to `comp`.
(def (io-lane-submit! (tag : :symbol)
                      (thunk : :procedure)
                      (comp-opt #f)
                      (default-lanes : :fixnum := 2))
  (let* ((comp (if (Completion? comp-opt) comp-opt (make-completion)))
         (ch
          (with-io-lock %exec-io-mu
            (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-submitted 1)
            (if (io-lane-closing?)
              (begin
                (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-rejected 1)
                #f)
              (let ((cur (or (atomic-box-ref %exec-io-chan-box (memory-order acquire))
                             (begin
                               (%io-lane-start-locked! default-lanes)
                               (atomic-box-ref %exec-io-chan-box (memory-order acquire))))))
                (if cur
                  (begin
                    (atomic-fxbox-fetch-add! %exec-io-submit-in-flight-b 1 (memory-order acquire-release))
                    cur)
                  (begin
                    (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-rejected 1)
                    #f)))))))
    (if (not ch)
      (begin
        (%io-post-completion-accounted! comp (cons 'err 'io-lane-shutdown))
        comp)
      (begin
        (unwind-protect
          (with-catch
            (lambda (err)
              (telemetry-sink-record-slot! (%io-lane-sink) %io-slot-rejected 1)
              (%io-post-completion-accounted! comp (cons 'err err)))
            (lambda ()
              (channel-put ch (vector 'io-thunk tag thunk comp))))
          (let ((prev (:- (atomic-fxbox-fetch-sub! %exec-io-submit-in-flight-b 1 (memory-order acquire-release))
                          :fixnum)))
            (when (and (fx= prev 1) (io-lane-closing?))
              (let ((dc (with-io-lock %exec-io-mu
                          (let ((cur-dc (%io-lane-lifecycle-state-drain-comp (%exec-io-lc))))
                            (if (and (fx= (:- (atomic-fxbox-ref %exec-io-submit-in-flight-b (memory-order acquire))
                                              :fixnum)
                                          0)
                                     (Completion? cur-dc))
                              cur-dc
                              #f)))))
                (when (Completion? dc)
                  (completion-try-post! dc #t))))))
        comp))))

;; Idempotent, completion-drained shutdown: transitions active -> closing under
;; lock, waits via completion barrier until all admitted submitters finish
;; enqueuing (zero busy-spin), joins all workers, and blocks any concurrent
;; shutdown callers on `done-comp` until worker teardown is complete.
(def (io-lane-shutdown!) => :void
  (let-values (((mode ch ths drain-comp done-comp)
                (with-io-lock %exec-io-mu
                  (cond
                   ((io-lane-closing?)
                    (values 'wait #f '() #f (%io-lane-lifecycle-state-shutdown-done-comp (%exec-io-lc))))
                   ((atomic-box-ref %exec-io-chan-box (memory-order acquire))
                    => (lambda (cur)
                         (let* ((workers (%io-lane-lifecycle-state-threads (%exec-io-lc)))
                                (dc (if (fx> (:- (atomic-fxbox-ref %exec-io-submit-in-flight-b (memory-order acquire))
                                                 :fixnum)
                                             0)
                                      (make-completion 'kont-io-submit-drain)
                                      #f))
                                (done (make-completion 'kont-io-shutdown-done)))
                           (atomic-fxbox-set! %exec-io-closing-b 1 (memory-order release))
                           (atomic-box-set! %exec-io-lifecycle-box
                             (make-%io-lane-lifecycle-state '() dc done)
                             (memory-order release))
                           (atomic-box-set! %exec-io-chan-box #f (memory-order release))
                           (atomic-fxbox-set! %exec-io-lanes-active-b 0 (memory-order release))
                           (values 'owner cur workers dc done))))
                   (else
                    (values 'idle #f '() #f #f))))))
    (cond
     ((eq? mode 'wait)
      (when (Completion? done-comp)
        (completion-wait! done-comp)))
     ((and (eq? mode 'owner) ch)
      (unwind-protect
        (begin
          (when (Completion? drain-comp)
            ;; Re-check in case the last submitter finished right before arming.
            (when (fx> (:- (atomic-fxbox-ref %exec-io-submit-in-flight-b (memory-order acquire)) :fixnum) 0)
              (completion-wait! drain-comp)))
          (for-each (lambda (_th) (%io-teardown-accounted! (lambda () (channel-put ch 'shutdown)))) ths)
          (for-each (lambda (th) (%io-teardown-accounted! (lambda () (host-thread-join! th)))) ths)
          (%io-teardown-accounted! (lambda () (channel-close ch))))
        (begin
          (with-io-lock %exec-io-mu
            (atomic-box-set! %exec-io-lifecycle-box
              (make-%io-lane-lifecycle-state (%io-lane-lifecycle-state-threads (%exec-io-lc)) #f #f)
              (memory-order release))
            (atomic-fxbox-set! %exec-io-closing-b 0 (memory-order release)))
          (when (Completion? done-comp)
            (completion-try-post! done-comp #t)))))))
  (void))

(def (io-lane-reset!) => :void
  (io-lane-shutdown!)
  (atomic-box-set! %io-lane-sink-box (%make-io-lane-sink) (memory-order release))
  (void))

(defstruct %worker-io-lane-adapter () final: #t)

(defmethod {active-count %worker-io-lane-adapter} (lambda (_self) (io-lane-active-count)))
(defmethod {submitted-count %worker-io-lane-adapter} (lambda (_self) (io-lane-submitted-count)))
(defmethod {completed-count %worker-io-lane-adapter} (lambda (_self) (io-lane-completed-count)))
(defmethod {error-count %worker-io-lane-adapter} (lambda (_self) (io-lane-error-count)))
(defmethod {rejected-count %worker-io-lane-adapter} (lambda (_self) (io-lane-rejected-count)))
(defmethod {closing? %worker-io-lane-adapter} (lambda (_self) (io-lane-closing?)))
(defmethod {submit-in-flight-count %worker-io-lane-adapter} (lambda (_self) (io-lane-submit-in-flight-count)))
(defmethod {telemetry-entries %worker-io-lane-adapter} (lambda (_self) (io-lane-telemetry-entries)))
(defmethod {register-handler! %worker-io-lane-adapter}
  (lambda (_self tag handler-fn) (io-lane-register-handler! tag handler-fn)))
(defmethod {start! %worker-io-lane-adapter}
  (lambda (_self n-lanes) (io-lane-start! n-lanes)))
(defmethod {submit! %worker-io-lane-adapter}
  (lambda (_self tag thunk comp-opt default-lanes)
    (io-lane-submit! tag thunk comp-opt default-lanes)))
(defmethod {shutdown! %worker-io-lane-adapter} (lambda (_self) (io-lane-shutdown!)))
(defmethod {reset! %worker-io-lane-adapter} (lambda (_self) (io-lane-reset!)))

(def (make-worker-io-lane-iface)
  (WorkerIoLaneIface (make-%worker-io-lane-adapter)))
