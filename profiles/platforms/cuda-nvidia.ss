;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; NVIDIA CUDA (SM89 Ada / SM90 Hopper) Hardware & Kernel Profiles
;;; (`profiles/platforms/cuda-nvidia.ss`, migrated to L1 `json-proto` in
;;; `ADR-0138`, `REQ-JPROTO-9`):
;;;   Canonical owner of all NVIDIA CUDA dispatch rules, hardware profiles, and
;;;   pure immutable kernel profile overlays. Decoded at compile time from
;;;   zero-digit L1 JSON prototypes (`./specs/cuda-ada.json` ->
;;;   `./specs/cuda-hopper.json`) with real Yuanxu POO prototype inheritance
;;;   (including nested partial `hardware` record inheritance and full
;;;   `staged-specs` sharing), lowered to bit-identical immutable AOT records.

(import (only-in :clan/poo/object .def .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/kernel-profile)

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
  (ProtoRecord
    (list
      (list 'id               ProtoSymbol  'cuda-hw)
      (list 'backend          (ProtoSymbolEnum '(cuda)) 'cuda)
      (list 'silicon-target   ProtoSymbol  'cuda-sm89)
      (list 'max-sram-bytes   ProtoInteger 49152)
      (list 'ram-mib          ProtoInteger 24576)
      (list 'ssm-pool-mib     ProtoInteger 3072)
      (list 'ssm-ring-max-mib ProtoInteger 512)
      (list 'tier-disk-mib    ProtoInteger 16384)
      (list 'smp-workers      ProtoInteger 8))))

(def CudaDispatchRuleContract
  (ProtoRecord
    (list
      (list 'op                (ProtoSymbolEnum '(linear fused-swiglu fused-multi flash-gqa lineage-gqa deltanet-ssm conv1d-ssm ssm-ab-proj any)) 'linear)
      (list 'dtype             (ProtoSymbolEnum '(q2t ptq1_0 q4_0 fp8_e4m3 mxfp4 f16 f32 any)) 'any)
      (list 'regime            (ProtoSymbolEnum '(fast audit any)) 'any)
      (list 'min-b             ProtoInteger 1)
      (list 'max-b             ProtoInteger 65536)
      (list 'min-n             ProtoInteger 1)
      (list 'max-n             ProtoInteger 1048576)
      (list 'sram-bytes        ProtoInteger 4096)
      (list 'audit-zero-ulp-ok ProtoBool    #f)
      (list 'kernel-slot-id    ProtoInteger 0)
      (list 'kernel-name       ProtoNonEmptyString "cuda_kernel"))))

(def CudaStagedSpecContract
  (ProtoRecord
    (list
      (list 'op-key         ProtoSymbol  'rmsnorm-f32)
      (list 'dim-role       (ProtoSymbolEnum '(hidden head n-heads)) 'hidden)
      (list 'dim-align      ProtoInteger 4)
      (list 'min-dim        ProtoInteger 4)
      (list 'bm             ProtoInteger 8)
      (list 'promotable     ProtoBool    #f)
      (list 'audit-zero-ulp ProtoBool    #t))))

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

(def (%lower-dispatch-rule r)
  (make-kernel-dispatch-rule
    (.ref r 'op)
    (.ref r 'dtype)
    (.ref r 'regime)
    (.ref r 'min-b)
    (.ref r 'max-b)
    (.ref r 'min-n)
    (.ref r 'max-n)
    (.ref r 'sram-bytes)
    (.ref r 'audit-zero-ulp-ok)
    (.ref r 'kernel-slot-id)
    (.ref r 'kernel-name)))

(def (%lower-dispatch-rules prof)
  (let ((rules (map %lower-dispatch-rule (.ref prof 'dispatch-rules))))
    (if (.ref prof 'append-genesis-rule)
      (append rules (list +genesis-0ulp-kernel-rule+))
      rules)))

(def (%lower-hardware-desc hw)
  (make-hardware-profile-desc
    (.ref hw 'id)
    (.ref hw 'backend)
    (.ref hw 'silicon-target)
    (.ref hw 'max-sram-bytes)
    (.ref hw 'ram-mib)
    (.ref hw 'ssm-pool-mib)
    (.ref hw 'ssm-ring-max-mib)
    (.ref hw 'tier-disk-mib)
    (.ref hw 'smp-workers)))

(def (%lower-staged-spec s)
  (make-staged-kernel-spec
    (.ref s 'op-key)
    (.ref s 'dim-role)
    (.ref s 'dim-align)
    (.ref s 'min-dim)
    (.ref s 'bm)
    (.ref s 'promotable)
    (.ref s 'audit-zero-ulp)))

(def (%lower-kernel-profile prof rules specs)
  (make-kernel-profile-desc
    (.ref prof 'profile-id)
    (.ref prof 'backend)
    (.ref prof 'silicon-target)
    (.ref prof 'state-kind)
    (.ref prof 'weight-dtype)
    rules
    specs
    (.ref prof 'require-audit-zero-ulp)
    (.ref prof 'max-sram-bytes)))

(def +cuda-sm89-q2t-rules+     (%lower-dispatch-rules CudaAdaProfile.))
(def +cuda-sm90-h100-rules+    (%lower-dispatch-rules CudaHopperProfile.))
(def +ref-hw-cuda-sm89-24gb+   (%lower-hardware-desc (.ref CudaAdaProfile. 'hardware)))
(def +ref-hw-cuda-sm90-80gb+   (%lower-hardware-desc (.ref CudaHopperProfile. 'hardware)))
(def +cuda-nvidia-staged-specs+ (map %lower-staged-spec (.ref CudaAdaProfile. 'staged-specs)))

(def +kernel-profile-cuda-sm89+
  (%lower-kernel-profile CudaAdaProfile. +cuda-sm89-q2t-rules+ +cuda-nvidia-staged-specs+))

(def +kernel-profile-cuda-sm90+
  (%lower-kernel-profile CudaHopperProfile. +cuda-sm90-h100-rules+
                         (map %lower-staged-spec (.ref CudaHopperProfile. 'staged-specs))))
