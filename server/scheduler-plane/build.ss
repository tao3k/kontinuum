;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Server.scheduler-plane`.
(.def Build
  defbuild-script:
  (.o spec:
      '("serve-record-defs"
        "serve-egress-mailbox"
        "serve-ingress-lifecycle"
        "serve-req-lifecycle"
        "serve-types-records"
        "serve-types"
        "epistemic-frame-scheduler"
        "post-bandwidth-slot-slab"
        "post-bandwidth-bridge-state"
        "post-bandwidth-bridge-telemetry"
        "post-bandwidth-live-bridge"
        "post-bandwidth-live-pipeline"
        "live-kbp-bilinear-decoder"
        "residency-wave-guard"
        "live-substrate-wave-actuator"
        "scheduler-admission"
        "scheduler-credit"
        "scheduler-ingress-admit"
        "scheduler-wave-exec"
        "scheduler-core"
        "causal-dispatch"
        "dual-slot-pipeline"
        "prefill-coalescer"
        "mode-selector"
        "online-cut-policy"
        "online-profile-tuner"
        "pareto-kdt-governor"
        "runtime-profile"
        "hw-calibration"
        "cadence-evolution-bootstrap"
        "plane-roots")))
