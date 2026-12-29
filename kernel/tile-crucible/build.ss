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
        "wave-schedule-solver"
        "wave-boundary"
        "kda-stability-and-replay-gate"
        "llm-feedback"
        "hardware-timing"
        "wave-timing"
        "residency-tier-timing"
        "platform-adaptation"
        "presets"
        "hardware-calibration"
        "catalog-persistence"
        "egraph-cps-mimo-crucible"
        "silicon-crucible-helpers"
        "cps-egraph-silicon-crucible"
        "mimo-annihilation-silicon-crucible"
        "operator-spec-proto"
        "s-tile-lang-operator-specs"
        "s-tile-lang-metal-coupled-spec"
        "s-tile-lang-superwave-specs"
        "s-tile-lang-joint-arena-spec"
        "s-tile-lang-shannon-metal-codecs"
        "s-tile-lang-shannon-metal-spec"
        "s-tile-lang-crystallize"
        "s-tile-lang-champion-registry"
        "s-tile-lang-champion-hotbind"
        "parallel-silicon-wave"
        "types"
        "objects"
        "interface")))
