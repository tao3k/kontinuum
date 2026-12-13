;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Contracts & Sealed Scope Types for `Profiles.platforms`
;;; (`profiles/platforms/types.ss`, ZERO `Any`, ZERO runtime logic).
;;;
;;; Owns strictly algebraic `:clan/poo/type` & `json-proto` contracts:
;;;   - `MachineProfileSpecContract` (L1 `./specs/*-machine.json` schema)
;;;   - `PlatformModelsContract`     (enforces `ModelGraphContract` on every model)
;;;   - `PlatformOpsContract`        (enforces `TileOpContract` on every operator)
;;;   - `MachineProfileContract`     (unites Hardware x Models x Operators)
;;;   - `PlatformKernelProfilesScopeType` (sealed Yuanxu scope contract)

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Record Symbol Or Exactly element?)
        (only-in :clan/poo/number Real)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/models/mtl-graph/contract
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/profiles/platforms/platform-profile
        "../inference/types.ss")

(export
  AdaptationTierSymbol
  MachineProfileSpecContract
  ModelCatalogEntryType
  ModelCatalogListType
  TileOpListType
  PlatformModelsContract
  PlatformOpsContract
  MachineProfileContract
  PlatformKernelProfilesScopeType)

(define-type AdaptationTierSymbol
  (Or (Exactly 'profile-verified)
      (Exactly 'dynamic-ai-adapted)
      (Exactly 'universal-fallback)))

(def MachineProfileSpecContract
  (ProtoRecord
    (list
      (list 'platform-id             ProtoSymbol 'universal)
      (list 'adaptation-tier         (ProtoSymbolEnum '(profile-verified dynamic-ai-adapted universal-fallback)) 'universal-fallback)
      (list 'models-ext-id           ProtoSymbol 'universal-models)
      (list 'ops-ext-id              ProtoSymbol 'universal-ops)
      (list 'gemma-default-softcap   ProtoReal   0.0)
      (list 'coalesced-narrow-factor ProtoReal   1.0)
      (list 'zero-shift-factor       ProtoReal   0.78)
      (list 'fp32-epilogue-factor    ProtoReal   1.03))))

(define-type (ModelCatalogEntryType @ Type.)
  .element?:
    (lambda (e)
      (and (pair? e)
           (symbol? (car e))
           (element? ModelGraphContract (cdr e)))))

(define-type (ModelCatalogListType @ Type.)
  .element?:
    (lambda (xs)
      (and (pair? xs)
           (list? xs)
           (let lp ((r xs))
             (cond
               ((null? r) #t)
               ((element? ModelCatalogEntryType (car r)) (lp (cdr r)))
               (else #f))))))

(define-type (TileOpListType @ Type.)
  .element?:
    (lambda (xs)
      (and (pair? xs)
           (list? xs)
           (let lp ((r xs))
             (cond
               ((null? r) #t)
               ((element? TileOpContract (car r)) (lp (cdr r)))
               (else #f))))))

(define-type PlatformModelsContract
  (.cc (Record extension-id: [Symbol]
               catalog:      [ModelCatalogListType])
       identity: 'kontinuum.platform.models-extension))

(define-type PlatformOpsContract
  (.cc (Record extension-id:            [Symbol]
               ops:                     [TileOpListType]
               coalesced-narrow-factor: [Real]
               zero-shift-factor:       [Real]
               fp32-epilogue-factor:    [Real])
       identity: 'kontinuum.platform.ops-extension))

(define-type MachineProfileContract
  (.cc (Record platform-id:     [Symbol]
               adaptation-tier: [AdaptationTierSymbol]
               hardware:        [AcceleratorProfileContract]
               models:          [PlatformModelsContract]
               ops:             [PlatformOpsContract])
       identity: 'kontinuum.platform.machine-profile))

(define-type PlatformKernelProfilesScopeType
  (.cc (Record MacOSAppleSiliconHardwareProfile.: [HardwareProfileConfigType]
               MacOSAppleSiliconM4MaxHardwareProfile.: [HardwareProfileConfigType]
               CudaSm89HardwareProfile.: [HardwareProfileConfigType]
               CudaSm90HardwareProfile.: [HardwareProfileConfigType]
               MacOSAppleSiliconKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconGqaKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconHybridSsmKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1RawKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconQ2tKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconSsmGqaKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1AmxKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1RooflineKernelProfile.: [KernelProfileConfigType]
               MacOSAppleSiliconPtq1FastKernelProfile.: [KernelProfileConfigType]
               CudaSm89KernelProfile.: [KernelProfileConfigType]
               CudaSm90KernelProfile.: [KernelProfileConfigType]
               UniversalMachine.: [MachineProfileContract]
               AppleSiliconProMachine.: [MachineProfileContract]
               CudaTensorMachine.: [MachineProfileContract])
       identity: 'profiles-platforms/scope
       sealed: #t))
