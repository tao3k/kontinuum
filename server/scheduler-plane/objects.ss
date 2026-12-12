;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'scheduler-plane)
(def module-runtime-plane 'true-smp)
(def library-roots
  '(:tao3k/kontinuum/runtime/residency/features/serving-session-records/records
    :tao3k/kontinuum/runtime/residency/features/serving-session-records/egress-mailbox
    :tao3k/kontinuum/runtime/residency/features/serving-session-records/ingress-lifecycle
    :tao3k/kontinuum/runtime/residency/features/serving-session-records/req-lifecycle
    :tao3k/kontinuum/runtime/residency/features/serving-session-records/records-surface
    "scheduler-ingress-admit"
    "scheduler-wave-exec"
    "scheduler-core"
    "causal-dispatch"
    "dual-slot-pipeline"
    "pareto-kdt-governor"
    "runtime-profile"
    "cadence-evolution-bootstrap"
    "epistemic-bridge-state"
    "epistemic-bridge-telemetry"
    "epistemic-bridge"
    "epistemic-pipeline"
    "residency-wave-guard"
    "substrate-wave-actuator"))
