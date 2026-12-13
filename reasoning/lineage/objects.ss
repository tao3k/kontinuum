;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu `objects` role for `Reasoning.lineage` (Lineage Abstraction Layer).
(import "ascent-lineage-oracle.ss"
        "lineage-registry.ss"
        "federated-lineage.ss"
        :tao3k/kontinuum/runtime/emmu-kv/long-horizon-coordinator
        "long-horizon-resumable-coordinator.ss"
        "causal-lineage-bridge.ss"
        "nonlinear-coupling-governor.ss")

(export (import: "ascent-lineage-oracle.ss")
        (import: "lineage-registry.ss")
        (import: "federated-lineage.ss")
        (import: :tao3k/kontinuum/runtime/emmu-kv/long-horizon-coordinator)
        (import: "long-horizon-resumable-coordinator.ss")
        (import: "causal-lineage-bridge.ss")
        (import: "nonlinear-coupling-governor.ss"))
