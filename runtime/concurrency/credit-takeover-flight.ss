;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; `Delta-KV` Missing-Block Planner & `TimeoutHomeTakeover` Single-Owner Tracker
;;; (`runtime/concurrency/credit-takeover-flight.ss`).
;;;
;;; Extracted from `runtime/concurrency/credit-stock.ss` and transparently
;;; re-exported there with 100% identical public symbol surface.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-send))

(export +FLIGHT-ACTIVE+ +FLIGHT-COMPLETED+ +FLIGHT-TAKEN-OVER+
        (struct-out delta-kv-plan) compute-delta-kv-plan delta-kv-plan->alist
        make-compact-pd-descriptor
        (struct-out flight-record) (struct-out takeover-tracker)
        new-takeover-tracker flight-state flight-owner flight-register!
        flight-register-waiter! flight-try-complete! flight-try-takeover!
        flight-claim-node-disconnect! takeover-tracker-stats)

(def +FLIGHT-ACTIVE+ 0)
(def +FLIGHT-COMPLETED+ 1)
(def +FLIGHT-TAKEN-OVER+ 2)

(def (%flight-cas-eq! b (exp : :fixnum) (des : :fixnum)) => :boolean
  (fx= (fx-counter-cas! b exp des) exp))

(def (%flight-ct-get-or-create! ct key ctor)
  (let ((existing (concurrent-table-ref ct key #f)))
    (if existing existing
      (concurrent-table-update! ct key
        (lambda (found? old) (if found? old (ctor)))))))

;;; --- `Delta-KV` Missing-Block Manifest Planner (`REQ-ANIP-2` Data Plane) ---

(defstruct delta-kv-plan
  ((total-src-blocks : :fixnum) (warm-hit-blocks : :fixnum) (missing-blocks : :list)
   (missing-count : :fixnum) (bytes-per-block : :fixnum)
   (bytes-saved : :fixnum) (bytes-to-stream : :fixnum) (transfer-ratio : :flonum))
  final: #t)

(def (compute-delta-kv-plan (src-hashes : :list) (dst-warm-hashes : :list)
                            (bytes-per-block : :fixnum := 65536))
  => delta-kv-plan
  (let ((warm-ht (make-hash-table)))
    (for-each (lambda (h) (hash-put! warm-ht h #t)) dst-warm-hashes)
    (let lp ((xs src-hashes) (tot 0) (hits 0) (miss '()))
      (if (null? xs)
        (let* ((mc (fx- tot hits)) (bpb (fxmax 0 bytes-per-block))
               (ratio (if (fx= tot 0) 0.0 (/ (exact->inexact mc) (exact->inexact tot)))))
          (make-delta-kv-plan tot hits (reverse miss) mc bpb (fx* hits bpb) (fx* mc bpb) ratio))
        (let ((h (car xs)))
          (if (hash-get warm-ht h)
            (lp (cdr xs) (fx+ tot 1) (fx+ hits 1) miss)
            (lp (cdr xs) (fx+ tot 1) hits (cons h miss))))))))

(def (delta-kv-plan->alist (p : delta-kv-plan)) => :list
  (using (x p :- delta-kv-plan)
    `((total-src-blocks . ,x.total-src-blocks) (warm-hit-blocks . ,x.warm-hit-blocks)
      (missing-count . ,x.missing-count) (missing-blocks . ,x.missing-blocks)
      (bytes-per-block . ,x.bytes-per-block) (bytes-saved . ,x.bytes-saved)
      (bytes-to-stream . ,x.bytes-to-stream) (transfer-ratio . ,x.transfer-ratio))))

;; Compact control-plane `PortableCheckpointDescriptor` (`<= 512 B` SysML gate).
(def (make-compact-pd-descriptor (req-id : :string) (prefill-node : :string)
                                 (epoch : :fixnum) (prefix-blocks : :fixnum)
                                 (prefix-digest : :fixnum)
                                 (custody-mode : :symbol := 'fast-commodity)
                                 (dfa-state : :fixnum := 0) (kt-epoch : :fixnum := 0))
  => :list
  `((schema . pd-ckpt-v1) (req-id . ,req-id) (prefill-node . ,prefill-node)
    (epoch . ,epoch) (prefix-blocks . ,prefix-blocks) (prefix-digest . ,prefix-digest)
    (custody . ,custody-mode) (dfa-state . ,dfa-state) (kt-epoch . ,kt-epoch)))

;;; --- `TimeoutHomeTakeover` Single-Owner Disconnect Tracker (`REQ-ANIP-6`) ---

(defstruct flight-record
  ((flight-id : :string) (home-node-id : :string) (epoch : :fixnum)
   (state-b : :object) (mu : :t) (owner-node : :string)
   descriptor (wake-threads : :list))
  final: #t)

(defstruct %node-flight-bucket ((mu : :t) (tbl :~ hash-table?)) final: #t)

(defstruct takeover-tracker
  ((flights-ct : :object) (by-node-ct : :object)
   (stat-registered-b : :object) (stat-completed-b : :object)
   (stat-taken-over-b : :object) (stat-late-blocked-b : :object)
   (stat-wakeups-b : :object) (stat-wakeup-faults-b : :object))
  final: #t)

(def (new-takeover-tracker (min-buckets : :fixnum := 128)) => takeover-tracker
  (make-takeover-tracker
    (make-concurrent-table (fxmax 16 min-buckets) equal? equal?-hash)
    (make-concurrent-table 64 equal? equal?-hash)
    (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)
    (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)))

(def (%unlink-node-flight! (tr : takeover-tracker) (node-id : :string) (fid : :string)) => :void
  (let ((raw (concurrent-table-ref (takeover-tracker-by-node-ct tr) node-id #f)))
    (when raw
      (using (bk (:- raw %node-flight-bucket) :- %node-flight-bucket)
        (with-completion-fifo-gate bk.mu
          (hash-remove! bk.tbl fid))))))

(def (flight-state (tr : takeover-tracker) (flight-id : :string)) => :fixnum
  (let ((raw (concurrent-table-ref (takeover-tracker-flights-ct tr) flight-id #f)))
    (if raw (fx-counter-ref (flight-record-state-b (:- raw flight-record))) -1)))

(def (flight-owner (tr : takeover-tracker) (flight-id : :string))
  (let ((raw (concurrent-table-ref (takeover-tracker-flights-ct tr) flight-id #f)))
    (and raw (using (fr (:- raw flight-record) :- flight-record)
               (with-completion-fifo-gate fr.mu fr.owner-node)))))

(def (flight-register! (tr : takeover-tracker) (flight-id : :string)
                       (home-node-id : :string) (epoch : :fixnum)
                       (descriptor #f))
  => flight-record
  (using (t tr :- takeover-tracker)
    (let ((fr (make-flight-record flight-id home-node-id epoch (make-fx-counter +FLIGHT-ACTIVE+)
                                  (make-completion-fifo-gate 'kont-flight) home-node-id descriptor '()))
          (bk (:- (%flight-ct-get-or-create! t.by-node-ct home-node-id
                    (lambda () (make-%node-flight-bucket (make-completion-fifo-gate 'kont-nf-bk) (make-hash-table))))
                  %node-flight-bucket))
          (prev-rec #f))
      (concurrent-table-update! t.flights-ct flight-id
        (lambda (found? old)
          (when found? (set! prev-rec old))
          fr))
      (when (flight-record? prev-rec)
        (let ((old-home (flight-record-home-node-id (:- prev-rec flight-record))))
          (unless (equal? old-home home-node-id)
            (%unlink-node-flight! t old-home flight-id))))
      (with-completion-fifo-gate (%node-flight-bucket-mu bk)
        (hash-put! (%node-flight-bucket-tbl bk) flight-id fr))
      (fx-counter-add! t.stat-registered-b 1)
      fr)))

(def (%notify-waiters! (tr : takeover-tracker) (ths : :list) msg) => :void
  (for-each (lambda (th)
              (with-catch
                (lambda (_e)
                  (fx-counter-add! (takeover-tracker-stat-wakeup-faults-b tr) 1)
                  (void))
                (lambda ()
                  (host-thread-send th msg)
                  (fx-counter-add! (takeover-tracker-stat-wakeups-b tr) 1)
                  (void))))
            ths))

(def (flight-register-waiter! (tr : takeover-tracker) (flight-id : :string) th) => :boolean
  (let ((raw (concurrent-table-ref (takeover-tracker-flights-ct tr) flight-id #f)))
    (if (not raw) #f
      (using (fr (:- raw flight-record) :- flight-record)
        (let-values (((immediate? msg)
                      (with-completion-fifo-gate fr.mu
                        (let ((st (fx-counter-ref fr.state-b)) (owner fr.owner-node) (ep fr.epoch))
                          (if (fx= st +FLIGHT-ACTIVE+)
                            (begin
                              (set! fr.wake-threads (cons th fr.wake-threads))
                              (values #f #f))
                            (values #t
                                    (if (fx= st +FLIGHT-COMPLETED+)
                                      ['flight-completed flight-id owner]
                                      ['flight-takeover flight-id fr.home-node-id owner ep])))))))
          (when immediate?
            (%notify-waiters! tr (list th) msg))
          #t)))))

;; Shared single-winner CAS transition (`ACTIVE -> target-state`). Zero split-brain.
(def (%flight-transition! (tr : takeover-tracker) (flight-id : :string)
                          (expected-home : :string) (target-state : :fixnum)
                          (new-owner : :string) (new-epoch : :fixnum))
  => :boolean
  (using (t tr :- takeover-tracker)
    (let ((raw (concurrent-table-ref t.flights-ct flight-id #f)))
      (if (not raw) #f
        (using (fr (:- raw flight-record) :- flight-record)
          (if (not (equal? fr.home-node-id expected-home))
            (begin (fx-counter-add! t.stat-late-blocked-b 1) #f)
            (let-values (((won? waiters)
                          (with-completion-fifo-gate fr.mu
                            (if (%flight-cas-eq! fr.state-b +FLIGHT-ACTIVE+ target-state)
                              (let ((ws fr.wake-threads))
                                (set! fr.owner-node new-owner)
                                (when (fx= target-state +FLIGHT-TAKEN-OVER+) (set! fr.epoch new-epoch))
                                (set! fr.wake-threads '())
                                (values #t ws))
                              (values #f '())))))
              (if won?
                (begin
                  (%unlink-node-flight! t expected-home flight-id)
                  (if (fx= target-state +FLIGHT-COMPLETED+)
                    (begin (fx-counter-add! t.stat-completed-b 1)
                           (%notify-waiters! t waiters ['flight-completed flight-id new-owner]))
                    (begin (fx-counter-add! t.stat-taken-over-b 1)
                           (%notify-waiters! t waiters ['flight-takeover flight-id expected-home new-owner new-epoch])))
                  #t)
                (begin (fx-counter-add! t.stat-late-blocked-b 1) #f)))))))))

(def (flight-try-complete! (tr : takeover-tracker) (flight-id : :string) (from-node : :string))
  => :boolean
  (%flight-transition! tr flight-id from-node +FLIGHT-COMPLETED+ from-node 0))

(def (flight-try-takeover! (tr : takeover-tracker) (flight-id : :string)
                           (dead-node : :string) (new-node : :string) (new-epoch : :fixnum))
  => :boolean
  (%flight-transition! tr flight-id dead-node +FLIGHT-TAKEN-OVER+ new-node new-epoch))

;; `O(|flights_on_dead_node|)` single-winner CAS disconnect transfer.
(def (flight-claim-node-disconnect! (tr : takeover-tracker) (dead-node : :string)
                                    (choose-target-fn : :procedure) (new-epoch : :fixnum))
  (let ((raw (concurrent-table-ref (takeover-tracker-by-node-ct tr) dead-node #f)))
    (if (not raw) (values '() 0)
      (let ((snapshot
             (using (bk (:- raw %node-flight-bucket) :- %node-flight-bucket)
               (with-completion-fifo-gate bk.mu
                 (let ((acc '()))
                   (hash-for-each (lambda (_k v) (set! acc (cons v acc))) bk.tbl)
                   acc)))))
        (let lp ((xs snapshot) (claimed '()) (skipped 0))
          (if (null? xs)
            (values (reverse claimed) skipped)
            (let* ((fr (:- (car xs) flight-record))
                   (fid (flight-record-flight-id fr))
                   (tgt (and (fx= (fx-counter-ref (flight-record-state-b fr)) +FLIGHT-ACTIVE+)
                             (choose-target-fn fr))))
              (if (and (string? tgt) (flight-try-takeover! tr fid dead-node tgt new-epoch))
                (lp (cdr xs)
                    (cons `((flight-id . ,fid) (from-node . ,dead-node) (to-node . ,tgt)
                            (epoch . ,new-epoch) (descriptor . ,(flight-record-descriptor fr)))
                          claimed)
                    skipped)
                (lp (cdr xs) claimed (fx+ skipped 1))))))))))

(def (takeover-tracker-stats (tr : takeover-tracker)) => :list
  (using (t tr :- takeover-tracker)
    `((registered . ,(fx-counter-ref t.stat-registered-b))
      (completed . ,(fx-counter-ref t.stat-completed-b))
      (taken-over . ,(fx-counter-ref t.stat-taken-over-b))
      (late-or-duplicate-blocked . ,(fx-counter-ref t.stat-late-blocked-b))
      (zero-sleep-wakeups . ,(fx-counter-ref t.stat-wakeups-b))
      (wakeup-faults . ,(fx-counter-ref t.stat-wakeup-faults-b)))))
