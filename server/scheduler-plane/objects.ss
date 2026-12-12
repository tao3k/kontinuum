;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'scheduler-plane)
(def module-runtime-plane 'actor-plane)
(def library-roots
  '("scheduler-ingress-admit"
    "scheduler-wave-exec"
    "scheduler-core"
    "causal-dispatch"
    "runtime-profile"
    "cadence-evolution-bootstrap"
    "epistemic-bridge-state"
    "epistemic-bridge-telemetry"
    "epistemic-bridge"
    "epistemic-pipeline"
    "residency-wave-guard"
    "substrate-wave-actuator"))
