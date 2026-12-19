;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +federated-bloom-inventory)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/federated-bloom-inventory)

(export EmmuFederatedBloomInventoryExports
        EnableEmmuFederatedBloomInventory)

(def EmmuFederatedBloomInventoryExports
  (.o (feature := 'federated-bloom-inventory)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/federated-bloom-inventory/interface)
      (substrate-federated-bloom-capabilities := substrate-federated-bloom-capabilities)
      (substrate-has-federated-bloom-inventory? := substrate-has-federated-bloom-inventory?)
      (emmu-bloom-empty-hex := emmu-bloom-empty-hex)
      (emmu-bloom-insert-prefix := emmu-bloom-insert-prefix)
      (emmu-bloom-contains-prefix? := emmu-bloom-contains-prefix?)
      (emmu-bloom-merge-or := emmu-bloom-merge-or)
      (emmu-bloom-overlap-bits := emmu-bloom-overlap-bits)
      (emmu-bloom-popcount-bits := emmu-bloom-popcount-bits)
      (compute-emmu-gossip-seal := compute-emmu-gossip-seal)
      (verify-emmu-gossip-seal? := verify-emmu-gossip-seal?)
      (emmu-admit-gossip-digest := emmu-admit-gossip-digest)
      (emmu-plan-replica-prewarm := emmu-plan-replica-prewarm)
      (make-federated-bloom-inventory-mesh := make-federated-bloom-inventory-mesh)
      (federated-bloom-mesh-register-local-prefix! := federated-bloom-mesh-register-local-prefix!)
      (federated-bloom-mesh-local-digest := federated-bloom-mesh-local-digest)
      (federated-bloom-mesh-ingest-gossip! := federated-bloom-mesh-ingest-gossip!)
      (federated-bloom-mesh-discover-peers := federated-bloom-mesh-discover-peers)
      (federated-bloom-mesh-plan-prewarm! := federated-bloom-mesh-plan-prewarm!)
      (federated-bloom-mesh-commit-replica-prefix! := federated-bloom-mesh-commit-replica-prefix!)
      (federated-bloom-mesh-telemetry := federated-bloom-mesh-telemetry)))

(def (EnableEmmuFederatedBloomInventory (inherited :~ object?))
  (.o (:: self inherited)
      (federated-bloom-inventory := EmmuFederatedBloomInventoryExports)))
