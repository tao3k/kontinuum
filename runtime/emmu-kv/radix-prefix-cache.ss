;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Pure-Scheme O(1) Radix Prefix-Cache with Continuum Tool-Aware TTL
;;; Pinning, Arena/Bitset Microbench Loops & `Std.Cache` Backing Store
;;; (`runtime/emmu-kv/radix-prefix-cache.ss`).
;;;
;;; Architectural Properties:
;;;   - ZERO `csrc/ffi` imports.
;;;   - Backed directly by `Std.Cache` (`bounded-cache-store` with
;;;     `PinProtectedLruPolicy.` and deterministic `on-evict!` arena slab
;;;     release) for zero-leak refcount conservation and 128B `still`-slab
;;;     cache telemetry (`radix-cache-stats`, `radix-cache-telemetry-collector`).

(import (only-in :clan/poo/object force-object)
        :tao3k/kontinuum/std/cache/objects
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset)

(export
  radix-cache
  radix-cache?
  radix-cache-store
  radix-cache-destroyed?
  radix-cache-live?
  radix-u64-valid?
  radix-cache-stats
  radix-cache-telemetry-collector
  radix-create
  radix-destroy!
  radix-insert!
  radix-lookup
  radix-pin-ttl!
  radix-release!
  radix-evict-lru!
  radix-live-entries
  arena-bench-cow-ops
  bitset-bench-152k)

;; Eagerly materialize POO policy prototype at load time for lock-free multicore reads.
(force-object PinProtectedLruPolicy.)

(def +u64-max+ +cache-u64-max+)
(def +radix-cache-domain-tag+ "radix")

