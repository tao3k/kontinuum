;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +dram-residency)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/std/lease/execution-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/tier-dram-bank
        :tao3k/kontinuum/runtime/emmu-kv/epistemic-arena)

(export EmmuKvDramResidencyExports
        EnableEmmuKvDramResidency)

(def EmmuKvDramResidencyExports
  (.o (feature := 'emmu-kv-dram-residency)
      (implementation := 'reclaim-immune-dram-bank-residency-governor)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/dram-residency/interface)
      (governor := ExecutionResidencyGovernorProto.)
      (dram-restore-admit? := exec-residency-current-dram-restore-admit?)
      (dram-reclaim-admit? := exec-residency-dram-reclaim-admit?)
      (offload-to-dram := emmu-seq-offload-to-dram)
      (reserve-for-restore := emmu-seq-reserve-for-restore)
      (trim-pool! := emmu-arena-dram-trim-pool!)
      (destroy-offload! := emmu-offload-seq-destroy!)
      (create-arena := emmu-arena-create-direct)
      (free-arena! := emmu-arena-free-direct!)
      (telemetry := execution-residency-telemetry-snapshot)))

(def (EnableEmmuKvDramResidency (inherited :~ object?))
  (.o (:: self inherited)
      (dram-residency := EmmuKvDramResidencyExports)))
