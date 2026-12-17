;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/cache/types.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/cache/types)

(include "conformance-funflow-runner.ss")

(.def (StdCacheTypesContractSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-cache-types-contract-safety"
  source-path:          "std/cache/types.ss"
  boundary-probe-id:    "std-cache-types-contract-safety:bounds"
  concurrency-probe-id: "std-cache-types-contract-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. O(1) direct CacheKeyType & LUT-backed status/policy predicates
    (cf-assert-true!  "key-sym"    (cache-key-valid? 'k1))
    (cf-assert-true!  "key-str"    (cache-key-valid? "k1"))
    (cf-assert-true!  "key-int"    (cache-key-valid? 42))
    (cf-assert-false! "key-float"  (cache-key-valid? 1.5))
    (cf-assert-false! "key-pair"   (cache-key-valid? '(1 2)))
    (cf-assert-true!  "poo-key"    (element? CacheKeyType 'k1))
    (cf-assert-false! "poo-key-no" (element? CacheKeyType 1.5))

    (for-each (lambda (s) (cf-assert-true! "st-ok" (cache-outcome-status-valid? s)))
              '(hit miss inserted updated removed evicted invalidated expired
                rejected closed retired pinned unpinned))
    (cf-assert-false! "st-bad"     (cache-outcome-status-valid? 'bogus))
    (cf-assert-false! "st-str"     (cache-outcome-status-valid? "hit"))

    (for-each (lambda (p) (cf-assert-true! "pk-ok" (cache-policy-kind-valid? p)))
              '(base lru ttl-first-lru pin-protected-lru epoch-watermark))
    (cf-assert-false! "pk-bad"     (cache-policy-kind-valid? 'fifo))

    ;; 2. Fail-closed cache-entry coherence, pin-safe eviction guard, and TTL expiration
    (let ((e-ok    (make-cache-entry 'k1 "sc" 99 100 120 500 1 0 #f))
          (e-nottl (make-cache-entry "k2" "sc" 99 100 100 0 0 0 #f))
          (e-pin   (make-cache-entry 7 "sc" 99 100 120 500 2 2 #f))
          (e-ret   (make-cache-entry 'k3 "sc" 99 100 120 500 2 0 #t))
          (e-bad-k (make-cache-entry 1.5 "sc" 99 100 120 500 1 0 #f))
          (e-bad-s (make-cache-entry 'k1 'not-str 99 100 120 500 1 0 #f))
          (e-bad-c (make-cache-entry 'k1 "sc" 99 -1 120 500 1 0 #f))
          (e-bad-h (make-cache-entry 'k1 "sc" 99 100 90 500 1 0 #f))
          (e-bad-t (make-cache-entry 'k1 "sc" 99 100 120 50 1 0 #f))
          (e-bad-e (make-cache-entry 'k1 "sc" 99 100 120 500 -1 0 #f))
          (e-bad-p (make-cache-entry 'k1 "sc" 99 100 120 500 1 -1 #f)))
      (cf-assert-true!  "e-ok"       (cache-entry-coherent? e-ok))
      (cf-assert-true!  "e-poo-ok"   (element? CacheEntryType e-ok))
      (cf-assert-true!  "e-nottl"    (cache-entry-coherent? e-nottl))
      (cf-assert-true!  "e-pin-coh"  (cache-entry-coherent? e-pin))
      (cf-assert-true!  "e-ret-coh"  (cache-entry-coherent? e-ret))
      (cf-assert-false! "e-bad-k"    (cache-entry-coherent? e-bad-k))
      (cf-assert-false! "e-bad-s"    (cache-entry-coherent? e-bad-s))
      (cf-assert-false! "e-bad-c"    (cache-entry-coherent? e-bad-c))
      (cf-assert-false! "e-bad-h"    (cache-entry-coherent? e-bad-h))
      (cf-assert-false! "e-bad-t"    (cache-entry-coherent? e-bad-t))
      (cf-assert-false! "e-bad-e"    (cache-entry-coherent? e-bad-e))
      (cf-assert-false! "e-bad-p"    (cache-entry-coherent? e-bad-p))
      (cf-assert-false! "e-non-rec"  (cache-entry-coherent? 'not-an-entry))
      ;; Pin-safe eviction guard
      (cf-assert-true!  "ev-ok"      (cache-entry-evictable-now? e-ok 150))
      (cf-assert-false! "ev-pin-no"  (cache-entry-evictable-now? e-pin 150))
      (cf-assert-false! "ev-ret-no"  (cache-entry-evictable-now? e-ret 150))
      (cf-assert-false! "ev-past-no" (cache-entry-evictable-now? e-ok 50))
      ;; TTL expiration checks
      (cf-assert-false! "exp-nottl"  (cache-entry-expired-at? e-nottl 999999))
      (cf-assert-false! "exp-fresh"  (cache-entry-expired-at? e-ok 499))
      (cf-assert-true!  "exp-exact"  (cache-entry-expired-at? e-ok 500))
      (cf-assert-true!  "exp-after"  (cache-entry-expired-at? e-ok 700)))

    ;; 3. Fail-closed cache-outcome coherence
    (let ((o-ok   (make-cache-outcome 'evicted 'k1 99 1))
          (o-zero (make-cache-outcome 'hit "k2" 99 0))
          (o-bads (make-cache-outcome 'unknown 'k1 99 0))
          (o-badk (make-cache-outcome 'hit 2.5 99 0))
          (o-badn (make-cache-outcome 'evicted 'k1 99 -1)))
      (cf-assert-true!  "o-ok"      (cache-outcome-coherent? o-ok))
      (cf-assert-true!  "o-poo-ok"  (element? CacheOutcomeType o-ok))
      (cf-assert-true!  "o-zero"    (cache-outcome-coherent? o-zero))
      (cf-assert-false! "o-bads"    (cache-outcome-coherent? o-bads))
      (cf-assert-false! "o-badk"    (cache-outcome-coherent? o-badk))
      (cf-assert-false! "o-badn"    (cache-outcome-coherent? o-badn))
      (cf-assert-false! "o-non-rec" (cache-outcome-coherent? #f))))

  state-check!:
  (lambda (st _idx)
    (let* ((p   (cf-jint  (cf-jref st "pins")))
           (ep  (cf-jint  (cf-jref st "epoch")))
           (ttl (cf-jint  (cf-jref st "ttlMs")))
           (ev  (cf-jbool (cf-jref st "evictable")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (e   (make-cache-entry 'k-st "scope" 1 0 0 ttl ep p #f)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-coh"       (cache-entry-coherent? e))
      (cf-assert-eq!    "st-evict"     (cache-entry-evictable-now? e 10) ev)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((p (fxmodulo (fx+ wid it) 3))
           (e (make-cache-entry wid "p8" it 10 20 100 wid p #f)))
      (cf-assert-true! "w-coh" (cache-entry-coherent? e))
      (cf-assert-eq!   "w-ev"  (cache-entry-evictable-now? e 50) (fx= p 0))
      (cf-assert-true! "w-pk"  (cache-policy-kind-valid? 'pin-protected-lru))))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((p   (cf-jint (cf-jref final-st "pins")))
           (ep  (cf-jint (cf-jref final-st "epoch")))
           (ttl (cf-jint (cf-jref final-st "ttlMs")))
           (e   (make-cache-entry 'k-atk "scope" 1 0 0 ttl ep p #f))
           (bad (make-cache-outcome 'invalid-status 'k-atk 1 0)))
      (cf-assert-false! "attack-pinned-not-evictable" (cache-entry-evictable-now? e 50))
      (cf-assert-false! "attack-bad-outcome-rejected" (cache-outcome-coherent? bad)))))

(def (main . args)
  (conformance-funflow-main! StdCacheTypesContractSafetySpec. args))
