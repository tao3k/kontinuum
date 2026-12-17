;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` Domain Interfaces, Sealed `Record` Algebraic
;;; Contracts & Scope Types (`std/cache/types.ss`, ZERO unsafe `Any`).
;;;
;;; Formal Feature Name:        'bounded-causal-epoch-cache-domain
;;; Formal Implementation Name: 'interface-vtable-clos-eviction-and-still-stat-slab-cache

(import :std/interface
        (only-in :clan/poo/object .cc .mix force-object)
        (only-in :clan/poo/type
                 define-type Type. Record Function. Object Symbol String Bool Unit Keyword List Pair Or OrFalse)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/std/telemetry/types)

(export
  ;; Native `:std/interface` zero-overhead vtables
  CacheStoreIface
  CacheStoreIface?
  is-CacheStoreIface?
  CacheStoreIface-lookup!
  CacheStoreIface-insert!
  CacheStoreIface-remove!
  CacheStoreIface-evict-one!
  CacheStoreIface-invalidate-epoch!
  CacheStoreIface-invalidate-scope!
  CacheStoreIface-sweep-expired!
  CacheStoreIface-close!
  CacheStoreIface-live-count
  CacheStoreIface-capacity
  CacheStoreIface-stats-snapshot

  EvictionPolicyIface
  EvictionPolicyIface?
  is-EvictionPolicyIface?
  EvictionPolicyIface-policy-kind

  ;; Sealed value records & algebraic domain types (ZERO `Any`)
  (struct-out cache-entry)
  CacheEntryType
  (struct-out cache-outcome)
  CacheOutcomeType
  CacheStoreType
  CacheKeyType
  CacheValueType
  CacheStatEntryType
  CacheVictimType
  CacheEntryVisitorFnType
  CacheEntryScoreFnType
  CacheAdmitFnType
  CacheEvictFnType

  ;; Composable `Record` + `.mix` + `sealed: #t` structural & scope contracts
  CachePolicyRecord
  CacheStoreDomainRecord
  StdCacheScopeType

  ;; Fail-closed structural & pin-safe lifecycle validators (O(1) LUT-backed)
  cache-key-valid?
  cache-outcome-status-valid?
  cache-policy-kind-valid?
  cache-entry-coherent?
  cache-entry-evictable-now?
  cache-entry-expired-at?
  cache-outcome-coherent?)

;; Native Gerbil `:std/interface` zero-overhead vtable for bounded cache stores.
(interface CacheStoreIface
  (lookup! key (now-ms : :integer))
  (insert! key (scope-tag : :string) payload (now-ms : :integer) (ttl-expire-ms : :integer) (epoch : :fixnum)) => :boolean
  (remove! key) => :boolean
  (evict-one! (now-ms : :integer)) => :boolean
  (invalidate-epoch! (min-epoch : :fixnum)) => :fixnum
  (invalidate-scope! (scope-tag : :string)) => :fixnum
  (sweep-expired! (now-ms : :integer) (force-all? : :boolean)) => :fixnum
  (close!) => :void
  (live-count) => :fixnum
  (capacity) => :fixnum
  (stats-snapshot) => :list)

;; Native Gerbil `:std/interface` vtable for eviction policy objects.
(interface EvictionPolicyIface
  (policy-kind) => :symbol)

;; Sealed entry record carrying causal epoch, explicit ref pins, TTL deadline,
;; and deferred pin-retirement tombstone flag (`retired?`, Ceiling XXXVI).
(defstruct cache-entry
  ((key           :- :t)
   (scope-tag     :- :string)
   (payload       :- :t)
   (created-ms    :- :integer)
   (last-hit-ms   :- :integer)
   (ttl-expire-ms :- :integer)
   (epoch         :- :fixnum)
   (pins          :- :fixnum)
   (retired?      :- :boolean))
  final: #t
  transparent: #t)

;; Load-time immutable O(1) eq? validation sets (zero runtime mutation).
(def +cache-outcome-statuses+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! t s #t))
              '(hit miss inserted updated removed evicted invalidated expired
                rejected closed retired pinned unpinned))
    t))

(def +cache-policy-kinds+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! t s #t))
              '(base lru ttl-first-lru pin-protected-lru epoch-watermark))
    t))

;; Direct zero-dispatch cache key predicate (replaces 3-hop POO `Or` union).
(def (cache-key-valid? x) => :boolean
  (or (symbol? x) (string? x) (exact-integer? x)))

(def (cache-outcome-status-valid? s) => :boolean
  (and (symbol? s) (hash-key? +cache-outcome-statuses+ s)))

(def (cache-policy-kind-valid? s) => :boolean
  (and (symbol? s) (hash-key? +cache-policy-kinds+ s)))

