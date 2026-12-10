;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +distributed-protocol-bridge)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuDistributedProtocolBridgeFeatureContract)
        (only-in "./objects.ss" EnableEmmuDistributedProtocolBridge))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuDistributedProtocolBridge
  contract: EmmuDistributedProtocolBridgeFeatureContract)
