;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.lineage`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("ascent-lineage-oracle"
        "lineage-registry"
        "federated-lineage"
        "declarative-engine"
        "long-horizon-coordinator"
        "long-horizon-resumable-coordinator"
        "causal-lineage-bridge"
        "nonlinear-coupling-governor")))
