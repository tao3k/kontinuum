;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +distributed-handoff-mesh)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/distributed-handoff-mesh)

(export EmmuDistributedHandoffMeshExports
        EnableEmmuDistributedHandoffMesh)

(def EmmuDistributedHandoffMeshExports
  (.o (feature := 'distributed-handoff-mesh)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/distributed-handoff-mesh/interface)
      (distributed-handoff-mesh-caps := distributed-handoff-mesh-caps)
      (emmu-has-distributed-handoff-mesh? := emmu-has-distributed-handoff-mesh?)
      (make-distributed-handoff-mesh := make-distributed-handoff-mesh)
      (distributed-handoff-mesh-node-hash := distributed-handoff-mesh-node-hash)
      (distributed-handoff-mesh-register-owned! := distributed-handoff-mesh-register-owned!)
      (distributed-handoff-mesh-session-epoch := distributed-handoff-mesh-session-epoch)
      (distributed-handoff-mesh-export! := distributed-handoff-mesh-export!)
      (distributed-handoff-mesh-accept! := distributed-handoff-mesh-accept!)
      (distributed-handoff-mesh-select-peer! := distributed-handoff-mesh-select-peer!)
      (distributed-handoff-mesh-telemetry := distributed-handoff-mesh-telemetry)))

(def (EnableEmmuDistributedHandoffMesh (inherited :~ object?))
  (.o (:: self inherited)
      (distributed-handoff-mesh := EmmuDistributedHandoffMeshExports)))
