;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +distributed-protocol-bridge)`.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/distributed-protocol-bridge)

(export EmmuDistributedProtocolBridgeExports
        EnableEmmuDistributedProtocolBridge)

(def EmmuDistributedProtocolBridgeExports
  (.o (feature := 'distributed-protocol-bridge)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/distributed-protocol-bridge/interface)
      (distributed-protocol-bridge-caps := distributed-protocol-bridge-caps)
      (emmu-has-distributed-protocol-bridge? := emmu-has-distributed-protocol-bridge?)
      (make-distributed-protocol-bridge := make-distributed-protocol-bridge)
      (distributed-protocol-bridge-set-node-id! := distributed-protocol-bridge-set-node-id!)
      (distributed-protocol-bridge-register-session! := distributed-protocol-bridge-register-session!)
      (distributed-protocol-bridge-compute-fingerprint := distributed-protocol-bridge-compute-fingerprint)
      (distributed-protocol-bridge-probe-affinity! := distributed-protocol-bridge-probe-affinity!)
      (distributed-protocol-bridge-negotiate! := distributed-protocol-bridge-negotiate!)
      (distributed-protocol-bridge-validate-extension! := distributed-protocol-bridge-validate-extension!)
      (distributed-protocol-bridge-telemetry := distributed-protocol-bridge-telemetry)))

(def (EnableEmmuDistributedProtocolBridge (inherited :~ object?))
  (.o (:: self inherited)
      (distributed-protocol-bridge := EmmuDistributedProtocolBridgeExports)))
