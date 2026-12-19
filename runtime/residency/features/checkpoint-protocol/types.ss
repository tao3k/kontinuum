;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +checkpoint-protocol)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CheckpointProtocolIface)
  ResidencyCheckpointProtocolFeatureContract)

(interface CheckpointProtocolIface
  (pressure-demotions-count)
  (valid-state-kind? sk)
  (model-state-kind->symbol sk)
  (revoked? ckpt)
  (revoke! ckpt)
  (claim-oneshot! ckpt)
  (release! ckpt)
  (telemetry-alist ckpt)
  (portable->demand-descriptor desc))

(def ResidencyCheckpointProtocolFeatureContract
  (make-feature-scope-contract
    'residency/checkpoint-protocol-feature
    'checkpoint-protocol
    'residency-checkpoint-protocol
    'residency-unified-inference-checkpoint-protocol
    required-export-slot: 'checkpoint-protocol-iface))
