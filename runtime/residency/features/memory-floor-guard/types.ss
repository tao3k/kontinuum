;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/features/memory-floor-guard/types
;;; Feature:   MemoryFloorGuard (`REQ-DELC-65`)
;;;
;;; Multi-platform `:clan/poo` scale-invariant residency floor & circuit-breaker
;;; feature types converging `runtime/residency-guard/` into `runtime/residency/features/`.
;;; Eliminates hardware-specific magic constants (e.g., Apple 36864 MiB step cliff).
;;;
;;; Strictly ZERO C/FFI imports, ZERO `server/` imports, ZERO raw `mutex-lock!`.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects
                 make-feature-scope-contract))

(export
  ScaleInvariantMemoryFloorPolicy.
  UnifiedMemoryFloorPolicy.
  DiscreteGpuMemoryFloorPolicy.
  EdgeLowMemoryFloorPolicy.
  MemoryFloorGuardFeatureContract)

(declare (block) (standard-bindings) (extended-bindings))

(.def (ScaleInvariantMemoryFloorPolicy. self [])
  policy-id:           'scale-invariant-memory-floor-policy
  unified?:            #t
  min-os-reserve-div:  16      ;; H / 16 lower reserve bound
  max-os-reserve-pct:  40      ;; 40% H upper reserve bound
  unified-lo-num:      2
  unified-lo-den:      3       ;; 2/3 H smooth floor for working set
  unified-hi-num:      3
  unified-hi-den:      4       ;; 3/4 H smooth ceiling for working set
  discrete-cap-pct:    85      ;; 85% VRAM cap for discrete GPUs
  aux-scratch-div:     64)     ;; dynamic proportional scratch factor

(.def (UnifiedMemoryFloorPolicy. self [ScaleInvariantMemoryFloorPolicy.])
  policy-id:           'unified-memory-floor-policy
  unified?:            #t)

(.def (DiscreteGpuMemoryFloorPolicy. self [ScaleInvariantMemoryFloorPolicy.])
  policy-id:           'discrete-gpu-memory-floor-policy
  unified?:            #f
  discrete-cap-pct:    85)

(.def (EdgeLowMemoryFloorPolicy. self [ScaleInvariantMemoryFloorPolicy.])
  policy-id:           'edge-low-memory-floor-policy
  unified?:            #t
  max-os-reserve-pct:  35)

(def MemoryFloorGuardFeatureContract
  (make-feature-scope-contract
    'residency/memory-floor-guard-feature
    'memory-floor-guard
    'memory-floor-guard
    'scale-invariant-memory-floor-guard
    required-export-slot: 'memory-floor-guard))
