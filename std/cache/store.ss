;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` Domain: Pin-Safe Deferred-Retirement Bounded
;;; Causal-Epoch Cache Store, Unlocked Teardown, Compiled 128B `still` Stat
;;; Slab, `:std/iter` Iterable Protocol & `Std.Telemetry` Integration
;;; (`std/cache/store.ss`, Ceiling XXXVI).
;;;
;;; Formal Feature Names:
;;;   - 'bounded-causal-epoch-cache-domain
;;;   - 'clos-mop-eviction-and-zero-leak-teardown-protocol
;;; Formal Implementation Names:
;;;   - 'interface-vtable-clos-eviction-and-still-stat-slab-cache
;;;   - 'pin-safe-deferred-retirement-epoch-fence-store
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - Compiled 128B cache-line-isolated immortal `still` stat slab (`0` GC ptrs).
;;;   - Deferred Pin-Retirement (M35a): invalidation, removal, overwrite, and
;;;     close NEVER fire `cache-on-evict!` while `pins > 0`. Pinned entries are
;;;     unlinked from live lookup immediately and retired into an `eq?` tombstone
;;;     set, firing `cache-on-evict!` deterministically ONCE when `pins: 1 -> 0`.
;;;   - Exact 3-way conservation: `retained == released + live + retired`.
;;;   - Monotonic `epoch-fence` (M35b): stale admission (`epoch < fence`) and
;;;     stale/retired lookup fail closed.
;;;   - Unlocked Teardown & Serialized Stat Reset (M35c): all `cache-on-evict!`
;;;     callbacks fire strictly outside `mu`; `reset-stats!` serializes under `mu`.
;;;   - Atomic `lookup-and-pin!` / `find-and-pin!` / `unpin-entry!` (M35d).

(import :std/interface
        :std/iter
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/std/types/objects
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax
        (only-in :tao3k/kontinuum/std/protocols/dispatch-guard
                 make-clos-dual-channel-guard clos-dispatch-guard-coherent?)
        "types.ss"
        "policies.ss")

(export
  (import: "policies.ss")

  ;; Compiled 128B-Aligned Immortal `still` Cache Stat Slab
  (struct-out cache-stat-slot-slab)
  make-cache-stat-slot-slab
  cache-stat-slot-slot-base
  cache-stat-slot-hits-ref          cache-stat-slot-hits-set!
  cache-stat-slot-misses-ref        cache-stat-slot-misses-set!
  cache-stat-slot-inserts-ref       cache-stat-slot-inserts-set!
  cache-stat-slot-evictions-ref     cache-stat-slot-evictions-set!
  cache-stat-slot-invalidations-ref cache-stat-slot-invalidations-set!
  CacheStatSlotSchema.

  ;; Native `:std/interface` & `:std/iter` Bounded Cache Store
  cache-entry-admissible-guarded?
  (struct-out cache-store-iterator)
  (struct-out bounded-cache-store)
  make-bounded-cache-store
  cache-store-closed?
  cache-store-live-count
  cache-store-retired-count
  cache-store-capacity
  cache-store-current-epoch
  cache-store-epoch-fence
  cache-store-lookup-entry!
  cache-store-lookup!
  cache-store-lookup-and-pin!
  cache-store-find-and-pin!
  cache-store-with-pinned-entry!
  cache-store-insert!
  cache-store-remove!
  cache-store-pin!
  cache-store-unpin!
  cache-store-unpin-entry!
  cache-store-pin-ttl!
  cache-store-evict-one!
  cache-store-evict-lru!
  cache-store-invalidate-epoch!
  cache-store-invalidate-scope!
  cache-store-sweep-expired!
  cache-store-for-each-entry
  cache-store-close!
  cache-store-read-stats
  cache-store-stats-alist
  cache-store-reset-stats!)

;; ============================================================================
;; 1. Compile-Time 128B-Isolated Immortal `still` Cache Telemetry Slab
;; ============================================================================

(define-still-slab-schema cache-stat-slot
  (feature: 'still-cache-stat-slot-slab)
  (implementation: 'cacheline-isolated-five-word-unboxed-cache-telemetry-slab)
  (cacheline-bytes: 128)
  (fields:
    (hits          60)
    (misses        60)
    (inserts       60)
    (evictions     60)
    (invalidations 60)))

;; ============================================================================
;; 2. Bounded Cache Store Struct, Wait-Free Atomics & Tracked Store Methods
;; ============================================================================

(defstruct cache-store-iterator
  ((items :- :list))
  final: #t)

(def (%cache-iter-next! (it : cache-store-iterator))
  (let ((xs (cache-store-iterator-items it)))
    (if (null? xs)
      #!eof
      (begin
        (set! (cache-store-iterator-items it) (cdr xs))
        (car xs)))))

(implement Iterator cache-store-iterator
  (next! %cache-iter-next!))

(defstruct bounded-cache-store
  ((name              :- :symbol)
   (cap               :- :fixnum)
   (policy            :- :t)
   (default-ttl-ms    :- :integer)
   (auto-evict?       :- :boolean)
   (on-evict-fn       :- :t)
   (mu                :- :t)
   (entries           :- :t)
   (retired           :- :t)
   (stats-slab        :- cache-stat-slot-slab)
   (live-count-box    :- :t)
   (retired-count-box :- :t)
   (epoch-fence-box   :- :t)
   (current-epoch-box :- :t)
   (closed-box        :- :t))
  final: #t
  constructor: :init!)

(defmethod {:init! bounded-cache-store}
  (lambda (self
           (capacity : :fixnum)
           policy: (policy LruEvictionPolicy.)
           name: (name 'bounded-cache)
           default-ttl-ms: (default-ttl-ms 0)
           auto-evict?: (auto-evict? #t)
           on-evict!: (on-evict-fn #f))
    (let ((cap (fxmax 1 capacity)))
      (struct-instance-init!
        self
        name
        cap
        policy
        (max 0 default-ttl-ms)
        (if auto-evict? #t #f)
        on-evict-fn
        (make-completion-fifo-gate (if (symbol? name) name 'fifo-gate))
        (make-hash-table)
        (make-hash-table-eq)
        (make-cache-stat-slot-slab 1)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)
        (make-atomic-fxbox 0)))))

;; Base `contract-and` admission check (tracked via `defmethod/tracked`).
(defmethod/tracked (cache-entry-admissible? (p (prototype CachePolicyBase.)) store key scope-tag now-ms)
  (qualifier (contract-and))
  (and (bounded-cache-store? store)
       (fx= (atomic-fxbox-ref (bounded-cache-store-closed-box store) (memory-order acquire)) 0)
       (fx> (bounded-cache-store-cap store) 0)
       (string? scope-tag)
       (exact-integer? now-ms)
       (>= now-ms 0)))

(def %admissible-dual-guard
  (make-clos-dual-channel-guard 'cache-entry-admissible? cache-entry-admissible?$clos-generic))

(def (cache-entry-admissible-guarded? p store key scope-tag now-ms) => :boolean
  (if (and (or (eq? p CachePolicyBase.) (eq? p LruEvictionPolicy.)
               (eq? p TtlFirstLruEvictionPolicy.) (eq? p PinProtectedLruPolicy.)
               (eq? p EpochWatermarkEvictionPolicy.))
           (clos-dispatch-guard-coherent? %admissible-dual-guard))
    (and (bounded-cache-store? store)
         (fx= (atomic-fxbox-ref (bounded-cache-store-closed-box store) (memory-order acquire)) 0)
         (fx> (bounded-cache-store-cap store) 0)
         (string? scope-tag) (exact-integer? now-ms) (>= now-ms 0))
    (and (cache-entry-admissible? p store key scope-tag now-ms) #t)))

;; Default teardown hook invokes the store's registered `on-evict!` callback if any.
;; Always invoked strictly OUTSIDE `bounded-cache-store-mu` (M35c).
(defmethod/tracked (cache-on-evict! (p (prototype CachePolicyBase.)) store key entry)
  (let ((cb (and (bounded-cache-store? store)
                 (bounded-cache-store-on-evict-fn store))))
    (when (procedure? cb)
      (cb key entry)))
  (void))

(def (%with-cache-lock (s : bounded-cache-store) thunk)
  (with-completion-fifo-gate (bounded-cache-store-mu s)
    (thunk)))

;; Sync wait-free atomic counters (called strictly under `mu`).
(def (%sync-live-count! (s : bounded-cache-store)) => :void
  (atomic-fxbox-set! (bounded-cache-store-live-count-box s)
                     (hash-length (bounded-cache-store-entries s))
                     (memory-order release))
  (void))

(def (%sync-retired-count! (s : bounded-cache-store)) => :void
  (atomic-fxbox-set! (bounded-cache-store-retired-count-box s)
                     (hash-length (bounded-cache-store-retired s))
                     (memory-order release))
  (void))

;; Partition a removed/overwritten entry:
;;   - `pins > 0`: mark `retired? = #t`, track in `eq?` retired map (ZERO UAF!).
;;   - `pins == 0`: push `(key . entry)` onto `victims` for UNLOCKED teardown!
(def (%retire-or-collect! (s : bounded-cache-store) key (e : cache-entry) victims)
  (if (fx> (cache-entry-pins e) 0)
    (begin
      (set! (cache-entry-retired? e) #t)
      (hash-put! (bounded-cache-store-retired s) e #t)
      (%sync-retired-count! s)
      victims)
    (cons (cons key e) victims)))

;; Fire collected evictions strictly OUTSIDE `mu` (zero re-entrancy deadlock).
(def (%fire-evictions-unlocked! (s : bounded-cache-store) victims) => :void
  (when (pair? victims)
    (let ((pol (bounded-cache-store-policy s)))
      (for-each (lambda (kv) (cache-on-evict! pol s (car kv) (cdr kv))) victims)))
  (void))

;; Hot-path unboxed `still` stat-slab increments (always called under `mu`).
(def (%cache-bump-stat! (s : bounded-cache-store) (field : :symbol) (delta : :fixnum := 1)) => :void
  (let* ((slab (bounded-cache-store-stats-slab s))
         (vec  (cache-stat-slot-slab-vec slab))
         (base (cache-stat-slot-slot-base (cache-stat-slot-slab-pad slab) 0)))
    (with-seqlock-write-nothrow! ((cache-stat-slot-slab-seqlock slab))
      (case field
        ((hits)          (cache-stat-slot-hits-set! vec base (##fx+ (cache-stat-slot-hits-ref vec base) delta)))
        ((misses)        (cache-stat-slot-misses-set! vec base (##fx+ (cache-stat-slot-misses-ref vec base) delta)))
        ((inserts)       (cache-stat-slot-inserts-set! vec base (##fx+ (cache-stat-slot-inserts-ref vec base) delta)))
        ((evictions)     (cache-stat-slot-evictions-set! vec base (##fx+ (cache-stat-slot-evictions-ref vec base) delta)))
        ((invalidations) (cache-stat-slot-invalidations-set! vec base (##fx+ (cache-stat-slot-invalidations-ref vec base) delta))))))
  (void))

;; Wait-free seqlock stat read (`0` mutex acquisition).
(def (cache-store-read-stats (s : bounded-cache-store))
  (let* ((slab (bounded-cache-store-stats-slab s))
         (vec  (cache-stat-slot-slab-vec slab))
         (base (cache-stat-slot-slot-base (cache-stat-slot-slab-pad slab) 0)))
    (with-seqlock-read ((cache-stat-slot-slab-seqlock slab) +still-slab-default-retry-cap+
                        (values 0 0 0 0 0))
      (values (cache-stat-slot-hits-ref vec base)
              (cache-stat-slot-misses-ref vec base)
              (cache-stat-slot-inserts-ref vec base)
              (cache-stat-slot-evictions-ref vec base)
              (cache-stat-slot-invalidations-ref vec base)))))

;; Serialized under `mu` so reset never races `%cache-bump-stat!` seqlock writes (M35c).
(def (cache-store-reset-stats! (s : bounded-cache-store)) => :void
  (%with-cache-lock s
    (lambda ()
      (let* ((slab (bounded-cache-store-stats-slab s))
             (vec  (cache-stat-slot-slab-vec slab))
             (base (cache-stat-slot-slot-base (cache-stat-slot-slab-pad slab) 0)))
        (with-seqlock-write-nothrow! ((cache-stat-slot-slab-seqlock slab))
          (cache-stat-slot-hits-set! vec base 0)
          (cache-stat-slot-misses-set! vec base 0)
          (cache-stat-slot-inserts-set! vec base 0)
          (cache-stat-slot-evictions-set! vec base 0)
          (cache-stat-slot-invalidations-set! vec base 0)))))
  (void))

;; Wait-free atomic metadata accessors (safe to call from inside `on-evict!`).
(def (cache-store-closed? (s : bounded-cache-store)) => :boolean
  (not (fx= (atomic-fxbox-ref (bounded-cache-store-closed-box s) (memory-order acquire)) 0)))

(def (cache-store-live-count (s : bounded-cache-store)) => :fixnum
  (if (cache-store-closed? s)
    0
    (atomic-fxbox-ref (bounded-cache-store-live-count-box s) (memory-order acquire))))

(def (cache-store-retired-count (s : bounded-cache-store)) => :fixnum
  (atomic-fxbox-ref (bounded-cache-store-retired-count-box s) (memory-order acquire)))

(def (cache-store-capacity (s : bounded-cache-store)) => :fixnum
  (bounded-cache-store-cap s))

(def (cache-store-current-epoch (s : bounded-cache-store)) => :fixnum
  (atomic-fxbox-ref (bounded-cache-store-current-epoch-box s) (memory-order acquire)))

(def (cache-store-epoch-fence (s : bounded-cache-store)) => :fixnum
  (atomic-fxbox-ref (bounded-cache-store-epoch-fence-box s) (memory-order acquire)))

;; ============================================================================
;; 3. Lookup, Atomic Lookup-and-Pin & Find-and-Pin Operations (M35b + M35d)
;; ============================================================================

(def (%entry-visible? (s : bounded-cache-store) (e : cache-entry)) => :boolean
  (and (not (cache-entry-retired? e))
       (fx>= (cache-entry-epoch e)
             (atomic-fxbox-ref (bounded-cache-store-epoch-fence-box s) (memory-order acquire)))))

;; Lookup returning the `cache-entry` (or `#f`), rejecting stale-epoch/retired entries.
(def (cache-store-lookup-entry! (s : bounded-cache-store) key (now-ms : :integer))
  (%with-cache-lock s
    (lambda ()
      (if (cache-store-closed? s)
        (begin (%cache-bump-stat! s 'misses 1) #f)
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (and e (%entry-visible? s e))
            (begin
              (set! (cache-entry-last-hit-ms e) now-ms)
              (%cache-bump-stat! s 'hits 1)
              e)
            (begin
              (%cache-bump-stat! s 'misses 1)
              #f)))))))

;; Lookup returning payload (or `#f`).
(def (cache-store-lookup! (s : bounded-cache-store) key (now-ms : :integer))
  (let ((e (cache-store-lookup-entry! s key now-ms)))
    (and e (cache-entry-payload e))))

;; Atomic lookup + pin under `mu` so caller can safely use the entry outside `mu`
;; (e.g. `emmu-seq-fork`) with zero TOCTOU UAF even under concurrent eviction (M35d).
(def (cache-store-lookup-and-pin! (s : bounded-cache-store) key (now-ms : :integer))
  (%with-cache-lock s
    (lambda ()
      (if (cache-store-closed? s)
        (begin (%cache-bump-stat! s 'misses 1) #f)
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (and e (%entry-visible? s e))
            (begin
              (set! (cache-entry-pins e) (fx+ (cache-entry-pins e) 1))
              (set! (cache-entry-last-hit-ms e) now-ms)
              (%cache-bump-stat! s 'hits 1)
              e)
            (begin
              (%cache-bump-stat! s 'misses 1)
              #f)))))))

;; Atomic scan + highest-positive-score selection + pin under `mu` (M35d).
;; `score-fn` receives `(k e)` and returns a fixnum (`<= 0` skips; largest `> 0` wins).
(def (cache-store-find-and-pin! (s : bounded-cache-store) score-fn (now-ms : :integer))
  (%with-cache-lock s
    (lambda ()
      (if (cache-store-closed? s)
        (begin (%cache-bump-stat! s 'misses 1) #f)
        (let ((best-e #f)
              (best-s 0))
          (hash-for-each
            (lambda (k e)
              (when (%entry-visible? s e)
                (let ((sc (score-fn k e)))
                  (when (and (fixnum? sc) (fx> sc best-s))
                    (set! best-s sc)
                    (set! best-e e)))))
            (bounded-cache-store-entries s))
          (if best-e
            (begin
              (set! (cache-entry-pins best-e) (fx+ (cache-entry-pins best-e) 1))
              (set! (cache-entry-last-hit-ms best-e) now-ms)
              (%cache-bump-stat! s 'hits 1)
              best-e)
            (begin
              (%cache-bump-stat! s 'misses 1)
              #f)))))))

;; Scoped pin guard guaranteeing deterministic `cache-store-unpin-entry!` on exit.
(def (cache-store-with-pinned-entry! (s : bounded-cache-store) (e : cache-entry) proc)
  (with-catch
    (lambda (ex)
      (cache-store-unpin-entry! s e)
      (raise ex))
    (lambda ()
      (let ((res (proc e)))
        (cache-store-unpin-entry! s e)
        res))))

;; ============================================================================
;; 4. Bounded Insert, Remove, Pin/Unpin & Deferred Retirement (M35a-M35c)
;; ============================================================================

(def (cache-store-insert! (s : bounded-cache-store)
                          key
                          (scope-tag : :string)
                          payload
                          (now-ms : :integer)
                          (ttl-expire-ms : :integer := 0)
                          (epoch : :fixnum := -1)
                          auto-evict?: (auto-evict-ov 'default)
                          on-admit: (on-admit-fn #f)
                          update-payload?: (update-payload? #t))
  => :boolean
  (let ((victims '())
        (admitted? #f))
    (%with-cache-lock s
      (lambda ()
        (let* ((pol   (bounded-cache-store-policy s))
               (fence (atomic-fxbox-ref (bounded-cache-store-epoch-fence-box s) (memory-order acquire)))
               (eff-ep (if (fx< epoch 0) fence epoch)))
          (when (and (fx>= eff-ep fence)
                     (cache-entry-admissible-guarded? pol s key scope-tag now-ms))
            (let* ((tbl (bounded-cache-store-entries s))
                   (cap (bounded-cache-store-cap s))
                   (cur (hash-get tbl key))
                   (do-evict? (if (eq? auto-evict-ov 'default)
                                (bounded-cache-store-auto-evict? s)
                                (if auto-evict-ov #t #f)))
                   (eff-ttl (if (and (= ttl-expire-ms 0)
                                     (> (bounded-cache-store-default-ttl-ms s) 0))
                              (+ now-ms (bounded-cache-store-default-ttl-ms s))
                              ttl-expire-ms)))
              (cond
                (cur
                 (cond
                   ((not update-payload?)
                    (set! (cache-entry-last-hit-ms cur) now-ms)
                    (when (> eff-ttl (cache-entry-ttl-expire-ms cur))
                      (set! (cache-entry-ttl-expire-ms cur) eff-ttl))
                    (when (fx> eff-ep (cache-entry-epoch cur))
                      (set! (cache-entry-epoch cur) eff-ep))
                    (when (fx> eff-ep (cache-store-current-epoch s))
                      (atomic-fxbox-set! (bounded-cache-store-current-epoch-box s) eff-ep (memory-order release)))
                    (set! admitted? #t))
                   ((and (procedure? on-admit-fn) (not (on-admit-fn)))
                    (set! admitted? #f))
                   (else
                    (let* ((next-ttl (if (> eff-ttl (cache-entry-ttl-expire-ms cur))
                                       eff-ttl
                                       (cache-entry-ttl-expire-ms cur)))
                           (next-ep  (fxmax eff-ep (cache-entry-epoch cur)))
                           (fresh    (make-cache-entry key scope-tag payload
                                                       now-ms now-ms next-ttl next-ep 0 #f)))
                      (hash-put! tbl key fresh)
                      (set! victims (%retire-or-collect! s key cur victims))
                      (when (pair? victims) (%cache-bump-stat! s 'evictions (length victims)))
                      (when (fx> next-ep (cache-store-current-epoch s))
                        (atomic-fxbox-set! (bounded-cache-store-current-epoch-box s) next-ep (memory-order release)))
                      (%sync-live-count! s)
                      (set! admitted? #t)))))
                ((fx>= (hash-length tbl) cap)
                 (when do-evict?
                   (let ((vic (cache-select-victim pol tbl now-ms)))
                     (when (and vic
                                (or (not (procedure? on-admit-fn)) (on-admit-fn)))
                       (hash-remove! tbl (car vic))
                       (set! victims (%retire-or-collect! s (car vic) (cdr vic) victims))
                       (when (pair? victims) (%cache-bump-stat! s 'evictions (length victims)))
                       (hash-put! tbl key
                         (make-cache-entry key scope-tag payload now-ms now-ms eff-ttl eff-ep 0 #f))
                       (%sync-live-count! s)
                       (when (fx> eff-ep (cache-store-current-epoch s))
                         (atomic-fxbox-set! (bounded-cache-store-current-epoch-box s) eff-ep (memory-order release)))
                       (%cache-bump-stat! s 'inserts 1)
                       (set! admitted? #t)))))
                (else
                 (when (or (not (procedure? on-admit-fn)) (on-admit-fn))
                   (hash-put! tbl key
                     (make-cache-entry key scope-tag payload now-ms now-ms eff-ttl eff-ep 0 #f))
                   (%sync-live-count! s)
                   (when (fx> eff-ep (cache-store-current-epoch s))
                     (atomic-fxbox-set! (bounded-cache-store-current-epoch-box s) eff-ep (memory-order release)))
                   (%cache-bump-stat! s 'inserts 1)
                   (set! admitted? #t)))))))))
    (%fire-evictions-unlocked! s victims)
    admitted?))

(def (cache-store-remove! (s : bounded-cache-store) key) => :boolean
  (let ((victims '())
        (removed? #f))
    (%with-cache-lock s
      (lambda ()
        (unless (cache-store-closed? s)
          (let* ((tbl (bounded-cache-store-entries s))
                 (e   (hash-get tbl key)))
            (when e
              (hash-remove! tbl key)
              (%sync-live-count! s)
              (set! victims (%retire-or-collect! s key e victims))
              (when (pair? victims)
                (%cache-bump-stat! s 'evictions 1))
              (set! removed? #t))))))
    (%fire-evictions-unlocked! s victims)
    removed?))

(def (cache-store-pin! (s : bounded-cache-store) key) => :boolean
  (%with-cache-lock s
    (lambda ()
      (if (cache-store-closed? s)
        #f
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (and e (%entry-visible? s e))
            (begin
              (set! (cache-entry-pins e) (fx+ (cache-entry-pins e) 1))
              #t)
            #f))))))

;; O(1) handle-based unpin: works for BOTH live and retired entries (even after `close!`),
;; deterministically releasing a retired entry strictly outside `mu` on `pins: 1 -> 0`.
(def (cache-store-unpin-entry! (s : bounded-cache-store) (e : cache-entry)) => :boolean
  (let ((victims '())
        (ok? #f))
    (%with-cache-lock s
      (lambda ()
        (when (fx> (cache-entry-pins e) 0)
          (let ((next-pins (fx- (cache-entry-pins e) 1)))
            (set! (cache-entry-pins e) next-pins)
            (set! ok? #t)
            (when (and (fx= next-pins 0)
                       (cache-entry-retired? e)
                       (hash-key? (bounded-cache-store-retired s) e))
              (hash-remove! (bounded-cache-store-retired s) e)
              (%sync-retired-count! s)
              (%cache-bump-stat! s 'evictions 1)
              (set! victims (list (cons (cache-entry-key e) e))))))))
    (%fire-evictions-unlocked! s victims)
    ok?))

;; Key-based unpin: checks live map first, then retired map (works even after `close!`).
(def (cache-store-unpin! (s : bounded-cache-store) key) => :boolean
  (let ((victims '())
        (ok? #f))
    (%with-cache-lock s
      (lambda ()
        (let* ((tbl (bounded-cache-store-entries s))
               (live-e (and (not (cache-store-closed? s)) (hash-get tbl key))))
          (if (and live-e (fx> (cache-entry-pins live-e) 0))
            (begin
              (set! (cache-entry-pins live-e) (fx- (cache-entry-pins live-e) 1))
              (set! ok? #t))
            (let ((ret (bounded-cache-store-retired s))
                  (found #f))
              (hash-for-each
                (lambda (re _v)
                  (when (and (not found)
                             (equal? (cache-entry-key re) key)
                             (fx> (cache-entry-pins re) 0))
                    (set! found re)))
                ret)
              (when found
                (let ((next-pins (fx- (cache-entry-pins found) 1)))
                  (set! (cache-entry-pins found) next-pins)
                  (set! ok? #t)
                  (when (fx= next-pins 0)
                    (hash-remove! ret found)
                    (%sync-retired-count! s)
                    (%cache-bump-stat! s 'evictions 1)
                    (set! victims (list (cons (cache-entry-key found) found)))))))))))
    (%fire-evictions-unlocked! s victims)
    ok?))

;; Monotonic saturating TTL pin extension (`ttl-expire-ms = max(old, min(u64-max, now + ttl))`).
(def (cache-store-pin-ttl! (s : bounded-cache-store) key (now-ms : :integer) (ttl-ms : :integer))
  => :boolean
  (%with-cache-lock s
    (lambda ()
      (if (or (cache-store-closed? s) (< now-ms 0) (< ttl-ms 0))
        #f
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (and e (%entry-visible? s e))
            (let* ((sum (+ now-ms ttl-ms))
                   (exp (if (> sum +cache-u64-max+) +cache-u64-max+ sum)))
              (when (> exp (cache-entry-ttl-expire-ms e))
                (set! (cache-entry-ttl-expire-ms e) exp))
              (set! (cache-entry-last-hit-ms e) now-ms)
              #t)
            #f))))))

(def (cache-store-evict-one! (s : bounded-cache-store) (now-ms : :integer)) => :boolean
  (fx> (cache-store-evict-lru! s now-ms 1) 0))

(def (cache-store-evict-lru! (s : bounded-cache-store) (now-ms : :integer) (max-evict : :fixnum))
  => :fixnum
  (if (fx<= max-evict 0)
    0
    (let ((victims '())
          (evicted 0))
      (%with-cache-lock s
        (lambda ()
          (unless (cache-store-closed? s)
            (let ((tbl (bounded-cache-store-entries s))
                  (pol (bounded-cache-store-policy s)))
              (let lp ((cnt 0))
                (if (fx>= cnt max-evict)
                  (set! evicted cnt)
                  (let ((vic (cache-select-victim pol tbl now-ms)))
                    (if (not vic)
                      (set! evicted cnt)
                      (begin
                        (hash-remove! tbl (car vic))
                        (set! victims (%retire-or-collect! s (car vic) (cdr vic) victims))
                        (lp (fx+ cnt 1)))))))
              (when (fx> evicted 0)
                (%sync-live-count! s)
                (when (pair? victims) (%cache-bump-stat! s 'evictions (length victims))))))))
      (%fire-evictions-unlocked! s (reverse victims))
      evicted)))

;; Internal batch unlink helper (runs under `mu`, returns `(values removed-count unlocked-victims)`).
(def (%cache-unlink-matching! (s : bounded-cache-store) (stat-field : :symbol) pred)
  (let ((tbl (bounded-cache-store-entries s))
        (matched '()))
    (hash-for-each
      (lambda (k e)
        (when (pred k e)
          (set! matched (cons (cons k e) matched))))
      tbl)
    (let ((victims '())
          (cnt 0))
      (for-each
        (lambda (kv)
          (hash-remove! tbl (car kv))
          (set! victims (%retire-or-collect! s (car kv) (cdr kv) victims))
          (set! cnt (fx+ cnt 1)))
        matched)
      (when (fx> cnt 0)
        (%sync-live-count! s)
        (if (eq? stat-field 'evictions)
          (when (pair? victims) (%cache-bump-stat! s 'evictions (length victims)))
          (%cache-bump-stat! s stat-field cnt)))
      (values cnt victims))))

;; Causal epoch fence invalidation: advances monotonic `epoch-fence` and unlinks
;; every entry with `entry.epoch < min-epoch` (deferring teardown on pinned entries!).
(def (cache-store-invalidate-epoch! (s : bounded-cache-store) (min-epoch : :fixnum)) => :fixnum
  (let ((cnt 0)
        (victims '()))
    (%with-cache-lock s
      (lambda ()
        (unless (cache-store-closed? s)
          (let ((cur-f (atomic-fxbox-ref (bounded-cache-store-epoch-fence-box s) (memory-order acquire)))
                (cur-e (atomic-fxbox-ref (bounded-cache-store-current-epoch-box s) (memory-order acquire))))
            (when (fx> min-epoch cur-f)
              (atomic-fxbox-set! (bounded-cache-store-epoch-fence-box s) min-epoch (memory-order release)))
            (when (fx> min-epoch cur-e)
              (atomic-fxbox-set! (bounded-cache-store-current-epoch-box s) min-epoch (memory-order release))))
          (let-values (((n vs)
                        (%cache-unlink-matching! s 'invalidations
                          (lambda (_k e) (fx< (cache-entry-epoch e) min-epoch)))))
            (set! cnt n)
            (set! victims vs)))))
    (%fire-evictions-unlocked! s victims)
    cnt))

;; Tenant / producer scope isolation invalidation (pin-safe deferred retirement).
(def (cache-store-invalidate-scope! (s : bounded-cache-store) (scope-tag : :string)) => :fixnum
  (let ((cnt 0)
        (victims '()))
    (%with-cache-lock s
      (lambda ()
        (unless (cache-store-closed? s)
          (let-values (((n vs)
                        (%cache-unlink-matching! s 'invalidations
                          (lambda (_k e) (string=? (cache-entry-scope-tag e) scope-tag)))))
            (set! cnt n)
            (set! victims vs)))))
    (%fire-evictions-unlocked! s victims)
    cnt))

;; Sweeps expired entries (`pins == 0` and evictable under policy when `force-all? = #f`),
;; or unlinks all entries when `force-all? = #t` (deferring release on any pinned entry).
(def (cache-store-sweep-expired! (s : bounded-cache-store)
                                 (now-ms : :integer)
                                 (force-all? : :boolean := #f)
                                 idle-ttl-ms: (idle-ttl-ms #f))
  => :fixnum
  (let ((cnt 0)
        (victims '()))
    (%with-cache-lock s
      (lambda ()
        (unless (cache-store-closed? s)
          (let ((pol (bounded-cache-store-policy s)))
            (let-values (((n vs)
                          (%cache-unlink-matching! s 'evictions
                            (lambda (_k e)
                              (if force-all?
                                #t
                                (and (cache-entry-evictable-guarded? pol e now-ms)
                                     (let ((tex (cache-entry-ttl-expire-ms e)))
                                       (or (and (> tex 0) (>= now-ms tex))
                                           (and (integer? idle-ttl-ms)
                                                (> idle-ttl-ms 0)
                                                (>= (- now-ms (cache-entry-last-hit-ms e)) idle-ttl-ms))))))))))
              (set! cnt n)
              (set! victims vs))))))
    (%fire-evictions-unlocked! s victims)
    cnt))

;; Read-locked safe entry scan (skipping stale/retired entries).
(def (cache-store-for-each-entry (s : bounded-cache-store) proc) => :void
  (%with-cache-lock s
    (lambda ()
      (unless (cache-store-closed? s)
        (hash-for-each
          (lambda (k e)
            (when (%entry-visible? s e)
              (proc k e)))
          (bounded-cache-store-entries s)))))
  (void))

;; Idempotent pin-safe zero-leak close: immediately releases unpinned live entries
;; outside `mu` and retires any active pinned entries for final-unpin release.
(def (cache-store-close! (s : bounded-cache-store)) => :void
  (let ((victims '()))
    (%with-cache-lock s
      (lambda ()
        (unless (cache-store-closed? s)
          (let ((tbl (bounded-cache-store-entries s))
                (all '()))
            (hash-for-each (lambda (k e) (set! all (cons (cons k e) all))) tbl)
            (hash-clear! tbl)
            (atomic-fxbox-set! (bounded-cache-store-live-count-box s) 0 (memory-order release))
            (atomic-fxbox-set! (bounded-cache-store-closed-box s) 1 (memory-order release))
            (for-each
              (lambda (kv)
                (set! victims (%retire-or-collect! s (car kv) (cdr kv) victims)))
              all)
            (when (pair? victims)
              (%cache-bump-stat! s 'evictions (length victims)))))))
    (%fire-evictions-unlocked! s victims)
    (void)))

(def (cache-store-stats-alist (s : bounded-cache-store)) => :list
  (let-values (((h m ins ev inv) (cache-store-read-stats s)))
    (list (cons 'name (bounded-cache-store-name s))
          (cons 'capacity (bounded-cache-store-cap s))
          (cons 'live-entries (cache-store-live-count s))
          (cons 'retired-entries (cache-store-retired-count s))
          (cons 'epoch-fence (cache-store-epoch-fence s))
          (cons 'current-epoch (cache-store-current-epoch s))
          (cons 'closed? (cache-store-closed? s))
          (cons 'hits h)
          (cons 'misses m)
          (cons 'inserts ins)
          (cons 'evictions ev)
          (cons 'invalidations inv))))

(def (%cache-store-iter (s : bounded-cache-store))
  (let ((snapshot
          (%with-cache-lock s
            (lambda ()
              (if (cache-store-closed? s)
                '()
                (let ((acc '()))
                  (hash-for-each
                    (lambda (_k e)
                      (when (%entry-visible? s e)
                        (set! acc (cons e acc))))
                    (bounded-cache-store-entries s))
                  (reverse acc)))))))
    (cast Iterator (make-cache-store-iterator snapshot))))

(implement CacheStoreIface bounded-cache-store
  (lookup!           cache-store-lookup!)
  (insert!           cache-store-insert!)
  (remove!           cache-store-remove!)
  (evict-one!        cache-store-evict-one!)
  (invalidate-epoch! cache-store-invalidate-epoch!)
  (invalidate-scope! cache-store-invalidate-scope!)
  (sweep-expired!    cache-store-sweep-expired!)
  (close!            cache-store-close!)
  (live-count        cache-store-live-count)
  (capacity          cache-store-capacity)
  (stats-snapshot    cache-store-stats-alist))

(implement Iterable bounded-cache-store
  (iter %cache-store-iter))
