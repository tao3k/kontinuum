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
        (only-in :clan/poo/object .cc .mix)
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
  StdCacheScopeType)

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

(define-type (CacheEntryType @ Type.)
  identity: 'std/cache-entry
  .element?: cache-entry?)

;; Sealed structured outcome for cache operations.
(defstruct cache-outcome
  ((status        :- :symbol)
   (key           :- :t)
   (payload       :- :t)
   (evicted-count :- :fixnum))
  final: #t
  transparent: #t)

(define-type (CacheOutcomeType @ Type.)
  identity: 'std/cache-outcome
  .element?: cache-outcome?)

(define-type (CacheStoreType @ Type.)
  identity: 'std/cache-store
  .element?: (lambda (x) (or (CacheStoreIface? x) (is-CacheStoreIface? x))))

(define-type CacheKeyType
  (Or Symbol String Integer))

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
