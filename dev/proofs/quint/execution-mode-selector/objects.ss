;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :clan/poo/object)
(export ExecutionModeSelectorDescriptor)

(.def ExecutionModeSelectorDescriptor
  model-id: 'execution-mode-selector
  spec-file: "dev/proofs/quint/execution-mode-selector/execution_mode_selector.qnt"
  adversarial-file: "dev/proofs/quint/execution-mode-selector/execution_mode_selector_adversarial.qnt"
  invariants: '(invExactRefcountConservation
                invCostDominanceSelection
                invNoRidgeOverloadRegression
                invSlaBudgetRespected
                invDisjointWritableTails
                invBoundedSwitchRate
                invZeroLeakWhenDrained))
