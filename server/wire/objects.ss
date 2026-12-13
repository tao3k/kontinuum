;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'wire)
(def module-runtime-plane 'actor-plane)
(def library-roots
  '("route-contract"
    "sidecar-capabilities"
    "epistemic-wire-codec"
    "http-json"
    "http-framing"
    "hw-calibration"
    "spec-prefix-admission"
    "spec-decode-step"
    "spec-pipeline"
    "layer-slice-continuation"
    "metrics-hooks"
    "agent-context-shield"))
