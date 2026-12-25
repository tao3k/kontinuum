;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +audit-chain-policy-reload)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly String)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/audit-chain-policy-reload
                 AuditChainPolicyController?))

(export AuditChainPolicyControllerType
        AuditChainVerifyStatusType
        PolicyReloadStatusType
        AuditEventKindType
        AuditChainPolicyReloadExportsType
        EmmuAuditChainPolicyReloadFeatureContract)

(define-type (AuditChainPolicyControllerType @ Type.)
  identity: 'emmu/audit-chain-policy-controller
  .element?: AuditChainPolicyController?)

(define-type (AuditChainVerifyStatusType @ Type.)
  identity: 'emmu/audit-chain-verify-status
  .element?: (lambda (x)
               (and (memq x '(ok seq-gap prev-mismatch hash-tamper invalid)) #t)))

(define-type (PolicyReloadStatusType @ Type.)
  identity: 'emmu/policy-reload-status
  .element?: (lambda (x)
               (and (memq x '(applied stale-epoch invalid-limits)) #t)))

(define-type (AuditEventKindType @ Type.)
  identity: 'emmu/audit-event-kind
  .element?: (lambda (x)
               (and (memq x '(quota-admit
                              quota-reject
                              policy-reload
                              sighup-reload
                              drain-seal
                              operator-note)) #t)))

(define-type AuditChainPolicyReloadExportsType
  (.cc (Record
         feature: [(Exactly 'audit-chain-policy-reload)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/audit-chain-policy-reload/interface)]
         audit-chain-policy-reload-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-audit-chain-policy-reload?: [(.cc Function. inputs: [] outputs: [Bool])]
         make-audit-chain-policy-controller: [(.cc Function. inputs: [String] outputs: [AuditChainPolicyControllerType])]
         install-emmu-sighup-handler!: [(.cc Function. inputs: [] outputs: [Bool])]
         restore-emmu-sighup-handler!: [(.cc Function. inputs: [] outputs: [Bool])]
         poll-emmu-sighup-count: [(.cc Function. inputs: [] outputs: [Integer])]
         reset-emmu-sighup-count!: [(.cc Function. inputs: [] outputs: [Bool])]
         raise-emmu-sighup-self!: [(.cc Function. inputs: [] outputs: [Bool])]
         stage-pending-sighup-policy!: [(.cc Function. inputs: [AuditChainPolicyControllerType Integer Integer Integer Integer] outputs: [Bool])]
         append-emmu-audit-entry!: [(.cc Function. inputs: [AuditChainPolicyControllerType Integer AuditEventKindType Integer String] outputs: [List])]
         verify-emmu-audit-chain: [(.cc Function. inputs: [AuditChainPolicyControllerType] outputs: [List])]
         apply-emmu-policy-reload!: [(.cc Function. inputs: [AuditChainPolicyControllerType Integer Integer Integer Integer Integer Integer] outputs: [List])]
         poll-and-apply-sighup-policy-reload!: [(.cc Function. inputs: [AuditChainPolicyControllerType Integer] outputs: [List])]
         audit-chain-policy-telemetry: [(.cc Function. inputs: [AuditChainPolicyControllerType] outputs: [List])])))

(define-type (EmmuAuditChainPolicyReloadFeatureContract @ Type.)
  identity: 'emmu/audit-chain-policy-reload-feature-contract
  .element?:
  (lambda (x)
    (and (object? x)
         (.slot? x 'audit-chain-policy-reload)
         (let ((exports (.ref x 'audit-chain-policy-reload)))
           (and (object? exports)
                (every (lambda (s) (.slot? exports s))
                       '(feature library
                         audit-chain-policy-reload-caps
                         emmu-has-audit-chain-policy-reload?
                         make-audit-chain-policy-controller
                         install-emmu-sighup-handler!
                         restore-emmu-sighup-handler!
                         poll-emmu-sighup-count
                         reset-emmu-sighup-count!
                         raise-emmu-sighup-self!
                         stage-pending-sighup-policy!
                         append-emmu-audit-entry!
                         verify-emmu-audit-chain
                         apply-emmu-policy-reload!
                         poll-and-apply-sighup-policy-reload!
                         audit-chain-policy-telemetry))
                (eq? (.ref exports 'feature) 'audit-chain-policy-reload)
                (eq? (.ref exports 'library)
                     'tao3k/kontinuum/runtime/emmu-kv/features/audit-chain-policy-reload/interface)
                (procedure? (.ref exports 'audit-chain-policy-reload-caps))
                (procedure? (.ref exports 'emmu-has-audit-chain-policy-reload?))
                (procedure? (.ref exports 'make-audit-chain-policy-controller))
                (procedure? (.ref exports 'install-emmu-sighup-handler!))
                (procedure? (.ref exports 'restore-emmu-sighup-handler!))
                (procedure? (.ref exports 'poll-emmu-sighup-count))
                (procedure? (.ref exports 'reset-emmu-sighup-count!))
                (procedure? (.ref exports 'raise-emmu-sighup-self!))
                (procedure? (.ref exports 'stage-pending-sighup-policy!))
                (procedure? (.ref exports 'append-emmu-audit-entry!))
                (procedure? (.ref exports 'verify-emmu-audit-chain))
                (procedure? (.ref exports 'apply-emmu-policy-reload!))
                (procedure? (.ref exports 'poll-and-apply-sighup-policy-reload!))
                (procedure? (.ref exports 'audit-chain-policy-telemetry)))))))
