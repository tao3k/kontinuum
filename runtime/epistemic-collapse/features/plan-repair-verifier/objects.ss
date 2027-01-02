;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(decode +plan-repair-verifier)`.

(import (only-in :clan/poo/object .o object?)
        "./repair.ss"
        "./verifier.ss")

(export DecodePlanRepairVerifierExports
        EnableDecodePlanRepairVerifier)

(def DecodePlanRepairVerifierExports
  (.o (feature := 'decode-plan-repair-verifier)
      (implementation := 'contextual-bitset-plan-repair-and-parallel-program-verifier)
      (library := 'tao3k/kontinuum/runtime/epistemic-collapse/features/plan-repair-verifier/interface)
      (plan-repair-iface := (make-plan-repair-iface))
      (program-verifier-iface := (make-program-verifier-iface))
      (apply-repair-bans! := apply-repair-bans!)
      (build-digit-token-table := build-digit-token-table)
      (apply-contextual-digit-mask! := apply-contextual-digit-mask!)
      (build-repair-receipt-obj := build-repair-receipt-obj)
      (verify-single-candidate := verify-single-candidate)
      (verify-candidates-parallel! := verify-candidates-parallel!)
      (program-verifier-metrics := program-verifier-metrics)))

(def (EnableDecodePlanRepairVerifier (inherited :~ object?))
  (.o (:: self inherited)
      (plan-repair-verifier := DecodePlanRepairVerifierExports)))
