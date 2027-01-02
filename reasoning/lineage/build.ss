;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Reasoning.lineage`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("ascent-lineage-oracle"
        "causal-lineage-projection"
        "declarative-engine"
        "lineage-registry-contracts"
        "lineage-registry"
        "federated-lineage"
        "long-horizon-coordinator"
        "long-horizon-resumable-coordinator"
        "nonlinear-coupling-governor"
        "types"
        "objects"
        "interface")))
