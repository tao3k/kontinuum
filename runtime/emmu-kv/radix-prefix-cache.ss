;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0175: Native Scheme O(1) Radix Prefix-Cache with Continuum Tool-Aware
;;; TTL Pinning & Arena/Bitset Microbench Loops (`runtime/emmu-kv/radix-prefix-cache.ss`).
;;;
;;; Replaces all 8 `c-kont-radix-*` FFI bindings and physically deletes
;;; `csrc/core/scheduler.c` (zero legacy shims). Uses Gambit/Gerbil native
;;; `make-hash-table` for O(1) lookup/insert/pin/release (faster than C's O(N)
;;; linear scan) while retaining exact `c-kont-slab-retain` / `c-kont-slab-release`
;;; reference-count accounting on the underlying slab arena.

(import :tao3k/kontinuum/runtime/emmu-kv/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/vocab-bitset)

(export
  radix-cache
  radix-cache?
  radix-cache-destroyed?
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

(def +u64-max+ #xFFFFFFFFFFFFFFFF)

(def (%valid-u64? x) => :boolean
  (and (exact-integer? x) (>= x 0) (<= x +u64-max+)))

(defstruct radix-entry
  (block-id last-access-ms ttl-expire-ms)
  final: #t)

(defstruct radix-cache
  (arena capacity mu entries closed?)
  final: #t)

(def (%with-radix-lock (r : radix-cache) thunk)
  (let ((mu (radix-cache-mu r)))
    (mutex-lock! mu)
    (try (thunk)
      (finally (mutex-unlock! mu)))))

(def (radix-create arena (capacity : :fixnum))
  (if (or (not arena) (fx<= capacity 0))
    #f
    (make-radix-cache
      arena
      capacity
      (make-mutex 'kont-radix-cache)
      (make-hash-table)
      #f)))

(def (radix-cache-destroyed? r) => :boolean
  (if (not (radix-cache? r))
    #t
    (if (%with-radix-lock r (lambda () (radix-cache-closed? r))) #t #f)))

(def (radix-destroy! r) => :void
  (when (radix-cache? r)
    (%with-radix-lock r
      (lambda ()
        (unless (radix-cache-closed? r)
          (let ((arena (radix-cache-arena r))
                (tbl   (radix-cache-entries r)))
            (hash-for-each
              (lambda (_k e)
                (emmu-slab-release! arena (radix-entry-block-id e)))
              tbl)
            (hash-clear! tbl)
            (radix-cache-closed?-set! r #t)))))
    (void)))

(def (radix-insert! r prefix-hash (block-id : :fixnum) now-ms)
  (if (or (not (radix-cache? r))
          (fx< block-id 0)
          (not (%valid-u64? prefix-hash))
          (not (%valid-u64? now-ms)))
    0
    (%with-radix-lock r
      (lambda ()
        (if (radix-cache-closed? r)
          0
          (let* ((tbl (radix-cache-entries r))
                 (existing (hash-get tbl prefix-hash)))
            (cond
             (existing
              (radix-entry-last-access-ms-set! existing now-ms)
              1)
             ((fx>= (hash-length tbl) (radix-cache-capacity r))
              0)
             (else
              (if (fx< (emmu-slab-retain! (radix-cache-arena r) block-id) 0)
                0
                (begin
                  (hash-put! tbl prefix-hash (make-radix-entry block-id now-ms 0))
                  1))))))))))

(def (radix-lookup r prefix-hash now-ms)
  (if (or (not (radix-cache? r))
          (not (%valid-u64? prefix-hash))
          (not (%valid-u64? now-ms)))
    -1
    (%with-radix-lock r
      (lambda ()
        (if (radix-cache-closed? r)
          -1
          (let ((e (hash-get (radix-cache-entries r) prefix-hash)))
            (if e
              (begin
                (radix-entry-last-access-ms-set! e now-ms)
                (radix-entry-block-id e))
              -1)))))))

(def (radix-pin-ttl! r prefix-hash now-ms ttl-ms)
  (if (or (not (radix-cache? r))
          (not (%valid-u64? prefix-hash))
          (not (%valid-u64? now-ms))
          (not (%valid-u64? ttl-ms)))
    0
    (%with-radix-lock r
      (lambda ()
        (if (radix-cache-closed? r)
          0
          (let ((e (hash-get (radix-cache-entries r) prefix-hash)))
            (if (not e)
              0
              (let* ((sum (+ now-ms ttl-ms))
                     (exp (if (> sum +u64-max+) +u64-max+ sum)))
                (when (> exp (radix-entry-ttl-expire-ms e))
                  (radix-entry-ttl-expire-ms-set! e exp))
                (radix-entry-last-access-ms-set! e now-ms)
                1))))))))

(def (radix-release! r prefix-hash)
  (if (or (not (radix-cache? r))
          (not (%valid-u64? prefix-hash)))
    0
    (%with-radix-lock r
      (lambda ()
        (if (radix-cache-closed? r)
          0
          (let* ((tbl (radix-cache-entries r))
                 (e   (hash-get tbl prefix-hash)))
            (if (not e)
              0
              (begin
                (emmu-slab-release! (radix-cache-arena r) (radix-entry-block-id e))
                (hash-remove! tbl prefix-hash)
                1))))))))

(def (radix-evict-lru! r now-ms (max-evict : :fixnum))
  (if (or (not (radix-cache? r))
          (fx<= max-evict 0)
          (not (%valid-u64? now-ms)))
    0
    (%with-radix-lock r
      (lambda ()
        (if (radix-cache-closed? r)
          0
          (let ((tbl   (radix-cache-entries r))
                (arena (radix-cache-arena r)))
            (let lp ((evicted 0))
              (if (fx>= evicted max-evict)
                evicted
                (let ((victim-key #f)
                      (victim-entry #f)
                      (oldest +u64-max+))
                  (hash-for-each
                    (lambda (k e)
                      (when (>= now-ms (radix-entry-ttl-expire-ms e))
                        (let ((la (radix-entry-last-access-ms e)))
                          (when (or (not victim-entry) (< la oldest))
                            (set! oldest la)
                            (set! victim-key k)
                            (set! victim-entry e)))))
                    tbl)
                  (if (not victim-entry)
                    evicted
                    (begin
                      (emmu-slab-release! arena (radix-entry-block-id victim-entry))
                      (hash-remove! tbl victim-key)
                      (lp (fx+ evicted 1)))))))))))))

(def (radix-live-entries r)
  (if (not (radix-cache? r))
    0
    (%with-radix-lock r
      (lambda ()
        (if (radix-cache-closed? r)
          0
          (hash-length (radix-cache-entries r)))))))

;; Direct Scheme microbench loops replacing `c-kont-arena-bench-cow-ops` and
;; `c-kont-bitset-bench-152k` over the real native slab-arena & bitset primitives.
(def (arena-bench-cow-ops (ops : :fixnum))
  (if (fx<= ops 0)
    0
    (let ((a (emmu-arena-create 256 4096)))
      (if (not a)
        0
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
                (lp (fx+ i 1) (+ acc r1 r2))))))))))

(def (bitset-bench-152k (iters : :fixnum))
  (if (fx<= iters 0)
    0
    (let* ((v 151936)
           (ci-cache (vocab-bitset-create v))
           (cd-mask  (vocab-bitset-create v))
           (merged   (vocab-bitset-create v))
           (logits   (make-f32vector v 0.0)))
      (if (or (not ci-cache) (not cd-mask) (not merged))
        (begin
          (when ci-cache (vocab-bitset-destroy! ci-cache))
          (when cd-mask  (vocab-bitset-destroy! cd-mask))
          (when merged   (vocab-bitset-destroy! merged))
          0)
        (begin
          (let init ((i 0))
            (when (fx< i v)
              (f32vector-set! logits i (flsin (fl* (exact->inexact (fx+ i 1)) 0.013)))
              (when (fx= (fxmodulo i 73) 0) (vocab-bitset-allow! ci-cache i))
              (when (not (fx= (fxmodulo i 3) 0)) (vocab-bitset-allow! cd-mask i))
              (init (fx+ i 1))))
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
                  (lp (fx+ it 1) (+ acc (if (fx>= tok 0) tok 0))))))))))))
