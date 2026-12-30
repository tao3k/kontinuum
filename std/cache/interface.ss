;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` Domain Interface (`std/cache/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Cache
        (import: "types.ss")
        (import: "objects.ss"))

(.def Cache
  identity: 'cache
  tags: '(kontinuum
          kontinuum.layer.std
          kontinuum.domain.cache
          kontinuum.cap.bounded-causal-epoch-cache
          kontinuum.cap.clos-eviction-policies
          kontinuum.cap.still-cache-stat-slab
          kontinuum.cap.pin-safe-deferred-retirement)
  core:
  (.o admissions: (.o)
      scope-contract: StdCacheScopeType
      exports:
      (.o policies:
          (.o base: impl.CachePolicyBase.
              lru: impl.LruEvictionPolicy.
              ttl-first-lru: impl.TtlFirstLruEvictionPolicy.
              pin-protected-lru: impl.PinProtectedLruPolicy.
              epoch-watermark: impl.EpochWatermarkEvictionPolicy.)
          domains:
          (.o store-base: impl.BoundedCacheStoreBase.
              telemetry-collector: impl.CacheTelemetryCollector.
              stat-slot-schema: impl.CacheStatSlotSchema.)
          generics:
          (.o entry-admissible?: impl.cache-entry-admissible?
              entry-evictable?: impl.cache-entry-evictable?
              select-victim: impl.cache-select-victim
              on-evict!: impl.cache-on-evict!
              causal-cone-invalidates?: impl.cache-causal-cone-invalidates?)
          store:
          (.o make: impl.make-bounded-cache-store
              lookup!: impl.cache-store-lookup!
              lookup-entry!: impl.cache-store-lookup-entry!
              lookup-and-pin!: impl.cache-store-lookup-and-pin!
              find-and-pin!: impl.cache-store-find-and-pin!
              insert!: impl.cache-store-insert!
              remove!: impl.cache-store-remove!
              pin!: impl.cache-store-pin!
              unpin!: impl.cache-store-unpin!
              unpin-entry!: impl.cache-store-unpin-entry!
              pin-ttl!: impl.cache-store-pin-ttl!
              evict-lru!: impl.cache-store-evict-lru!
              invalidate-epoch!: impl.cache-store-invalidate-epoch!
              invalidate-scope!: impl.cache-store-invalidate-scope!
              sweep-expired!: impl.cache-store-sweep-expired!
              for-each-entry: impl.cache-store-for-each-entry
              close!: impl.cache-store-close!
              closed?: impl.cache-store-closed?
              live-count: impl.cache-store-live-count
              retired-count: impl.cache-store-retired-count
              epoch-fence: impl.cache-store-epoch-fence
              stats-alist: impl.cache-store-stats-alist
              reset-stats!: impl.cache-store-reset-stats!)))
  features: (.o))
