;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA (SM89 Ada / SM90 Hopper) Hardware & Kernel Profiles
;;; (`profiles/platforms/cuda-nvidia.ss`, migrated to L1 `json-proto` in
;;; `ADR-0138`, shared platform contracts deduplicated in `ADR-0140`):
;;;   Canonical owner of all NVIDIA CUDA dispatch rules, hardware profiles, and
;;;   pure immutable kernel profile overlays. Decoded at compile time from
;;;   zero-digit L1 JSON prototypes (`./specs/cuda-ada.json` ->
;;;   `./specs/cuda-hopper.json`) with real Yuanxu POO prototype inheritance
;;;   (including nested partial `hardware` record inheritance and full
;;;   `staged-specs` sharing), lowered to bit-identical immutable AOT records.

(import (only-in :clan/poo/object .def .ref force-object)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/kernel-profile
        :tao3k/kontinuum/profiles/platforms/platform-spec-contracts)

(export +cuda-silicon-targets+
        CudaHardwareContract
        CudaDispatchRuleContract
        CudaStagedSpecContract
        CudaPlatformContract
        CudaAdaProfile.
        CudaHopperProfile.
        +cuda-sm89-q2t-rules+
        +cuda-sm90-h100-rules+
        +ref-hw-cuda-sm89-24gb+
        +ref-hw-cuda-sm90-80gb+
        +cuda-nvidia-staged-specs+
        +kernel-profile-cuda-sm89+
        +kernel-profile-cuda-sm90+
        cuda-silicon-target?
        cuda-hardware-desc-valid?
        cuda-nvidia-staged-specs-aligned?
        cuda-profile-pair-valid?
        cuda-hardware-for-silicon
        cuda-dispatch-rules-for-silicon
        cuda-profile-for-silicon
        cuda-profile-audit-0ulp-overlay
        assert-cuda-nvidia-profiles-valid!)

