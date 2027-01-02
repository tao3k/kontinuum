;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +federated-fabric)`.
;;; Publishes the single-authority EMMU federated fabric coordinator completing
;;; total zero-raw-mutex convergence across `runtime/` natively on Gerbil Actor
;;; and `:std/sync`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/residency/federated-fabric)

(export EmmuFederatedFabricExports
        EnableEmmuFederatedFabric)

(def EmmuFederatedFabricExports
  (.o (feature := 'emmu-single-authority-federated-fabric)
      (implementation := 'emmu-native-sync-federated-fabric)
      (library := 'tao3k/kontinuum/runtime/residency/features/federated-fabric/interface)
      (coordinator := EmmuFederatedFabricCoordinator.)
      (regime-guarded? := federated-fabric-regime-guarded?)
      (active-caps := federated-fabric-active-caps)
      (boundary-admissible? := federated-fabric-boundary-admissible?)
      (make-checkpoint-store := federated-fabric-make-checkpoint-store)
      (make-reconciler := federated-fabric-make-reconciler)
      (make-topology-governor := federated-fabric-make-topology-governor)
      (make-bloom-mesh := federated-fabric-make-bloom-mesh)
      (make-protocol-bridge := federated-fabric-make-protocol-bridge)
      (make-silicon-bank := federated-fabric-make-silicon-bank)
      (make-wave-registry := federated-fabric-make-wave-registry)
      (make-streaming-registry := federated-fabric-make-streaming-registry)))

(def (EnableEmmuFederatedFabric (inherited :~ object?))
  (.o (:: self inherited)
      (federated-fabric := EmmuFederatedFabricExports)))
