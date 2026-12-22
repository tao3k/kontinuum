;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Std.Contracts`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("types"
        "protocols"
        "rate-distortion"
        "roofline"
        "tail-stability"
        "capability-mop"
        "blind-gpu-device-capability"
        "host-thread-port-capability"
        "host-io-clock-port-capability"
        "host-os-port-capability"
        "host-device-port-capability"
        "host-console-port-capability"
        "host-http-port-capability"
        "host-crypto-ensemble-port-capability"
        "host-endpoints-and-paths-capability"
        "substrate-residency-port-capability"
        "execution-platform-port-capability"
        "platform-catalog-port-capability"
        "substrate-platform-port-capability"
        "host-os-probe-port-capability"
        "substrate-isa-caps-port-capability"
        "hermetic-world-capability"
        "compiler-exec-capability"
        "gpu-tape-capability"
        "quiescent-catalog-capability"
        "substrate-capability"
        "evolution-hw-capability"
        "semantic-scorer-capability"
        "decision-head-device-capability"
        "decision-head-session-capability"
        "ascent-effect-capability"
        "platform-probe-capability"
        "gpu-prog-staging-capability"
        "dispatch-cache-flush-capability"
        "model-lifecycle-capability"
        "profile-bundle-kdt-capability"
        "causal-expert-analyzer-capability"
        "overclock-telemetry-capability"
        "lazy-wave-hook-capability"
        "sparse-expert-controller-capability"
        "wave-observer-capability"
        "epistemic-lane-b-observer-capability"
        "epistemic-sediment-port-capability"
        "evolution-controller-capability"
        "serving-telemetry-provider-capability"
        "active-dynamic-config-capability"
        "strata-qsbr-hooks-capability"
        "objects"
        "interface")))
