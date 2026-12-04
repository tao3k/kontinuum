;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wait-Free Inverted Fact-Watch Index, O(1) Per-Shard Epoch Bucket Tracker &
;;; Zero-Hop Native Mailbox Wakeup Helper (`runtime/concurrency/continuation-watch-index.ss`).
;;;
;;; Implements ADR-0073 §3.9 Law 4 (`REQ-ANIP-4`) & Anti-Starvation Invariant (`REQ-ANIP-7`):
;;;   - Inverted `fact-key -> watch-bucket` backed directly by `:std/sync/concurrent`
;;;     `ConcurrentTable` (wait-free single-acquire read, 128B-padded striped counters;
;;;     verified upstream by CBMC `concurrent-lfq-wsdeque-table-smp`).
;;;   - Logical deletion (`closed?` flag under bucket mutex) before physical unlink
;;;     eliminates concurrent unregister-vs-register ABA / lost-watcher races.
;;;   - Dedicated `opaque-set` for `opaque-top? = #t` entries gives exact
;;;     `O(|lost| + |cone(lost)| + |opaque|)` candidate lookup (proved equivalent to
;;;     full-table scan in `dev/proofs/lean/InvertedWatchIndexSafety.lean`).
;;;   - Per-shard refcounted epoch bucket map + cached atomic `min-epoch-box` gives
;;;     strict `O(1)` lock-free `acquire` `registry-min-parked-epoch` regardless of
;;;     whether `10` or `1,000,000` continuation actors are parked.
;;;   - Zero dependency on `server/` or `csrc/` FFI (Lever E compliant).

(import "./atomic.ss")

