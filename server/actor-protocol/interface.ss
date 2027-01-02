;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Server.ActorProtocol`.

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export ActorProtocol
        (import: "types.ss")
        (import: "objects.ss"))

(.def ActorProtocol
  identity: 'actor-protocol
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.actor-protocol kontinuum.cap.staging-ring)
  core: (.o admissions: (.o)
            scope-contract: ActorProtocolScopeType
            exports:
            (export-impl-slots impl.
              ActorProtocolProto.
              ActorProtocolWithFeatures.
              actor-protocol-admissible?
              actor-protocol-enabled-features
              actor-protocol-feature-enabled?))
  features: '(epistemic-control bucket-zero-gossip staging-transport epistemic-federation))
