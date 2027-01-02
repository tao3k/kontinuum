;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export BootstrapBaseline)

(.def BootstrapBaseline
  identity: 'bootstrap-baseline
  tags: '(kontinuum
          kontinuum.layer.scenario
          kontinuum.baseline)
  core:
  (.o admissions: (.o)
      scope-contract: BootstrapBaselineScopeType
      exports:
      (export-impl-slots impl.
        run-phase0-verification))
  features: (.o))
