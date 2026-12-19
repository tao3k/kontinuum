;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/server/http-plane/features/escalation-stream/interface
;;; Feature:   OffLockEscalationAndSpanStream (`REQ-DELC-66`)

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export Feature
        EscalationStreamPolicyBase.
        UnifiedEscalationStreamPolicy.
        EscalationStreamFeatureContract
        (struct-out lock-free-span-drain)
        resolve-decision-tier-label
        execute-off-lock-l2-escalation!
        create-lock-free-span-drain
        lock-free-span-drain-closed?
        lock-free-span-drain-submit!
        lock-free-span-drain-finish!
        lock-free-span-drain-stats
        EscalationStreamExports
        EnableEscalationStream)

(.def Feature
  identity: 'escalation-stream
  tags: '(kontinuum kontinuum.layer.server kontinuum.feature.escalation-stream)
  requires: '()
  implied-modules: '()
  refine: EnableEscalationStream
  contract: EscalationStreamFeatureContract
  exports: EscalationStreamExports
  enable: EnableEscalationStream)
