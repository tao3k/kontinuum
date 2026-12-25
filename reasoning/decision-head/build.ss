;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.decision-head`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("decision-head-core"
        "decision-head"
        "decision-head-backend-profiles"
        "decision-head-backend"
        "types"
        "objects"
        "interface")))
