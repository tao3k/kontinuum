;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu `objects` role for `Reasoning.lineage` (Lineage Abstraction Layer).
(import "ascent-lineage-oracle.ss"
        "lineage-registry.ss"
        "federated-lineage.ss"
        "long-horizon-coordinator.ss"
        "long-horizon-resumable-coordinator.ss"
        "causal-lineage-bridge.ss"
        "nonlinear-coupling-governor.ss")

(export (import: "ascent-lineage-oracle.ss")
        (import: "lineage-registry.ss")
        (import: "federated-lineage.ss")
        (import: "long-horizon-coordinator.ss")
        (import: "long-horizon-resumable-coordinator.ss")
        (import: "causal-lineage-bridge.ss")
        (import: "nonlinear-coupling-governor.ss"))
