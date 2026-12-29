;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Canonical independent `Runtime.substrate-actuators` Yuanxu DI Module Interface (ADR-0097).

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss")

(export SubstrateActuators
        (import: "types.ss")
        (import: "objects.ss"))

(.def SubstrateActuators
  identity: 'substrate-actuators
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.cap.substrate-boundary)
  core: (.o admissions: (.o)
            scope-contract: SubstrateActuatorsScopeType
            exports: SubstrateActuatorsExports.)
  features: (.o))
