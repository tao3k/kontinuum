;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin substrate-edge re-export & native port docking adapter for
;;; `execution-residency-platforms` pointing strictly downward to its Tier-1
;;; Single Source of Truth (`:tao3k/kontinuum/std/contracts/execution-platform-port-capability`).
;;; Production code outside `runtime/substrate-bridge/` must import the Tier-1
;;; module directly (`NON_SUBSTRATE_IMPORTS_DECOUPLED_SUBSTRATE_MODULES = 0`).

(import :tao3k/kontinuum/std/contracts/execution-platform-port-capability)

(export (import: :tao3k/kontinuum/std/contracts/execution-platform-port-capability))

(register-execution-platform-port-capability!
  (make-execution-platform-port-capability
    'native-execution-platform-port
    default-active-execution-platform))
