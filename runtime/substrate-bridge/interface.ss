;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical independent `Runtime.substrate-bridge` Yuanxu DI Module Interface (ADR-0097).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export SubstrateBridge
        (import: "types.ss")
        (import: "objects.ss"))

(.def SubstrateBridge
  identity: 'substrate-bridge
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.substrate-boundary)
  core: (.o admissions: (.o)
            scope-contract: SubstrateBridgeScopeType
            exports: SubstrateBridgeExports.)
  features: (.o))