(def +cuda-silicon-targets+ '(cuda-sm89 cuda-sm90))

(def CudaHardwareContract
  (make-platform-hardware-contract
    '(cuda) 'cuda-hw 'cuda 'cuda-sm89 49152 24576 3072 512 16384 8))

(def CudaDispatchRuleContract PlatformDispatchRuleContract)
(def CudaStagedSpecContract   PlatformStagedSpecContract)

(def CudaPlatformContract
  (ProtoRecord
    (list
      (list 'profile-id             ProtoSymbol  'cuda-sm89)
      (list 'extends                ProtoString  "")
      (list 'backend                (ProtoSymbolEnum '(cuda)) 'cuda)
      (list 'silicon-target         ProtoSymbol  'cuda-sm89)
      (list 'state-kind             ProtoInteger -1)
      (list 'weight-dtype           ProtoSymbol  'any)
      (list 'require-audit-zero-ulp ProtoBool    #f)
      (list 'max-sram-bytes         ProtoInteger 49152)
      (list 'append-genesis-rule    ProtoBool    #t)
      (list 'hardware               CudaHardwareContract #f)
      (list 'dispatch-rules         (ProtoList CudaDispatchRuleContract) '())
      (list 'staged-specs           (ProtoList CudaStagedSpecContract)   '()))))

(.def CudaPlatformBase.
  profile-id:             'cuda-sm89
  extends:                ""
  backend:                'cuda
  silicon-target:         'cuda-sm89
  state-kind:             -1
  weight-dtype:           'any
  require-audit-zero-ulp: #f
  max-sram-bytes:         49152
  append-genesis-rule:    #t
  dispatch-rules:         '()
  staged-specs:           '())

(def CudaAdaJson
  (json-proto CudaPlatformContract "./specs/cuda-ada.json"))
(.def (CudaAdaProfile. @ [CudaAdaJson CudaPlatformBase.]))

;; SM90 Hopper POO-inherits `staged-specs`, `backend`, `state-kind`,
;; `weight-dtype`, `max-sram-bytes`, `hardware.backend`, and
;; `hardware.max-sram-bytes` directly from `CudaAdaProfile.`.
(def CudaHopperJson
  (json-proto CudaPlatformContract "./specs/cuda-hopper.json"))
(.def (CudaHopperProfile. @ [CudaHopperJson CudaAdaProfile.]))

(def +cuda-sm89-q2t-rules+     (lower-dispatch-rules CudaAdaProfile.))
(def +cuda-sm90-h100-rules+    (lower-dispatch-rules CudaHopperProfile.))
(def +ref-hw-cuda-sm89-24gb+   (lower-hardware-desc (.ref CudaAdaProfile. 'hardware)))
(def +ref-hw-cuda-sm90-80gb+   (lower-hardware-desc (.ref CudaHopperProfile. 'hardware)))
(def +cuda-nvidia-staged-specs+ (map lower-staged-spec (.ref CudaAdaProfile. 'staged-specs)))

(def +kernel-profile-cuda-sm89+
  (lower-kernel-profile CudaAdaProfile. +cuda-sm89-q2t-rules+ +cuda-nvidia-staged-specs+))

(def +kernel-profile-cuda-sm90+
  (lower-kernel-profile CudaHopperProfile. +cuda-sm90-h100-rules+
                        (map lower-staged-spec (.ref CudaHopperProfile. 'staged-specs))))

(def (cuda-silicon-target? s) => :boolean
  (if (and (symbol? s) (memq s +cuda-silicon-targets+)) #t #f))

(def (cuda-hardware-desc-valid? hw) => :boolean
  (if (and (hardware-profile-desc? hw)
           (eq? (hardware-profile-desc-backend hw) 'cuda)
           (cuda-silicon-target? (hardware-profile-desc-silicon-target hw))
           (fx> (hardware-profile-desc-max-sram-bytes hw) 0)
           (fx> (hardware-profile-desc-ram-mib hw) 0)
           (fx>= (hardware-profile-desc-ssm-pool-mib hw) 0)
           (fx>= (hardware-profile-desc-ssm-ring-max-mib hw) 0)
           (fx<= (hardware-profile-desc-ssm-ring-max-mib hw)
                 (hardware-profile-desc-ssm-pool-mib hw))
           (fx>= (hardware-profile-desc-tier3-disk-mib hw) 0)
           (fx> (hardware-profile-desc-host-workers hw) 0))
    #t #f))

(def (cuda-nvidia-staged-specs-aligned? sm89-prof sm90-prof) => :boolean
  (if (and (kernel-profile-desc-valid? sm89-prof)
           (kernel-profile-desc-valid? sm90-prof)
           (equal? (kernel-profile-desc-staged-specs sm89-prof)
                   (kernel-profile-desc-staged-specs sm90-prof))
           (pair? (kernel-profile-desc-staged-specs sm89-prof)))
    #t #f))

(def (cuda-profile-pair-valid? hw89 hw90 p89 p90) => :boolean
  (if (and (cuda-hardware-desc-valid? hw89)
           (cuda-hardware-desc-valid? hw90)
           (eq? (hardware-profile-desc-silicon-target hw89) 'cuda-sm89)
           (eq? (hardware-profile-desc-silicon-target hw90) 'cuda-sm90)
           (fx> (hardware-profile-desc-ram-mib hw90)
                (hardware-profile-desc-ram-mib hw89))
           (cuda-nvidia-staged-specs-aligned? p89 p90)
           (eq? (kernel-profile-desc-backend p89) 'cuda)
           (eq? (kernel-profile-desc-backend p90) 'cuda)
           (not (eq? (kernel-profile-desc-id p89)
                     (kernel-profile-desc-id p90)))
           (pair? (kernel-profile-desc-dispatch-rules p89))
           (pair? (kernel-profile-desc-dispatch-rules p90)))
    #t #f))

(def (cuda-hardware-for-silicon target)
  (case target
    ((cuda-sm89) +ref-hw-cuda-sm89-24gb+)
    ((cuda-sm90) +ref-hw-cuda-sm90-80gb+)
    (else (error "cuda-hardware-for-silicon: unsupported CUDA silicon target" target))))

(def (cuda-dispatch-rules-for-silicon target) => :list
  (:- (case target
        ((cuda-sm89) +cuda-sm89-q2t-rules+)
        ((cuda-sm90) +cuda-sm90-h100-rules+)
        (else (error "cuda-dispatch-rules-for-silicon: unsupported CUDA silicon target" target)))
      :list))

(def (cuda-profile-for-silicon target)
  (case target
    ((cuda-sm89) +kernel-profile-cuda-sm89+)
    ((cuda-sm90) +kernel-profile-cuda-sm90+)
    (else (error "cuda-profile-for-silicon: unsupported CUDA silicon target" target))))

(def (cuda-profile-audit-0ulp-overlay target (overlay-id #f))
  (let* ((base (cuda-profile-for-silicon target))
         (oid  (or overlay-id
                   (if (eq? target 'cuda-sm89) 'cuda-sm89-audit-0ulp 'cuda-sm90-audit-0ulp))))
    (unless (symbol? oid)
      (error "cuda-profile-audit-0ulp-overlay: overlay-id must be symbol" oid))
    (overlay-kernel-profile base oid require-audit-0ulp?: #t)))

(def (assert-cuda-nvidia-profiles-valid!) => :void
  (unless (cuda-profile-pair-valid?
            +ref-hw-cuda-sm89-24gb+ +ref-hw-cuda-sm90-80gb+
            +kernel-profile-cuda-sm89+ +kernel-profile-cuda-sm90+)
    (error "cuda-nvidia: built-in SM89/SM90 hardware or kernel profile invariant failed"))
  (void))

(for-each force-object
  (list CudaPlatformBase. CudaAdaJson CudaAdaProfile. CudaHopperJson CudaHopperProfile.))

(assert-cuda-nvidia-profiles-valid!)
