;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export MvpPhase0)

(.def MvpPhase0
  identity: 'mvp-phase0
  tags: '(kontinuum
          kontinuum.layer.scenario
          kontinuum.phase0)
  core:
  (.o admissions: (.o)
      scope-contract: MvpPhase0ScopeType
      exports:
      (.o run-phase0-verification: impl.run-phase0-verification))
  features: (.o))
