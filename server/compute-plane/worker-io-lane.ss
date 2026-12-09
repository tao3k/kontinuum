;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/compute-plane/worker-io-lane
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

(import :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :tao3k/kontinuum/std/telemetry/objects)

(export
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
  io-lane-closing?
  io-lane-submit-in-flight-count
  io-lane-telemetry-entries)

(defrules with-io-lock ()
  ((_ mu body ...)
   (let ((__mu mu))
     (mutex-lock! __mu)
     (unwind-protect
       (begin body ...)
       (mutex-unlock! __mu)))))

(def %exec-io-mu                (make-mutex 'kont-smp-exec-io))
(def %exec-io-chan-box          (make-atomic-box #f))
(def %exec-io-threads           '())
(def %exec-io-closing-b         (make-atomic-fxbox 0))
(def %exec-io-submit-in-flight-b (make-atomic-fxbox 0))
(def %exec-io-lanes-active-b    (make-atomic-fxbox 0))
(def %exec-io-handlers          (make-hash-table))

;; Compiled 128B cache-line-isolated `still-telemetry-sink` for Lane B counters.
(def %io-lane-tags '(lane-b-submitted lane-b-completed lane-b-errors lane-b-rejected))
(def (%make-io-lane-sink) (make-still-telemetry-sink 4 %io-lane-tags))
(def %io-lane-sink-box (box (%make-io-lane-sink)))
(def %io-slot-submitted 0)
(def %io-slot-completed 1)
(def %io-slot-errors    2)
(def %io-slot-rejected  3)

(def (%io-slot-sum (slot : :fixnum)) => :fixnum
  (let-values (((_cnt sum _mx _last)
                (telemetry-sink-read-slot (unbox %io-lane-sink-box) slot)))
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

(def (io-lane-telemetry-entries) => :list
  (telemetry-sink-snapshot (unbox %io-lane-sink-box)))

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
              (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-errors 1)
              (when (Completion? comp)
                (with-catch void (lambda () (completion-post! comp (cons 'err err))))))
            (lambda ()
              (let ((res (thunk)))
                (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-completed 1)
                (when (Completion? comp)
                  (with-catch void (lambda () (completion-post! comp (cons 'ok res))))))))))
       ((symbol? tag)
        (let ((h (with-io-lock %exec-io-mu
                   (hash-get %exec-io-handlers tag))))
          (when (procedure? h)
            (with-catch
              (lambda (_err)
                (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-errors 1))
              (lambda ()
                (h msg)
                (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-completed 1)))))))))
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
            (for-each (lambda (_th) (with-catch void (lambda () (channel-put ch 'shutdown)))) ths)
            (for-each (lambda (th) (with-catch void (lambda () (thread-join! th)))) ths)
            (with-catch void (lambda () (channel-close ch)))
            (raise e))
          (lambda ()
            (let lp ((i 0))
              (when (fx< i n-lanes)
                (let ((th (make-thread
                            (lambda ()
                              (let wloop ()
                                (let ((msg (channel-get ch)))
                                  (unless (or (eq? msg 'shutdown) (eof-object? msg))
                                    (%io-lane-dispatch-msg! msg)
                                    (wloop)))))
                            'kont-smp-exec-io-worker)))
                  (thread-start! th)
                  (set! ths (cons th ths)))
                (lp (fx+ i 1))))
            (set! %exec-io-threads (reverse ths))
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
            (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-submitted 1)
            (if (io-lane-closing?)
              (begin
                (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-rejected 1)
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
                    (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-rejected 1)
                    #f)))))))
    (if (not ch)
      (begin
        (with-catch void (lambda () (completion-post! comp (cons 'err 'io-lane-shutdown))))
        comp)
      (begin
        (unwind-protect
          (with-catch
            (lambda (err)
              (telemetry-sink-record-slot! (unbox %io-lane-sink-box) %io-slot-rejected 1)
              (with-catch void (lambda () (completion-post! comp (cons 'err err)))))
            (lambda ()
              (channel-put ch (vector 'io-thunk tag thunk comp))))
          (atomic-fxbox-fetch-sub! %exec-io-submit-in-flight-b 1 (memory-order release)))
        comp))))

;; Idempotent, drain-safe shutdown: flips `io-closing-b` under lock, waits
;; cooperatively OUTSIDE the lock until every already-admitted submitter has
;; finished enqueuing, then pushes `'shutdown` sentinels, joins all workers,
;; closes the channel, and resets `io-closing-b` for clean restart.
(def (io-lane-shutdown!) => :void
  (let-values (((ch ths)
                (with-io-lock %exec-io-mu
                  (let ((cur (atomic-box-ref %exec-io-chan-box (memory-order acquire))))
                    (if (and cur (not (io-lane-closing?)))
                      (let ((workers %exec-io-threads))
                        (atomic-fxbox-set! %exec-io-closing-b 1 (memory-order release))
                        (atomic-box-set! %exec-io-chan-box #f (memory-order release))
                        (set! %exec-io-threads '())
                        (atomic-fxbox-set! %exec-io-lanes-active-b 0 (memory-order release))
                        (values cur workers))
                      (values #f '()))))))
    (when ch
      (unwind-protect
        (begin
          (let drain-lp ()
            (when (fx> (atomic-fxbox-ref %exec-io-submit-in-flight-b (memory-order acquire)) 0)
              (thread-yield!)
              (drain-lp)))
          (for-each (lambda (_th) (with-catch void (lambda () (channel-put ch 'shutdown)))) ths)
          (for-each (lambda (th) (with-catch void (lambda () (thread-join! th)))) ths)
          (with-catch void (lambda () (channel-close ch))))
        (atomic-fxbox-set! %exec-io-closing-b 0 (memory-order release)))))
  (void))

(def (io-lane-reset!) => :void
  (io-lane-shutdown!)
  (set-box! %io-lane-sink-box (%make-io-lane-sink))
  (void))
