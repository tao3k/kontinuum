;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/concurrency
;;; Feature:   ActorRaceQuorumStreamProtocol
;;;
;;; Zero-Condvar Lock-Free Batched Async Micro-Streaming & Fair Two-Queue Merger
;;; (`runtime/concurrency/micro-stream.ss`; Chase-Lev `WSDeque` pool modularized
;;; in `runtime/concurrency/ws-steal-pool.ss` and re-exported below).
;;;
;;; Implements `REQ-ANIP-1` and `REQ-NARQS-3..4`, grounded in:
;;;   - Upstream `:std/sync/concurrent` `LFQueue`, `ConcurrentTable`,
;;;     `:std/sync/completion` 4-state `%completion-wait-deadline!`, and
;;;     `:std/actor/interaction` `thread-send-fast!`.
;;;   - `dev/proofs/lean/ActorRaceQuorumStream/` (lean-poo).
;;;   - `dev/proofs/quint/actor_race_quorum_stream_spec.qnt`.
;;;   - `dev/proofs/lean/TwoQueueReceiptMerge.lean` & `MicroStreamReceiptSafety.lean`.
;;;   - Zero `make-condition-variable`, zero `thread-sleep!`, zero `server/` or `csrc/` FFI.

(import :std/actor
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        "./ws-steal-pool.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export ;; Low-level lock-free LFQueue & eq? ConcurrentTable facade
        new-lf-queue
        lfq-enqueue!
        lfq-try-dequeue!
        lfq-empty?
        new-eq-concurrent-table
        eq-ct-ref
        eq-ct-get-or-create!
        ;; Fair alternating two-queue merger (`TwoQueueReceiptMerge`)
        (struct-out two-queue-merger)
        new-two-queue-merger
        two-queue-enqueue!
        two-queue-empty?
        two-queue-pending-count
        two-queue-drain-batch!
        two-queue-stats
        ;; Compact fire-and-forget StepRow / StepReceipt lock-free micro-stream broker
        (struct-out step-row)
        (struct-out step-receipt)
        (struct-out micro-stream-broker)
        new-micro-stream-broker
        micro-stream-next-wait-key!
        micro-stream-submit!
        micro-stream-drain-batch!
        micro-stream-wait-or-drain!
        micro-stream-publish-receipts!
        micro-stream-wake!
        micro-stream-stats
        ;; Re-exported Chase-Lev WSDeque native adaptive-spin actor overlap pool
        (import: "./ws-steal-pool.ss"))

