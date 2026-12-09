;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D2 Lock-Free Batched Async Micro-Streaming, Fair Two-Queue Merger &
;;; Chase-Lev Work-Stealing CPU Overlap Pool (`runtime/concurrency/micro-stream.ss`).
;;;
;;; Implements ADR-0073 §3.9 Law 1 (`REQ-ANIP-1`), grounded in:
;;;   - Upstream `:std/sync/concurrent` `LFQueue` (128B-padded segmented ring MPMC),
;;;     `WSDeque` (128B-padded C-accelerated Chase-Lev deque), and `ConcurrentTable`
;;;     (verified upstream by CBMC `concurrent-lfq-wsdeque-table-smp`).
;;;   - `dev/proofs/lean/TwoQueueReceiptMerge.lean` (`finite_merge`: `2*(d+1)` turns).
;;;   - `dev/proofs/lean/MicroStreamReceiptSafety.lean` (4/4 pure Lean 4 bridge thms).
;;;   - Zero `thread-sleep!`, zero `Any`/`:t`, zero `server/` or `csrc/` FFI (Lever E).

(import :std/sync/atomic
        :std/sync/channel
        :std/sync/completion
        :std/sync/concurrent
        :std/sync/mutex-guard
        :std/sync/threads
        "./atomic.ss")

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
        ;; Compact fire-and-forget StepRow / StepReceipt micro-stream broker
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
        ;; Persistent Chase-Lev WSDeque actor overlap pool
        (struct-out ws-steal-pool)
        (struct-out ws-async-handle)
        create-ws-steal-pool
        ws-steal-pool-close!
        ws-pool-for-each-range!
        ws-pool-submit-async!
        ws-pool-await-async!
        ws-steal-pool-stats
        ensure-default-ws-pool!
        with-default-ws-pool
        default-ws-pool-for-each-range!
        default-ws-pool-submit-async!
        default-ws-pool-active-workers
        default-ws-pool-inflight
        shutdown-default-ws-pool!)

