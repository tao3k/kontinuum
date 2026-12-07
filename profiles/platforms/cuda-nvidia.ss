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

(import (only-in :clan/poo/object .def .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/platforms/platform-spec-contracts)

(export CudaHardwareContract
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
        +kernel-profile-cuda-sm90+)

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
