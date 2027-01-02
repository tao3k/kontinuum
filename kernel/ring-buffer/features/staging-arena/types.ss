;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types for `(ring-buffer +staging-arena)` (`48.02`).
;;; Pure memory geometry contract for the 32 MiB 4-bucket fixed-frame arena
;;; and 64-byte `KWAV` idempotent capsule envelope.

(import (only-in :clan/poo/type define-type Record Exactly)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export StagingArenaFeatureContract)

(define-type StagingArenaFeatureContract
  (Record
    staging-arena:
    [(Record feature:                       [(Exactly 'staging-arena)]
             arena-total-bytes:             [(Exactly 33554432)]
             envelope-bytes:                [(Exactly 64)]
             staging-select-bucket-class:   [ProcedureType]
             staging-bucket-frame-bytes:    [ProcedureType]
             staging-bucket-max-payload:    [ProcedureType]
             staging-bucket-tx-offset:      [ProcedureType]
             staging-bucket-rx-offset:      [ProcedureType]
             staging-bucket3-pingpong-offset: [ProcedureType]
             staging-offset-valid?:         [ProcedureType]
             staging-pack-capsule-header!:  [ProcedureType]
             staging-unpack-capsule-header: [ProcedureType]
             staging-verify-capsule-frame:  [ProcedureType]
             create-staging-arena-geometry: [ProcedureType])]))
