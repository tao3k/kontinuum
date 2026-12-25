;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +scheme-pure-boundary)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly Symbol)
        (only-in :clan/poo/number Integer))

(export ExecutionPlaneKindType
        BoundaryAuditVerdictType
        ContinuationTransparencyType
        SchemePureBoundaryExportsType
        EmmuSchemePureBoundaryFeatureContract)

(define-type (ExecutionPlaneKindType @ Type.)
  identity: 'emmu/execution-plane-kind
  .element?: (lambda (x)
               (and (memq x '(pure-scheme
                              minimal-c-syscall
                              hardware-actuator)) #t)))

(define-type (BoundaryAuditVerdictType @ Type.)
  identity: 'emmu/boundary-audit-verdict
  .element?: (lambda (x)
               (and (memq x '(pure-verified
                              ffi-leak-rejected
                              c-control-rejected
                              opaque-frame-rejected)) #t)))

(define-type (ContinuationTransparencyType @ Type.)
  identity: 'emmu/continuation-transparency
  .element?: (lambda (x)
               (and (memq x '(transparent-scheme-frame
                              opaque-hardware-leaf)) #t)))

(def SchemePureBoundaryExportsType
  (Record
    feature: [(Exactly 'scheme-pure-boundary)]
    library: [(Exactly 'tao3k/kontinuum/runtime/residency/features/scheme-pure-boundary/interface)]
    scheme-pure-boundary-caps: [(.cc Function. inputs: [] outputs: [Integer])]
    scheme-pure-boundary-available?: [(.cc Function. inputs: [] outputs: [Bool])]
    scheme-pure-domain-transparent?: [(.cc Function. inputs: [Symbol] outputs: [Bool])]
    scheme-pure-boundary-telemetry: [(.cc Function. inputs: [] outputs: [List])]))

(define-type (EmmuSchemePureBoundaryFeatureContract @ Type.)
  identity: 'emmu/scheme-pure-boundary-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'scheme-pure-boundary)
         (let ((exports (.ref x 'scheme-pure-boundary)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature
                         library
                         scheme-pure-boundary-caps
                         scheme-pure-boundary-available?
                         scheme-pure-domain-transparent?
                         scheme-pure-boundary-telemetry))
                (eq? (.ref exports 'feature) 'scheme-pure-boundary)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/residency/features/scheme-pure-boundary/interface)
                (procedure? (.ref exports 'scheme-pure-boundary-caps))
                (procedure? (.ref exports 'scheme-pure-boundary-available?))
                (procedure? (.ref exports 'scheme-pure-domain-transparent?))
                (procedure? (.ref exports 'scheme-pure-boundary-telemetry)))))))
