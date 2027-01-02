;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +escape-residency-wave)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/escape-residency-wave)

(export EmmuEscapeResidencyExports
        EnableEmmuEscapeResidency)

(def EmmuEscapeResidencyExports
  (.o (feature := 'escape-residency-wave)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/escape-residency-wave/interface)
      (escape-residency-wave-caps := escape-residency-wave-caps)
      (emmu-has-escape-residency-wave? := emmu-has-escape-residency-wave?)
      (erw-valid-tenant-domain? := erw-valid-tenant-domain?)
      (make-escape-residency-policy := make-escape-residency-policy)
      (make-causal-firewall-state := make-causal-firewall-state)
      (step-causal-firewall! := step-causal-firewall!)
      (plan-residency-action := plan-residency-action)
      (plan-escape-compaction := plan-escape-compaction)
      (select-tdp-qos-tier := select-tdp-qos-tier)
      (compute-effective-task-tok-s := compute-effective-task-tok-s)
      (plan-escape-residency-wave := plan-escape-residency-wave)
      (execute-escape-residency-ring! := execute-escape-residency-ring!)
      (execute-escape-residency-full-wave! := execute-escape-residency-full-wave!)))

(def (EnableEmmuEscapeResidency (inherited :~ object?))
  (.o (:: self inherited)
      (escape-residency-wave := EmmuEscapeResidencyExports)))
