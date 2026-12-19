;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Declarative Yuanxu Build role for `Kernel.tile-crucible`.
(import (only-in :clan/poo/object .def .o))

(.def Build
  defbuild-script:
  (.o spec:
      '("formal-cas"
        "crucible"
        "macros"
        "crystallize"
        "wave-boundary"
        "wave-schedule-solver"
        "kda-stability-and-replay-gate"
        "llm-feedback"
        "hardware-timing"
        "wave-timing"
        "residency-tier-timing"
        "platform-bridge"
        "presets"
        "hardware-calibration"
        "catalog-persistence"
        "egraph-cps-mimo-crucible"
        "silicon-crucible-helpers"
        "cps-egraph-silicon-crucible"
        "mimo-annihilation-silicon-crucible"
        "types"
        "objects"
        "interface")))
