;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'compute-plane)
(def module-runtime-plane 'actor-plane)
(def library-roots
  '("batch-prep"
    "quant-dispatch"
    "spec-verify"
    "kernel-staging"
    "device-stratum-actuator"
    "device-span-wave-actuator"
    "device-mcone-wave-driver"
    "device-graph-span-bridge"))
