;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'scheduler-plane)
(def module-runtime-plane 'true-smp)
(def library-roots
  '("serve-record-defs"
    "serve-egress-mailbox"
    "serve-ingress-lifecycle"
    "serve-req-lifecycle"
    "serve-types-records"
    "scheduler-ingress-admit"
    "scheduler-wave-exec"
    "scheduler-core"
    "causal-dispatch"
    "dual-slot-pipeline"
    "pareto-kdt-governor"
    "runtime-profile"
    "cadence-evolution-bootstrap"
    "epistemic-frame-scheduler"
    "epistemic-slot-slab"
    "epistemic-bridge-state"
    "epistemic-bridge-telemetry"
    "epistemic-live-bridge"
    "epistemic-live-pipeline"
    "live-kbp-bilinear-decoder"
    "residency-wave-guard"
    "live-substrate-wave-actuator"))
