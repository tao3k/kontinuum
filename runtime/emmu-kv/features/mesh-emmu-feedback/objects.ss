;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +mesh-emmu-feedback)`.

(import (only-in :clan/poo/object .o object?)
        "./feedback.ss")

(export EmmuKvMeshEmmuFeedbackExports
        EnableEmmuKvMeshEmmuFeedback)

(def EmmuKvMeshEmmuFeedbackExports
  (.o (feature := 'emmu-kv-mesh-emmu-feedback)
      (implementation := 'emmu-kv-closed-loop-cegar-feedback-and-interval-pruning)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/mesh-emmu-feedback/interface)
      (mesh-emmu-feedback-iface := (make-mesh-emmu-feedback-iface))
      (UnifiedMeshEmmuFeedback. := UnifiedMeshEmmuFeedback.)
      (open-feedback! := open-mesh-emmu-feedback!)
      (close-feedback! := close-mesh-emmu-feedback!)
      (absorb! := emmu-feedback-absorb!)
      (reject-rollback! := emmu-feedback-reject-rollback!)
      (super32-prune! := emmu-feedback-super32-prune!)
      (telemetry-alist := emmu-feedback-telemetry-alist)
      (contract-admitted? := mesh-emmu-feedback-contract-admitted?)))

(def (EnableEmmuKvMeshEmmuFeedback (inherited :~ object?))
  (.o (:: self inherited)
      (mesh-emmu-feedback := EmmuKvMeshEmmuFeedbackExports)))
