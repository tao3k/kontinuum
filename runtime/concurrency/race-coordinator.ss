;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave D4 Monotonic Epoch-Fenced Race Cancellation, Streaming First-Winner
;;; Arbiter & CALM `k-of-n` Monotone Early-Wakeup Collector
;;; (`runtime/concurrency/race-coordinator.ss`).
;;;
;;; Implements ADR-0073 §3.9 Law 3 (`REQ-ANIP-3`), grounded in:
;;;   - `dev/proofs/lean/StreamingRaceCalmSafety.lean` (4/4 pure Lean 4 thms).
;;;   - `BiTemporalIncrementalLatticeAscent.lean` Thm 5 (CALM distinct issuers).
;;;   - `ArchitecturalGainBounds.lean` Thm 6 (`t_3 - t_2` exact tail saving).
;;;   - Zero dependency on `server/` or `csrc/` FFI (Lever E compliant); zero
;;;     `thread-sleep!`, zero `Any`/`:t`, zero `getenv(`.

(import "./atomic.ss")

(export +RACE-CANCEL-ANY-EPOCH+
        ;; Monotonic epoch-fenced cancellation registry
        (struct-out race-cancel-fence)
        new-race-cancel-fence
        race-acquire-fence-box!
        race-cancel-with-epoch!
        race-cancelled-at-epoch?
        race-box-cancelled-at-epoch?
        race-register-wake-thread!
        race-clear-fence!
        race-fence-stats
        ;; Streaming single-winner CAS race arbiter
        (struct-out stream-race-arbiter)
        new-stream-race-arbiter
        stream-race-winner-idx
        stream-race-propose!
        stream-race-record-done!
        stream-race-await-winner!
        stream-race-await-drained!
        stream-race-stats
        ;; CALM k-of-n distinct-issuer early-wakeup collector
        (struct-out calm-quorum-collector)
        new-calm-quorum-collector
        calm-quorum-early-wake-allowed?
        calm-quorum-submit!
        calm-quorum-record-error!
        calm-quorum-await!
        calm-quorum-run!
        calm-quorum-stats)

