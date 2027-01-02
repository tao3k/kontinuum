;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +pressure-policy)`
;;; (`runtime/residency/features/pressure-policy/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PressurePolicyIface)
  ResidencyPressurePolicyFeatureContract)

(interface PressurePolicyIface
  (avail-pct->pressure avail-pct)
  (hw-memory->pressure total-mb avail-bytes vm-level)
  (sample-host-vm-pressure)
  (sample-rss-oom-budget)
  (evaluate-ram-admission adapter-mib min-headroom-mib)
  (evaluate-oom-rss-admission adapter-mib min-headroom-mib)
  (select-tdp-qos-tier cpu-e-core-us gpu-ffn-us)
  (select-zerocopy-mode))

(def ResidencyPressurePolicyFeatureContract
  (make-feature-scope-contract
    'residency/pressure-policy-feature
    'pressure-policy
    'residency-pressure-policy
    'residency-host-vm-pressure-rss-oom-and-tdp-qos-effect-policy
    required-export-slot: 'pressure-policy-iface))
