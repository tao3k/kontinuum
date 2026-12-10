;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Explicit POO Feature Contract for `(emmu +ctx-governed-wave)`.
;;; Strictly NO `Any` — every exported slot is explicitly typed and verified.

(import (only-in :clan/poo/object .cc .ref .slot? object?)
        (only-in :clan/poo/type define-type Type. Function. Record Bool List Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/ctx-governed-wave CtxGovernedWavePolicy?))

(export CtxGovernedWavePolicyType
        CtxGovernedWaveExportsType
        EmmuCtxGovernedWaveFeatureContract)

(define-type (CtxGovernedWavePolicyType @ Type.)
  identity: 'emmu/ctx-governed-wave-policy
  .element?: CtxGovernedWavePolicy?)

(define-type CtxGovernedWaveExportsType
  (.cc (Record
         feature: [(Exactly 'ctx-governed-wave)]
         library: [(Exactly 'tao3k/kontinuum/runtime/emmu-kv/features/ctx-governed-wave/interface)]
         ctx-governed-wave-caps: [(.cc Function. inputs: [] outputs: [Integer])]
         emmu-has-ctx-governed-wave?: [(.cc Function. inputs: [] outputs: [Bool])]
         probe-live-uma-headroom: [(.cc Function. inputs: [] outputs: [List])]
         valid-tenant-domain?: [(.cc Function. inputs: [Integer] outputs: [Bool])]
         compose-effective-k-min: [(.cc Function. inputs: [Integer Integer Integer Bool] outputs: [Integer])]
         make-ctx-governed-wave-policy: [(.cc Function. inputs: [] outputs: [CtxGovernedWavePolicyType])]
         plan-ctx-governed-wave: [(.cc Function. inputs: [CtxGovernedWavePolicyType Integer Integer Integer Integer Integer Integer Integer] outputs: [List])]
         select-governed-ema-dispatch: [(.cc Function. inputs: [Bool Integer Integer Integer Bool] outputs: [List])]
         execute-ctx-governed-ring!: [(.cc Function. inputs: [Integer] outputs: [List])]
         execute-ctx-governed-full-wave!: [(.cc Function. inputs: [Integer Integer] outputs: [List])])))

(define-type (EmmuCtxGovernedWaveFeatureContract @ Type.)
  identity: 'emmu/ctx-governed-wave-feature
  .element?: (lambda (scope)
               (and (object? scope)
                    (.slot? scope 'ctx-governed-wave)
                    (let ((f (.ref scope 'ctx-governed-wave)))
                      (and (object? f)
                           (.slot? f 'feature)
                           (eq? (.ref f 'feature) 'ctx-governed-wave)
                           (.slot? f 'library)
                           (eq? (.ref f 'library) 'tao3k/kontinuum/runtime/emmu-kv/features/ctx-governed-wave/interface)
                           (.slot? f 'ctx-governed-wave-caps)
                           (procedure? (.ref f 'ctx-governed-wave-caps))
                           (.slot? f 'emmu-has-ctx-governed-wave?)
                           (procedure? (.ref f 'emmu-has-ctx-governed-wave?))
                           (.slot? f 'probe-live-uma-headroom)
                           (procedure? (.ref f 'probe-live-uma-headroom))
                           (.slot? f 'valid-tenant-domain?)
                           (procedure? (.ref f 'valid-tenant-domain?))
                           (.slot? f 'compose-effective-k-min)
                           (procedure? (.ref f 'compose-effective-k-min))
                           (.slot? f 'make-ctx-governed-wave-policy)
                           (procedure? (.ref f 'make-ctx-governed-wave-policy))
                           (.slot? f 'plan-ctx-governed-wave)
                           (procedure? (.ref f 'plan-ctx-governed-wave))
                           (.slot? f 'select-governed-ema-dispatch)
                           (procedure? (.ref f 'select-governed-ema-dispatch))
                           (.slot? f 'execute-ctx-governed-ring!)
                           (procedure? (.ref f 'execute-ctx-governed-ring!))
                           (.slot? f 'execute-ctx-governed-full-wave!)
                           (procedure? (.ref f 'execute-ctx-governed-full-wave!)))))))
