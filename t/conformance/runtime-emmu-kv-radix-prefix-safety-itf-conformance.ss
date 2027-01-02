;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `runtime/emmu-kv/radix-prefix-cache.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/emmu-kv/radix-prefix-cache)

(include "conformance-funflow-runner.ss")

(.def (RuntimeEmmuKvRadixPrefixSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "runtime-emmu-kv-radix-prefix-safety"
  source-path:          "runtime/emmu-kv/radix-prefix-cache.ss"
  boundary-probe-id:    "runtime-emmu-kv-radix-prefix-safety:bounds"
  concurrency-probe-id: "runtime-emmu-kv-radix-prefix-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Fast-path u64 validation (fixnum + bignum + fail-closed rejections)
    (cf-assert-true!  "u64-zero"      (radix-u64-valid? 0))
    (cf-assert-true!  "u64-fixnum"    (radix-u64-valid? 123456789))
    (cf-assert-true!  "u64-bignum"    (radix-u64-valid? #xFFFFFFFFFFFFFFFF))
    (cf-assert-false! "u64-neg-fx"    (radix-u64-valid? -1))
    (cf-assert-false! "u64-neg-big"   (radix-u64-valid? (- #x10000000000000000)))
    (cf-assert-false! "u64-overflow"  (radix-u64-valid? #x10000000000000000))
    (cf-assert-false! "u64-inexact"   (radix-u64-valid? 1.0))
    (cf-assert-false! "u64-string"    (radix-u64-valid? "42"))

    ;; 2. Fail-closed creation & non-cache guards
    (cf-assert-false! "create-no-arena" (radix-create #f 4))
    (cf-assert-false! "create-bad-type" (radix-create "not-arena" 4))
    (cf-assert-false! "live-non-cache"  (radix-cache-live? #f))
    (cf-assert-true!  "dest-non-cache"  (radix-cache-destroyed? #f))
    (cf-assert-eq!    "stats-non-cache" (radix-cache-stats #f) '())
    (cf-assert-false! "tel-non-cache"   (radix-cache-telemetry-collector #f))
    (cf-assert-eq!    "ins-non-cache"   (radix-insert! #f 1 0 10) 0)
    (cf-assert-eq!    "lkp-non-cache"   (radix-lookup #f 1 10) -1)
    (cf-assert-eq!    "pin-non-cache"   (radix-pin-ttl! #f 1 10 100) 0)
    (cf-assert-eq!    "rel-non-cache"   (radix-release! #f 1) 0)
    (cf-assert-eq!    "ev-non-cache"    (radix-evict-lru! #f 10 1) 0)
    (cf-assert-eq!    "cnt-non-cache"   (radix-live-entries #f) 0)

    ;; 3. Closed arena rejected fail-closed
    (let ((dead-a (emmu-arena-create 4 64)))
      (emmu-arena-destroy! dead-a)
      (cf-assert-false! "create-closed-arena" (radix-create dead-a 4)))

    ;; 4. Live radix lifecycle: insert, lookup, pin TTL, LRU evict, release, destroy
    (let* ((arena (emmu-arena-create 8 64))
           (bad-c (radix-create arena 0))
           (rc    (radix-create arena 2))
           (b0    (emmu-slab-alloc! arena))
           (b1    (emmu-slab-alloc! arena))
           (b2    (emmu-slab-alloc! arena)))
      (cf-assert-false! "create-zero-cap" bad-c)
      (cf-assert-true!  "rc-pred"         (radix-cache? rc))
      (cf-assert-true!  "rc-live"         (radix-cache-live? rc))
      (cf-assert-false! "rc-not-dest"     (radix-cache-destroyed? rc))
      (cf-assert-false! "tel-empty-pfx"   (radix-cache-telemetry-collector rc ""))
      (cf-assert-true!  "tel-ok"          (and (radix-cache-telemetry-collector rc "radix_test") #t))
      (cf-assert-true!  "stats-pair"      (pair? (radix-cache-stats rc)))

      ;; Invalid arguments rejected fail-closed
      (cf-assert-eq! "ins-neg-blk"  (radix-insert! rc 101 -1 1000) 0)
      (cf-assert-eq! "ins-bad-hash" (radix-insert! rc -5 b0 1000) 0)
      (cf-assert-eq! "ins-bad-ts"   (radix-insert! rc 101 b0 -1) 0)
      (cf-assert-eq! "lkp-bad-hash" (radix-lookup rc -1 1000) -1)
      (cf-assert-eq! "lkp-bad-ts"   (radix-lookup rc 101 -1) -1)
      (cf-assert-eq! "pin-bad-ttl"  (radix-pin-ttl! rc 101 1000 -1) 0)
      (cf-assert-eq! "rel-bad-hash" (radix-release! rc -1) 0)
      (cf-assert-eq! "ev-bad-max"   (radix-evict-lru! rc 1000 0) 0)
      (cf-assert-eq! "ev-bad-ts"    (radix-evict-lru! rc -1 1) 0)

      ;; Insert 2 entries up to capacity=2; 3rd fails since auto-evict is #f
      (cf-assert-eq! "ins-b0"       (radix-insert! rc 101 b0 1000) 1)
      (cf-assert-eq! "ins-b1"       (radix-insert! rc 202 b1 1010) 1)
      (cf-assert-eq! "ins-full-rej" (radix-insert! rc 303 b2 1020) 0)
      (cf-assert-eq! "live-2"       (radix-live-entries rc) 2)
      (cf-assert-eq! "lkp-b0"       (radix-lookup rc 101 1020) b0)
      (cf-assert-eq! "lkp-miss"     (radix-lookup rc 999 1020) -1)

      ;; Pin b0 until t=2000; LRU eviction at t=1500 evicts unpinned b1 only
      (cf-assert-eq! "pin-b0"       (radix-pin-ttl! rc 101 1020 980) 1)
      (cf-assert-eq! "evict-1"      (radix-evict-lru! rc 1500 2) 1)
      (cf-assert-eq! "live-1"       (radix-live-entries rc) 1)
      (cf-assert-eq! "b0-survives"  (radix-lookup rc 101 1500) b0)
      (cf-assert-eq! "b1-evicted"   (radix-lookup rc 202 1500) -1)

      ;; Release b0 and verify destroy closes fail-closed with zero slab leak
      (cf-assert-eq! "rel-b0"       (radix-release! rc 101) 1)
      (cf-assert-eq! "rel-miss"     (radix-release! rc 101) 0)
      (cf-assert-eq! "live-0"       (radix-live-entries rc) 0)
      (radix-destroy! rc)
      (cf-assert-false! "rc-dead"   (radix-cache-live? rc))
      (cf-assert-true!  "rc-dest"   (radix-cache-destroyed? rc))
      (cf-assert-false! "tel-dead"  (radix-cache-telemetry-collector rc "radix_test"))
      (cf-assert-eq!    "ins-dead"  (radix-insert! rc 404 b0 2000) 0)
      (cf-assert-eq!    "lkp-dead"  (radix-lookup rc 101 2000) -1)
      (emmu-slab-release! arena b0)
      (emmu-slab-release! arena b1)
      (emmu-slab-release! arena b2)
      (cf-assert-eq! "arena-zero-leak" (emmu-arena-live-blocks arena) 0)
      (emmu-arena-destroy! arena))

    ;; 5. Microbench loops: exact determinism & fail-closed <=0
    (cf-assert-eq! "cow-bench-0" (arena-bench-cow-ops 0) 0)
    (cf-assert-eq! "cow-bench-5" (arena-bench-cow-ops 5) 15)
    (cf-assert-eq! "bs-bench-0"  (bitset-bench-152k 0) 0)
    (let ((tok (bitset-bench-152k 1)))
      (cf-assert-true! "bs-bench-pos" (and (fixnum? tok) (fx> tok 0)))
      (cf-assert-eq!   "bs-bench-m73" (fxmodulo tok 73) 0)
      (cf-assert-true! "bs-bench-m3"  (not (fx= (fxmodulo tok 3) 0)))))

  state-check!:
  (lambda (st _idx)
    (let* ((cap    (cf-jint  (cf-jref st "capacity")))
           (live   (cf-jint  (cf-jref st "liveEntries")))
           (pinned (cf-jint  (cf-jref st "pinnedEntries")))
           (open?  (cf-jbool (cf-jref st "cacheOpen")))
           (u64?   (cf-jbool (cf-jref st "u64Valid")))
           (uo     (cf-jbool (cf-jref st "unsafeObserved")))
           (arena  (emmu-arena-create (fx+ cap 4) 64))
           (rc     (radix-create arena cap)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-open"      open?)
      (cf-assert-true!  "st-u64"       u64?)
      (cf-assert-true!  "st-rc-live"   (radix-cache-live? rc))
      (let lp ((i 0) (blks '()))
        (if (fx>= i live)
          (begin
            (cf-assert-eq! "st-live-count" (radix-live-entries rc) live)
            (let plp ((p 0))
              (when (fx< p pinned)
                (cf-assert-eq! "st-pin-ok" (radix-pin-ttl! rc (fx+ 1000 p) 500 5000) 1)
                (plp (fx+ p 1))))
            (radix-destroy! rc)
            (for-each (lambda (b) (emmu-slab-release! arena b)) blks)
            (cf-assert-eq! "st-zero-leak" (emmu-arena-live-blocks arena) 0)
            (emmu-arena-destroy! arena))
          (let ((b (emmu-slab-alloc! arena)))
            (cf-assert-eq! "st-ins-ok" (radix-insert! rc (fx+ 1000 i) b 500) 1)
            (lp (fx+ i 1) (cons b blks)))))))

  concurrency-step!:
  (lambda (wid it)
    (let* ((arena (emmu-arena-create 4 64))
           (rc    (radix-create arena 2))
           (b     (emmu-slab-alloc! arena))
           (key   (fx+ (fx* wid 1000) it)))
      (cf-assert-eq! "w-ins" (radix-insert! rc key b 100) 1)
      (cf-assert-eq! "w-lkp" (radix-lookup rc key 101) b)
      (cf-assert-eq! "w-pin" (radix-pin-ttl! rc key 101 500) 1)
      (cf-assert-eq! "w-ev0" (radix-evict-lru! rc 200 1) 0)
      (radix-destroy! rc)
      (emmu-slab-release! arena b)
      (cf-assert-eq! "w-leak0" (emmu-arena-live-blocks arena) 0)
      (emmu-arena-destroy! arena)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((cap   (cf-jint (cf-jref final-st "capacity")))
           (arena (emmu-arena-create (fx+ cap 4) 64))
           (rc    (radix-create arena cap))
           (b     (emmu-slab-alloc! arena)))
      (cf-assert-eq! "atk-bad-u64-ins" (radix-insert! rc -1 b 100) 0)
      (cf-assert-eq! "atk-ovr-u64-ins" (radix-insert! rc #x10000000000000000 b 100) 0)
      (radix-destroy! rc)
      (cf-assert-eq! "atk-closed-ins"  (radix-insert! rc 77 b 100) 0)
      (cf-assert-eq! "atk-closed-lkp"  (radix-lookup rc 77 100) -1)
      (emmu-slab-release! arena b)
      (emmu-arena-destroy! arena))))

(def (main . args)
  (conformance-funflow-main! RuntimeEmmuKvRadixPrefixSafetySpec. args))
