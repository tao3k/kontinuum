;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +checkpoint-protocol)`.

(import (only-in :clan/poo/object .o object?)
        "./protocol.ss")

(export ResidencyCheckpointProtocolExports
        EnableResidencyCheckpointProtocol)

(def ResidencyCheckpointProtocolExports
  (.o (feature := 'residency-checkpoint-protocol)
      (implementation := 'residency-unified-inference-checkpoint-protocol)
      (library := 'tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/interface)
      (checkpoint-protocol-iface := (make-checkpoint-protocol-iface))
      (checkpoint-pressure-demotions-count := checkpoint-pressure-demotions-count)
      (valid-state-kind? := valid-state-kind?)
      (model-state-kind->symbol := model-state-kind->symbol)
      (capture-unified-checkpoint! := capture-unified-checkpoint!)
      (checkpoint-can-restore? := checkpoint-can-restore?)
      (restore-unified-checkpoint! := restore-unified-checkpoint!)
      (checkpoint-commit-admissible? := checkpoint-commit-admissible?)
      (revoke-unified-checkpoint! := revoke-unified-checkpoint!)
      (release-unified-checkpoint! := release-unified-checkpoint!)
      (make-portable-checkpoint-descriptor := make-portable-checkpoint-descriptor)
      (portable-checkpoint->demand-descriptor := portable-checkpoint->demand-descriptor)
      (portable-checkpoint-validate := portable-checkpoint-validate)))

(def (EnableResidencyCheckpointProtocol (inherited :~ object?))
  (.o (:: self inherited)
      (checkpoint-protocol := ResidencyCheckpointProtocolExports)))
