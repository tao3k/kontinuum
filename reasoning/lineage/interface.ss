;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Top-level Yuanxu module interface for `Reasoning.lineage`.
(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export Lineage (import: "types.ss") (import: "objects.ss"))

(.def Lineage
  identity: 'lineage
  tags: '(kontinuum
          kontinuum.layer.reasoning
          kontinuum.cap.lineage-abstraction
          kontinuum.cap.long-horizon-coordination)
  core:
  (.o admissions: (.o)
      scope-contract: LineageScopeType
      exports:
      (export-impl-slots impl.
        make-long-horizon-coordinator
        lh-coord-epoch
        lh-coord-summary
        make-lh-resumable-runtime))
  features: (.o))
