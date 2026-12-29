;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical Yuanxu Module Interface for `Server.Wire` (`server/wire/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))

(export Wire
        (import: "types.ss")
        (import: "objects.ss"))

(.def Wire
  identity: 'wire
  tags: '(kontinuum kontinuum.layer.server kontinuum.cap.wire-codec)
  core: (.o admissions: (.o)
            scope-contract: WireScopeType
            exports:
            (export-impl-slots impl.
              WireProto.
              WireWithFeatures.
              wire-plane-admissible?
              wire-enabled-features
              wire-feature-enabled?))
  features: '(token-codec route-dispatch http-framework))
