;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export SmpConcurrentPrepArenaSpecDescriptor)

(.def SmpConcurrentPrepArenaSpecDescriptor
  model-id: 'smp-concurrent-prep-and-arena-spec
  spec-file: "dev/proofs/quint/smp-concurrent-prep-and-arena-spec/smp_concurrent_prep_and_arena_spec.qnt"
  adversarial-file: "dev/proofs/quint/smp-concurrent-prep-and-arena-spec/smp_concurrent_prep_and_arena_spec_adversarial.qnt"
  invariants: '(invSmpPrepBitExact
                invNoAbaStaleRetain
                invCowSnapshotIsolated
                invSlabLiveConservation
                invSpecProgressAndBlocks
                invSsmStepRingExact
                invAll))
