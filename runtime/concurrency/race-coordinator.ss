;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: runtime/concurrency
;;; Feature:   ActorRaceQuorumStreamProtocol
;;;
;;; Zero-Condvar Native Gerbil-Actor Monotonic Epoch-Fenced Race Cancellation,
;;; Lock-Free Inline-Atomic Streaming First-Winner Arbiter & Completion-Backed
;;; CALM `k-of-n` Monotone Early-Wakeup Collector
;;; (`runtime/concurrency/race-coordinator.ss`).
;;;
;;; Implements `REQ-ANIP-3` and `REQ-NARQS-1..2`, grounded in:
;;;   - `dev/proofs/lean/ActorRaceQuorumStream/` (lean-poo).
;;;   - `dev/proofs/quint/actor_race_quorum_stream_spec.qnt`.
;;;   - `dev/proofs/lean/StreamingRaceCalmSafety.lean` & `BiTemporalIncrementalLatticeAscent.lean`.
;;;   - Zero `make-condition-variable`, zero `%cv-wait-relock*`, zero `thread-sleep!`,
;;;     zero dependency on `server/` or `csrc/` FFI.

(import :gerbil/runtime/thread
        :std/actor
        :std/actor/state
        :std/actor/interaction
        :std/sync/atomic
        :std/sync/completion
        :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :std/sync/threads
        :tao3k/kontinuum/std/ops/atomic-cell-ops
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/host-thread-port-capability host-thread-join! host-thread-yield!))

(export ;; Monotonic epoch-fenced cancellation registry
        (struct-out race-cancel-fence)
        new-race-cancel-fence
        race-acquire-fence-box!
        race-cancel-with-epoch!
        race-cancelled-at-epoch?
        race-box-cancelled-at-epoch?
        race-register-wake-thread!
        race-clear-fence!
        race-fence-stats
        ;; Streaming single-winner lock-free inline-atomic CAS race arbiter
        (struct-out stream-race-arbiter)
        new-stream-race-arbiter
        stream-race-winner-idx
        stream-race-propose!
        stream-race-record-done!
        stream-race-record-shard-done-once!
        stream-race-await-winner!
        stream-race-await-drained!
        stream-race-stats
        ;; CALM k-of-n distinct-issuer Completion-backed early-wakeup collector
        (struct-out calm-quorum-collector)
        new-calm-quorum-collector
        calm-quorum-early-wake-allowed?
        calm-quorum-submit!
        calm-quorum-record-error!
        calm-quorum-await!
        calm-quorum-run!
        calm-quorum-stats)

