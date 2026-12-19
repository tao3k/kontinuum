;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +mcone-stratum)`.

(import (only-in :clan/poo/object .o object?)
        "types.ss"
        "scheduler.ss"
        "driver.ss")

(export DecodeMconeStratumExports
        EnableDecodeMconeStratum)

(def DecodeMconeStratumExports
  (.o (feature := 'structural-dag-mcone-stratum)
      (implementation := 'stratified-topological-hole-dag-scheduler-and-driver)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/mcone-stratum/interface)
      (scheduler := StructuralDagMconeScheduler.)
      (scheduler-iface := default-mcone-stratum-scheduler-iface)
      (telemetry := MconeStratumTelemetryCollector.)
      (compile-plan := compile-mcone-stratum-plan)
      (certify-independence := certify-mcone-stratum-independence)
      (exec-dag! := exec-stratified-mcone-dag!)
      (metrics-hash := mcone-stratum-metrics-hash)))

(def (EnableDecodeMconeStratum (inherited :~ object?))
  (.o (:: self inherited)
      (mcone-stratum := DecodeMconeStratumExports)))
