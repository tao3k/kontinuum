;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export KvTieringClosedLoopItlDescriptor)

(.def KvTieringClosedLoopItlDescriptor
  model-id: 'kv-tiering-closed-loop-itl
  spec-file: "dev/proofs/quint/kv-tiering-closed-loop-itl/kv_tiering_closed_loop_itl.qnt"
  adversarial-file: "dev/proofs/quint/kv-tiering-closed-loop-itl/kv_tiering_closed_loop_itl_adversarial.qnt"
  invariants: '(invTierExclusivity
                invNoGpuInflightOffload
                invOffloadRestore0UlpExact
                invHbmCapacityBounded
                invExactDualTierConservation
                invZeroLeakOnDrain
                invEwmaScaleBounded
                invClosedLoopMixedItlSafe))