;; Fixnum direct path avoids 2 bignum comparisons on hot timestamp/hash/TTL calls.
(def (radix-u64-valid? x) => :boolean
  (if (fixnum? x)
    (fx>= x 0)
    (if (and (exact-integer? x) (>= x 0) (<= x +u64-max+)) #t #f)))

(defstruct radix-cache
  ((arena :- :t)
   (store :- bounded-cache-store))
  final: #t)

(def (radix-cache-live? r) => :boolean
  (if (and (radix-cache? r)
           (not (cache-store-closed? (radix-cache-store r))))
    #t
    #f))

(def (radix-create arena (capacity : :fixnum))
  (if (or (not (emmu-slab-arena? arena))
          (emmu-slab-arena-closed? arena)
          (fx<= capacity 0))
    #f
    (let ((st (make-bounded-cache-store
                capacity
                policy: PinProtectedLruPolicy.
                name: 'kont-radix-cache
                auto-evict?: #f
                on-evict!: (lambda (_k e)
                             (emmu-slab-release! arena (cache-entry-payload e))))))
      (make-radix-cache arena st))))

(def (radix-cache-destroyed? r) => :boolean
  (if (radix-cache-live? r) #f #t))

(def (radix-cache-stats r) => :list
  (if (not (radix-cache? r))
    '()
    (cache-store-stats-alist (radix-cache-store r))))

(def (radix-cache-telemetry-collector r (prefix : :string := "radix_prefix_cache"))
  (if (or (not (radix-cache-live? r))
          (fx= (string-length prefix) 0))
    #f
    (make-cache-telemetry-collector (radix-cache-store r) prefix)))

(def (radix-destroy! r) => :void
  (when (radix-cache? r)
    (cache-store-close! (radix-cache-store r)))
  (void))

(def (radix-insert! r prefix-hash (block-id : :fixnum) now-ms)
  (if (or (not (radix-cache-live? r))
          (fx< block-id 0)
          (not (radix-u64-valid? prefix-hash))
          (not (radix-u64-valid? now-ms)))
    0
    (let ((arena (radix-cache-arena r))
          (store (radix-cache-store r)))
      (if (cache-store-insert!
            store prefix-hash +radix-cache-domain-tag+ block-id now-ms 0 0
            auto-evict?: #f
            update-payload?: #f
            on-admit: (lambda ()
                        (fx>= (emmu-slab-retain! arena block-id) 0)))
        1
        0))))

(def (radix-lookup r prefix-hash now-ms)
  (if (or (not (radix-cache-live? r))
          (not (radix-u64-valid? prefix-hash))
          (not (radix-u64-valid? now-ms)))
    -1
    (let ((hit (cache-store-lookup! (radix-cache-store r) prefix-hash now-ms)))
      (if (fixnum? hit) hit -1))))

(def (radix-pin-ttl! r prefix-hash now-ms ttl-ms)
  (if (or (not (radix-cache-live? r))
          (not (radix-u64-valid? prefix-hash))
          (not (radix-u64-valid? now-ms))
          (not (radix-u64-valid? ttl-ms)))
    0
    (if (cache-store-pin-ttl! (radix-cache-store r) prefix-hash now-ms ttl-ms)
      1
      0)))

(def (radix-release! r prefix-hash)
  (if (or (not (radix-cache-live? r))
          (not (radix-u64-valid? prefix-hash)))
    0
    (if (cache-store-remove! (radix-cache-store r) prefix-hash)
      1
      0)))

(def (radix-evict-lru! r now-ms (max-evict : :fixnum))
  (if (or (not (radix-cache-live? r))
          (fx<= max-evict 0)
          (not (radix-u64-valid? now-ms)))
    0
    (cache-store-evict-lru! (radix-cache-store r) now-ms max-evict)))

(def (radix-live-entries r)
  (if (not (radix-cache-live? r))
    0
    (cache-store-live-count (radix-cache-store r))))

;; Direct Scheme microbench loops over the native slab-arena & bitset primitives.
(def (arena-bench-cow-ops (ops : :fixnum))
  (if (fx<= ops 0)
    0
    (let ((a (emmu-arena-create 256 4096)))
      (let ((root (emmu-slab-alloc! a)))
        (let lp ((i 0) (acc 0))
          (if (fx>= i ops)
            (begin
              (emmu-slab-release! a root)
              (let ((live (emmu-arena-live-blocks a)))
                (emmu-arena-destroy! a)
                (if (fx= live 0) acc 0)))
            (let* ((r1 (emmu-slab-retain! a root))
                   (r2 (emmu-slab-release! a root)))
              (lp (fx+ i 1) (+ acc (fx+ r1 r2))))))))))

(def (bitset-bench-152k (iters : :fixnum))
  (if (fx<= iters 0)
    0
    (let* ((v 151936)
           (ci-cache (vocab-bitset-create v))
           (cd-mask  (vocab-bitset-create v))
           (merged   (vocab-bitset-create v))
           (logits   (make-f32vector v 0.0)))
      ;; Division-free modulo counters (`m73`, `m3`) avoid 303k `fxmodulo` ops.
      (let init ((i 0) (m73 0) (m3 0))
        (when (fx< i v)
          (f32vector-set! logits i (flsin (fl* (exact->inexact (fx+ i 1)) 0.013)))
          (when (fx= m73 0) (vocab-bitset-allow! ci-cache i))
          (when (not (fx= m3 0)) (vocab-bitset-allow! cd-mask i))
          (init (fx+ i 1)
                (if (fx= m73 72) 0 (fx+ m73 1))
                (if (fx= m3 2) 0 (fx+ m3 1)))))
      (let lp ((it 0) (acc 0))
        (if (fx>= it iters)
          (begin
            (vocab-bitset-destroy! ci-cache)
            (vocab-bitset-destroy! cd-mask)
            (vocab-bitset-destroy! merged)
            acc)
          (begin
            (vocab-bitset-intersect! merged ci-cache cd-mask)
            (let ((tok (vocab-bitset-apply-and-argmax-f32 merged logits v)))
              (lp (fx+ it 1) (+ acc (if (fx>= tok 0) tok 0))))))))))
