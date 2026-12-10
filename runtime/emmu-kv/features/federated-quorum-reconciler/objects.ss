;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +federated-quorum-reconciler)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/federated-quorum-reconciler)

(export EmmuFederatedQuorumReconcilerExports
        EnableEmmuFederatedQuorumReconciler)

(def EmmuFederatedQuorumReconcilerExports
  (.o (feature := 'federated-quorum-reconciler)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/federated-quorum-reconciler/interface)
      (federated-quorum-reconciler-caps := federated-quorum-reconciler-caps)
      (emmu-has-federated-quorum-reconciler? := emmu-has-federated-quorum-reconciler?)
      (make-federated-quorum-reconciler := make-federated-quorum-reconciler)
      (federated-reconciler-plan-evacuation! := federated-reconciler-plan-evacuation!)
      (federated-reconciler-reconcile-split-brain! := federated-reconciler-reconcile-split-brain!)
      (federated-reconciler-session-quarantined? := federated-reconciler-session-quarantined?)
      (federated-reconciler-clear-quarantine! := federated-reconciler-clear-quarantine!)
      (federated-reconciler-register-stream! := federated-reconciler-register-stream!)
      (federated-reconciler-append-stream-chunk! := federated-reconciler-append-stream-chunk!)
      (federated-reconciler-compute-reattach-seal := federated-reconciler-compute-reattach-seal)
      (federated-reconciler-verify-reattach-seal := federated-reconciler-verify-reattach-seal)
      (federated-reconciler-validate-stream-reattach! := federated-reconciler-validate-stream-reattach!)
      (federated-reconciler-telemetry := federated-reconciler-telemetry)))

(def (EnableEmmuFederatedQuorumReconciler (inherited :~ object?))
  (.o (:: self inherited)
      (federated-quorum-reconciler := EmmuFederatedQuorumReconcilerExports)))
