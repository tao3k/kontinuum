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

(import (only-in :clan/poo/object .cc .@ .slot? object? force-object)
        (only-in :clan/poo/type define-type Type. Record Symbol Or Exactly element?)
        (only-in :clan/poo/number Real)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/model-graph-contract
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        :tao3k/kontinuum/profiles/platforms/platform-profile
        :tao3k/kontinuum/profiles/inference/types)

(export
  platform-adaptation-tier-valid?
  platform-positive-finite-factor?
  platform-nonneg-finite-real?
  model-catalog-keys-unique?
  machine-profile-spec-valid?
  validate-machine-profile-spec!
  AdaptationTierSymbol
  PositiveFiniteFactorType
  MachineProfileSpecContract
  ModelCatalogEntryType
  ModelCatalogListType
  TileOpListType
  PlatformModelsContract
  PlatformOpsContract
  MachineProfileContract
  PlatformKernelProfilesScopeType)

(def (platform-adaptation-tier-valid? x) => :boolean
  (if (or (eq? x 'profile-verified)
          (eq? x 'dynamic-ai-adapted)
          (eq? x 'universal-fallback))
    #t
    #f))

(def (platform-positive-finite-factor? x) => :boolean
  (if (and (real? x) (finite? x) (> x 0.0)) #t #f))

(def (platform-nonneg-finite-real? x) => :boolean
  (if (and (real? x) (finite? x) (>= x 0.0)) #t #f))

;; O(N) uniqueness check via `eq?` hash table with zero-allocation singleton fast path.
(def (model-catalog-keys-unique? xs) => :boolean
  (if (and (pair? xs) (list? xs))
    (if (null? (cdr xs))
      (if (and (pair? (car xs)) (symbol? (caar xs))) #t #f)
      (let ((ht (make-hash-table-eq)))
        (if (let lp ((r xs))
              (cond
                ((null? r) #t)
                ((not (and (pair? (car r)) (symbol? (caar r)))) #f)
                ((hash-key? ht (caar r)) #f)
                (else
                 (hash-put! ht (caar r) #t)
                 (lp (cdr r)))))
          #t
          #f)))
    #f))

(define-type AdaptationTierSymbol
  (Or (Exactly 'profile-verified)
      (Exactly 'dynamic-ai-adapted)
      (Exactly 'universal-fallback)))

(define-type (PositiveFiniteFactorType @ Type.)
  .element?: platform-positive-finite-factor?)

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

(def (machine-profile-spec-valid? spec) => :boolean
  (if (and (object? spec)
           (.slot? spec 'platform-id)
           (.slot? spec 'adaptation-tier)
           (.slot? spec 'models-ext-id)
           (.slot? spec 'ops-ext-id)
           (.slot? spec 'gemma-default-softcap)
           (.slot? spec 'coalesced-narrow-factor)
           (.slot? spec 'zero-shift-factor)
           (.slot? spec 'fp32-epilogue-factor)
           (symbol? (.@ spec platform-id))
           (platform-adaptation-tier-valid? (.@ spec adaptation-tier))
           (symbol? (.@ spec models-ext-id))
           (symbol? (.@ spec ops-ext-id))
           (platform-nonneg-finite-real? (.@ spec gemma-default-softcap))
           (platform-positive-finite-factor? (.@ spec coalesced-narrow-factor))
           (platform-positive-finite-factor? (.@ spec zero-shift-factor))
           (platform-positive-finite-factor? (.@ spec fp32-epilogue-factor)))
    #t
    #f))

(def (validate-machine-profile-spec! spec)
  (unless (machine-profile-spec-valid? spec)
    (error "invalid MachineProfileSpec: require valid tier, non-neg finite softcap, positive finite scaling factors"
           spec))
  spec)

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
           (model-catalog-keys-unique? xs)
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
               coalesced-narrow-factor: [PositiveFiniteFactorType]
               zero-shift-factor:       [PositiveFiniteFactorType]
               fp32-epilogue-factor:    [PositiveFiniteFactorType])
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
               MacOSAppleSiliconPtq1FastKernelProfile.: [KernelProfileConfigType]
               CudaSm89KernelProfile.: [KernelProfileConfigType]
               CudaSm90KernelProfile.: [KernelProfileConfigType]
               UniversalMachine.: [MachineProfileContract]
               AppleSiliconProMachine.: [MachineProfileContract]
               CudaTensorMachine.: [MachineProfileContract]
               AscendCubeMachine.: [MachineProfileContract])
       identity: 'profiles-platforms/scope
       sealed: #t))

(for-each force-object
          (list AdaptationTierSymbol
                PositiveFiniteFactorType
                ModelCatalogEntryType
                ModelCatalogListType
                TileOpListType
                PlatformModelsContract
                PlatformOpsContract
                MachineProfileContract
                PlatformKernelProfilesScopeType))
