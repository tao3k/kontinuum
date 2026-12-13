;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +sparse-expert-residency)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/substrate-bridge/sparse-expert-residency)

(export SparseExpertResidencyExports
        EnableSparseExpertResidency)

(def SparseExpertResidencyExports
  (.o (feature := 'sparse-expert-residency)
      (implementation := 'c4-micro-wave-sparse-expert-residency)
      (library := 'tao3k/kontinuum/runtime/residency/features/sparse-expert-residency/interface)
      (governor := SparseExpertResidencyGovernor.)
      (spine-base := SpineLockedResidencyBase.)
      (warm-mixin := WarmPrefetchMixin.)
      (hot-mixin := HotRegimeLfuMixin.)
      (wave-pinned-mixin := WavePinnedResidencyMixin.)
      (partition-micro-waves := partition-micro-waves)
      (create-controller := create-sparse-expert-controller)
      (register-spine! := sparse-expert-register-spine!)
      (register-expert! := sparse-expert-register!)
      (evict-unpinned! := sparse-expert-evict-unpinned!)
      (admit-sub-wave! := sparse-expert-admit-sub-wave!)
      (complete-sub-wave! := sparse-expert-complete-sub-wave!)
      (speculative-prefetch! := sparse-expert-speculative-prefetch!)
      (shift-budget! := sparse-expert-shift-budget!)
      (confine-jacobi-experts := confine-jacobi-lookahead-experts)
      (execute-routed-waves! := execute-sparse-expert-routed-waves!)
      (stats := sparse-expert-controller-stats)
      (telemetry := sparse-expert-telemetry-snapshot)))

(def (EnableSparseExpertResidency (inherited :~ object?))
  (.o (:: self inherited)
      (sparse-expert-residency := SparseExpertResidencyExports)))
