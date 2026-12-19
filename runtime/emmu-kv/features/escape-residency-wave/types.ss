;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +escape-residency-wave)`.
;;; Every exported slot and enum is explicitly typed and verified (zero untyped wildcards).

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave
                 EscapeResidencyPolicy?
                 CausalFirewallState?))

(export EscapeResidencyPolicyType
        CausalFirewallStateType
        FirewallActionType
        ResidencyActionType
        TdpQosTierType
        EscapeResidencyExportsType
        EmmuEscapeResidencyFeatureContract)

(define-type (EscapeResidencyPolicyType @ Type.)
  identity: 'emmu/escape-residency-policy
  .element?: EscapeResidencyPolicy?)

(define-type (CausalFirewallStateType @ Type.)
  identity: 'emmu/causal-firewall-state
  .element?: CausalFirewallState?)

(define-type (FirewallActionType @ Type.)
  identity: 'emmu/causal-firewall-action
  .element?: (lambda (x) (and (memq x '(keep trip reset)) #t)))

(define-type (ResidencyActionType @ Type.)
  identity: 'emmu/residency-action
  .element?: (lambda (x) (and (memq x '(steady-full migrate-cold steady-tiered restore-full suspend-host)) #t)))

(define-type (TdpQosTierType @ Type.)
  identity: 'emmu/tdp-qos-tier
  .element?: (lambda (x) (and (memq x '(efficiency-bg utility-paced interactive-p)) #t)))

(define-type EscapeResidencyExportsType
  (.cc (Record
         feature: [(Exactly 'escape-residency-wave)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/escape-residency-wave/interface)]
         escape-residency-wave-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-escape-residency-wave?: [(.cc Function. inputs: [] outputs: [Bool])]
         erw-valid-tenant-domain?: [(.cc Function. inputs: [Integer] outputs: [Bool])]
         make-escape-residency-policy: [(.cc Function. inputs: [] outputs: [EscapeResidencyPolicyType])]
         make-causal-firewall-state: [(.cc Function. inputs: [Integer] outputs: [CausalFirewallStateType])]
         step-causal-firewall!: [(.cc Function. inputs: [CausalFirewallStateType FirewallActionType Bool Bool] outputs: [List])]
         plan-residency-action: [(.cc Function. inputs: [Bool Bool Integer Integer Integer Integer Bool Bool Integer Integer Integer Integer] outputs: [ResidencyActionType])]
         plan-escape-compaction: [(.cc Function. inputs: [Integer Integer Integer Integer Bool Bool Bool Bool Integer Bool Bool] outputs: [List])]
         select-tdp-qos-tier: [(.cc Function. inputs: [Integer Integer Bool] outputs: [TdpQosTierType])]
         compute-effective-task-tok-s: [(.cc Function. inputs: [Integer Integer Integer] outputs: [Integer])]
         plan-escape-residency-wave: [(.cc Function. inputs: [EscapeResidencyPolicyType Integer Integer Integer Integer Bool Integer Integer Integer Bool Bool Bool Integer Integer Integer Integer] outputs: [List])]
         execute-escape-residency-ring!: [(.cc Function. inputs: [Integer] outputs: [List])]
         execute-escape-residency-full-wave!: [(.cc Function. inputs: [Integer Integer] outputs: [List])])))

(define-type (EmmuEscapeResidencyFeatureContract @ Type.)
  identity: 'emmu/escape-residency-wave-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'escape-residency-wave)
                    (let ((f (.ref scope 'escape-residency-wave)))
                      (and (object? f)
                           (.slot? f 'feature)
                           (eq? (.ref f 'feature) 'escape-residency-wave)
                           (.slot? f 'library)
                           (eq? (.ref f 'library) 'tao3k/kontinuum/runtime/emmu-kv/features/escape-residency-wave/interface)
                           (.slot? f 'escape-residency-wave-caps)
                           (procedure? (.ref f 'escape-residency-wave-caps))
                           (.slot? f 'emmu-has-escape-residency-wave?)
                           (procedure? (.ref f 'emmu-has-escape-residency-wave?))
                           (.slot? f 'erw-valid-tenant-domain?)
                           (procedure? (.ref f 'erw-valid-tenant-domain?))
                           (.slot? f 'make-escape-residency-policy)
                           (procedure? (.ref f 'make-escape-residency-policy))
                           (.slot? f 'make-causal-firewall-state)
                           (procedure? (.ref f 'make-causal-firewall-state))
                           (.slot? f 'step-causal-firewall!)
                           (procedure? (.ref f 'step-causal-firewall!))
                           (.slot? f 'plan-residency-action)
                           (procedure? (.ref f 'plan-residency-action))
                           (.slot? f 'plan-escape-compaction)
                           (procedure? (.ref f 'plan-escape-compaction))
                           (.slot? f 'select-tdp-qos-tier)
                           (procedure? (.ref f 'select-tdp-qos-tier))
                           (.slot? f 'compute-effective-task-tok-s)
                           (procedure? (.ref f 'compute-effective-task-tok-s))
                           (.slot? f 'plan-escape-residency-wave)
                           (procedure? (.ref f 'plan-escape-residency-wave))
                           (.slot? f 'execute-escape-residency-ring!)
                           (procedure? (.ref f 'execute-escape-residency-ring!))
                           (.slot? f 'execute-escape-residency-full-wave!)
                           (procedure? (.ref f 'execute-escape-residency-full-wave!)))))))
