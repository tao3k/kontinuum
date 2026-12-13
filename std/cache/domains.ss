;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Top-Level Yuanxu `Std.Cache` POO Domain Prototypes, `Std.Telemetry`
;;; Collector & Hygienic `define-cache-domain` Compiler (`std/cache/domains.ss`).
;;;
;;; Strictly ZERO C/FFI imports.

(import (only-in :clan/poo/object .def .o .@)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/protocols/types
        :tao3k/kontinuum/std/protocols/syntax
        :tao3k/kontinuum/std/telemetry/objects
        "policies.ss"
        "store.ss")

(export
  BoundedCacheStoreBase.
  CacheTelemetryCollector.
  make-cache-telemetry-collector
  define-cache-domain)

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

(defmethod/tracked (telemetry-collect (c (prototype CacheTelemetryCollector.)))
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
                (mk "live_entries" (cache-store-live-count st))
                (mk "retired_entries" (cache-store-retired-count st))))))))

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