;; Sentinel used by legacy unversioned `cancel-tree-race!` (`epoch <= 0`).
;; Fits comfortably in 60-bit signed Gambit fixnum (`< 2^59`).
(def +RACE-CANCEL-ANY-EPOCH+ #xFFFFFFFFFFFFF)

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/sync/concurrent) #t))
  (import :std/sync/concurrent)

  (def (%make-rc-ct (buckets : :fixnum))
    (make-concurrent-table buckets equal? equal?-hash))
  (def (%rc-ref ct key) (concurrent-table-ref ct key #f))
  (def (%rc-get-or-create! ct key ctor)
    (or (concurrent-table-ref ct key #f)
        (let ((fresh (ctor)))
          (concurrent-table-update! ct key
            (lambda (found? old) (if found? old fresh))))))
  (def (%rc-delete! ct key) => :boolean (concurrent-table-delete! ct key))
  (def (%rc-size ct) => :fixnum (concurrent-table-size ct)))

 (else
  (defstruct %PortRcCt ((mu :- :mutex) (tbl :- :object)) final: #t)
  (def (%make-rc-ct (_buckets : :fixnum))
    (make-%PortRcCt (make-mutex 'kont-rc-ct) (make-hash-table)))
  (def (%rc-ref ct key)
    (using (c ct :- %PortRcCt)
      (mutex-lock! c.mu)
      (let ((v (hash-get c.tbl key))) (mutex-unlock! c.mu) v)))
  (def (%rc-get-or-create! ct key ctor)
    (using (c ct :- %PortRcCt)
      (mutex-lock! c.mu)
      (let ((cur (hash-get c.tbl key)))
        (if cur
          (begin (mutex-unlock! c.mu) cur)
          (let ((fresh (ctor)))
            (hash-put! c.tbl key fresh)
            (mutex-unlock! c.mu)
            fresh)))))
  (def (%rc-delete! ct key) => :boolean
    (using (c ct :- %PortRcCt)
      (mutex-lock! c.mu)
      (let ((ok? (hash-key? c.tbl key)))
        (when ok? (hash-remove! c.tbl key))
        (mutex-unlock! c.mu)
        ok?)))
  (def (%rc-size ct) => :fixnum
    (using (c ct :- %PortRcCt)
      (mutex-lock! c.mu)
      (let ((n (hash-length c.tbl))) (mutex-unlock! c.mu) n)))))

;; ============================================================================
;; 1. Monotonic Epoch-Fenced Cancellation Registry (`REQ-ANIP-3`)
;; ============================================================================

(defstruct race-cancel-fence
  ((ct            : :object)   ;; ConcurrentTable[race-id -> fx-counter(max-cancelled-epoch)]
   (wake-mu       : :mutex)    ;; protects optional parked-thread wakeup lists & safe delete
   (wake-tbl      : :object)   ;; equal? hash-table: race-id -> list of `(active-epoch . thread)`
   stat-cancels
   stat-stale-ignored
   stat-wakes-sent)
  final: #t
  id: tao3k/kontinuum#race-cancel-fence)

(def (new-race-cancel-fence (min-buckets : :fixnum := 256)) => race-cancel-fence
  (make-race-cancel-fence
    (%make-rc-ct min-buckets)
    (make-mutex 'kont-race-wake)
    (make-hash-table)
    (make-fx-counter 0)
    (make-fx-counter 0)
    (make-fx-counter 0)))

;; Obtain (or atomically install) the per-`race-id` monotonic `max-cancelled-epoch` box.
;; Hot per-token decode loops cache this box and run `race-box-cancelled-at-epoch?`
;; (single wait-free `acquire` load, 0 mutexes, `<= 1` token lag!).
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

;; Advance `max-cancelled-epoch` monotonically via lock-free CAS max (`applyCancel`).
;; `cancel-epoch <= 0` means legacy unversioned cancel (`+RACE-CANCEL-ANY-EPOCH+`).
;; Immediately sends zero-hop `(kont-race-cancel race-id eff-ep)` to any parked waiter
;; threads whose `active-epoch <= eff-ep` (newer-epoch threads remain UNTOUCHED!).
(def (race-cancel-with-epoch! (rf : race-cancel-fence)
                              (race-id : :string)
                              (cancel-epoch : :fixnum := 0))
  => :boolean
  (using (f rf :- race-cancel-fence)
    (let* ((eff-ep (if (fx> cancel-epoch 0) cancel-epoch +RACE-CANCEL-ANY-EPOCH+))
           (b      (race-acquire-fence-box! rf race-id))
           (before (fx-counter-ref b)))
      (if (fx<= eff-ep before)
        (begin
          (fx-counter-add! f.stat-stale-ignored 1)
          #f)
        (begin
          (fx-counter-max! b eff-ep)
          (fx-counter-add! f.stat-cancels 1)
          ;; Wake any parked threads fenced at `<= eff-ep` without disturbing newer epochs!
          (let ((to-wake '()))
            (mutex-lock! f.wake-mu)
            (let ((ws (hash-get f.wake-tbl race-id)))
              (when (pair? ws)
                (let ((keep '()))
                  (for-each
                    (lambda (pr)
                      (if (fx<= (:- (car pr) :fixnum) eff-ep)
                        (set! to-wake (cons (cdr pr) to-wake))
                        (set! keep (cons pr keep))))
                    ws)
                  (if (null? keep)
                    (hash-remove! f.wake-tbl race-id)
                    (hash-put! f.wake-tbl race-id keep)))))
            (mutex-unlock! f.wake-mu)
            (for-each
              (lambda (th)
                (fx-counter-add! f.stat-wakes-sent 1)
                (thread-send (:- th :thread) (list 'kont-race-cancel race-id eff-ep)))
              to-wake))
          #t)))))

;; Register a parked/sleeping loser Actor thread to receive zero-hop `thread-send`
;; wakeup on cancel. If already cancelled at `active-epoch`, notifies immediately!
(def (race-register-wake-thread! (rf : race-cancel-fence)
                                 (race-id : :string)
                                 (active-epoch : :fixnum)
                                 (th : :thread))
  => :boolean
  (using (f rf :- race-cancel-fence)
    (let ((b (race-acquire-fence-box! rf race-id)))
      (mutex-lock! f.wake-mu)
      (let ((mc (fx-counter-ref b)))
        (if (and (fx> mc 0) (fx<= active-epoch mc))
          (begin
            (mutex-unlock! f.wake-mu)
            (fx-counter-add! f.stat-wakes-sent 1)
            (thread-send th (list 'kont-race-cancel race-id mc))
            #t)
          (begin
            (hash-put! f.wake-tbl race-id
                       (cons (cons active-epoch th) (or (hash-get f.wake-tbl race-id) '())))
            (mutex-unlock! f.wake-mu)
            #f))))))

;; Clean up `race-id` fence strictly if no NEWER cancel (`> cleared-epoch`) raced in!
(def (race-clear-fence! (rf : race-cancel-fence)
                        (race-id : :string)
                        (cleared-epoch : :fixnum := +RACE-CANCEL-ANY-EPOCH+))
  => :boolean
  (using (f rf :- race-cancel-fence)
    (mutex-lock! f.wake-mu)
    (let* ((ws (hash-get f.wake-tbl race-id))
           (keep (if (pair? ws)
                   (filter (lambda (pr) (fx> (:- (car pr) :fixnum) cleared-epoch)) ws)
                   '())))
      (if (null? keep)
        (hash-remove! f.wake-tbl race-id)
        (hash-put! f.wake-tbl race-id keep))
      (let* ((b   (%rc-ref f.ct race-id))
             (del (and (null? keep)
                       (or (not b)
                           (fx<= (fx-counter-ref b) cleared-epoch)))))
        (when (and del b)
          (%rc-delete! f.ct race-id))
        (mutex-unlock! f.wake-mu)
        (and del #t)))))

(def (race-fence-stats (rf : race-cancel-fence))
  (using (f rf :- race-cancel-fence)
    `((active_fences . ,(%rc-size f.ct))
      (cancels_total . ,(fx-counter-ref f.stat-cancels))
      (stale_cancels_ignored . ,(fx-counter-ref f.stat-stale-ignored))
      (wake_msgs_sent . ,(fx-counter-ref f.stat-wakes-sent)))))

;; ============================================================================
;; 2. Streaming Single-Winner CAS Race Arbiter (`REQ-ANIP-3`)
;; ============================================================================

(defstruct stream-race-arbiter
  ((race-id       : :string)
   (race-epoch    : :fixnum)
   (total-shards  : :fixnum)
   winner-box                  ;; atomic fx-counter: -1 = undecided, >= 0 = unique winner idx
   done-box                    ;; atomic fx-counter: total settled shards
   stale-rejects
   (payload-box   : :box)
   (mu            : :mutex)
   (win-cv        : :condvar)
   (drain-cv      : :condvar)
   on-winner-fn)               ;; #f or `(lambda (winner-idx payload) ...)` fired ONCE
  final: #t
  id: tao3k/kontinuum#stream-race-arbiter)

(def (new-stream-race-arbiter (race-id : :string)
                              (race-epoch : :fixnum)
                              (total-shards : :fixnum)
                              (on-winner-fn #f))
  => stream-race-arbiter
  (make-stream-race-arbiter
    race-id race-epoch (fxmax 0 total-shards)
    (make-fx-counter -1) (make-fx-counter 0) (make-fx-counter 0)
    (box #f)
    (make-mutex 'kont-stream-race)
    (make-condition-variable 'kont-stream-race-win)
    (make-condition-variable 'kont-stream-race-drain)
    on-winner-fn))

(def (stream-race-winner-idx (arb : stream-race-arbiter)) => :fixnum
  (using (a arb :- stream-race-arbiter)
    (fx-counter-ref a.winner-box)))

;; Propose `shard-idx` as winner at `proposal-epoch`. Rejects stale `proposal-epoch < race-epoch`!
;; Exactly ONE caller can win the strong CAS `-1 -> shard-idx` (`first_winner_cas_unique_and_one_token_lag`).
(def (stream-race-propose! (arb : stream-race-arbiter)
                           (shard-idx : :fixnum)
                           (proposal-epoch : :fixnum)
                           payload)
  => :boolean
  (using (a arb :- stream-race-arbiter)
    (if (fx< proposal-epoch a.race-epoch)
      (begin (fx-counter-add! a.stale-rejects 1) #f)
      (if (fx= (fx-counter-cas! a.winner-box -1 shard-idx) -1)
        (begin
          (mutex-lock! a.mu)
          (set-box! a.payload-box payload)
          (condition-variable-broadcast! a.win-cv)
          (mutex-unlock! a.mu)
          (when (procedure? a.on-winner-fn)
            ((:- a.on-winner-fn :procedure) shard-idx payload))
          #t)
        #f))))

;; Mark one shard cleanly finished/cancelled (after releasing its COW slabs!).
(def (stream-race-record-done! (arb : stream-race-arbiter)) => :fixnum
  (using (a arb :- stream-race-arbiter)
    (let ((d (fx+ (fx-counter-add! a.done-box 1) 1)))
      (when (fx>= d a.total-shards)
        (mutex-lock! a.mu)
        (condition-variable-broadcast! a.win-cv)
        (condition-variable-broadcast! a.drain-cv)
        (mutex-unlock! a.mu))
      d)))

;; Zero-sleep wait until FIRST winner CAS lands, ALL shards finish with no winner,
;; or optional `timeout-s` expires. Returns `(values status winner-idx payload race-epoch)`.
(def (stream-race-await-winner! (arb : stream-race-arbiter) (timeout-s #f))
  (using (a arb :- stream-race-arbiter)
    (let ((deadline (and timeout-s (+ (time->seconds (current-time)) (exact->inexact timeout-s)))))
      (mutex-lock! a.mu)
      (let lp ()
        (let ((w (fx-counter-ref a.winner-box))
              (d (fx-counter-ref a.done-box)))
          (cond
           ((fx>= w 0)
            (let ((pl (unbox a.payload-box)))
              (mutex-unlock! a.mu)
              (values 'won w pl a.race-epoch)))
           ((fx>= d a.total-shards)
            (mutex-unlock! a.mu)
            (values 'no-winner -1 #f a.race-epoch))
           ((and deadline (>= (time->seconds (current-time)) deadline))
            (mutex-unlock! a.mu)
            (values 'timeout -1 #f a.race-epoch))
           (else
            (if deadline
              (mutex-unlock! a.mu a.win-cv (max 0.0001 (- deadline (time->seconds (current-time)))))
              (mutex-unlock! a.mu a.win-cv))
            (mutex-lock! a.mu)
            (lp))))))))

(def (stream-race-await-drained! (arb : stream-race-arbiter)) => :fixnum
  (using (a arb :- stream-race-arbiter)
    (mutex-lock! a.mu)
    (let lp ()
      (let ((d (fx-counter-ref a.done-box)))
        (if (fx>= d a.total-shards)
          (begin (mutex-unlock! a.mu) d)
          (begin
            (mutex-unlock! a.mu a.drain-cv)
            (mutex-lock! a.mu)
            (lp)))))))

(def (stream-race-stats (arb : stream-race-arbiter))
  (using (a arb :- stream-race-arbiter)
    `((race_id . ,a.race-id)
      (race_epoch . ,a.race-epoch)
      (total_shards . ,a.total-shards)
      (winner_idx . ,(fx-counter-ref a.winner-box))
      (settled_shards . ,(fx-counter-ref a.done-box))
      (stale_proposal_rejects . ,(fx-counter-ref a.stale-rejects)))))

;; ============================================================================
;; 3. CALM `k-of-n` Distinct-Issuer Early-Wakeup Collector (`C7` Thm 5)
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
   (mu             : :mutex)
   (cv             : :condvar)
   (ok-tbl         : :object)   ;; equal? hash-table: issuer-id -> result value (dedup!)
   (err-tbl        : :object)   ;; equal? hash-table: issuer-id -> error
   (ok-order       :- :list)    ;; newest-first list of `(issuer-id . value)`
   (dup-replays    :- :fixnum)
   (cancelled?     :- :boolean)
   cancel-fn)                   ;; #f or `(lambda (remaining-hint) ...)` fired ONCE on wake
  final: #t
  id: tao3k/kontinuum#calm-quorum-collector)

(def (new-calm-quorum-collector (required-k : :fixnum)
                                (total-n : :fixnum)
                                (monotone? : :boolean := #t)
                                (cancel-fn #f))
  => calm-quorum-collector
  (make-calm-quorum-collector
    (fxmax 0 required-k) (fxmax 0 total-n) monotone?
    (make-mutex 'kont-calm-q)
    (make-condition-variable 'kont-calm-q-cv)
    (make-hash-table) (make-hash-table)
    '() 0 #f cancel-fn))

(def (%calm-maybe-signal-locked! (c : calm-quorum-collector))
  ;; Returns cancel-fn to invoke OUTSIDE `c.mu`, or `#f`.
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
        (begin
          (condition-variable-broadcast! q.cv)
          (if (and q.monotone? (not q.cancelled?) (procedure? q.cancel-fn) (fx> rem 0))
            (begin (set! q.cancelled? #t) q.cancel-fn)
            #f))
        #f))))

;; Submit one issuer's positive result. Duplicate replays from the SAME `issuer-id`
;; are ignored & counted (`dup_replays`), closing `LangGraph #9106`!
(def (calm-quorum-submit! (col : calm-quorum-collector) issuer-id val) => :boolean
  (using (q col :- calm-quorum-collector)
    (let ((accepted? #f)
          (fire-cancel #f))
      (mutex-lock! q.mu)
      (cond
       ((or (hash-key? q.ok-tbl issuer-id) (hash-key? q.err-tbl issuer-id))
        (set! q.dup-replays (fx+ q.dup-replays 1)))
       (else
        (hash-put! q.ok-tbl issuer-id val)
        (set! q.ok-order (cons (cons issuer-id val) q.ok-order))
        (set! accepted? #t)
        (set! fire-cancel (%calm-maybe-signal-locked! q))))
      (mutex-unlock! q.mu)
      (when (procedure? fire-cancel)
        ((:- fire-cancel :procedure) q.required-k))
      accepted?)))

(def (calm-quorum-record-error! (col : calm-quorum-collector) issuer-id err) => :boolean
  (using (q col :- calm-quorum-collector)
    (let ((accepted? #f)
          (fire-cancel #f))
      (mutex-lock! q.mu)
      (unless (or (hash-key? q.ok-tbl issuer-id) (hash-key? q.err-tbl issuer-id))
        (hash-put! q.err-tbl issuer-id err)
        (set! accepted? #t)
        (set! fire-cancel (%calm-maybe-signal-locked! q)))
      (mutex-unlock! q.mu)
      (when (procedure? fire-cancel)
        ((:- fire-cancel :procedure) 0))
      accepted?)))

;; Returns `(values status results-alist frontier-closed?)` where `status` is
;; `'quorum-met | 'quorum-impossible | 'timeout`.
(def (calm-quorum-await! (col : calm-quorum-collector) (timeout-s #f))
  (using (q col :- calm-quorum-collector)
    (let ((deadline (and timeout-s (+ (time->seconds (current-time)) (exact->inexact timeout-s)))))
      (mutex-lock! q.mu)
      (let lp ()
        (let* ((nok     (hash-length q.ok-tbl))
               (nerr    (hash-length q.err-tbl))
               (settled (fx+ nok nerr))
               (closed? (fx>= settled q.total-n))
               (rem     (fxmax 0 (fx- q.total-n settled))))
          (cond
           ((and (fx>= nok q.required-k) (or q.monotone? closed?))
            (let ((out (reverse q.ok-order)))
              (mutex-unlock! q.mu)
              (values 'quorum-met out closed?)))
           ((or closed? (and q.monotone? (fx< (fx+ nok rem) q.required-k)))
            (let ((out (reverse q.ok-order)))
              (mutex-unlock! q.mu)
              (values 'quorum-impossible out closed?)))
           ((and deadline (>= (time->seconds (current-time)) deadline))
            (let ((out (reverse q.ok-order)))
              (mutex-unlock! q.mu)
              (values 'timeout out closed?)))
           (else
            (if deadline
              (mutex-unlock! q.mu q.cv (max 0.0001 (- deadline (time->seconds (current-time)))))
              (mutex-unlock! q.mu q.cv))
            (mutex-lock! q.mu)
            (lp))))))))

;; Structured runner over `issuer-thunk-pairs`: `((issuer-id . (lambda (cancel-box) ...)) ...)`.
;; Returns `(values status results-alist frontier-closed? join-stragglers-fn stats)`.
(def (calm-quorum-run! (required-k : :fixnum)
                       (monotone? : :boolean)
                       (issuer-thunk-pairs : :list)
                       (timeout-s #f))
  (let* ((n          (length issuer-thunk-pairs))
         (cancel-box (make-fx-counter 0))
         (col        (new-calm-quorum-collector
                       required-k n monotone?
                       (lambda (_hint) (fx-counter-set! cancel-box 1))))
         (threads
          (map (lambda (pr)
                 (let* ((iid (car pr))
                        (fn  (:- (cdr pr) :procedure))
                        (th  (make-thread
                               (lambda ()
                                 (with-catch
                                   (lambda (e) (calm-quorum-record-error! col iid e))
                                   (lambda ()
                                     (let ((v (fn cancel-box)))
                                       (calm-quorum-submit! col iid v)))))
                               'kont-calm-worker)))
                   (thread-start! th)
                   th))
               issuer-thunk-pairs)))
    (let-values (((status res closed?) (calm-quorum-await! col timeout-s)))
      (values status res closed?
              (lambda ()
                (fx-counter-set! cancel-box 1)
                (for-each (lambda (th) (with-catch void (lambda () (thread-join! th)))) threads))
              (calm-quorum-stats col)))))

(def (calm-quorum-stats (col : calm-quorum-collector))
  (using (q col :- calm-quorum-collector)
    (mutex-lock! q.mu)
    (let ((nok (hash-length q.ok-tbl))
          (ner (hash-length q.err-tbl))
          (dup q.dup-replays)
          (c?  q.cancelled?))
      (mutex-unlock! q.mu)
      `((required_k . ,q.required-k)
        (total_n . ,q.total-n)
        (monotone . ,q.monotone?)
        (distinct_ok . ,nok)
        (distinct_err . ,ner)
        (duplicate_replays_rejected . ,dup)
        (stragglers_cancelled . ,c?)))))
