;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` POO Domain Prototypes, `Std.Telemetry`
;;; Collector & Hygienic `define-cache-domain` Compiler (`std/cache/domains.ss`).
;;;
;;; Strictly ZERO C/FFI imports.

(import (only-in :clan/poo/object .def .o .@ .slot? force-object)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/telemetry/objects
        "policies.ss"
        "store.ss")

(export
  BoundedCacheStoreBase.
  CacheTelemetryCollector.
  cache-metric-prefix-valid?
  cache-metric-symbols-for-prefix
  cache-domain-config-valid?
  cache-domains-sealed?
  make-cache-telemetry-collector
  define-cache-domain)

(declare (block) (standard-bindings) (extended-bindings))

(def +cache-metric-suffixes+
  #("hits_total"
    "misses_total"
    "inserts_total"
    "evictions_total"
    "invalidations_total"
    "live_entries"
    "retired_entries"))

;; Load-time pre-interned symbol vector for default `"cache"` prefix (zero runtime alloc).
(def +default-cache-metric-syms+
  #(cache_hits_total
    cache_misses_total
    cache_inserts_total
    cache_evictions_total
    cache_invalidations_total
    cache_live_entries
    cache_retired_entries))

;; Zero-alloc single-pass metric prefix validator (ASCII alnum, `_`, `-`, `.`).
(def (cache-metric-prefix-valid? prefix) => :boolean
  (if (not (string? prefix))
    #f
    (let ((n (string-length prefix)))
      (if (fx= n 0)
        #f
        (:- (let lp ((i 0))
              (if (fx>= i n)
                #t
                (let ((c (char->integer (string-ref prefix i))))
                  (if (or (and (fx>= c 48) (fx<= c 57))
                          (and (fx>= c 65) (fx<= c 90))
                          (and (fx>= c 97) (fx<= c 122))
                          (fx= c 95) (fx= c 45) (fx= c 46))
                    (lp (fx+ i 1))
                    #f))))
            :boolean)))))

;; Build or fetch pre-interned 7-symbol metric vector once at collector construction.
(def (cache-metric-symbols-for-prefix (prefix : :string)) => :vector
  (unless (cache-metric-prefix-valid? prefix)
    (error "cache-metric-symbols-for-prefix: invalid metric prefix" prefix))
  (if (string=? prefix "cache")
    +default-cache-metric-syms+
    (let ((out (make-vector 7)))
      (let lp ((i 0))
        (when (fx< i 7)
          (vector-set! out i
            (string->symbol (string-append prefix "_" (vector-ref +cache-metric-suffixes+ i))))
          (lp (fx+ i 1))))
      out)))

(def (cache-domain-config-valid? cap ttl-ms policy) => :boolean
  (and (fixnum? cap) (fx> cap 0)
       (fixnum? ttl-ms) (fx>= ttl-ms 0)
       (not (boolean? policy))
       (not (null? policy))
       (if (.slot? policy 'policy-kind) #t #f)))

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
  metric-prefix: "cache"
  metric-symbols: +default-cache-metric-syms+)

;; Eagerly materialize concrete cache domain prototypes at load time for multicore safety.
(force-object BoundedCacheStoreBase.)
(force-object CacheTelemetryCollector.)

(def (cache-domains-sealed?) => :boolean
  (and (eq? (.@ BoundedCacheStoreBase. feature-name) 'bounded-causal-epoch-cache-domain)
       (eq? (.@ BoundedCacheStoreBase. default-policy) LruEvictionPolicy.)
       (fx= (.@ BoundedCacheStoreBase. default-capacity) 64)
       (fx= (.@ BoundedCacheStoreBase. default-ttl-ms) 0)
       (eq? (.@ CacheTelemetryCollector. feature-name) 'bounded-causal-epoch-cache-domain)
       (eq? (.@ CacheTelemetryCollector. metric-symbols) +default-cache-metric-syms+)
       (fx= (vector-length +default-cache-metric-syms+) 7)))

(defmethod/tracked (telemetry-collect (c (prototype CacheTelemetryCollector.)))
  (qualifier policy-append)
  (let ((st (.@ c cache-store)))
    (if (not (bounded-cache-store? st))
      '()
      (let ((syms (.@ c metric-symbols))
            (live (cache-store-live-count st))
            (ret  (cache-store-retired-count st)))
        (let-values (((h m ins ev inv) (cache-store-read-stats st)))
          (list (make-metric-entry (vector-ref syms 0) h h h h)
                (make-metric-entry (vector-ref syms 1) m m m m)
                (make-metric-entry (vector-ref syms 2) ins ins ins ins)
                (make-metric-entry (vector-ref syms 3) ev ev ev ev)
                (make-metric-entry (vector-ref syms 4) inv inv inv inv)
                (make-metric-entry (vector-ref syms 5) live live live live)
                (make-metric-entry (vector-ref syms 6) ret ret ret ret)))))))

(def (make-cache-telemetry-collector (store : bounded-cache-store)
                                     (prefix : :string := "cache"))
  (let* ((syms (cache-metric-symbols-for-prefix prefix))
         (col  (.o (:: @ CacheTelemetryCollector.)
                 cache-store: store
                 metric-prefix: prefix
                 metric-symbols: syms)))
    (force-object col)
    col))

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
