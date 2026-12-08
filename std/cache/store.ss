;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` Domain: Bounded Causal-Epoch Cache Store,
;;; Open CLOS-MOP Eviction/Admission/Teardown Policies, Compiled 128B `still`
;;; Stat Slab, `:std/iter` Iterable Protocol & `Std.Telemetry` Integration
;;; (`std/cache/store.ss`).
;;;
;;; Formal Feature Names:
;;;   - 'bounded-causal-epoch-cache-domain
;;;   - 'clos-mop-eviction-and-zero-leak-teardown-protocol
;;; Formal Implementation Names:
;;;   - 'interface-vtable-clos-eviction-and-still-stat-slab-cache
;;;   - 'pin-and-ttl-protected-lru-epoch-fence-store
;;;
;;; Architectural Properties:
;;;   - ZERO C/FFI imports, ZERO `c-ast`/`gpu-dsl` imports.
;;;   - All counters (`hits`, `misses`, `inserts`, `evictions`, `invalidations`)
;;;     reside in a compile-time generated 128B cache-line-isolated immortal
;;;     `still` slab (`cache-stat-slot-slab`, `0` GC pointers, `0` false sharing).
;;;   - Zero-leak conservation: every removal (`remove!`, `evict-lru!`,
;;;     auto-evict on `insert!`, `invalidate-epoch!`, `invalidate-scope!`,
;;;     `sweep-expired!`, `close!`) deterministically fires `cache-on-evict!`
;;;     and the store's `on-evict!` hook exactly once per admitted entry.
;;;   - Pin & Active-TTL Protection: `cache-entry-evictable?` (`contract-and`)
;;;     fail-closes eviction whenever `pins > 0` or `now-ms < ttl-expire-ms`
;;;     under `PinProtectedLruPolicy.`.

(import :std/interface
        :std/iter
        :std/sync/atomic
        (only-in :clan/poo/object .def .o .@ .call)
        (only-in :clan/poo/mop .defgeneric .defmethod)
        "../types/objects.ss"
        "../contracts/objects.ss"
        "../telemetry/objects.ss"
        "types.ss")

(export
  ;; Constants
  +cache-u64-max+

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

  ;; Open CLOS-MOP Cache Protocol Generics (+ `$clos-generic`)
  cache-entry-admissible?          cache-entry-admissible?$clos-generic
  cache-entry-evictable?           cache-entry-evictable?$clos-generic
  cache-select-victim              cache-select-victim$clos-generic
  cache-on-evict!                  cache-on-evict!$clos-generic
  cache-causal-cone-invalidates?   cache-causal-cone-invalidates?$clos-generic

  ;; Open POO Eviction Policy Hierarchy
  CachePolicyBase.
  LruEvictionPolicy.
  TtlFirstLruEvictionPolicy.
  PinProtectedLruPolicy.
  EpochWatermarkEvictionPolicy.

  ;; Native `:std/interface` & `:std/iter` Bounded Cache Store
  (struct-out cache-store-iterator)
  (struct-out bounded-cache-store)
  make-bounded-cache-store
  cache-store-closed?
  cache-store-live-count
  cache-store-capacity
  cache-store-current-epoch
  cache-store-lookup-entry!
  cache-store-lookup!
  cache-store-insert!
  cache-store-remove!
  cache-store-pin!
  cache-store-unpin!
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
  cache-store-reset-stats!

  ;; POO Cache Domain Prototype, Telemetry Collector & Hygienic Domain Compiler
  BoundedCacheStoreBase.
  CacheTelemetryCollector.
  make-cache-telemetry-collector
  define-cache-domain)

(def +cache-u64-max+ #xFFFFFFFFFFFFFFFF)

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
;; 2. Open CLOS-MOP Cache Admission, Eviction, Teardown & Causal-Cone Generics
;; ============================================================================

(.defgeneric cache-entry-admissible? (policy store key scope-tag now-ms)
  (method-combination contract-and))

(.defgeneric cache-entry-evictable? (policy entry now-ms)
  (method-combination contract-and))

(.defgeneric cache-select-victim (policy entries now-ms))

(.defgeneric cache-on-evict! (policy store key entry))

(.defgeneric cache-causal-cone-invalidates? (policy dirty-keys))

;; ============================================================================
;; 3. Extensible POO Eviction Policy Prototypes
;; ============================================================================

(define-poo-engine CachePolicyBase. ()
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'base-eviction-policy-prototype)
  (slots:
    policy-kind: 'base
    supports-pin?: #t
    supports-ttl?: #t
    supports-epoch?: #t))

(define-poo-engine LruEvictionPolicy. (CachePolicyBase.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'lru-eviction-policy)
  (slots:
    policy-kind: 'lru))

(define-poo-engine TtlFirstLruEvictionPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'ttl-first-lru-eviction-policy)
  (slots:
    policy-kind: 'ttl-first-lru))

(define-poo-engine PinProtectedLruPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'pin-and-ttl-protected-lru-policy)
  (slots:
    policy-kind: 'pin-protected-lru))

(define-poo-engine EpochWatermarkEvictionPolicy. (LruEvictionPolicy.)
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'epoch-watermark-eviction-policy)
  (slots:
    policy-kind: 'epoch-watermark))

;; Base `contract-and` admission check: non-closed store, positive capacity,
;; non-negative timestamp, string scope tag.
(.defmethod (cache-entry-admissible? (p (prototype CachePolicyBase.)) store key scope-tag now-ms)
  (qualifier (contract-and))
  (and (bounded-cache-store? store)
       (not (bounded-cache-store-closed? store))
       (fx> (bounded-cache-store-cap store) 0)
       (string? scope-tag)
       (exact-integer? now-ms)
       (>= now-ms 0)))

;; Base `contract-and` eviction check: any entry with explicit `pins > 0`
;; MUST NEVER be evicted.
(.defmethod (cache-entry-evictable? (p (prototype CachePolicyBase.)) entry now-ms)
  (qualifier (contract-and))
  (and (cache-entry? entry)
       (fx<= (cache-entry-pins entry) 0)))

;; Pin-Protected policy additionally protects entries with an active TTL pin
;; (`now-ms < ttl-expire-ms`). Matches exact Radix Prefix Cache pin semantics.
(.defmethod (cache-entry-evictable? (p (prototype PinProtectedLruPolicy.)) entry now-ms)
  (qualifier (contract-and))
  (let ((exp (cache-entry-ttl-expire-ms entry)))
    (or (<= exp 0) (>= now-ms exp))))

;; Base LRU victim selector: oldest `last-hit-ms` among all evictable entries.
(.defmethod (cache-select-victim (p (prototype CachePolicyBase.)) entries now-ms)
  (let ((victim-k #f)
        (victim-e #f)
        (oldest   +cache-u64-max+))
    (hash-for-each
      (lambda (k e)
        (when (cache-entry-evictable? p e now-ms)
          (let ((la (cache-entry-last-hit-ms e)))
            (when (or (not victim-e) (< la oldest))
              (set! oldest la)
              (set! victim-k k)
              (set! victim-e e)))))
      entries)
    (and victim-e (cons victim-k victim-e))))

;; TTL-First LRU selector: prefers expired entries (`ttl-expire-ms > 0` and
;; `now-ms >= ttl-expire-ms`) before evicting live LRU entries.
(.defmethod (cache-select-victim (p (prototype TtlFirstLruEvictionPolicy.)) entries now-ms)
  (let ((exp-k #f) (exp-e #f) (exp-old +cache-u64-max+)
        (lru-k #f) (lru-e #f) (lru-old +cache-u64-max+))
    (hash-for-each
      (lambda (k e)
        (when (cache-entry-evictable? p e now-ms)
          (let ((la  (cache-entry-last-hit-ms e))
                (tex (cache-entry-ttl-expire-ms e)))
            (if (and (> tex 0) (>= now-ms tex))
              (when (or (not exp-e) (< la exp-old))
                (set! exp-old la) (set! exp-k k) (set! exp-e e))
              (when (or (not lru-e) (< la lru-old))
                (set! lru-old la) (set! lru-k k) (set! lru-e e))))))
      entries)
    (cond
      (exp-e (cons exp-k exp-e))
      (lru-e (cons lru-k lru-e))
      (else #f))))

;; Epoch-Watermark selector: prefers smallest `epoch` first, breaking ties by LRU.
(.defmethod (cache-select-victim (p (prototype EpochWatermarkEvictionPolicy.)) entries now-ms)
  (let ((victim-k #f)
        (victim-e #f)
        (min-ep   0)
        (oldest   +cache-u64-max+))
    (hash-for-each
      (lambda (k e)
        (when (cache-entry-evictable? p e now-ms)
          (let ((ep (cache-entry-epoch e))
                (la (cache-entry-last-hit-ms e)))
            (when (or (not victim-e)
                      (fx< ep min-ep)
                      (and (fx= ep min-ep) (< la oldest)))
              (set! min-ep ep)
              (set! oldest la)
              (set! victim-k k)
              (set! victim-e e)))))
      entries)
    (and victim-e (cons victim-k victim-e))))

;; Default teardown hook invokes the store's registered `on-evict!` callback if any.
(.defmethod (cache-on-evict! (p (prototype CachePolicyBase.)) store key entry)
  (let ((cb (and (bounded-cache-store? store)
                 (bounded-cache-store-on-evict-fn store))))
    (when (procedure? cb)
      (cb key entry)))
  (void))

;; Causal-cone reactive invalidation check: integrates with `ReactiveConfigLensMixin.`.
(.defmethod (cache-causal-cone-invalidates? (p (prototype CachePolicyBase.)) dirty-keys)
  (and (pair? dirty-keys)
       (or (memq 'weights-epoch dirty-keys)
           (memq 'config-epoch dirty-keys)
           (memq 'producer-key dirty-keys)
           (memq 'kv-layout dirty-keys))
       #t))

;; ============================================================================
;; 4. Bounded Cache Store (`CacheStoreIface` + `Iterable` + `still` Stat Slab)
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
  ((name            :- :symbol)
   (cap             :- :fixnum)
   (policy          :- :t)
   (default-ttl-ms  :- :integer)
   (auto-evict?     :- :boolean)
   (on-evict-fn     :- :t)
   (mu              :- :t)
   (entries         :- :t)
   (stats-slab      :- cache-stat-slot-slab)
   (current-epoch   :- :fixnum)
   (closed?         :- :boolean))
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
        (make-mutex name)
        (make-hash-table)
        (make-cache-stat-slot-slab 1)
        0
        #f))))

(def (%with-cache-lock (s : bounded-cache-store) thunk)
  (let ((mu (bounded-cache-store-mu s)))
    (mutex-lock! mu)
    (with-catch
      (lambda (e) (mutex-unlock! mu) (raise e))
      (lambda ()
        (let ((res (thunk)))
          (mutex-unlock! mu)
          res)))))

;; Hot-path unboxed `still` stat-slab increments (`0` GC allocation).
(def (%cache-bump-stat! (s : bounded-cache-store) (field : :symbol) (delta : :fixnum := 1)) => :void
  (let* ((slab (bounded-cache-store-stats-slab s))
         (vec  (cache-stat-slot-slab-vec slab))
         (base (cache-stat-slot-slot-base (cache-stat-slot-slab-pad slab) 0)))
    (with-seqlock-write! ((cache-stat-slot-slab-seqlock slab))
      (case field
        ((hits)          (cache-stat-slot-hits-set! vec base (##fx+ (cache-stat-slot-hits-ref vec base) delta)))
        ((misses)        (cache-stat-slot-misses-set! vec base (##fx+ (cache-stat-slot-misses-ref vec base) delta)))
        ((inserts)       (cache-stat-slot-inserts-set! vec base (##fx+ (cache-stat-slot-inserts-ref vec base) delta)))
        ((evictions)     (cache-stat-slot-evictions-set! vec base (##fx+ (cache-stat-slot-evictions-ref vec base) delta)))
        ((invalidations) (cache-stat-slot-invalidations-set! vec base (##fx+ (cache-stat-slot-invalidations-ref vec base) delta))))))
  (void))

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

(def (cache-store-reset-stats! (s : bounded-cache-store)) => :void
  (let* ((slab (bounded-cache-store-stats-slab s))
         (vec  (cache-stat-slot-slab-vec slab))
         (base (cache-stat-slot-slot-base (cache-stat-slot-slab-pad slab) 0)))
    (with-seqlock-write! ((cache-stat-slot-slab-seqlock slab))
      (cache-stat-slot-hits-set! vec base 0)
      (cache-stat-slot-misses-set! vec base 0)
      (cache-stat-slot-inserts-set! vec base 0)
      (cache-stat-slot-evictions-set! vec base 0)
      (cache-stat-slot-invalidations-set! vec base 0)))
  (void))

(def (cache-store-closed? (s : bounded-cache-store)) => :boolean
  (%with-cache-lock s (lambda () (bounded-cache-store-closed? s))))

(def (cache-store-live-count (s : bounded-cache-store)) => :fixnum
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        0
        (hash-length (bounded-cache-store-entries s))))))

(def (cache-store-capacity (s : bounded-cache-store)) => :fixnum
  (bounded-cache-store-cap s))

(def (cache-store-current-epoch (s : bounded-cache-store)) => :fixnum
  (%with-cache-lock s (lambda () (bounded-cache-store-current-epoch s))))

;; Lookup returning the `cache-entry` (or `#f`), updating `last-hit-ms` & `still` stats.
(def (cache-store-lookup-entry! (s : bounded-cache-store) key (now-ms : :integer))
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        (begin (%cache-bump-stat! s 'misses 1) #f)
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if e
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

;; Bounded insert with optional atomic `on-admit:` predicate, optional `auto-evict?:`
;; override, and fail-closed capacity & pin preservation.
(def (cache-store-insert! (s : bounded-cache-store)
                          key
                          (scope-tag : :string)
                          payload
                          (now-ms : :integer)
                          (ttl-expire-ms : :integer := 0)
                          (epoch : :fixnum := 0)
                          auto-evict?: (auto-evict-ov 'default)
                          on-admit: (on-admit-fn #f)
                          update-payload?: (update-payload? #t))
  => :boolean
  (%with-cache-lock s
    (lambda ()
      (let ((pol (bounded-cache-store-policy s)))
        (if (not (cache-entry-admissible? pol s key scope-tag now-ms))
          #f
          (let* ((tbl (bounded-cache-store-entries s))
                 (cap (bounded-cache-store-cap s))
                 (cur (hash-get tbl key))
                 (do-evict? (if (eq? auto-evict-ov 'default)
                              (bounded-cache-store-auto-evict? s)
                              (if auto-evict-ov #t #f))))
            (cond
              (cur
               (if (and update-payload? (procedure? on-admit-fn) (not (on-admit-fn)))
                 #f
                 (begin
                   (when update-payload?
                     (let ((old-copy (make-cache-entry
                                       (cache-entry-key cur)
                                       (cache-entry-scope-tag cur)
                                       (cache-entry-payload cur)
                                       (cache-entry-created-ms cur)
                                       (cache-entry-last-hit-ms cur)
                                       (cache-entry-ttl-expire-ms cur)
                                       (cache-entry-epoch cur)
                                       (cache-entry-pins cur))))
                       (set! (cache-entry-payload cur) payload)
                       (set! (cache-entry-scope-tag cur) scope-tag)
                       (cache-on-evict! pol s key old-copy)))
                   (set! (cache-entry-last-hit-ms cur) now-ms)
                   (when (> ttl-expire-ms (cache-entry-ttl-expire-ms cur))
                     (set! (cache-entry-ttl-expire-ms cur) ttl-expire-ms))
                   (when (fx> epoch (cache-entry-epoch cur))
                     (set! (cache-entry-epoch cur) epoch))
                   #t)))
              ((fx>= (hash-length tbl) cap)
               (if (not do-evict?)
                 #f
                 (let ((vic (cache-select-victim pol tbl now-ms)))
                   (if (not vic)
                     #f
                     (if (and (procedure? on-admit-fn) (not (on-admit-fn)))
                       #f
                       (begin
                         (hash-remove! tbl (car vic))
                         (cache-on-evict! pol s (car vic) (cdr vic))
                         (%cache-bump-stat! s 'evictions 1)
                         (let ((eff-ttl (if (and (= ttl-expire-ms 0)
                                                 (> (bounded-cache-store-default-ttl-ms s) 0))
                                          (+ now-ms (bounded-cache-store-default-ttl-ms s))
                                          ttl-expire-ms)))
                           (hash-put! tbl key
                             (make-cache-entry key scope-tag payload now-ms now-ms eff-ttl epoch 0)))
                         (when (fx> epoch (bounded-cache-store-current-epoch s))
                           (set! (bounded-cache-store-current-epoch s) epoch))
                         (%cache-bump-stat! s 'inserts 1)
                         #t))))))
              (else
               (if (and (procedure? on-admit-fn) (not (on-admit-fn)))
                 #f
                 (begin
                   (let ((eff-ttl (if (and (= ttl-expire-ms 0)
                                           (> (bounded-cache-store-default-ttl-ms s) 0))
                                    (+ now-ms (bounded-cache-store-default-ttl-ms s))
                                    ttl-expire-ms)))
                     (hash-put! tbl key
                       (make-cache-entry key scope-tag payload now-ms now-ms eff-ttl epoch 0)))
                   (when (fx> epoch (bounded-cache-store-current-epoch s))
                     (set! (bounded-cache-store-current-epoch s) epoch))
                   (%cache-bump-stat! s 'inserts 1)
                   #t))))))))))

(def (cache-store-remove! (s : bounded-cache-store) key) => :boolean
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        #f
        (let* ((tbl (bounded-cache-store-entries s))
               (e   (hash-get tbl key)))
          (if (not e)
            #f
            (begin
              (hash-remove! tbl key)
              (cache-on-evict! (bounded-cache-store-policy s) s key e)
              (%cache-bump-stat! s 'evictions 1)
              #t)))))))

(def (cache-store-pin! (s : bounded-cache-store) key) => :boolean
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        #f
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (not e)
            #f
            (begin
              (set! (cache-entry-pins e) (fx+ (cache-entry-pins e) 1))
              #t)))))))

(def (cache-store-unpin! (s : bounded-cache-store) key) => :boolean
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        #f
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (not e)
            #f
            (begin
              (when (fx> (cache-entry-pins e) 0)
                (set! (cache-entry-pins e) (fx- (cache-entry-pins e) 1)))
              #t)))))))

;; Monotonic saturating TTL pin extension (`ttl-expire-ms = max(old, min(u64-max, now + ttl))`).
(def (cache-store-pin-ttl! (s : bounded-cache-store) key (now-ms : :integer) (ttl-ms : :integer))
  => :boolean
  (%with-cache-lock s
    (lambda ()
      (if (or (bounded-cache-store-closed? s) (< now-ms 0) (< ttl-ms 0))
        #f
        (let ((e (hash-get (bounded-cache-store-entries s) key)))
          (if (not e)
            #f
            (let* ((sum (+ now-ms ttl-ms))
                   (exp (if (> sum +cache-u64-max+) +cache-u64-max+ sum)))
              (when (> exp (cache-entry-ttl-expire-ms e))
                (set! (cache-entry-ttl-expire-ms e) exp))
              (set! (cache-entry-last-hit-ms e) now-ms)
              #t)))))))

(def (cache-store-evict-one! (s : bounded-cache-store) (now-ms : :integer)) => :boolean
  (fx> (cache-store-evict-lru! s now-ms 1) 0))

(def (cache-store-evict-lru! (s : bounded-cache-store) (now-ms : :integer) (max-evict : :fixnum))
  => :fixnum
  (if (fx<= max-evict 0)
    0
    (%with-cache-lock s
      (lambda ()
        (if (bounded-cache-store-closed? s)
          0
          (let ((tbl (bounded-cache-store-entries s))
                (pol (bounded-cache-store-policy s)))
            (let lp ((evicted 0))
              (if (fx>= evicted max-evict)
                evicted
                (let ((vic (cache-select-victim pol tbl now-ms)))
                  (if (not vic)
                    evicted
                    (begin
                      (hash-remove! tbl (car vic))
                      (cache-on-evict! pol s (car vic) (cdr vic))
                      (%cache-bump-stat! s 'evictions 1)
                      (lp (fx+ evicted 1)))))))))))))

(def (%cache-remove-matching! (s : bounded-cache-store) (stat-field : :symbol) pred) => :fixnum
  (let ((tbl (bounded-cache-store-entries s))
        (pol (bounded-cache-store-policy s))
        (victims '()))
    (hash-for-each
      (lambda (k e)
        (when (pred k e)
          (set! victims (cons (cons k e) victims))))
      tbl)
    (let ((cnt 0))
      (for-each
        (lambda (kv)
          (hash-remove! tbl (car kv))
          (cache-on-evict! pol s (car kv) (cdr kv))
          (set! cnt (fx+ cnt 1)))
        victims)
      (when (fx> cnt 0)
        (%cache-bump-stat! s stat-field cnt))
      cnt)))

;; Causal epoch fence invalidation: evicts every entry with `entry.epoch < min-epoch`.
(def (cache-store-invalidate-epoch! (s : bounded-cache-store) (min-epoch : :fixnum)) => :fixnum
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        0
        (begin
          (when (fx> min-epoch (bounded-cache-store-current-epoch s))
            (set! (bounded-cache-store-current-epoch s) min-epoch))
          (%cache-remove-matching! s 'invalidations
            (lambda (_k e) (fx< (cache-entry-epoch e) min-epoch))))))))

;; Tenant / producer scope isolation invalidation.
(def (cache-store-invalidate-scope! (s : bounded-cache-store) (scope-tag : :string)) => :fixnum
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        0
        (%cache-remove-matching! s 'invalidations
          (lambda (_k e) (string=? (cache-entry-scope-tag e) scope-tag)))))))

;; Sweeps expired entries (`now-ms - last-hit-ms >= idle-ttl` or `now-ms >= ttl-expire-ms > 0`),
;; or releases all entries when `force-all? = #t`.
(def (cache-store-sweep-expired! (s : bounded-cache-store)
                                 (now-ms : :integer)
                                 (force-all? : :boolean := #f)
                                 idle-ttl-ms: (idle-ttl-ms #f))
  => :fixnum
  (%with-cache-lock s
    (lambda ()
      (if (bounded-cache-store-closed? s)
        0
        (%cache-remove-matching! s 'evictions
          (lambda (_k e)
            (let ((tex (cache-entry-ttl-expire-ms e)))
              (or force-all?
                  (and (> tex 0) (>= now-ms tex))
                  (and (integer? idle-ttl-ms)
                       (> idle-ttl-ms 0)
                       (>= (- now-ms (cache-entry-last-hit-ms e)) idle-ttl-ms))))))))))

;; Read-locked safe entry scan (for longest-prefix matching without leaking internal map).
(def (cache-store-for-each-entry (s : bounded-cache-store) proc) => :void
  (%with-cache-lock s
    (lambda ()
      (unless (bounded-cache-store-closed? s)
        (hash-for-each (lambda (k e) (proc k e))
                       (bounded-cache-store-entries s)))))
  (void))

;; Idempotent zero-leak close releasing every live entry exactly once.
(def (cache-store-close! (s : bounded-cache-store)) => :void
  (%with-cache-lock s
    (lambda ()
      (unless (bounded-cache-store-closed? s)
        (let ((tbl (bounded-cache-store-entries s))
              (pol (bounded-cache-store-policy s))
              (all '()))
          (hash-for-each (lambda (k e) (set! all (cons (cons k e) all))) tbl)
          (hash-clear! tbl)
          (set! (bounded-cache-store-closed? s) #t)
          (for-each (lambda (kv) (cache-on-evict! pol s (car kv) (cdr kv))) all)
          (when (pair? all)
            (%cache-bump-stat! s 'evictions (length all)))))))
  (void))

(def (cache-store-stats-alist (s : bounded-cache-store)) => :list
  (let-values (((h m ins ev inv) (cache-store-read-stats s)))
    (list (cons 'name (bounded-cache-store-name s))
          (cons 'capacity (bounded-cache-store-cap s))
          (cons 'live-entries (cache-store-live-count s))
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
              (if (bounded-cache-store-closed? s)
                '()
                (let ((acc '()))
                  (hash-for-each (lambda (_k e) (set! acc (cons e acc)))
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

;; ============================================================================
;; 5. POO Cache Domain Prototype, `Std.Telemetry` Collector & Hygienic Macro
;; ============================================================================

(define-poo-engine BoundedCacheStoreBase. ()
  (feature: 'bounded-causal-epoch-cache-domain)
  (implementation: 'interface-vtable-clos-eviction-and-still-stat-slab-cache)
  (slots:
    default-capacity: 64
    default-ttl-ms: 0
    default-policy: LruEvictionPolicy.
    make-store: (lambda (cap . kw-args)
                  (apply make-bounded-cache-store cap kw-args))))

;; `Std.Telemetry` collector mixin: participates in `policy-append` `telemetry-collect`.
(.def (CacheTelemetryCollector. self [TelemetryCollectorBase.])
  feature-name: 'bounded-causal-epoch-cache-domain
  implementation-name: 'still-slab-cache-telemetry-collector
  cache-store: #f
  metric-prefix: "cache")

(.defmethod (telemetry-collect (c (prototype CacheTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c cache-store))
        (pfx (.@ c metric-prefix)))
    (if (not (bounded-cache-store? st))
      '()
      (let-values (((h m ins ev inv) (cache-store-read-stats st)))
        (let ((mk (lambda (suffix v)
                    (make-metric-entry
                      (string->symbol (string-append pfx "_" suffix))
                      v v v v))))
          (list (mk "hits_total" h)
                (mk "misses_total" m)
                (mk "inserts_total" ins)
                (mk "evictions_total" ev)
                (mk "invalidations_total" inv)
                (mk "live_entries" (cache-store-live-count st))))))))

(def (make-cache-telemetry-collector (store : bounded-cache-store)
                                     (prefix : :string := "cache"))
  (.o (:: @ CacheTelemetryCollector.)
    cache-store: store
    metric-prefix: prefix))

;; Hygienic declarative compiler for named cache domain prototypes.
(defrules define-cache-domain ()
  ((_ domain-id (super-id ...)
      (feature: feat-expr)
      (implementation: impl-expr)
      (capacity: cap-expr)
      (ttl-ms: ttl-expr)
      (policy: pol-expr))
   (define-poo-engine domain-id (super-id ... BoundedCacheStoreBase.)
     (feature: feat-expr)
     (implementation: impl-expr)
     (slots:
       default-capacity: cap-expr
       default-ttl-ms: ttl-expr
       default-policy: pol-expr
       make-store: (lambda args
                     (let ((c (if (pair? args) (car args) cap-expr))
                           (rest (if (pair? args) (cdr args) '())))
                       (apply make-bounded-cache-store c
                              policy: pol-expr
                              default-ttl-ms: ttl-expr
                              rest)))))))