(def (new-lf-queue) (make-lf-queue))
(def (lfq-enqueue! q val) (lf-queue-enqueue! q val))
(def (lfq-try-dequeue! q) (lf-queue-try-dequeue! q))
(def (lfq-empty? q) => :boolean (if (lf-queue-empty? q) #t #f))

(def (%new-ws-deque (cap : :fixnum)) (make-ws-deque cap))
(def (%wsd-push! dq val) => :boolean (ws-deque-push! dq val))
(def (%wsd-pop! dq) (ws-deque-try-pop! dq))
(def (%wsd-steal! dq) (ws-deque-try-steal! dq))

;; GC-stable lock-free hash for `eq?` sidecar `ConcurrentTable`s:
;; Avoids Gambit's weak `object->serial-number` table (`eq?-hash`), which can
;; both acquire the global serial-number mutex on every hot scheduler lookup and
;; reassign serial numbers across GC cycles on movable structs. Immediate fixnums
;; and interned symbols remain fully sharded; singleton state structs (`server-state`,
;; `cluster-state`) compare via wait-free `##eq?` in bucket 0 (~2 ns).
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
;; 1. Fair Alternating Two-Queue Lock-Free Merger (`TwoQueueReceiptMerge.lean`)
;; ============================================================================

;; Single-owner consumer drains `watched-q` and `peer-q` with strict alternating
;; `turn` (`0 = watched`, `1 = peer`), rotating even when a sampled lane is empty.
;; Guarantees `2 * (d + 1)` bounded import against unbounded traffic on either lane.
(defstruct two-queue-merger
  (watched-q
   peer-q
   pending-watched
   pending-peer
   (turn-box        : :box)      ;; owner-private fixnum: 0=watched, 1=peer
   stat-enq-watched
   stat-enq-peer
   stat-imported)
  final: #t
  id: tao3k/kontinuum#two-queue-merger)

(def (new-two-queue-merger) => two-queue-merger
  (make-two-queue-merger
    (new-lf-queue) (new-lf-queue)
    (make-fx-counter 0) (make-fx-counter 0)
    (box 0)
    (make-fx-counter 0) (make-fx-counter 0) (make-fx-counter 0)))

(def (two-queue-enqueue! (mq : two-queue-merger) (lane : :symbol) item) => :void
  (using (m mq :- two-queue-merger)
    (if (eq? lane 'watched)
      (begin
        (lfq-enqueue! m.watched-q item)
        (fx-counter-add! m.pending-watched 1)
        (fx-counter-add! m.stat-enq-watched 1))
      (begin
        (lfq-enqueue! m.peer-q item)
        (fx-counter-add! m.pending-peer 1)
        (fx-counter-add! m.stat-enq-peer 1))))
  (void))

(def (two-queue-pending-count (mq : two-queue-merger)) => :fixnum
  (using (m mq :- two-queue-merger)
    (fxmax 0 (fx+ (fx-counter-ref m.pending-watched)
                  (fx-counter-ref m.pending-peer)))))

(def (two-queue-empty? (mq : two-queue-merger)) => :boolean
  (using (m mq :- two-queue-merger)
    (and (lfq-empty? m.watched-q)
         (lfq-empty? m.peer-q))))

;; Drain up to `max-items` (`<= 0` means drain all currently available) using strict
;; alternating turns. Stops as soon as BOTH consecutive turns observe empty queues.
(def (two-queue-drain-batch! (mq : two-queue-merger) (max-items : :fixnum := 0)) => :list
  (using (m mq :- two-queue-merger)
    (let ((cap (if (fx> max-items 0) max-items 1073741823)))
      (let lp ((turn (:- (unbox m.turn-box) :fixnum))
               (taken 0 :- :fixnum)
               (empty-streak 0 :- :fixnum)
               (acc '() :- :list))
        => :list
        (if (or (fx>= taken cap) (fx>= empty-streak 2))
          (begin
            (set-box! m.turn-box turn)
            (when (fx> taken 0)
              (fx-counter-add! m.stat-imported taken))
            (reverse acc))
          (let ((nxt-turn (fxxor turn 1)))
            (let-values (((ok? val)
                          (if (fx= turn 0)
                            (lfq-try-dequeue! m.watched-q)
                            (lfq-try-dequeue! m.peer-q))))
              (if ok?
                (begin
                  (if (fx= turn 0)
                    (fx-counter-add! m.pending-watched -1)
                    (fx-counter-add! m.pending-peer -1))
                  (lp nxt-turn (fx+ taken 1) 0 (cons val acc)))
                (lp nxt-turn taken (fx+ empty-streak 1) acc)))))))))

(def (two-queue-stats (mq : two-queue-merger))
  (using (m mq :- two-queue-merger)
    `((pending_watched . ,(fx-counter-ref m.pending-watched))
      (pending_peer . ,(fx-counter-ref m.pending-peer))
      (enqueued_watched . ,(fx-counter-ref m.stat-enq-watched))
      (enqueued_peer . ,(fx-counter-ref m.stat-enq-peer))
      (imported_total . ,(fx-counter-ref m.stat-imported)))))

;; ============================================================================
;; 2. Fire-and-Forget Batched Async Micro-Stream Broker (`REQ-ANIP-1`)
;; ============================================================================

;; Compact handle-only token step request (`0` JSON/hash-table allocation).
;; `reply-target` is a Gambit thread (`thread-send`), an `LFQueue`, a procedure, or `#f`.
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

(defstruct micro-stream-broker
  ((merger           : two-queue-merger)
   next-wait-key
   batch-epoch
   sleeping?
   seq-fence
   (wake-mu          : :mutex)
   (wake-cv          : :condvar)
   stat-wake-signals
   stat-wake-skipped
   stat-batches
   stat-receipts)
  final: #t
  id: tao3k/kontinuum#micro-stream-broker)

(def (new-micro-stream-broker) => micro-stream-broker
  (make-micro-stream-broker
    (new-two-queue-merger)
    (make-fx-counter 1)
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-mutex 'kont-mstream-wake)
    (make-condition-variable 'kont-mstream-cv)
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-fx-counter 0)))

(def (micro-stream-next-wait-key! (brk : micro-stream-broker)) => :fixnum
  (using (b brk :- micro-stream-broker)
    (fx-counter-add! b.next-wait-key 1)))

(def (micro-stream-wake! (brk : micro-stream-broker)) => :void
  (using (b brk :- micro-stream-broker)
    (with-owned-mutex-wait b.wake-mu
      (%cv-signal! b.wake-cv))
    (fx-counter-add! b.stat-wake-signals 1))
  (void))

;; Lock-free fire-and-forget enqueue with zero-mutex wakeup skip when scheduler is active.
;; Uses `seq_cst` Dekker cross-visibility (`MicroStreamReceiptSafety.lean` Thm 4).
(def (micro-stream-submit! (brk : micro-stream-broker) (row : step-row)) => :void
  (using (b brk :- micro-stream-broker)
    (two-queue-enqueue! b.merger (step-row-lane row) row)
    (fx-counter-set-sc! b.seq-fence 1)
    (if (fx= (fx-counter-ref-sc b.sleeping?) 1)
      (micro-stream-wake! brk)
      (fx-counter-add! b.stat-wake-skipped 1)))
  (void))

(def (micro-stream-drain-batch! (brk : micro-stream-broker) (max-batch : :fixnum := 64))
  (using (b brk :- micro-stream-broker)
    (let ((rows (two-queue-drain-batch! b.merger max-batch)))
      (if (null? rows)
        (values '() (fx-counter-ref b.batch-epoch))
        (let ((ep (fx+ (fx-counter-add! b.batch-epoch 1) 1)))
          (fx-counter-add! b.stat-batches 1)
          (values rows ep))))))

;; Zero-sleep condvar wait when empty (Dekker-safe re-check under scoped mutex guard).
(def (micro-stream-wait-or-drain! (brk : micro-stream-broker)
                                  (max-batch : :fixnum := 64)
                                  (timeout-s #f))
  (let-values (((rows ep) (micro-stream-drain-batch! brk max-batch)))
    (if (pair? rows)
      (values rows ep)
      (using (b brk :- micro-stream-broker)
        (with-owned-mutex-wait b.wake-mu
          (unwind-protect
            (begin
              (fx-counter-set-sc! b.sleeping? 1)
              (fx-counter-ref-sc b.seq-fence)
              (unless (not (two-queue-empty? b.merger))
                (%cv-wait-relock-timeout! b.wake-mu b.wake-cv timeout-s)))
            (fx-counter-set-sc! b.sleeping? 0)))
        (micro-stream-drain-batch! brk max-batch)))))

;; Batch-deliver receipts verifying exact 1-to-1 `wait-key` alignment (`receipt_batch_waitkey_bijection`).
(def (micro-stream-publish-receipts! (brk : micro-stream-broker)
                                     (rows : :list)
                                     (receipts : :list))
  => :fixnum
  (using (b brk :- micro-stream-broker)
    (let lp ((rs rows :- :list) (cs receipts :- :list) (sent 0 :- :fixnum))
      => :fixnum
      (cond
       ((and (null? rs) (null? cs))
        (when (fx> sent 0) (fx-counter-add! b.stat-receipts sent))
        sent)
       ((or (null? rs) (null? cs))
        (error "micro-stream receipt batch length mismatch")
        0)
       (else
        (let* ((row  (:- (car rs) step-row))
               (rcpt (:- (car cs) step-receipt)))
          (unless (fx= (step-row-wait-key row) (step-receipt-wait-key rcpt))
            (error "micro-stream wait-key mismatch"
                   (step-row-wait-key row) (step-receipt-wait-key rcpt)))
          (let ((tgt (step-row-reply-target row)))
            (cond
             ((thread? tgt)    (thread-send tgt (cons 'kont-step-receipt rcpt)))
             ((procedure? tgt) (tgt rcpt))
             (tgt              (lfq-enqueue! tgt rcpt))))
          (lp (cdr rs) (cdr cs) (fx+ sent 1))))))))

(def (micro-stream-stats (brk : micro-stream-broker))
  (using (b brk :- micro-stream-broker)
    (append (two-queue-stats b.merger)
            `((batch_epoch . ,(fx-counter-ref b.batch-epoch))
              (batches_total . ,(fx-counter-ref b.stat-batches))
              (receipts_total . ,(fx-counter-ref b.stat-receipts))
              (wake_signals . ,(fx-counter-ref b.stat-wake-signals))
              (wake_skipped_active . ,(fx-counter-ref b.stat-wake-skipped))))))

;; ============================================================================
;; 3. Persistent Chase-Lev `WSDeque` CPU Overlap Pool (`REQ-ANIP-1`)
;; ============================================================================

;; Packs `(lo, hi)` (28-bit each, supports up to 268M elements) into ONE unboxed fixnum!
(def (%pack-chunk (lo : :fixnum) (hi : :fixnum)) => :fixnum
  (fxior (fxarithmetic-shift-left lo 28) (fxand hi #xFFFFFFF)))
(def (%chunk-lo (pk : :fixnum)) => :fixnum (fxarithmetic-shift-right pk 28))
(def (%chunk-hi (pk : :fixnum)) => :fixnum (fxand pk #xFFFFFFF))

(defstruct ws-steal-pool
  ((workers      : :fixnum)
   (deques       : :vector)
   overflow-q
   (threads      : :vector)
   (scratch-bufs : :vector)
   (dispatch-mu  : :mutex)
   (err-mu       : :mutex)
   (done-ch      : :object)     ;; native `:std/sync/channel` completion barrier
   (active-fn    : :object)     ;; atomic-box holding current wave procedure
   (active-err   : :object)     ;; atomic-box holding first wave error
   active-rem
   active-bg
   (epoch        :- :fixnum)
   (closed?      :- :boolean)
   (closed-b     : :object)
   stat-waves
   stat-chunks
   stat-steals
   stat-overflows)
  final: #t
  id: tao3k/kontinuum#ws-steal-pool)

(def (%ws-record-err! (p : ws-steal-pool) err) => :void
  (using (pl p :- ws-steal-pool)
    (with-owned-mutex-wait pl.err-mu
      (unless (atomic-box-ref pl.active-err (memory-order acquire))
        (atomic-box-set! pl.active-err err (memory-order release)))))
  (void))

(def (%ws-try-grab-chunk (pl : ws-steal-pool) (tid : :fixnum) (eff-w : :fixnum))
  (using (p pl :- ws-steal-pool)
    (let-values (((ok? pk) (%wsd-pop! (vector-ref p.deques tid))))
      (if ok?
        (values #t pk #f)
        (let-values (((ov? opk) (lfq-try-dequeue! p.overflow-q)))
          (if ov?
            (values #t opk #f)
            (let steal-lp ((off 1 :- :fixnum))
              (if (fx>= off eff-w)
                (values #f 0 #f)
                (let* ((vic (fxremainder (fx+ tid off) eff-w)))
                  (let-values (((st? spk) (%wsd-steal! (vector-ref p.deques vic))))
                    (if st?
                      (values #t spk #t)
                      (steal-lp (fx+ off 1)))))))))))))

(def (%ws-drain-wave! (pl : ws-steal-pool) (tid : :fixnum) (eff-w : :fixnum) (fn : :procedure))
  => :void
  (using (p pl :- ws-steal-pool)
    (let ((sbuf (vector-ref p.scratch-bufs tid)))
      (let lp ((misses 0 :- :fixnum))
        (when (fx> (fx-counter-ref p.active-rem) 0)
          (let-values (((ok? pk stolen?) (%ws-try-grab-chunk p tid eff-w)))
            (if ok?
              (begin
                (when stolen? (fx-counter-add! p.stat-steals 1))
                (with-catch
                  (lambda (e) (%ws-record-err! p e))
                  (lambda ()
                    (let ((ipk (:- pk :fixnum)))
                      (fn tid sbuf (%chunk-lo ipk) (%chunk-hi ipk)))))
                (fx-counter-add! p.active-rem -1)
                (lp 0))
              (begin
                (when (fx>= misses 2) (thread-yield!))
                (lp (fx+ misses 1)))))))))
  (void))

(def (%ws-rollback-threads! (ths : :vector) (started : :fixnum)) => :void
  (let slp ((k 0 :- :fixnum))
    (when (fx< k started)
      (let ((th (vector-ref ths k)))
        (when (thread? th)
          (with-catch void (lambda () (thread-send (:- th :thread) 'shutdown)))))
      (slp (fx+ k 1))))
  (let jlp ((k 0 :- :fixnum))
    (when (fx< k started)
      (let ((th (vector-ref ths k)))
        (when (thread? th)
          (with-catch void (lambda () (thread-join! (:- th :thread))))))
      (jlp (fx+ k 1))))
  (void))

(def (create-ws-steal-pool (workers : :fixnum)
                           (deque-cap : :fixnum := 256)
                           (scratch-cap : :fixnum := 16))
  => ws-steal-pool
  (let* ((w    (fxmax 1 workers))
         (bg   (fx- w 1))
         (cap  (fxmax 16 deque-cap))
         (scap (fxmax 16 scratch-cap))
         (dqs  (make-vector w #f))
         (sbs  (make-vector w #f))
         (ths  (make-vector bg #f))
         (dch  (make-channel (fxmax 1 bg)))
         (pool (make-ws-steal-pool
                 w dqs (new-lf-queue) ths sbs
                 (make-mutex 'kont-ws-dispatch) (make-mutex 'kont-ws-err)
                 dch
                 (make-atomic-box #f) (make-atomic-box #f)
                 (make-fx-counter 0) (make-fx-counter 0)
                 0 #f (make-fx-counter 0)
                 (make-fx-counter 0) (make-fx-counter 0)
                 (make-fx-counter 0) (make-fx-counter 0))))
    (let ilp ((i 0 :- :fixnum))
      (when (fx< i w)
        (vector-set! dqs i (%new-ws-deque cap))
        (vector-set! sbs i (make-s32vector scap 0))
        (ilp (fx+ i 1))))
    (let ((started 0))
      (with-catch
        (lambda (e)
          (%ws-rollback-threads! ths started)
          (raise e))
        (lambda ()
          (let blp ((k 0 :- :fixnum))
            (when (fx< k bg)
              (let* ((tid (fx+ k 1))
                     (th  (spawn/name 'kont-ws-worker
                            (lambda ()
                              (let wlp ()
                                (let ((msg (thread-receive)))
                                  (when (pair? msg)
                                    (let ((ep    (:- (car msg) :fixnum))
                                          (eff-w (:- (cdr msg) :fixnum))
                                          (fn    (atomic-box-ref (ws-steal-pool-active-fn pool)
                                                                 (memory-order acquire))))
                                      (unwind-protect
                                        (when (procedure? fn)
                                          (%ws-drain-wave! pool tid eff-w (:- fn :procedure)))
                                        (channel-put dch ep)))
                                    (wlp))))))))
                (vector-set! ths k th)
                (set! started (fx+ k 1))
                (blp (fx+ k 1))))))))
    pool))

(def (ws-steal-pool-close! (pool : ws-steal-pool)) => :void
  (using (p pool :- ws-steal-pool)
    (with-owned-mutex-wait p.dispatch-mu
      (when (fx= (fx-counter-cas! p.closed-b 0 1) 0)
        (set! p.closed? #t)
        (let ((bg (vector-length p.threads)))
          (let slp ((k 0 :- :fixnum))
            (when (fx< k bg)
              (with-catch void (lambda () (thread-send (vector-ref p.threads k) 'shutdown)))
              (slp (fx+ k 1))))
          (let jlp ((k 0 :- :fixnum))
            (when (fx< k bg)
              (with-catch void (lambda () (thread-join! (vector-ref p.threads k))))
              (jlp (fx+ k 1))))))))
  (void))

;; Dynamically load-balanced `[0, n)` execution across Chase-Lev `WSDeque`s.
;; Unwind-drains every woken worker from `done-ch` before releasing `dispatch-mu`.
(def (ws-pool-for-each-range! (pool : ws-steal-pool)
                              (n : :fixnum)
                              (worker-fn : :procedure)
                              (chunk-size : :fixnum := 0))
  => :fixnum
  (using (p pool :- ws-steal-pool)
    (:-
      (with-owned-mutex-wait p.dispatch-mu
        (when (or p.closed? (fx= (fx-counter-ref p.closed-b) 1))
          (error "ws-steal-pool is closed"))
        (if (fx<= n 0)
          0
          (let* ((eff-w (fxmin p.workers n)))
            (fx-counter-add! p.stat-waves 1)
            (if (fx<= eff-w 1)
              (begin
                (set! p.epoch (fx+ p.epoch 1))
                (fx-counter-add! p.stat-chunks 1)
                (worker-fn 0 (vector-ref p.scratch-bufs 0) 0 n)
                1)
              (let* ((ep    (fx+ p.epoch 1))
                     (csize (if (fx> chunk-size 0)
                              chunk-size
                              (fxmax 1 (fxquotient n (fx* eff-w 4)))))
                     (bg    (fx- eff-w 1))
                     (nchk  0)
                     (woken 0))
                (set! p.epoch ep)
                (atomic-box-set! p.active-fn worker-fn (memory-order release))
                (atomic-box-set! p.active-err #f (memory-order release))
                ;; Seed fine-grained unboxed `(lo, hi)` chunks round-robin before wake.
                (let slp ((lo 0 :- :fixnum) (ci 0 :- :fixnum))
                  (when (fx< lo n)
                    (let* ((hi  (fxmin n (fx+ lo csize)))
                           (pk  (%pack-chunk lo hi))
                           (dst (fxremainder ci eff-w)))
                      (unless (%wsd-push! (vector-ref p.deques dst) pk)
                        (lfq-enqueue! p.overflow-q pk)
                        (fx-counter-add! p.stat-overflows 1))
                      (set! nchk (fx+ nchk 1))
                      (slp hi (fx+ ci 1)))))
                (fx-counter-add! p.stat-chunks nchk)
                (fx-counter-set! p.active-bg bg)
                (fx-counter-set! p.active-rem nchk)
                (unwind-protect
                  (begin
                    ;; Release wake signal via zero-hop native actor mailboxes.
                    (let ((wake-msg (cons ep eff-w)))
                      (let wlp ((k 0 :- :fixnum))
                        (when (fx< k bg)
                          (thread-send (vector-ref p.threads k) wake-msg)
                          (set! woken (fx+ woken 1))
                          (wlp (fx+ k 1)))))
                    ;; Lane 0 executes inline and steals alongside background actors.
                    (%ws-drain-wave! p 0 eff-w worker-fn))
                  ;; Always drain every woken background actor before clearing wave state.
                  (begin
                    (let dlp ((d 0 :- :fixnum))
                      (when (fx< d woken)
                        (channel-get p.done-ch)
                        (dlp (fx+ d 1))))
                    (atomic-box-set! p.active-fn #f (memory-order release))))
                (let ((err (atomic-box-ref p.active-err (memory-order acquire))))
                  (atomic-box-set! p.active-err #f (memory-order release))
                  (when err (raise err)))
                eff-w)))))
      :fixnum)))

;; Non-blocking async overlap handle (runs `ws-pool-for-each-range!` concurrently
;; with an active GPU async ticket on Slot 0 / Slot 1).
(defstruct ws-async-handle
  ((thread : :thread))
  final: #t
  id: tao3k/kontinuum#ws-async-handle)

(def (ws-pool-submit-async! (pool : ws-steal-pool)
                            (n : :fixnum)
                            (worker-fn : :procedure)
                            (chunk-size : :fixnum := 0))
  => ws-async-handle
  (let ((th (spawn/name 'kont-ws-overlap
              (lambda () (ws-pool-for-each-range! pool n worker-fn chunk-size)))))
    (make-ws-async-handle th)))

(def (ws-pool-await-async! (h : ws-async-handle)) => :fixnum
  (using (ah h :- ws-async-handle)
    (:- (thread-join! ah.thread) :fixnum)))

(def (ws-steal-pool-stats (pool : ws-steal-pool))
  (using (p pool :- ws-steal-pool)
    `((workers . ,p.workers)
      (waves_total . ,(fx-counter-ref p.stat-waves))
      (chunks_total . ,(fx-counter-ref p.stat-chunks))
      (steals_total . ,(fx-counter-ref p.stat-steals))
      (overflow_chunks_total . ,(fx-counter-ref p.stat-overflows)))))

;; Borrow-fenced default work-stealing actor pool slot:
;; drains every inflight sync and async wave to `inflight == 0` via `:std/sync/completion`
;; before closing any superseded pool (zero resize/shutdown UAF, zero double-close).
(defstruct %ws-lease-entry
  ((pool       : ws-steal-pool)
   (workers    : :fixnum)
   (closing-b  : :object)
   (inflight-b : :object)
   (drain-comp : :object)
   (closed-b   : :object))
  final: #t)

(def (%make-ws-lease-entry (workers : :fixnum)) => %ws-lease-entry
  (let ((w (fxmax 1 workers)))
    (make-%ws-lease-entry
      (create-ws-steal-pool w 256 16)
      w
      (make-fx-counter 0)
      (make-fx-counter 0)
      (make-completion 'ws-lease-drain)
      (make-fx-counter 0))))

(def (%ws-lease-release! (ent : %ws-lease-entry)) => :void
  (using (e ent :- %ws-lease-entry)
    (let ((prev (fx-counter-add! e.inflight-b -1)))
      (when (and (fx= prev 1) (fx= (fx-counter-ref e.closing-b) 1))
        (completion-try-post! e.drain-comp #t))))
  (void))

(def (%ws-lease-drain-and-close! (ent : %ws-lease-entry)) => :void
  (using (e ent :- %ws-lease-entry)
    (fx-counter-set! e.closing-b 1)
    (when (fx= (fx-counter-ref e.inflight-b) 0)
      (completion-try-post! e.drain-comp #t))
    (completion-wait! e.drain-comp)
    (when (fx= (fx-counter-cas! e.closed-b 0 1) 0)
      (ws-steal-pool-close! e.pool)))
  (void))

(def %default-ws-pool-mu (make-mutex 'kont-default-ws-pool))
(def %default-ws-entry-box (make-atomic-box #f))

(def (%acquire-default-ws-entry! (workers : :fixnum) (borrow? : :boolean))
  (let ((w (fxmax 1 workers))
        (retired #f))
    (let ((entry
           (with-owned-mutex-wait %default-ws-pool-mu
             (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
               (if (and (%ws-lease-entry? cur)
                        (fx= (fx-counter-ref (%ws-lease-entry-closing-b (:- cur %ws-lease-entry))) 0)
                        (not (ws-steal-pool-closed? (%ws-lease-entry-pool (:- cur %ws-lease-entry))))
                        (fx>= (%ws-lease-entry-workers (:- cur %ws-lease-entry)) w))
                 (let ((e (:- cur %ws-lease-entry)))
                   (when borrow? (fx-counter-add! (%ws-lease-entry-inflight-b e) 1))
                   e)
                 (let ((fresh (%make-ws-lease-entry w)))
                   (when (%ws-lease-entry? cur)
                     (set! retired (:- cur %ws-lease-entry))
                     (fx-counter-set! (%ws-lease-entry-closing-b (:- cur %ws-lease-entry)) 1))
                   (when borrow? (fx-counter-add! (%ws-lease-entry-inflight-b fresh) 1))
                   (atomic-box-set! %default-ws-entry-box fresh (memory-order release))
                   fresh))))))
      (when (%ws-lease-entry? retired)
        (%ws-lease-drain-and-close! (:- retired %ws-lease-entry)))
      (:- entry %ws-lease-entry))))

(def (ensure-default-ws-pool! (workers : :fixnum := 4)) => ws-steal-pool
  (:- (%ws-lease-entry-pool (%acquire-default-ws-entry! workers #f)) ws-steal-pool))

(def (with-default-ws-pool (workers : :fixnum) (proc : :procedure))
  (let ((ent (%acquire-default-ws-entry! workers #t)))
    (unwind-protect
      (proc (%ws-lease-entry-pool ent))
      (%ws-lease-release! ent))))

(def (default-ws-pool-for-each-range! (workers : :fixnum)
                                      (n : :fixnum)
                                      (worker-fn : :procedure)
                                      (chunk-size : :fixnum := 0))
  => :fixnum
  (:- (with-default-ws-pool workers
        (lambda (pool) (ws-pool-for-each-range! pool n worker-fn chunk-size)))
      :fixnum))

(def (default-ws-pool-submit-async! (workers : :fixnum)
                                    (n : :fixnum)
                                    (worker-fn : :procedure)
                                    (chunk-size : :fixnum := 0))
  => ws-async-handle
  (let ((ent (%acquire-default-ws-entry! workers #t)))
    (with-catch
      (lambda (e)
        (%ws-lease-release! ent)
        (raise e))
      (lambda ()
        (let ((th (spawn/name 'kont-ws-overlap
                    (lambda ()
                      (unwind-protect
                        (ws-pool-for-each-range! (%ws-lease-entry-pool ent) n worker-fn chunk-size)
                        (%ws-lease-release! ent))))))
          (make-ws-async-handle th))))))

(def (default-ws-pool-active-workers) => :fixnum
  (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
    (if (%ws-lease-entry? cur)
      (:- (%ws-lease-entry-workers (:- cur %ws-lease-entry)) :fixnum)
      0)))

(def (default-ws-pool-inflight) => :fixnum
  (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
    (if (%ws-lease-entry? cur)
      (fxmax 0 (fx-counter-ref (%ws-lease-entry-inflight-b (:- cur %ws-lease-entry))))
      0)))

(def (shutdown-default-ws-pool!) => :void
  (let ((retired
         (with-owned-mutex-wait %default-ws-pool-mu
           (let ((cur (atomic-box-ref %default-ws-entry-box (memory-order acquire))))
             (atomic-box-set! %default-ws-entry-box #f (memory-order release))
             (when (%ws-lease-entry? cur)
               (fx-counter-set! (%ws-lease-entry-closing-b (:- cur %ws-lease-entry)) 1))
             cur))))
    (when (%ws-lease-entry? retired)
      (%ws-lease-drain-and-close! (:- retired %ws-lease-entry))))
  (void))