(def +race-fence-shards+ 16)
(def %race-timeout-sentinel '#(kont-race-timeout))

(def (%rc-now-s) => :flonum
  (:- (exact->inexact (host-clock-now-s)) :flonum))

(def (%make-rc-ct (buckets : :fixnum))
  (make-concurrent-table buckets equal? equal?-hash))
(def (%rc-ref ct key) (concurrent-table-ref ct key #f))
(def (%rc-get-or-create! ct key ctor)
  (or (concurrent-table-ref ct key #f)
      (let ((fresh (ctor)))
        (concurrent-table-update! ct key
          (lambda (found? old) (if found? old fresh))))))
(def (%rc-delete! ct key) => :boolean (concurrent-table-delete! ct key))
(def (%rc-size ct) => :fixnum (concurrent-table-size ct))

(def (%race-fence-shard (race-id : :string)) => :fixnum
  (fxand (equal?-hash race-id) (fx- +race-fence-shards+ 1)))

;; ============================================================================
;; 1. 16-Shard Striped Monotonic Epoch-Fenced Cancellation Registry
;; ============================================================================

(defstruct race-cancel-fence
  ((ct                 : :object)   ;; ConcurrentTable[race-id -> fx-counter(max-cancelled-epoch)]
   (wake-mus           : :vector)   ;; 16-shard mutex vector eliminating global lock contention
   (wake-tbls          : :vector)   ;; 16-shard equal? hash-table vector
   ;; 128-byte cache-line padding between cold pointers and hot inline atomic stats
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   (stat-cancels       :- :fixnum)
   (stat-stale-ignored :- :fixnum)
   (stat-wakes-sent    :- :fixnum)
   (stat-wake-faults   :- :fixnum))
  final: #t
  id: tao3k/kontinuum#race-cancel-fence)

(def (%rcf-inc-cancels! (f : race-cancel-fence)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref race-cancel-fence f stat-cancels relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! race-cancel-fence f stat-cancels cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%rcf-inc-stale! (f : race-cancel-fence)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref race-cancel-fence f stat-stale-ignored relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! race-cancel-fence f stat-stale-ignored cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%rcf-inc-wakes! (f : race-cancel-fence)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref race-cancel-fence f stat-wakes-sent relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! race-cancel-fence f stat-wakes-sent cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%rcf-inc-wake-faults! (f : race-cancel-fence)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref race-cancel-fence f stat-wake-faults relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! race-cancel-fence f stat-wake-faults cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (new-race-cancel-fence (min-buckets : :fixnum := 256)) => race-cancel-fence
  (let ((mus  (make-vector +race-fence-shards+ #f))
        (tbls (make-vector +race-fence-shards+ #f)))
    (do ((i 0 (fx+ i 1))) ((fx= i +race-fence-shards+))
      (vector-set! mus i (make-completion-fifo-gate 'kont-race-wake))
      (vector-set! tbls i (make-hash-table)))
    (make-race-cancel-fence
      (%make-rc-ct min-buckets)
      mus tbls
      0 0 0 0 0 0 0 0
      0 0 0 0)))

;; Obtain (or atomically install) the per-`race-id` monotonic `max-cancelled-epoch` box.
;; Hot per-token decode loops cache this box and run `race-box-cancelled-at-epoch?`
;; (single wait-free `acquire` load, 0 mutexes, `<= 1` token lag).
(def (race-acquire-fence-box! (rf : race-cancel-fence) (race-id : :string))
  (using (f rf :- race-cancel-fence)
    (%rc-get-or-create! f.ct race-id (lambda () (make-fx-counter 0)))))

(def (race-box-cancelled-at-epoch? box (active-epoch : :fixnum)) => :boolean
  (let ((mc (fx-counter-ref box)))
    (and (fx> mc 0) (fx<= active-epoch mc))))

(def (race-cancelled-at-epoch? (rf : race-cancel-fence)
                               (race-id : :string)
                               (active-epoch : :fixnum := 1))
  => :boolean
  (using (f rf :- race-cancel-fence)
    (let ((b (%rc-ref f.ct race-id)))
      (and b (race-box-cancelled-at-epoch? b active-epoch)))))

;; Advance `max-cancelled-epoch` monotonically under the per-shard gate so
;; concurrent `race-cancel-with-epoch!` and `race-clear-fence!` serialize
;; cleanly without orphaned fence boxes or duplicate-epoch double-counting.
;; Non-positive `cancel-epoch <= 0` strictly fails closed (never poisons newer epochs).
;; Immediately sends zero-hop `(kont-race-cancel race-id cancel-epoch)` via `thread-send-fast!`
;; to any parked waiter actors whose `active-epoch <= cancel-epoch` (newer epochs untouched).
(def (race-cancel-with-epoch! (rf : race-cancel-fence)
                              (race-id : :string)
                              (cancel-epoch : :fixnum))
  => :boolean
  (using (f rf :- race-cancel-fence)
    (if (fx<= cancel-epoch 0)
      (begin
        (%rcf-inc-stale! f)
        #f)
      (let* ((eff-ep cancel-epoch)
             (sh     (%race-fence-shard race-id))
             (mu     (vector-ref f.wake-mus sh))
             (tbl    (vector-ref f.wake-tbls sh)))
        (let-values (((advanced? to-wake)
                      (with-completion-fifo-gate mu
                        (let* ((b      (race-acquire-fence-box! rf race-id))
                               (before (fx-counter-ref b)))
                          (if (fx<= eff-ep before)
                            (values #f '())
                            (begin
                              (fx-counter-max! b eff-ep)
                              (let ((ws  (hash-get tbl race-id))
                                    (hit '()))
                                (when (pair? ws)
                                  (let ((keep '()))
                                    (for-each
                                      (lambda (pr)
                                        (if (fx<= (:- (car pr) :fixnum) eff-ep)
                                          (set! hit (cons (cdr pr) hit))
                                          (set! keep (cons pr keep))))
                                      ws)
                                    (if (null? keep)
                                      (hash-remove! tbl race-id)
                                      (hash-put! tbl race-id keep))))
                                (values #t hit))))))))
          (if (not advanced?)
            (begin
              (%rcf-inc-stale! f)
              #f)
            (begin
              (%rcf-inc-cancels! f)
              (for-each
                (lambda (th)
                  (with-catch
                    (lambda (_e) (%rcf-inc-wake-faults! f))
                    (lambda ()
                      (thread-send-fast! (:- th :thread) (list 'kont-race-cancel race-id eff-ep))
                      (%rcf-inc-wakes! f))))
                to-wake)
              #t)))))))

;; Register a parked/sleeping loser Actor thread to receive zero-hop `thread-send-fast!`
;; wakeup on cancel. If already cancelled at `active-epoch`, notifies immediately.
(def (race-register-wake-thread! (rf : race-cancel-fence)
                                 (race-id : :string)
                                 (active-epoch : :fixnum)
                                 (th : :thread))
  => :boolean
  (if (fx<= active-epoch 0)
    #f
    (using (f rf :- race-cancel-fence)
      (let* ((sh  (%race-fence-shard race-id))
             (mu  (vector-ref f.wake-mus sh))
             (tbl (vector-ref f.wake-tbls sh))
             (cancelled-ep
              (with-completion-fifo-gate mu
                (let* ((b  (race-acquire-fence-box! rf race-id))
                       (mc (fx-counter-ref b)))
                  (if (and (fx> mc 0) (fx<= active-epoch mc))
                    mc
                    (begin
                      (hash-put! tbl race-id
                                 (cons (cons active-epoch th) (or (hash-get tbl race-id) '())))
                      0))))))
        (if (fx> (:- cancelled-ep :fixnum) 0)
          (begin
            (with-catch
              (lambda (_e) (%rcf-inc-wake-faults! f))
              (lambda ()
                (thread-send-fast! th (list 'kont-race-cancel race-id cancelled-ep))
                (%rcf-inc-wakes! f)))
            #t)
          #f)))))

;; Clean up `race-id` fence strictly if `cleared-epoch > 0` and no newer cancel
;; (`> cleared-epoch`) or waiter raced in. Non-positive `cleared-epoch` fails closed.
(def (race-clear-fence! (rf : race-cancel-fence)
                        (race-id : :string)
                        (cleared-epoch : :fixnum))
  => :boolean
  (if (fx<= cleared-epoch 0)
    #f
    (using (f rf :- race-cancel-fence)
      (let* ((sh  (%race-fence-shard race-id))
             (mu  (vector-ref f.wake-mus sh))
             (tbl (vector-ref f.wake-tbls sh)))
        (if (with-completion-fifo-gate mu
              (let* ((ws (hash-get tbl race-id))
                     (keep (if (pair? ws)
                             (filter (lambda (pr) (fx> (:- (car pr) :fixnum) cleared-epoch)) ws)
                             '())))
                (if (null? keep)
                  (hash-remove! tbl race-id)
                  (hash-put! tbl race-id keep))
                (let* ((b   (%rc-ref f.ct race-id))
                       (del (and (null? keep)
                                 (or (not b)
                                     (fx<= (fx-counter-ref b) cleared-epoch)))))
                  (when (and del b)
                    (%rc-delete! f.ct race-id))
                  (and del #t))))
          #t #f)))))

(def (race-fence-stats (rf : race-cancel-fence))
  (using (f rf :- race-cancel-fence)
    `((active_fences . ,(%rc-size f.ct))
      (cancels_total . ,(:- (struct-atomic-ref race-cancel-fence f stat-cancels acquire) :fixnum))
      (stale_cancels_ignored . ,(:- (struct-atomic-ref race-cancel-fence f stat-stale-ignored acquire) :fixnum))
      (wake_msgs_sent . ,(:- (struct-atomic-ref race-cancel-fence f stat-wakes-sent acquire) :fixnum))
      (wake_faults . ,(:- (struct-atomic-ref race-cancel-fence f stat-wake-faults acquire) :fixnum)))))

;; ============================================================================
;; 2. Lock-Free Zero-Condvar Inline-Atomic Streaming First-Winner Race Arbiter
;; ============================================================================

;; ZERO mutexes, ZERO condition variables, ZERO heap-allocated atomic boxes!
;; Coordinates winners and shard drain purely through 128B cache-line-isolated
;; inline MOP atomic slots and Gerbil-Actor 4-state lock-free `:std/sync/completion`.
(defstruct stream-race-arbiter
  ((race-id            : :string)
   (race-epoch         : :fixnum)
   (total-shards       : :fixnum)
   (win-comp           : Completion)
   (drain-comp         : Completion)
   on-winner-fn
   ;; 128-byte cache-line padding between cold fields and hot claim/winner group
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   (claim-slot         :- :fixnum)   ;; -1 = unclaimed, >= 0 = unique claimant
   (winner-slot        :- :fixnum)   ;; -1 = hidden until payload published, >= 0 = visible
   (payload-slot       : :t)         ;; release-stored strictly before `winner-slot`
   (stale-rejects-slot :- :fixnum)
   ;; 128-byte cache-line padding between hot claim group and hot drain/settlement group
   (_q1 : :fixnum) (_q2 : :fixnum) (_q3 : :fixnum) (_q4 : :fixnum)
   (_q5 : :fixnum) (_q6 : :fixnum) (_q7 : :fixnum) (_q8 : :fixnum)
   (done-slot          :- :fixnum)   ;; total settled shards
   (settled-mask-slot  :- :fixnum)   ;; exact-once bitmask for shard-idx in [0, 58)
   (settled-overflow   : :t))        ;; `#f` if total-shards <= 58, else vector of AtomicFxBox words
  final: #t
  id: tao3k/kontinuum#stream-race-arbiter)

(def (%sra-inc-stale! (a : stream-race-arbiter)) => :void
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref stream-race-arbiter a stale-rejects-slot relaxed) :fixnum))
           (prev (:- (struct-atomic-cas! stream-race-arbiter a stale-rejects-slot cur (fx+ cur 1) relaxed) :fixnum)))
      (unless (fx= prev cur) (lp))))
  (void))

(def (%sra-inc-done! (a : stream-race-arbiter)) => :fixnum
  (let lp ()
    (let* ((cur  (:- (struct-atomic-ref stream-race-arbiter a done-slot acquire) :fixnum))
           (nxt  (fx+ cur 1))
           (prev (:- (struct-atomic-cas! stream-race-arbiter a done-slot cur nxt acquire-release) :fixnum)))
      (if (fx= prev cur) nxt (lp)))))

(def (new-stream-race-arbiter (race-id : :string)
                              (race-epoch : :fixnum)
                              (total-shards : :fixnum)
                              (on-winner-fn #f))
  => stream-race-arbiter
  (let* ((n  (fxmax 0 total-shards))
         (wc (make-completion 'kont-stream-race-win))
         (dc (make-completion 'kont-stream-race-drain))
         (ov (if (fx> n 58)
               (let* ((nwords (fxquotient (fx+ (fx- n 58) 57) 58))
                      (v      (make-vector nwords #f)))
                 (do ((i 0 (fx+ i 1))) ((fx= i nwords) v)
                   (vector-set! v i (make-atomic-fxbox 0))))
               #f)))
    (when (fx= n 0)
      (completion-try-post! wc 'no-winner)
      (completion-try-post! dc #t))
    (make-stream-race-arbiter
      race-id race-epoch n wc dc on-winner-fn
      0 0 0 0 0 0 0 0
      -1 -1 #f 0
      0 0 0 0 0 0 0 0
      0 0 ov)))

(def (stream-race-winner-idx (arb : stream-race-arbiter)) => :fixnum
  (using (a arb :- stream-race-arbiter)
    (:- (struct-atomic-ref stream-race-arbiter a winner-slot acquire) :fixnum)))

;; Two-phase lock-free linearizable winner publication:
;; Rejects out-of-range `shard-idx` (`< 0` or `>= total-shards`) and stale
;; `proposal-epoch < race-epoch`.
;; Claims exclusive inline CAS on `claim-slot`, release-stores `payload-slot`,
;; release-stores `winner-slot`, and posts `win-comp` with zero mutexes.
(def (stream-race-propose! (arb : stream-race-arbiter)
                           (shard-idx : :fixnum)
                           (proposal-epoch : :fixnum)
                           payload)
  => :boolean
  (using (a arb :- stream-race-arbiter)
    (cond
     ((or (fx< shard-idx 0) (fx>= shard-idx a.total-shards))
      (%sra-inc-stale! a)
      #f)
     ((fx< proposal-epoch a.race-epoch)
      (%sra-inc-stale! a)
      #f)
     ((fx= (:- (struct-atomic-cas! stream-race-arbiter a claim-slot -1 shard-idx acquire-release) :fixnum) -1)
      (struct-atomic-set! stream-race-arbiter a payload-slot payload release)
      (struct-atomic-set! stream-race-arbiter a winner-slot shard-idx release)
      (completion-try-post! a.win-comp 'won)
      (when (procedure? a.on-winner-fn)
        ((:- a.on-winner-fn :procedure) shard-idx payload))
      #t)
     (else #f))))

;; Mark one shard cleanly finished/cancelled (lock-free, zero mutex).
(def (stream-race-record-done! (arb : stream-race-arbiter)) => :fixnum
  (using (a arb :- stream-race-arbiter)
    (let ((d (%sra-inc-done! a)))
      (when (fx>= d a.total-shards)
        (completion-try-post! a.win-comp 'no-winner)
        (completion-try-post! a.drain-comp #t))
      d)))

;; Exact-once per-shard settlement guard via lock-free bitmask CAS for ALL arbitrary
;; shard counts (`0 <= shard-idx < total-shards`). Out-of-range indices are rejected
;; without touching `done-slot`; indices `< 58` use the inline `settled-mask-slot`,
;; while indices `>= 58` use lock-free `AtomicFxBox` words in `settled-overflow`.
(def (stream-race-record-shard-done-once! (arb : stream-race-arbiter)
                                          (shard-idx : :fixnum))
  => :boolean
  (using (a arb :- stream-race-arbiter)
    (cond
     ((or (fx< shard-idx 0) (fx>= shard-idx a.total-shards))
      #f)
     ((fx< shard-idx 58)
      (let ((bit (fxarithmetic-shift-left 1 shard-idx)))
        (let lp ()
          (let ((cur (:- (struct-atomic-ref stream-race-arbiter a settled-mask-slot acquire) :fixnum)))
            (if (not (fx= (fxand cur bit) 0))
              #f
              (let ((prev (:- (struct-atomic-cas! stream-race-arbiter a settled-mask-slot
                                                  cur (fxior cur bit) acquire-release) :fixnum)))
                (if (fx= prev cur)
                  (begin
                    (stream-race-record-done! a)
                    #t)
                  (lp))))))))
     (else
      (let* ((rel  (fx- shard-idx 58))
             (widx (fxquotient rel 58))
             (bit  (fxarithmetic-shift-left 1 (fxremainder rel 58)))
             (box  (:- (vector-ref (:- a.settled-overflow :vector) widx) AtomicFxBox)))
        (let lp ()
          (let ((cur (atomic-fxbox-ref box (memory-order acquire))))
            (if (not (fx= (fxand cur bit) 0))
              #f
              (if (fx= (atomic-fxbox-compare-and-swap! box cur (fxior cur bit) (memory-order acquire-release)) cur)
                (begin
                  (stream-race-record-done! a)
                  #t)
                (lp))))))))))

;; Wait until a claimed winner completes its two-instruction release publish of
;; `payload-slot` + `winner-slot` so concurrent shard drain never masks a won race.
(def (%sra-finish-claimed-winner! (a : stream-race-arbiter))
  (let lp ()
    (let ((w (:- (struct-atomic-ref stream-race-arbiter a winner-slot acquire) :fixnum)))
      (if (fx>= w 0)
        (values 'won w (struct-atomic-ref stream-race-arbiter a payload-slot acquire) a.race-epoch)
        (begin
          (host-thread-yield!)
          (lp))))))

;; Zero-mutex wait until first winner publish lands, all shards finish with no winner,
;; or optional `timeout-s` expires. Always checks `winner-slot` and `claim-slot` first
;; so a claimed winner is never masked by concurrent shard drain.
(def (stream-race-await-winner! (arb : stream-race-arbiter) (timeout-s #f))
  (using (a arb :- stream-race-arbiter)
    (let ((w0 (:- (struct-atomic-ref stream-race-arbiter a winner-slot acquire) :fixnum)))
      (if (fx>= w0 0)
        (values 'won w0 (struct-atomic-ref stream-race-arbiter a payload-slot acquire) a.race-epoch)
        (let ((d0 (:- (struct-atomic-ref stream-race-arbiter a done-slot acquire) :fixnum)))
          (if (fx>= d0 a.total-shards)
            (let ((w1 (:- (struct-atomic-ref stream-race-arbiter a winner-slot acquire) :fixnum)))
              (cond
               ((fx>= w1 0)
                (values 'won w1 (struct-atomic-ref stream-race-arbiter a payload-slot acquire) a.race-epoch))
               ((fx>= (:- (struct-atomic-ref stream-race-arbiter a claim-slot acquire) :fixnum) 0)
                (%sra-finish-claimed-winner! a))
               (else
                (values 'no-winner -1 #f a.race-epoch))))
            (begin
              (if timeout-s
                (%completion-wait-deadline!
                  a.win-comp
                  (fl+ (%rc-now-s) (:- (exact->inexact timeout-s) :flonum))
                  %race-timeout-sentinel)
                (completion-wait! a.win-comp))
              (let ((w2 (:- (struct-atomic-ref stream-race-arbiter a winner-slot acquire) :fixnum)))
                (cond
                 ((fx>= w2 0)
                  (values 'won w2 (struct-atomic-ref stream-race-arbiter a payload-slot acquire) a.race-epoch))
                 ((fx>= (:- (struct-atomic-ref stream-race-arbiter a claim-slot acquire) :fixnum) 0)
                  (%sra-finish-claimed-winner! a))
                 ((fx>= (:- (struct-atomic-ref stream-race-arbiter a done-slot acquire) :fixnum) a.total-shards)
                  (values 'no-winner -1 #f a.race-epoch))
                 (else
                  (values 'timeout -1 #f a.race-epoch)))))))))))

(def (stream-race-await-drained! (arb : stream-race-arbiter) (timeout-s #f)) => :fixnum
  (using (a arb :- stream-race-arbiter)
    (let ((d0 (:- (struct-atomic-ref stream-race-arbiter a done-slot acquire) :fixnum)))
      (if (fx>= d0 a.total-shards)
        d0
        (begin
          (if timeout-s
            (%completion-wait-deadline!
              a.drain-comp
              (fl+ (%rc-now-s) (:- (exact->inexact timeout-s) :flonum))
              %race-timeout-sentinel)
            (completion-wait! a.drain-comp))
          (:- (struct-atomic-ref stream-race-arbiter a done-slot acquire) :fixnum))))))

(def (stream-race-stats (arb : stream-race-arbiter))
  (using (a arb :- stream-race-arbiter)
    `((race_id . ,a.race-id)
      (race_epoch . ,a.race-epoch)
      (total_shards . ,a.total-shards)
      (winner_idx . ,(:- (struct-atomic-ref stream-race-arbiter a winner-slot acquire) :fixnum))
      (settled_shards . ,(:- (struct-atomic-ref stream-race-arbiter a done-slot acquire) :fixnum))
      (stale_proposal_rejects . ,(:- (struct-atomic-ref stream-race-arbiter a stale-rejects-slot acquire) :fixnum)))))

;; ============================================================================
;; 3. Zero-Condvar Completion-Backed CALM `k-of-n` Early-Wakeup Collector
;; ============================================================================

(def (calm-quorum-early-wake-allowed? (monotone? : :boolean)
                                      (required-k : :fixnum)
                                      (distinct-ok : :fixnum)
                                      (settled : :fixnum)
                                      (total-n : :fixnum))
  => :boolean
  (if monotone?
    (or (fx>= distinct-ok required-k) (fx>= settled total-n))
    (fx>= settled total-n)))

(defstruct calm-quorum-collector
  ((required-k     : :fixnum)
   (total-n        : :fixnum)
   (monotone?      : :boolean)
   (mu             : :t)
   (ready-comp     : Completion)
   (ok-tbl         : :object)   ;; equal? hash-table: issuer-id -> result value (dedup)
   (err-tbl        : :object)   ;; equal? hash-table: issuer-id -> error
   (ok-order       :- :list)    ;; newest-first list of `(issuer-id . value)`
   (dup-replays    :- :fixnum)
   (cancelled?     :- :boolean)
   cancel-fn
   ;; 128-byte cache-line padding before lock-free wait-free ready flag
   (_p1 : :fixnum) (_p2 : :fixnum) (_p3 : :fixnum) (_p4 : :fixnum)
   (_p5 : :fixnum) (_p6 : :fixnum) (_p7 : :fixnum) (_p8 : :fixnum)
   (ready-slot     :- :fixnum)) ;; 0 = open, 1 = ready-comp posted
  final: #t
  id: tao3k/kontinuum#calm-quorum-collector)

(def (new-calm-quorum-collector (required-k : :fixnum)
                                (total-n : :fixnum)
                                (monotone? : :boolean := #t)
                                (cancel-fn #f))
  => calm-quorum-collector
  (let* ((rk   (fxmax 0 required-k))
         (tn   (fxmax 0 total-n))
         (rc   (make-completion 'kont-calm-q-ready))
         (rdy? (if monotone?
                 (or (fx= rk 0) (fx= tn 0) (fx< tn rk))
                 (fx= tn 0))))
    (when rdy? (completion-try-post! rc #t))
    (make-calm-quorum-collector
      rk tn monotone?
      (make-completion-fifo-gate 'kont-calm-q)
      rc
      (make-hash-table) (make-hash-table)
      '() 0 #f cancel-fn
      0 0 0 0 0 0 0 0
      (if rdy? 1 0))))

(def (%calm-check-ready-locked! (c : calm-quorum-collector))
  ;; Returns `(values ready? cancel-fn-or-#f)` so both `ready-comp` posting and
  ;; `cancel-fn` invocation execute strictly OUTSIDE `c.mu`.
  (using (q c :- calm-quorum-collector)
    (let* ((nok     (hash-length q.ok-tbl))
           (nerr    (hash-length q.err-tbl))
           (settled (fx+ nok nerr))
           (rem     (fxmax 0 (fx- q.total-n settled)))
           (imposs? (and q.monotone? (fx< (fx+ nok rem) q.required-k)))
           (ready?  (or imposs?
                        (calm-quorum-early-wake-allowed?
                          q.monotone? q.required-k nok settled q.total-n))))
      (if ready?
        (values #t
                (if (and q.monotone? (not q.cancelled?) (procedure? q.cancel-fn) (fx> rem 0))
                  (begin (set! q.cancelled? #t) q.cancel-fn)
                  #f))
        (values #f #f)))))

;; Submit one issuer's positive result. Duplicate replays and excess issuers
;; beyond `total-n` are ignored & counted (`dup-replays`), preserving closed frontiers.
(def (calm-quorum-submit! (col : calm-quorum-collector) issuer-id val) => :boolean
  (using (q col :- calm-quorum-collector)
    (let-values (((accepted? post-ready? fire-cancel)
                  (with-completion-fifo-gate q.mu
                    (cond
                     ((or (hash-key? q.ok-tbl issuer-id)
                          (hash-key? q.err-tbl issuer-id)
                          (fx>= (fx+ (hash-length q.ok-tbl) (hash-length q.err-tbl)) q.total-n))
                      (set! q.dup-replays (fx+ q.dup-replays 1))
                      (values #f #f #f))
                     (else
                      (hash-put! q.ok-tbl issuer-id val)
                      (set! q.ok-order (cons (cons issuer-id val) q.ok-order))
                      (let-values (((rdy? cfn) (%calm-check-ready-locked! q)))
                        (values #t rdy? cfn)))))))
      (when post-ready?
        (struct-atomic-set! calm-quorum-collector q ready-slot 1 release)
        (completion-try-post! q.ready-comp #t))
      (when (procedure? fire-cancel)
        ((:- fire-cancel :procedure) q.required-k))
      (if accepted? #t #f))))

(def (calm-quorum-record-error! (col : calm-quorum-collector) issuer-id err) => :boolean
  (using (q col :- calm-quorum-collector)
    (let-values (((accepted? post-ready? fire-cancel)
                  (with-completion-fifo-gate q.mu
                    (if (or (hash-key? q.ok-tbl issuer-id)
                            (hash-key? q.err-tbl issuer-id)
                            (fx>= (fx+ (hash-length q.ok-tbl) (hash-length q.err-tbl)) q.total-n))
                      (begin
                        (set! q.dup-replays (fx+ q.dup-replays 1))
                        (values #f #f #f))
                      (begin
                        (hash-put! q.err-tbl issuer-id err)
                        (let-values (((rdy? cfn) (%calm-check-ready-locked! q)))
                          (values #t rdy? cfn)))))))
      (when post-ready?
        (struct-atomic-set! calm-quorum-collector q ready-slot 1 release)
        (completion-try-post! q.ready-comp #t))
      (when (procedure? fire-cancel)
        ((:- fire-cancel :procedure) 0))
      (if accepted? #t #f))))

;; Returns `(values status results-alist frontier-closed?)` where `status` is
;; `'quorum-met | 'quorum-impossible | 'timeout`. Waits lock-free via native
;; `:std/sync/completion` with zero mutex held while waiting.
(def (calm-quorum-await! (col : calm-quorum-collector) (timeout-s #f))
  (using (q col :- calm-quorum-collector)
    (when (fx= (:- (struct-atomic-ref calm-quorum-collector q ready-slot acquire) :fixnum) 0)
      (if timeout-s
        (%completion-wait-deadline!
          q.ready-comp
          (fl+ (%rc-now-s) (:- (exact->inexact timeout-s) :flonum))
          %race-timeout-sentinel)
        (completion-wait! q.ready-comp)))
    (with-completion-fifo-gate q.mu
      (let* ((nok     (hash-length q.ok-tbl))
             (nerr    (hash-length q.err-tbl))
             (settled (fx+ nok nerr))
             (closed? (fx>= settled q.total-n))
             (rem     (fxmax 0 (fx- q.total-n settled))))
        (cond
         ((and (fx>= nok q.required-k) (or q.monotone? closed?))
          (values 'quorum-met (reverse q.ok-order) closed?))
         ((or closed? (and q.monotone? (fx< (fx+ nok rem) q.required-k)))
          (values 'quorum-impossible (reverse q.ok-order) closed?))
         (else
          (values 'timeout (reverse q.ok-order) closed?)))))))

;; Structured runner over `issuer-thunk-pairs`: `((issuer-id . (lambda (cancel-box) ...)) ...)`.
;; Uses native `spawn-actor` and rolls back already-spawned actors on startup faults.
(def %calm-quorum-join-faults-b (make-atomic-fxbox 0))

(def (%calm-quorum-join-accounted! th) => :void
  (with-catch
    (lambda (_e)
      (atomic-fxbox-fetch-add! %calm-quorum-join-faults-b 1 (memory-order relaxed)))
    (lambda () (host-thread-join! th)))
  (void))

(def (calm-quorum-run! (required-k : :fixnum)
                       (monotone? : :boolean)
                       (issuer-thunk-pairs : :list)
                       (timeout-s #f))
  (let* ((n          (length issuer-thunk-pairs))
         (cancel-box (make-fx-counter 0))
         (col        (new-calm-quorum-collector
                       required-k n monotone?
                       (lambda (_hint) (fx-counter-set! cancel-box 1))))
         (started    '())
         (threads
          (with-catch
            (lambda (e)
              (fx-counter-set! cancel-box 1)
              (for-each %calm-quorum-join-accounted! started)
              (raise e))
            (lambda ()
              (let lp ((xs issuer-thunk-pairs) (acc '()))
                (if (null? xs)
                  (reverse acc)
                  (let* ((pr  (car xs))
                         (iid (car pr))
                         (fn  (:- (cdr pr) :procedure))
                         (th  (spawn-actor
                                (lambda ()
                                  (with-catch
                                    (lambda (e) (calm-quorum-record-error! col iid e))
                                    (lambda ()
                                      (let ((v (fn cancel-box)))
                                        (calm-quorum-submit! col iid v)))))
                                '() 'kont-calm-worker #f)))
                    (set! started (cons th started))
                    (lp (cdr xs) (cons th acc)))))))))
    (let-values (((status res closed?) (calm-quorum-await! col timeout-s)))
      (values status res closed?
              (lambda ()
                (fx-counter-set! cancel-box 1)
                (for-each %calm-quorum-join-accounted! threads))
              (calm-quorum-stats col)))))

(def (calm-quorum-stats (col : calm-quorum-collector))
  (using (q col :- calm-quorum-collector)
    (let-values (((nok ner dup c?)
                  (with-completion-fifo-gate q.mu
                    (values (hash-length q.ok-tbl)
                            (hash-length q.err-tbl)
                            q.dup-replays
                            q.cancelled?))))
      `((required_k . ,q.required-k)
        (total_n . ,q.total-n)
        (monotone . ,q.monotone?)
        (distinct_ok . ,nok)
        (distinct_err . ,ner)
        (duplicate_replays_rejected . ,dup)
        (stragglers_cancelled . ,c?)))))