(def %mstream-wake-pending '#(kont-mstream-wake-pending))
(def %mstream-timeout-sentinel '#(kont-mstream-timeout))

(def (%ms-now-s) => :flonum
  (:- (exact->inexact (host-clock-now-s)) :flonum))

(def (new-lf-queue) (make-lf-queue))
(def (lfq-enqueue! q val) (lf-queue-enqueue! q val))
(def (lfq-try-dequeue! q) (lf-queue-try-dequeue! q))
(def (lfq-empty? q) => :boolean (if (lf-queue-empty? q) #t #f))

;; GC-stable lock-free hash for `eq?` sidecar `ConcurrentTable`s:
;; Avoids Gambit's weak `object->serial-number` table (`eq?-hash`), which can
;; acquire the global serial-number mutex on hot scheduler lookups and reassign
;; serial numbers across GC cycles on movable structs.
(def (%stable-eq-hash k)
  => :fixnum
  (cond
   ((fixnum? k) (fxand (:- k :fixnum) #x7fffffff))
   ((symbol? k) (fxand (:- (equal?-hash k) :fixnum) #x7fffffff))
   (else 0)))

(def (new-eq-concurrent-table (min-buckets : :fixnum := 64))
  (make-concurrent-table min-buckets eq? %stable-eq-hash))
(def (eq-ct-ref ct key)
  (concurrent-table-ref ct key #f))
(def (eq-ct-get-or-create! ct key ctor)
  (or (concurrent-table-ref ct key #f)
      (let ((fresh (ctor)))
        (concurrent-table-update! ct key
          (lambda (found? old) (if found? old fresh))))))

;; ============================================================================
;; 1. Fair Alternating Two-Queue Lock-Free Merger (Inline MOP Atomics)
;; ============================================================================

;; Single-owner consumer drains `watched-q` and `peer-q` with strict alternating
;; `turn` (`0 = watched`, `1 = peer`), rotating even when a sampled lane is empty.
;; Guarantees `2 * (d + 1)` bounded import against unbounded traffic on either lane.
(defstruct two-queue-merger
  (watched-q
   peer-q
   ;; Cache-line isolation between watched-lane producer counters and peer-lane counters
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   (pending-watched  :- :fixnum)
   (stat-enq-watched :- :fixnum)
   (_q1 : :fixnum) (_q2 : :fixnum) (_q3 : :fixnum) (_q4 : :fixnum)
   (_q5 : :fixnum) (_q6 : :fixnum) (_q7 : :fixnum) (_q8 : :fixnum)
   (pending-peer     :- :fixnum)
   (stat-enq-peer    :- :fixnum)
   (_r1 : :fixnum) (_r2 : :fixnum) (_r3 : :fixnum) (_r4 : :fixnum)
   (_r5 : :fixnum) (_r6 : :fixnum) (_r7 : :fixnum) (_r8 : :fixnum)
   (turn-slot        :- :fixnum)   ;; consumer-private fixnum: 0=watched, 1=peer
   (stat-imported    :- :fixnum))
  final: #t
  id: tao3k/kontinuum#two-queue-merger)

(def (%tqm-add-pending-watched! (m : two-queue-merger) (d : :fixnum)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref two-queue-merger m pending-watched acquire) :fixnum))
           (prev (:- (struct-atomic-cas! two-queue-merger m pending-watched cur (fx+ cur d) acquire-release) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%tqm-add-enq-watched! (m : two-queue-merger)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref two-queue-merger m stat-enq-watched relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! two-queue-merger m stat-enq-watched cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%tqm-add-pending-peer! (m : two-queue-merger) (d : :fixnum)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref two-queue-merger m pending-peer acquire) :fixnum))
           (prev (:- (struct-atomic-cas! two-queue-merger m pending-peer cur (fx+ cur d) acquire-release) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%tqm-add-enq-peer! (m : two-queue-merger)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref two-queue-merger m stat-enq-peer relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! two-queue-merger m stat-enq-peer cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%tqm-add-imported! (m : two-queue-merger) (d : :fixnum)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref two-queue-merger m stat-imported relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! two-queue-merger m stat-imported cur (fx+ cur d) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (new-two-queue-merger) => two-queue-merger
  (make-two-queue-merger
    (new-lf-queue) (new-lf-queue)
    0 0 0 0 0 0 0 0
    0 0
    0 0 0 0 0 0 0 0
    0 0
    0 0 0 0 0 0 0 0
    0 0))

(def (two-queue-enqueue! (mq : two-queue-merger) (lane : :symbol) item) => :void
  (using (m mq :- two-queue-merger)
    (if (eq? lane 'watched)
      (begin
        (%tqm-add-pending-watched! m 1)
        (%tqm-add-enq-watched! m)
        (lfq-enqueue! m.watched-q item))
      (begin
        (%tqm-add-pending-peer! m 1)
        (%tqm-add-enq-peer! m)
        (lfq-enqueue! m.peer-q item))))
  (void))

(def (two-queue-pending-count (mq : two-queue-merger)) => :fixnum
  (using (m mq :- two-queue-merger)
    (fxmax 0 (fx+ (:- (struct-atomic-ref two-queue-merger m pending-watched acquire) :fixnum)
                  (:- (struct-atomic-ref two-queue-merger m pending-peer acquire) :fixnum)))))

(def (two-queue-empty? (mq : two-queue-merger)) => :boolean
  (using (m mq :- two-queue-merger)
    (and (lfq-empty? m.watched-q)
         (lfq-empty? m.peer-q))))

;; Drain up to `max-items` (`<= 0` means drain all currently available) using strict
;; alternating turns. Stops as soon as both consecutive turns observe empty queues.
(def (two-queue-drain-batch! (mq : two-queue-merger) (max-items : :fixnum := 0)) => :list
  (using (m mq :- two-queue-merger)
    (let ((cap (if (fx> max-items 0) max-items 1073741823)))
      (let lp ((turn (:- (struct-atomic-ref two-queue-merger m turn-slot relaxed) :fixnum))
               (taken 0 :- :fixnum)
               (empty-streak 0 :- :fixnum)
               (acc '() :- :list))
        => :list
        (if (or (fx>= taken cap) (fx>= empty-streak 2))
          (begin
            (struct-atomic-set! two-queue-merger m turn-slot turn relaxed)
            (when (fx> taken 0)
              (%tqm-add-imported! m taken))
            (reverse acc))
          (let ((nxt-turn (fxxor turn 1)))
            (let-values (((ok? val)
                          (if (fx= turn 0)
                            (lfq-try-dequeue! m.watched-q)
                            (lfq-try-dequeue! m.peer-q))))
              (if ok?
                (begin
                  (if (fx= turn 0)
                    (%tqm-add-pending-watched! m -1)
                    (%tqm-add-pending-peer! m -1))
                  (lp nxt-turn (fx+ taken 1) 0 (cons val acc)))
                (lp nxt-turn taken (fx+ empty-streak 1) acc)))))))))

(def (two-queue-stats (mq : two-queue-merger))
  (using (m mq :- two-queue-merger)
    `((pending_watched . ,(:- (struct-atomic-ref two-queue-merger m pending-watched acquire) :fixnum))
      (pending_peer . ,(:- (struct-atomic-ref two-queue-merger m pending-peer acquire) :fixnum))
      (enqueued_watched . ,(:- (struct-atomic-ref two-queue-merger m stat-enq-watched acquire) :fixnum))
      (enqueued_peer . ,(:- (struct-atomic-ref two-queue-merger m stat-enq-peer acquire) :fixnum))
      (imported_total . ,(:- (struct-atomic-ref two-queue-merger m stat-imported acquire) :fixnum)))))

;; ============================================================================
;; 2. Zero-Condvar Lock-Free 3-State Completion-Slot Micro-Stream Broker
;; ============================================================================

;; Compact handle-only token step request (`0` JSON/hash-table allocation).
;; `reply-target` is a Gambit thread (`thread-send-fast!`), an `LFQueue`, a procedure, or `#f`.
(defstruct step-row
  ((wait-key    : :fixnum)
   (branch-id   : :fixnum)
   seq-handle
   (pos         : :fixnum)
   (in-tok      : :fixnum)
   (lane        : :symbol)
   reply-target)
  final: #t
  id: tao3k/kontinuum#step-row)

(defstruct step-receipt
  ((wait-key  : :fixnum)
   (branch-id : :fixnum)
   (out-tok   : :fixnum)
   (epoch     : :fixnum)
   (status    : :symbol))
  final: #t
  id: tao3k/kontinuum#step-receipt)

;; ZERO mutexes, ZERO condition variables, ZERO heap-allocated atomic boxes!
;; `wake-comp-slot` implements a lock-free 3-state Dekker SeqCst lattice:
;;   - `#f`                    (`IDLE`)
;;   - `%mstream-wake-pending` (`WAKE_PENDING`, sticky explicit wake token)
;;   - `Completion`            (`SLEEPING`, single-winner steal CAS before post)
(defstruct micro-stream-broker
  ((merger            : two-queue-merger)
   ;; Cache-line isolation between cold merger pointer and hot wake-slot group
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   (wake-comp-slot    : :t)
   (seq-fence-slot    :- :fixnum)
   ;; Cache-line isolation between wake group and monotonic counter/stat group
   (_q1 : :fixnum) (_q2 : :fixnum) (_q3 : :fixnum) (_q4 : :fixnum)
   (_q5 : :fixnum) (_q6 : :fixnum) (_q7 : :fixnum) (_q8 : :fixnum)
   (next-wait-key     :- :fixnum)
   (batch-epoch       :- :fixnum)
   (stat-wake-signals :- :fixnum)
   (stat-wake-skipped :- :fixnum)
   (stat-batches      :- :fixnum)
   (stat-receipts     :- :fixnum))
  final: #t
  id: tao3k/kontinuum#micro-stream-broker)

(def (%msb-fetch-add-wait-key! (b : micro-stream-broker)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref micro-stream-broker b next-wait-key acquire) :fixnum))
           (prev (:- (struct-atomic-cas! micro-stream-broker b next-wait-key cur (fx+ cur 1) acquire-release) :fixnum)))
      (if (fx= prev cur) cur (lp)))))

(def (%msb-inc-epoch! (b : micro-stream-broker)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref micro-stream-broker b batch-epoch acquire) :fixnum))
           (nxt  (fx+ cur 1))
           (prev (:- (struct-atomic-cas! micro-stream-broker b batch-epoch cur nxt acquire-release) :fixnum)))
      (if (fx= prev cur) nxt (lp)))))

(def (%msb-inc-wake-signals! (b : micro-stream-broker)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref micro-stream-broker b stat-wake-signals relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! micro-stream-broker b stat-wake-signals cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%msb-inc-wake-skipped! (b : micro-stream-broker)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref micro-stream-broker b stat-wake-skipped relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! micro-stream-broker b stat-wake-skipped cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%msb-inc-batches! (b : micro-stream-broker)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref micro-stream-broker b stat-batches relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! micro-stream-broker b stat-batches cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%msb-add-receipts! (b : micro-stream-broker) (d : :fixnum)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref micro-stream-broker b stat-receipts relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! micro-stream-broker b stat-receipts cur (fx+ cur d) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (new-micro-stream-broker) => micro-stream-broker
  (make-micro-stream-broker
    (new-two-queue-merger)
    0 0 0 0 0 0 0 0
    #f 0
    0 0 0 0 0 0 0 0
    1 0 0 0 0 0))

(def (micro-stream-next-wait-key! (brk : micro-stream-broker)) => :fixnum
  (using (b brk :- micro-stream-broker)
    (%msb-fetch-add-wait-key! b)))

;; Lock-free 3-state explicit wake (`SLEEPING(c)->IDLE+post`, `IDLE->WAKE_PENDING`,
;; `WAKE_PENDING->WAKE_PENDING`). Zero mutex, zero condvar, zero lost wake.
(def (micro-stream-wake! (brk : micro-stream-broker)) => :void
  (using (b brk :- micro-stream-broker)
    (let lp ()
      (let ((cur (struct-atomic-ref micro-stream-broker b wake-comp-slot sequentially-consistent)))
        (cond
         ((Completion? cur)
          (if (eq? (struct-atomic-cas! micro-stream-broker b wake-comp-slot cur #f sequentially-consistent) cur)
            (begin
              (completion-try-post! (:- cur Completion) #t)
              (%msb-inc-wake-signals! b))
            (lp)))
         ((eq? cur %mstream-wake-pending)
          (void))
         ((not cur)
          (if (eq? (struct-atomic-cas! micro-stream-broker b wake-comp-slot #f %mstream-wake-pending sequentially-consistent) #f)
            (%msb-inc-wake-signals! b)
            (lp)))
         (else
          (void))))))
  (void))

;; Lock-free fire-and-forget enqueue with single-winner Dekker SeqCst wake steal
;; (zero mutex, zero condvar, zero thundering herd).
(def (micro-stream-submit! (brk : micro-stream-broker) (row : step-row)) => :void
  (using (b brk :- micro-stream-broker)
    (two-queue-enqueue! b.merger (step-row-lane row) row)
    (struct-atomic-set! micro-stream-broker b seq-fence-slot 1 sequentially-consistent)
    (let ((cur (struct-atomic-ref micro-stream-broker b wake-comp-slot sequentially-consistent)))
      (if (and (Completion? cur)
               (eq? (struct-atomic-cas! micro-stream-broker b wake-comp-slot cur #f sequentially-consistent) cur))
        (begin
          (completion-try-post! (:- cur Completion) #t)
          (%msb-inc-wake-signals! b))
        (%msb-inc-wake-skipped! b))))
  (void))

(def (micro-stream-drain-batch! (brk : micro-stream-broker) (max-batch : :fixnum := 64))
  (using (b brk :- micro-stream-broker)
    (let ((rows (two-queue-drain-batch! b.merger max-batch)))
      (if (null? rows)
        (values '() (:- (struct-atomic-ref micro-stream-broker b batch-epoch acquire) :fixnum))
        (let ((ep (%msb-inc-epoch! b)))
          (%msb-inc-batches! b)
          (values rows ep))))))

;; Lock-free zero-condvar wait-or-drain using 3-state Completion-slot Dekker exchange
;; and Gerbil-Actor 4-state `%completion-wait-deadline!` (32-iter cross-core fan-out spin).
(def (micro-stream-wait-or-drain! (brk : micro-stream-broker)
                                  (max-batch : :fixnum := 64)
                                  (timeout-s #f))
  (let-values (((rows ep) (micro-stream-drain-batch! brk max-batch)))
    (if (pair? rows)
      (values rows ep)
      (using (b brk :- micro-stream-broker)
        (let ((comp (make-completion 'kont-mstream-wake)))
          (let ((prev (struct-atomic-cas! micro-stream-broker b wake-comp-slot #f comp sequentially-consistent)))
            (cond
             ((eq? prev %mstream-wake-pending)
              (struct-atomic-cas! micro-stream-broker b wake-comp-slot %mstream-wake-pending #f sequentially-consistent))
             ((not prev)
              (unwind-protect
                (begin
                  (struct-atomic-ref micro-stream-broker b seq-fence-slot sequentially-consistent)
                  (when (two-queue-empty? b.merger)
                    (if timeout-s
                      (%completion-wait-deadline!
                        comp
                        (fl+ (%ms-now-s) (:- (exact->inexact timeout-s) :flonum))
                        %mstream-timeout-sentinel)
                      (completion-wait! comp))))
                (when (eq? (struct-atomic-cas! micro-stream-broker b wake-comp-slot comp #f sequentially-consistent) comp)
                  ;; Post `comp` upon uninstall so any concurrent piggybacking waiter
                  ;; that observed `prev = comp` wakes cleanly instead of deadlocking.
                  (completion-try-post! comp #t))))
             ((Completion? prev)
              (struct-atomic-ref micro-stream-broker b seq-fence-slot sequentially-consistent)
              (when (two-queue-empty? b.merger)
                (if timeout-s
                  (%completion-wait-deadline!
                    (:- prev Completion)
                    (fl+ (%ms-now-s) (:- (exact->inexact timeout-s) :flonum))
                    %mstream-timeout-sentinel)
                  (completion-wait! (:- prev Completion)))))))
          (micro-stream-drain-batch! brk max-batch))))))

;; Batch-deliver receipts verifying exact 1-to-1 `wait-key` alignment via `thread-send-fast!`.
;; Pre-validates length equality and all wait-keys before delivering any receipt so
;; mismatches fail closed atomically with zero partial deliveries.
(def (micro-stream-publish-receipts! (brk : micro-stream-broker)
                                     (rows : :list)
                                     (receipts : :list))
  => :fixnum
  (using (b brk :- micro-stream-broker)
    (let chk ((rs rows :- :list) (cs receipts :- :list))
      (cond
       ((and (null? rs) (null? cs)) (void))
       ((or (null? rs) (null? cs))
        (error "micro-stream receipt batch length mismatch"))
       (else
        (let* ((row  (:- (car rs) step-row))
               (rcpt (:- (car cs) step-receipt)))
          (unless (fx= (step-row-wait-key row) (step-receipt-wait-key rcpt))
            (error "micro-stream wait-key mismatch"
                   (step-row-wait-key row) (step-receipt-wait-key rcpt)))
          (chk (cdr rs) (cdr cs))))))
    (let lp ((rs rows :- :list) (cs receipts :- :list) (sent 0 :- :fixnum))
      => :fixnum
      (if (null? rs)
        (begin
          (when (fx> sent 0) (%msb-add-receipts! b sent))
          sent)
        (let* ((row  (:- (car rs) step-row))
               (rcpt (:- (car cs) step-receipt))
               (tgt  (step-row-reply-target row)))
          (cond
           ((thread? tgt)    (thread-send-fast! (:- tgt :thread) (cons 'kont-step-receipt rcpt)))
           ((procedure? tgt) (tgt rcpt))
           (tgt              (lfq-enqueue! tgt rcpt)))
          (lp (cdr rs) (cdr cs) (fx+ sent 1)))))))

(def (micro-stream-stats (brk : micro-stream-broker))
  (using (b brk :- micro-stream-broker)
    (append (two-queue-stats b.merger)
            `((batch_epoch . ,(:- (struct-atomic-ref micro-stream-broker b batch-epoch acquire) :fixnum))
              (batches_total . ,(:- (struct-atomic-ref micro-stream-broker b stat-batches acquire) :fixnum))
              (receipts_total . ,(:- (struct-atomic-ref micro-stream-broker b stat-receipts acquire) :fixnum))
              (wake_signals . ,(:- (struct-atomic-ref micro-stream-broker b stat-wake-signals acquire) :fixnum))
              (wake_skipped_active . ,(:- (struct-atomic-ref micro-stream-broker b stat-wake-skipped acquire) :fixnum))))))
