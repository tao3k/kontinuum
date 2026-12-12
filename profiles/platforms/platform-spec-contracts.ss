;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Shared Plane-1 Platform `json-proto` Contracts & Record Lowering Helpers
;;; (`profiles/platforms/platform-spec-contracts.ss`, `ADR-0140`, `REQ-JPROTO-13`):
;;;   Single canonical definition of hardware, concurrency, dispatch-rule,
;;;   staged-kernel-spec, kernel-profile overlay, and semantic kernel-family
;;;   contracts shared across NVIDIA CUDA (`cuda-nvidia.ss`) and macOS Apple
;;;   Silicon (`macos-apple-silicon.ss`). Zero upward mount imports.

(import (only-in :clan/poo/object .ref)
        :tao3k/kontinuum/profiles/inference/json-proto-codec
        :tao3k/kontinuum/profiles/inference/profile-records
        :tao3k/kontinuum/profiles/inference/concurrency-core
        :tao3k/kontinuum/profiles/inference/kernel-profile)

(export make-platform-hardware-contract
        PlatformDispatchRuleContract
        PlatformStagedSpecContract
        PlatformConcurrencyContract
        PlatformKernelOverlayContract
        PlatformKernelFamilyContract
        lower-hardware-desc
        lower-dispatch-rule
        lower-dispatch-rules
        lower-staged-spec
        lower-kernel-profile
        lower-concurrency-desc)

(def (make-platform-hardware-contract allowed-backends default-id default-backend
                                      default-silicon default-sram default-ram
                                      default-ssm-pool default-ssm-ring
                                      default-tier-disk default-workers)
  (ProtoRecord
    (list
      (list 'id               ProtoSymbol default-id)
      (list 'backend          (ProtoSymbolEnum allowed-backends) default-backend)
      (list 'silicon-target   ProtoSymbol default-silicon)
      (list 'max-sram-bytes   ProtoInteger default-sram)
      (list 'ram-mib          ProtoInteger default-ram)
      (list 'ssm-pool-mib     ProtoInteger default-ssm-pool)
      (list 'ssm-ring-max-mib ProtoInteger default-ssm-ring)
      (list 'tier-disk-mib    ProtoInteger default-tier-disk)
      (list 'host-workers      ProtoInteger default-workers))))

(def PlatformDispatchRuleContract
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
      (list 'kernel-name       ProtoNonEmptyString "kernel"))))

(def PlatformStagedSpecContract
  (ProtoRecord
    (list
      (list 'op-key         ProtoSymbol  'rmsnorm-f32)
      (list 'dim-role       (ProtoSymbolEnum '(hidden head n-heads)) 'hidden)
      (list 'dim-align      ProtoInteger 4)
      (list 'min-dim        ProtoInteger 4)
      (list 'bm             ProtoInteger 8)
      (list 'promotable     ProtoBool    #f)
      (list 'audit-zero-ulp ProtoBool    #t))))

(def PlatformConcurrencyContract
  (ProtoRecord
    (list
      (list 'id                      ProtoSymbol  'default-fanout)
      (list 'pool-workers            ProtoInteger 8)
      (list 'pool-scratch-cap        ProtoInteger 128)
      (list 'min-batch-tokenize      ProtoInteger 4)
      (list 'min-batch-c4-compile    ProtoInteger 4)
      (list 'min-batch-cold-dfa      ProtoInteger 4)
      (list 'min-batch-warm-dfa      ProtoInteger 64)
      (list 'min-batch-sample        ProtoInteger 2)
      (list 'min-batch-spec-verify   ProtoInteger 2)
      (list 'kv-slice-slabs          ProtoInteger 128)
      (list 'io-prefetch-lanes       ProtoInteger 2)
      (list 'cont-vm-quanta-per-tick ProtoInteger 2))))

(def PlatformKernelOverlayContract
  (ProtoRecord
    (list
      (list 'profile-id             ProtoSymbol 'overlay-profile)
      (list 'mode                   (ProtoSymbolEnum '(extra replace)) 'extra)
      (list 'spec-groups            (ProtoList ProtoSymbol) '())
      (list 'state-kind             ProtoInteger -1)
      (list 'weight-dtype           (ProtoSymbolEnum '(q2t ptq1_0 q4_0 fp8_e4m3 mxfp4 f16 f32 any)) 'any)
      (list 'require-audit-zero-ulp ProtoBool #f))))

(def PlatformKernelFamilyContract
  (ProtoRecord
    (list
      (list 'family-id      ProtoSymbol  'abstract-kernel-family)
      (list 'tile-m         ProtoInteger 32)
      (list 'tile-n         ProtoInteger 32)
      (list 'tile-k         ProtoInteger 32)
      (list 'max-batch      ProtoInteger 1024)
      (list 'sram-bytes     ProtoInteger 0)
      (list 'sram-cap-bytes ProtoInteger 16384)
      (list 'tdp-qos-tier   (ProtoSymbolEnum '(efficiency-background balanced performance-foreground))
            'efficiency-background))))

(def (lower-dispatch-rule r)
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

(def (lower-dispatch-rules prof)
  (let ((rules (map lower-dispatch-rule (.ref prof 'dispatch-rules))))
    (if (.ref prof 'append-genesis-rule)
      (append rules (list +genesis-0ulp-kernel-rule+))
      rules)))

(def (lower-hardware-desc hw)
  (make-hardware-profile-desc
    (.ref hw 'id)
    (.ref hw 'backend)
    (.ref hw 'silicon-target)
    (.ref hw 'max-sram-bytes)
    (.ref hw 'ram-mib)
    (.ref hw 'ssm-pool-mib)
    (.ref hw 'ssm-ring-max-mib)
    (.ref hw 'tier-disk-mib)
    (.ref hw 'host-workers)))

(def (lower-staged-spec s)
  (make-staged-kernel-spec
    (.ref s 'op-key)
    (.ref s 'dim-role)
    (.ref s 'dim-align)
    (.ref s 'min-dim)
    (.ref s 'bm)
    (.ref s 'promotable)
    (.ref s 'audit-zero-ulp)))

(def (lower-kernel-profile prof rules specs (id-slot 'profile-id))
  (make-kernel-profile-desc
    (.ref prof id-slot)
    (.ref prof 'backend)
    (.ref prof 'silicon-target)
    (.ref prof 'state-kind)
    (.ref prof 'weight-dtype)
    rules
    specs
    (.ref prof 'require-audit-zero-ulp)
    (.ref prof 'max-sram-bytes)))

(def (lower-concurrency-desc cc)
  (make-concurrency-profile-desc
    (.ref cc 'id)
    (.ref cc 'pool-workers)
    (.ref cc 'pool-scratch-cap)
    (.ref cc 'min-batch-tokenize)
    (.ref cc 'min-batch-c4-compile)
    (.ref cc 'min-batch-cold-dfa)
    (.ref cc 'min-batch-warm-dfa)
    (.ref cc 'min-batch-sample)
    (.ref cc 'min-batch-spec-verify)
    (.ref cc 'kv-slice-slabs)
    (.ref cc 'io-prefetch-lanes)
    (.ref cc 'cont-vm-quanta-per-tick)))