(export (struct-out watch-bucket)
        (struct-out fact-watch-index)
        (struct-out shard-epoch-tracker)
        new-fact-watch-index
        watch-index-add!
        watch-index-remove!
        watch-index-collect-candidates
        watch-index-has-key?
        watch-index-key-count
        watch-index-opaque-count
        new-shard-epoch-tracker
        epoch-tracker-add-locked!
        epoch-tracker-remove-locked!
        epoch-tracker-min-fast
        epoch-tracker-distinct-count-locked
        make-mailbox-wake-fn)

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/sync/concurrent) #t))
  (import :std/sync/concurrent)

  (def (%make-ct (buckets : :fixnum))
    (make-concurrent-table buckets equal? equal?-hash))
  (def (%ct-ref ct key)
    (concurrent-table-ref ct key #f))
  (def (%ct-set! ct key val)
    (concurrent-table-set! ct key val))
  (def (%ct-delete! ct key) => :boolean
    (concurrent-table-delete! ct key))
  (def (%ct-size ct) => :fixnum
    (concurrent-table-size ct)))

 (else
  (defstruct %PortableCt ((mu :- :mutex) (tbl :- :object)) final: #t)
  (def (%make-ct (_buckets : :fixnum))
    (make-%PortableCt (make-mutex 'kont-watch-ct) (make-hash-table)))
  (def (%ct-ref ct key)
    (using (c ct :- %PortableCt)
      (mutex-lock! c.mu)
      (let ((v (hash-get c.tbl key)))
        (mutex-unlock! c.mu)
        v)))
  (def (%ct-set! ct key val)
    (using (c ct :- %PortableCt)
      (mutex-lock! c.mu)
      (hash-put! c.tbl key val)
      (mutex-unlock! c.mu)
      val))
  (def (%ct-delete! ct key) => :boolean
    (using (c ct :- %PortableCt)
      (mutex-lock! c.mu)
      (let ((ok? (hash-key? c.tbl key)))
        (when ok? (hash-remove! c.tbl key))
        (mutex-unlock! c.mu)
        ok?)))
  (def (%ct-size ct) => :fixnum
    (using (c ct :- %PortableCt)
      (mutex-lock! c.mu)
      (let ((n (hash-length c.tbl)))
        (mutex-unlock! c.mu)
        n)))))

(def +WATCH-STRIPE-COUNT+ 64)

(def (%watch-stripe-mu (stripes : :vector) key) => :mutex
  (let ((h (equal?-hash key)))
    (:- (vector-ref stripes (fxand h (fx- +WATCH-STRIPE-COUNT+ 1))) :mutex)))

;; Per-fact-key watcher bucket with logical deletion (`closed?`) plus striped
;; create/unlink serialization (`key-mus` ALWAYS acquired BEFORE `bk.mu`).
;; Guarantees:
;;   - `watch-index-collect-candidates` / `watch-index-has-key?` perform a 100%
;;     wait-free `ConcurrentTable` acquire load (zero mutex on zero-watcher miss!).
;;   - Fast-path `add` / non-emptying `remove` touch ONLY `bk.mu` (zero stripe lock).
;;   - Slow-path bucket install & `concurrent-table-delete!` hold the key's stripe
;;     mutex so an old remover can NEVER delete a freshly installed replacement bucket!
(defstruct watch-bucket
  ((mu      : :mutex)
   (tbl     : :object)   ;; eq? hash-table: entry-id (fixnum) -> parked-cont-entry
   (closed? :- :boolean))
  final: #t
  id: tao3k/kontinuum#watch-bucket)

(def (%new-watch-bucket) => watch-bucket
  (make-watch-bucket (make-mutex 'kont-watch-bkt) (make-hash-table-eq) #f))

(defstruct fact-watch-index
  ((key-ct     : :object)   ;; ConcurrentTable[fact-key -> watch-bucket]
   (key-mus    : :vector)   ;; 64 striped mutexes serializing create vs delete per key
   (opaque-mu  : :mutex)
   (opaque-tbl : :object)   ;; eq? hash-table: entry-id -> parked-cont-entry
   opaque-count)            ;; atomic fx-counter for O(1) opaque check
  final: #t
  id: tao3k/kontinuum#fact-watch-index)

(def (new-fact-watch-index (min-buckets : :fixnum := 4096)) => fact-watch-index
  (let ((stripes (make-vector +WATCH-STRIPE-COUNT+ #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i +WATCH-STRIPE-COUNT+)
        (vector-set! stripes i (make-mutex 'kont-watch-stripe))
        (lp (fx+ i 1))))
    (make-fact-watch-index
      (%make-ct min-buckets)
      stripes
      (make-mutex 'kont-watch-opaque)
      (make-hash-table-eq)
      (make-fx-counter 0))))

(def (%watch-key-add! ct (stripes : :vector) key (id : :fixnum) entry) => :void
  ;; Fast path: insert into existing open bucket without taking stripe lock.
  (let ((raw (%ct-ref ct key))
        (done? #f))
    (when (watch-bucket? raw)
      (using (bk (:- raw watch-bucket) :- watch-bucket)
        (mutex-lock! bk.mu)
        (unless bk.closed?
          (hash-put! bk.tbl id entry)
          (set! done? #t))
        (mutex-unlock! bk.mu)))
    (unless done?
      ;; Slow path: lock ordering is strictly `stripe-mu -> bk.mu`.
      (let ((smu (%watch-stripe-mu stripes key)))
        (mutex-lock! smu)
        (let ((cur (%ct-ref ct key)))
          (if (watch-bucket? cur)
            (using (bk (:- cur watch-bucket) :- watch-bucket)
              (mutex-lock! bk.mu)
              (if bk.closed?
                (begin
                  (mutex-unlock! bk.mu)
                  (let ((fresh (%new-watch-bucket)))
                    (hash-put! (watch-bucket-tbl fresh) id entry)
                    (%ct-set! ct key fresh)))
                (begin
                  (hash-put! bk.tbl id entry)
                  (mutex-unlock! bk.mu))))
            (let ((fresh (%new-watch-bucket)))
              (hash-put! (watch-bucket-tbl fresh) id entry)
              (%ct-set! ct key fresh))))
        (mutex-unlock! smu))))
  (void))

(def (%watch-key-remove! ct (stripes : :vector) key (id : :fixnum)) => :void
  (let ((raw (%ct-ref ct key)))
    (when (watch-bucket? raw)
      (let ((maybe-empty? #f))
        (using (bk (:- raw watch-bucket) :- watch-bucket)
          (mutex-lock! bk.mu)
          (hash-remove! bk.tbl id)
          (set! maybe-empty? (and (not bk.closed?) (fx= (hash-length bk.tbl) 0)))
          (mutex-unlock! bk.mu))
        (when maybe-empty?
          ;; Re-verify emptiness under strict lock order `stripe-mu -> bk.mu`
          ;; before logically closing AND physically deleting `raw`.
          (let ((smu (%watch-stripe-mu stripes key)))
            (mutex-lock! smu)
            (when (eq? (%ct-ref ct key) raw)
              (using (bk (:- raw watch-bucket) :- watch-bucket)
                (mutex-lock! bk.mu)
                (when (and (not bk.closed?) (fx= (hash-length bk.tbl) 0))
                  (set! bk.closed? #t)
                  (%ct-delete! ct key))
                (mutex-unlock! bk.mu)))
            (mutex-unlock! smu))))))
  (void))

(def (watch-index-add! (idx : fact-watch-index)
                       (id : :fixnum)
                       entry
                       (keys : :list)
                       (opaque? : :boolean))
  => :void
  (using (ix idx :- fact-watch-index)
    (if opaque?
      (begin
        (mutex-lock! ix.opaque-mu)
        (unless (hash-key? ix.opaque-tbl id)
          (hash-put! ix.opaque-tbl id entry)
          (fx-counter-add! ix.opaque-count 1))
        (mutex-unlock! ix.opaque-mu))
      (for-each
        (lambda (k) (%watch-key-add! ix.key-ct ix.key-mus k id entry))
        keys)))
  (void))

(def (watch-index-remove! (idx : fact-watch-index)
                          (id : :fixnum)
                          (keys : :list)
                          (opaque? : :boolean))
  => :void
  (using (ix idx :- fact-watch-index)
    (if opaque?
      (begin
        (mutex-lock! ix.opaque-mu)
        (when (hash-key? ix.opaque-tbl id)
          (hash-remove! ix.opaque-tbl id)
          (fx-counter-add! ix.opaque-count -1))
        (mutex-unlock! ix.opaque-mu))
      (for-each
        (lambda (k) (%watch-key-remove! ix.key-ct ix.key-mus k id))
        keys)))
  (void))

;; Exact `O(|lost-keys| + |cone(lost)| + |opaque|)` deduplicated candidate collector.
;; Wait-free fast skip (`concurrent-table-ref` -> `#f`) for keys with zero watchers!
(def (watch-index-collect-candidates (idx : fact-watch-index) (lost-keys : :list)) => :list
  (using (ix idx :- fact-watch-index)
    (let ((seen (make-hash-table-eq))
          (out  '()))
      (for-each
        (lambda (k)
          (let ((raw (%ct-ref ix.key-ct k)))
            (when (watch-bucket? raw)
              (using (bk (:- raw watch-bucket) :- watch-bucket)
                (mutex-lock! bk.mu)
                (hash-for-each
                  (lambda (id e)
                    (unless (hash-key? seen id)
                      (hash-put! seen id #t)
                      (set! out (cons e out))))
                  bk.tbl)
                (mutex-unlock! bk.mu)))))
        lost-keys)
      ;; Single atomic acquire check skips `opaque-mu` completely when no opaque actors exist!
      (when (fx> (fx-counter-ref ix.opaque-count) 0)
        (mutex-lock! ix.opaque-mu)
        (hash-for-each
          (lambda (id e)
            (unless (hash-key? seen id)
              (hash-put! seen id #t)
              (set! out (cons e out))))
          ix.opaque-tbl)
        (mutex-unlock! ix.opaque-mu))
      out)))

;; Wait-free topic subscription probe (foundation for Wave D3 partitioned remote routing).
(def (watch-index-has-key? (idx : fact-watch-index) key) => :boolean
  (using (ix idx :- fact-watch-index)
    (let ((raw (%ct-ref ix.key-ct key)))
      (and (watch-bucket? raw)
           (not (watch-bucket-closed? (:- raw watch-bucket)))))))

(def (watch-index-key-count (idx : fact-watch-index)) => :fixnum
  (using (ix idx :- fact-watch-index)
    (%ct-size ix.key-ct)))

(def (watch-index-opaque-count (idx : fact-watch-index)) => :fixnum
  (using (ix idx :- fact-watch-index)
    (fx-counter-ref ix.opaque-count)))

;; ============================================================================
;; O(1) Per-Shard Refcounted Epoch Bucket Tracker (`REQ-ANIP-4` & `REQ-ANIP-7`)
;; ============================================================================

;; Stores refcounts of currently *epoch-pinned* entries (`HOT-ACTIVE` / `WARM-PINNED`).
;; Caller holds the owning shard mutex for `add-locked!` / `remove-locked!`.
;; `epoch-tracker-min-fast` is 100% wait-free (`acquire` load of `min-box`; `-1` = empty).
(defstruct shard-epoch-tracker
  ((counts  : :object)   ;; eq? hash-table: 44-bit epoch (fixnum) -> positive count
   min-box)              ;; atomic fx-counter: min pinned epoch, or `-1` when empty
  final: #t
  id: tao3k/kontinuum#shard-epoch-tracker)

(def (new-shard-epoch-tracker) => shard-epoch-tracker
  (make-shard-epoch-tracker (make-hash-table-eq) (make-fx-counter -1)))

(def (epoch-tracker-add-locked! (tr : shard-epoch-tracker) (ep : :fixnum)) => :void
  (using (t tr :- shard-epoch-tracker)
    (let ((prev (or (hash-get t.counts ep) 0)))
      (hash-put! t.counts ep (fx+ (:- prev :fixnum) 1))
      (let ((cur-min (fx-counter-ref t.min-box)))
        (when (or (fx< cur-min 0) (fx< ep cur-min))
          (fx-counter-set! t.min-box ep)))))
  (void))

(def (%recompute-min-epoch (tbl : :object)) => :fixnum
  (let ((mn -1))
    (hash-for-each
      (lambda (ep _cnt)
        (let ((e (:- ep :fixnum)))
          (when (or (fx< mn 0) (fx< e mn))
            (set! mn e))))
      tbl)
    mn))

(def (epoch-tracker-remove-locked! (tr : shard-epoch-tracker) (ep : :fixnum)) => :void
  (using (t tr :- shard-epoch-tracker)
    (let ((prev (hash-get t.counts ep)))
      (when (fixnum? prev)
        (let ((nxt (fx- (:- prev :fixnum) 1)))
          (if (fx> nxt 0)
            (hash-put! t.counts ep nxt)
            (begin
              (hash-remove! t.counts ep)
              (when (fx= (fx-counter-ref t.min-box) ep)
                (fx-counter-set! t.min-box (%recompute-min-epoch t.counts)))))))))
  (void))

(def (epoch-tracker-min-fast (tr : shard-epoch-tracker)) => :fixnum
  (using (t tr :- shard-epoch-tracker)
    (fx-counter-ref t.min-box)))

(def (epoch-tracker-distinct-count-locked (tr : shard-epoch-tracker)) => :fixnum
  (using (t tr :- shard-epoch-tracker)
    (hash-length t.counts)))

;; Zero-hop native Gambit green-thread mailbox wakeup (`ring.scm` / `LocalActor` fast path).
;; Delivers `(kont-fact-invalidated . decision)` directly to `th`'s per-thread mailbox.
(def (make-mailbox-wake-fn (th : :thread)) => :procedure
  (lambda (decision)
    (thread-send th (cons 'kont-fact-invalidated decision))
    #t))