;; Fail-closed structural invariant predicate for `cache-entry` records:
;; enforces valid key, string scope, monotonic timestamps (`0 <= created <= last-hit`),
;; valid TTL (`0` or `>= created`), and non-negative fixnum `epoch` and `pins`.
(def (cache-entry-coherent? e) => :boolean
  (if (cache-entry? e)
    (let ((k   (cache-entry-key e))
          (sc  (cache-entry-scope-tag e))
          (cr  (cache-entry-created-ms e))
          (lh  (cache-entry-last-hit-ms e))
          (ttl (cache-entry-ttl-expire-ms e))
          (ep  (cache-entry-epoch e))
          (pn  (cache-entry-pins e))
          (rt  (cache-entry-retired? e)))
      (and (cache-key-valid? k)
           (string? sc)
           (exact-integer? cr) (>= cr 0)
           (exact-integer? lh) (>= lh cr)
           (exact-integer? ttl) (or (= ttl 0) (>= ttl cr))
           (fixnum? ep) (fx>= ep 0)
           (fixnum? pn) (fx>= pn 0)
           (boolean? rt)))
    #f))

;; Fail-closed pin-safe eviction guard: rejects pinned (`pins > 0`), already
;; retired, incoherent entries, or timestamps preceding entry creation.
(def (cache-entry-evictable-now? e now-ms) => :boolean
  (and (cache-entry-coherent? e)
       (exact-integer? now-ms)
       (>= now-ms (cache-entry-created-ms e))
       (fx= (cache-entry-pins e) 0)
       (not (cache-entry-retired? e))))

;; Fail-closed TTL expiration check (`ttl-expire-ms = 0` means no expiration).
(def (cache-entry-expired-at? e now-ms) => :boolean
  (and (cache-entry-coherent? e)
       (exact-integer? now-ms)
       (let ((ttl (cache-entry-ttl-expire-ms e)))
         (and (> ttl 0) (>= now-ms ttl)))))

(define-type (CacheEntryType @ Type.)
  identity: 'std/cache-entry
  .element?: cache-entry-coherent?)

;; Sealed structured outcome for cache operations.
(defstruct cache-outcome
  ((status        :- :symbol)
   (key           :- :t)
   (payload       :- :t)
   (evicted-count :- :fixnum))
  final: #t
  transparent: #t)

;; Fail-closed structural invariant predicate for `cache-outcome` records.
(def (cache-outcome-coherent? o) => :boolean
  (if (cache-outcome? o)
    (and (cache-outcome-status-valid? (cache-outcome-status o))
         (cache-key-valid? (cache-outcome-key o))
         (fixnum? (cache-outcome-evicted-count o))
         (fx>= (cache-outcome-evicted-count o) 0))
    #f))

(define-type (CacheOutcomeType @ Type.)
  identity: 'std/cache-outcome
  .element?: cache-outcome-coherent?)

(define-type (CacheStoreType @ Type.)
  identity: 'std/cache-store
  .element?: (lambda (x) (or (CacheStoreIface? x) (is-CacheStoreIface? x))))

(define-type (CacheKeyType @ Type.)
  identity: 'std/cache-key
  .element?: cache-key-valid?)

(define-type CacheValueType
  (Or DomainValueType CacheEntryType))

(define-type CacheStatEntryType
  (Pair Symbol ScalarValueType))

(define-type CacheVictimType
  (OrFalse (Pair CacheKeyType CacheEntryType)))

(define-type CacheEntryVisitorFnType
  (.cc Function. inputs: [CacheKeyType CacheEntryType] outputs: [Unit]))

(define-type CacheEntryScoreFnType
  (.cc Function. inputs: [CacheKeyType CacheEntryType] outputs: [Integer]))

(define-type CacheAdmitFnType
  (.cc Function. inputs: [] outputs: [Bool]))

(define-type CacheEvictFnType
  (.cc Function. inputs: [CacheKeyType CacheEntryType] outputs: [Unit]))

;; Composable `Record` contract for POO eviction policy prototypes.
(define-type CachePolicyRecord
  (.cc (.mix (Record policy-kind: [Symbol]
                     supports-pin?: [Bool]
                     supports-ttl?: [Bool]
                     supports-epoch?: [Bool])
             EngineProtocolContract)
       identity: 'std/cache-policy-record))

;; Composable `Record` contract for POO cache domain prototypes.
(define-type CacheStoreDomainRecord
  (.cc (.mix (Record default-capacity: [PositiveInt]
                     default-ttl-ms: [NonNegativeInt]
                     default-policy: [CachePolicyRecord]
                     make-store: [(.cc Function. inputs: [PositiveInt]
                                       rest: (Or Keyword CachePolicyRecord Symbol Integer Bool CacheEvictFnType)
                                       outputs: [CacheStoreType])])
             EngineProtocolContract)
       identity: 'std/cache-store-domain-record))

;; Sealed `Record` + `Function.` Yuanxu Scope Contract for `Std.Cache`.
(define-type StdCacheScopeType
  (.cc (Record policies:
               [(.cc (Record base: [CachePolicyRecord]
                             lru: [CachePolicyRecord]
                             ttl-first-lru: [CachePolicyRecord]
                             pin-protected-lru: [CachePolicyRecord]
                             epoch-watermark: [CachePolicyRecord])
                     sealed: #t)]
               domains:
               [(.cc (Record store-base: [CacheStoreDomainRecord]
                             telemetry-collector: [TelemetryCollectorRecord]
                             stat-slot-schema: [StillSlabSchemaContract])
                     sealed: #t)]
               generics:
               [(.cc (Record entry-admissible?: [(.cc Function. inputs: [CachePolicyRecord CacheStoreType CacheKeyType String Integer] outputs: [Bool])]
                             entry-evictable?: [(.cc Function. inputs: [CachePolicyRecord CacheEntryType Integer] outputs: [Bool])]
                             select-victim: [(.cc Function. inputs: [CachePolicyRecord HashTableType Integer] outputs: [CacheVictimType])]
                             on-evict!: [(.cc Function. inputs: [CachePolicyRecord CacheStoreType CacheKeyType CacheEntryType] outputs: [Unit])]
                             causal-cone-invalidates?: [(.cc Function. inputs: [CachePolicyRecord (List Symbol)] outputs: [Bool])])
                     sealed: #t)]
               store:
               [(.cc (Record make: [(.cc Function. inputs: [PositiveInt]
                                         rest: (Or Keyword CachePolicyRecord Symbol Integer Bool CacheEvictFnType)
                                         outputs: [CacheStoreType])]
                             lookup!: [(.cc Function. inputs: [CacheStoreType CacheKeyType Integer] outputs: [(OrFalse CacheValueType)])]
                             lookup-entry!: [(.cc Function. inputs: [CacheStoreType CacheKeyType Integer] outputs: [(OrFalse CacheEntryType)])]
                             lookup-and-pin!: [(.cc Function. inputs: [CacheStoreType CacheKeyType Integer] outputs: [(OrFalse CacheEntryType)])]
                             find-and-pin!: [(.cc Function. inputs: [CacheStoreType CacheEntryScoreFnType Integer] outputs: [(OrFalse CacheEntryType)])]
                             insert!: [(.cc Function. inputs: [CacheStoreType CacheKeyType String CacheValueType Integer]
                                            optional: [Integer Integer]
                                            rest: (Or Keyword Symbol Bool CacheAdmitFnType)
                                            outputs: [Bool])]
                             remove!: [(.cc Function. inputs: [CacheStoreType CacheKeyType] outputs: [Bool])]
                             pin!: [(.cc Function. inputs: [CacheStoreType CacheKeyType] outputs: [Bool])]
                             unpin!: [(.cc Function. inputs: [CacheStoreType CacheKeyType] outputs: [Bool])]
                             unpin-entry!: [(.cc Function. inputs: [CacheStoreType CacheEntryType] outputs: [Bool])]
                             pin-ttl!: [(.cc Function. inputs: [CacheStoreType CacheKeyType Integer Integer] outputs: [Bool])]
                             evict-lru!: [(.cc Function. inputs: [CacheStoreType Integer NonNegativeInt] outputs: [NonNegativeInt])]
                             invalidate-epoch!: [(.cc Function. inputs: [CacheStoreType Integer] outputs: [NonNegativeInt])]
                             invalidate-scope!: [(.cc Function. inputs: [CacheStoreType String] outputs: [NonNegativeInt])]
                             sweep-expired!: [(.cc Function. inputs: [CacheStoreType Integer]
                                                   optional: [Bool]
                                                   rest: (Or Keyword Integer Bool)
                                                   outputs: [NonNegativeInt])]
                             for-each-entry: [(.cc Function. inputs: [CacheStoreType CacheEntryVisitorFnType] outputs: [Unit])]
                             close!: [(.cc Function. inputs: [CacheStoreType] outputs: [Unit])]
                             closed?: [(.cc Function. inputs: [CacheStoreType] outputs: [Bool])]
                             live-count: [(.cc Function. inputs: [CacheStoreType] outputs: [NonNegativeInt])]
                             retired-count: [(.cc Function. inputs: [CacheStoreType] outputs: [NonNegativeInt])]
                             epoch-fence: [(.cc Function. inputs: [CacheStoreType] outputs: [NonNegativeInt])]
                             stats-alist: [(.cc Function. inputs: [CacheStoreType] outputs: [(List CacheStatEntryType)])]
                             reset-stats!: [(.cc Function. inputs: [CacheStoreType] outputs: [Unit])])
                     sealed: #t)])
       identity: 'std/cache-scope
       sealed: #t))

;; Eagerly materialize all exported POO types and contracts at load time
;; for zero lazy-slot races under p8 multicore execution.
(for-each force-object
          (list CacheEntryType
                CacheOutcomeType
                CacheStoreType
                CacheKeyType
                CacheValueType
                CacheStatEntryType
                CacheVictimType
                CacheEntryVisitorFnType
                CacheEntryScoreFnType
                CacheAdmitFnType
                CacheEvictFnType
                CachePolicyRecord
                CacheStoreDomainRecord
                StdCacheScopeType))
