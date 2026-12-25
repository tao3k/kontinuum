;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +fault-elevator)` (ADR-0191).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(export EmmuFaultElevatorExports
        EnableEmmuFaultElevator)

(def EmmuFaultElevatorExports
  (.o (feature := 'fault-elevator)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/fault-elevator/interface)
      (elevator-mixin := FaultElevatorMixin.)
      (short-circuit-emmu := ShortCircuitEmmu.)
      (make-instance := make-short-circuit-emmu-instance)))

(def (EnableEmmuFaultElevator (inherited :~ object?))
  (.o (:: self inherited)
      (fault-elevator := EmmuFaultElevatorExports)))
