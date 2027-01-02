;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; FunFlow + `Std.Testing` Conformance Oracle for
;;; `std/cache/domains.ss`.

(import :std/sync/threads
        :std/misc/ports
        (only-in :std/encoding/json/util read-json)
        (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/testing/conformance-funflow
        :tao3k/kontinuum/std/telemetry/types
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/cache/policies
        :tao3k/kontinuum/std/cache/store
        :tao3k/kontinuum/std/cache/domains)

(include "conformance-funflow-runner.ss")

(define-cache-domain ConformanceTestCacheDomain. ()
  (feature: 'conformance-cache-domain)
  (implementation: 'conformance-cache-domain-impl)
  (capacity: 16)
  (ttl-ms: 0)
  (policy: LruEvictionPolicy.))

(def (%prefix-for-kind pk)
  (case pk
    ((1) "cache")
    ((2) "kv_l1")
    ((3) "tile-cas.v1")
    (else "")))

(.def (StdCacheDomainsSafetySpec. @ ConformanceFunflowSpec.)
  target-name:          "std-cache-domains-safety"
  source-path:          "std/cache/domains.ss"
  boundary-probe-id:    "std-cache-domains-safety:bounds"
  concurrency-probe-id: "std-cache-domains-safety:p8-storm"

  boundary-check!:
  (lambda ()
    ;; 1. Sealed prototypes & zero-alloc prefix validation
    (cf-assert-true!  "domains-sealed" (cache-domains-sealed?))
    (cf-assert-true!  "pfx-default"    (cache-metric-prefix-valid? "cache"))
    (cf-assert-true!  "pfx-custom"     (cache-metric-prefix-valid? "kv_L1-0.v2"))
    (cf-assert-false! "pfx-empty"      (cache-metric-prefix-valid? ""))
    (cf-assert-false! "pfx-space"      (cache-metric-prefix-valid? "bad prefix"))
    (cf-assert-false! "pfx-ctrl"       (cache-metric-prefix-valid? "a\tb"))
    (cf-assert-false! "pfx-non-str"    (cache-metric-prefix-valid? 'cache))

    ;; 2. Pre-interned 7-symbol metric vectors & fail-closed rejection
    (let ((def-syms (cache-metric-symbols-for-prefix "cache"))
          (cus-syms (cache-metric-symbols-for-prefix "kv_l1")))
      (cf-assert-eq!   "def-len"  (vector-length def-syms) 7)
      (cf-assert-eq!   "def-s0"   (vector-ref def-syms 0) 'cache_hits_total)
      (cf-assert-eq!   "def-s6"   (vector-ref def-syms 6) 'cache_retired_entries)
      (cf-assert-true! "def-eq"   (eq? def-syms (cache-metric-symbols-for-prefix "cache")))
      (cf-assert-eq!   "cus-len"  (vector-length cus-syms) 7)
      (cf-assert-eq!   "cus-s0"   (vector-ref cus-syms 0) 'kv_l1_hits_total)
      (cf-assert-eq!   "cus-s1"   (vector-ref cus-syms 1) 'kv_l1_misses_total)
      (cf-assert-eq!   "cus-s2"   (vector-ref cus-syms 2) 'kv_l1_inserts_total)
      (cf-assert-eq!   "cus-s5"   (vector-ref cus-syms 5) 'kv_l1_live_entries)
      (cf-assert-eq!   "cus-s6"   (vector-ref cus-syms 6) 'kv_l1_retired_entries)
      (cf-assert-true! "pfx-rej1" (cf-rejects-error? (lambda () (cache-metric-symbols-for-prefix ""))))
      (cf-assert-true! "pfx-rej2" (cf-rejects-error? (lambda () (cache-metric-symbols-for-prefix "bad pfx")))))

    ;; 3. Cache domain configuration validator
    (cf-assert-true!  "cfg-ok1"     (cache-domain-config-valid? 64 0 LruEvictionPolicy.))
    (cf-assert-true!  "cfg-ok2"     (cache-domain-config-valid? 16 500 TtlFirstLruEvictionPolicy.))
    (cf-assert-false! "cfg-zero-c"  (cache-domain-config-valid? 0 0 LruEvictionPolicy.))
    (cf-assert-false! "cfg-neg-c"   (cache-domain-config-valid? -4 0 LruEvictionPolicy.))
    (cf-assert-false! "cfg-neg-ttl" (cache-domain-config-valid? 16 -1 LruEvictionPolicy.))
    (cf-assert-false! "cfg-bad-pol" (cache-domain-config-valid? 16 0 #f))
    (cf-assert-false! "cfg-nil-pol" (cache-domain-config-valid? 16 0 '()))
    (cf-assert-false! "cfg-no-slot" (cache-domain-config-valid? 16 0 (.o foo: 1)))

    ;; 4. Live collector telemetry-collect (zero runtime string-append) & macro domain
    (cf-assert-eq! "base-empty" (telemetry-collect CacheTelemetryCollector.) '())
    (let* ((st   ((.@ ConformanceTestCacheDomain. make-store)))
           (col  (make-cache-telemetry-collector st "kv_l1")))
      (cache-store-insert! st 'k1 "scope" 42 10 0 1)
      (cache-store-lookup! st 'k1 20)
      (cache-store-lookup! st 'missing 20)
      (let ((entries (telemetry-collect col)))
        (cf-assert-eq! "entries-len" (length entries) 7)
        (cf-assert-eq! "e0-name"     (metric-entry-name (list-ref entries 0)) 'kv_l1_hits_total)
        (cf-assert-eq! "e0-val"      (metric-entry-last-val (list-ref entries 0)) 1)
        (cf-assert-eq! "e1-name"     (metric-entry-name (list-ref entries 1)) 'kv_l1_misses_total)
        (cf-assert-eq! "e1-val"      (metric-entry-last-val (list-ref entries 1)) 1)
        (cf-assert-eq! "e2-name"     (metric-entry-name (list-ref entries 2)) 'kv_l1_inserts_total)
        (cf-assert-eq! "e2-val"      (metric-entry-last-val (list-ref entries 2)) 1)
        (cf-assert-eq! "e5-name"     (metric-entry-name (list-ref entries 5)) 'kv_l1_live_entries)
        (cf-assert-eq! "e5-val"      (metric-entry-last-val (list-ref entries 5)) 1))
      (cf-assert-true! "col-bad-pfx"
        (cf-rejects-error? (lambda () (make-cache-telemetry-collector st "bad prefix"))))))

  state-check!:
  (lambda (st _idx)
    (let* ((cap (cf-jint (cf-jref st "capacity")))
           (ttl (cf-jint (cf-jref st "ttlMs")))
           (pk  (cf-jint (cf-jref st "prefixKind")))
           (mc  (cf-jint (cf-jref st "metricCount")))
           (ds  (cf-jbool (cf-jref st "domainsSealed")))
           (uo  (cf-jbool (cf-jref st "unsafeObserved")))
           (pfx (%prefix-for-kind pk))
           (sym (cache-metric-symbols-for-prefix pfx)))
      (cf-assert-false! "st-no-unsafe" uo)
      (cf-assert-true!  "st-sealed"    (and ds (cache-domains-sealed?)))
      (cf-assert-true!  "st-cfg-ok"    (cache-domain-config-valid? cap ttl LruEvictionPolicy.))
      (cf-assert-eq!    "st-mc"        (vector-length sym) mc)))

  concurrency-step!:
  (lambda (wid it)
    (let* ((pk  (fx+ 1 (fxmodulo (fx+ wid it) 3)))
           (pfx (%prefix-for-kind pk))
           (sym (cache-metric-symbols-for-prefix pfx))
           (st  ((.@ BoundedCacheStoreBase. make-store) 16))
           (col (make-cache-telemetry-collector st pfx)))
      (cache-store-insert! st wid "scope" it 10 0 1)
      (cache-store-lookup! st wid 20)
      (cf-assert-true! "w-sealed"  (cache-domains-sealed?))
      (cf-assert-eq!   "w-sym-len" (vector-length sym) 7)
      (cf-assert-eq!   "w-col-len" (length (telemetry-collect col)) 7)))

  attack-check!:
  (lambda (final-st _doc)
    (let* ((cap (cf-jint (cf-jref final-st "capacity")))
           (ttl (cf-jint (cf-jref final-st "ttlMs")))
           (pk  (cf-jint (cf-jref final-st "prefixKind")))
           (pfx (%prefix-for-kind pk)))
      (cf-assert-false! "atk-cfg-rej" (cache-domain-config-valid? cap ttl LruEvictionPolicy.))
      (cf-assert-false! "atk-pfx-rej" (cache-metric-prefix-valid? pfx))
      (cf-assert-true!  "atk-sym-rej" (cf-rejects-error? (lambda () (cache-metric-symbols-for-prefix pfx)))))))

(def (main . args)
  (conformance-funflow-main! StdCacheDomainsSafetySpec. args))
