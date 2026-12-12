;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `(residency +memory-floor-guard)` (`REQ-DELC-65`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" MemoryFloorGuardFeatureContract)
        (only-in "./objects.ss"
                 MemoryFloorGuardExports
                 EnableMemoryFloorGuard))

(export Feature
        MemoryFloorGuardExports
        EnableMemoryFloorGuard)

(.def Feature
  identity: 'memory-floor-guard
  implementation: 'scale-invariant-memory-floor-guard
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.feature.memory-floor-guard
          kontinuum.cap.scale-invariant-residency)
  contract: MemoryFloorGuardFeatureContract
  exports: MemoryFloorGuardExports
  refinement: EnableMemoryFloorGuard)
