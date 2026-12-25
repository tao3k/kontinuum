;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +endogenous-self-gate)`.

(import (only-in :clan/poo/object .o object?)
        "./controller.ss")

(export EmmuKvEndogenousSelfGateExports
        EnableEmmuKvEndogenousSelfGate)

(def EmmuKvEndogenousSelfGateExports
  (.o (feature := 'emmu-kv-endogenous-self-gate)
      (implementation := 'emmu-kv-endogenous-self-gated-epistemic-runtime-controller)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/endogenous-self-gate/interface)
      (endogenous-self-gate-iface := (make-endogenous-self-gate-iface))
      (self-gate! := endogenous-self-gate!)
      (contract-admitted? := mesh-runtime-contract-admitted?)))

(def (EnableEmmuKvEndogenousSelfGate (inherited :~ object?))
  (.o (:: self inherited)
      (endogenous-self-gate := EmmuKvEndogenousSelfGateExports)))
