;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Native Yuanxu `json-proto` Contract (`:tao3k/yuanxu/modules/json-schema/json-proto`
;;; + standard `:clan/poo/type` `Record`) for Declarative GPU/NPU
;;; `OperatorVerificationSpec.` Definitions under `kernel/tile-crucible/specs/*.json`.
;;;
;;; Pure Gerbil Scheme: ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .@ .ref .slot? object? force-object)
        (only-in :clan/poo/type define-type Type. Record Symbol List)
        (only-in :clan/poo/number Integer Real)
        (only-in :tao3k/yuanxu/modules/json-schema/json-proto
                 json-proto json-proto-at json-proto-datum json-proto-text)
        :tao3k/kontinuum/std/testing/operator-bench)

(export
  json-proto
  json-proto-at
  json-proto-datum
  json-proto-text
  OperatorSpecProtoContract
  operator-spec-proto-bits-per-elem
  operator-spec-proto-sealed?)

(def (%decode-axis-val v)
  (cond ((string? v) (string->symbol v))
        ((or (integer? v) (and (real? v) (finite? v)) (boolean? v) (symbol? v)) v)
        (else (error "operator-spec-proto: invalid axis value" v))))

(define-type (OperatorAxisJsonType @ Type.)
  identity: 'kontinuum.tile-crucible.operator-axis-json
  .element?: OperatorFactorAxis?
  .<-json:
  (lambda (raw)
    (if (OperatorFactorAxis? raw) raw
      (make-operator-factor-axis
        (string->symbol (hash-ref raw "name"))
        (map %decode-axis-val (hash-ref raw "domain"))
        (%decode-axis-val (hash-ref raw "default"))
        (string->symbol (hash-ref raw "kind"))
        (hash-ref raw "description" "")))))

(define-type (ConfigAlistJsonType @ Type.)
  identity: 'kontinuum.tile-crucible.config-alist-json
  .element?: list?
  .<-json:
  (lambda (raw)
    (if (list? raw) raw
      (map (lambda (k) (cons (string->symbol k) (%decode-axis-val (hash-ref raw k))))
           (list-sort string<? (hash-keys raw))))))

(define-type (CodingBitsMapJsonType @ Type.)
  identity: 'kontinuum.tile-crucible.coding-bits-map-json
  .element?: list?
  .<-json:
  (lambda (raw)
    (if (list? raw) raw
      (map (lambda (k) (cons (string->symbol k) (exact->inexact (hash-ref raw k))))
           (list-sort string<? (hash-keys raw))))))

(def OperatorSpecProtoContract
  (Record
    operator-name:             (list Symbol default: 'unspecified-operator)
    backend:                   (list Symbol default: 'apple-metal)
    max-abs-err-budget:        (list Real default: 1.0e-4)
    max-tail-jitter-ratio:     (list Real default: 1.50)
    target-tail-jitter-ratio:  (list Real default: 1.15)
    min-non-regression-ratio:  (list Real default: 0.96)
    min-improvement-ratio:     (list Real default: 1.03)
    peak-bandwidth-gb-s:       (list Real default: 150.0)
    peak-cache-bandwidth-gb-s: (list Real default: 450.0)
    cache-capacity-bytes:      (list Integer default: 4194304)
    peak-tflops:               (list Real default: 10.0)
    workload-flops:            (list Integer default: 0)
    logical-unfused-bytes:     (list Integer default: 0)
    entropy-floor-bytes:       (list Integer default: 0)
    logical-bits-per-elem:     (list Real default: 32.0)
    coding-axis-name:          (list Symbol default: 'coding-mode)
    coding-bits-map:           (list CodingBitsMapJsonType default: '())
    baseline-config:           (list ConfigAlistJsonType default: '())
    factor-axes:               (list (List OperatorAxisJsonType) default: '())
    ub-cap-bytes:              (list Integer default: 180224)
    sku:                       (list Symbol default: 'ascend-910c)))

(def (operator-spec-proto-bits-per-elem spec (cfg : :list)) => :flonum
  (let* ((ax-nm (if (.slot? spec 'coding-axis-name) (.ref spec 'coding-axis-name) 'coding-mode))
         (bmap  (if (.slot? spec 'coding-bits-map) (.ref spec 'coding-bits-map) '()))
         (dflt  (exact->inexact (.@ spec logical-bits-per-elem)))
         (val   (operator-config-ref cfg ax-nm #f))
         (hit   (and val (assq val bmap))))
    (if hit (exact->inexact (cdr hit)) dflt)))

(for-each force-object (list OperatorAxisJsonType ConfigAlistJsonType CodingBitsMapJsonType OperatorSpecProtoContract))

(def (operator-spec-proto-sealed?) => :boolean
  (if (object? OperatorSpecProtoContract) #t #f))
