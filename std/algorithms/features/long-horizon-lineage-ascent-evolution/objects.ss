;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?)
        "../../long-horizon-lineage-ascent-evolution.ss")

(export long-horizon-lineage-ascent-evolution-feature
        EnableLongHorizonLineageAscentEvolution)

(.def long-horizon-lineage-ascent-evolution-feature
  feature: 'long-horizon-lineage-ascent-evolution
  implementation: 'pure-gambit-zero-ffi-ceilings-19-to-21-long-horizon-triad
  (LongHorizonLineageAscentEvolution. := LongHorizonLineageAscentEvolution.)
  (lineage-horizon-create := lineage-horizon-create)
  (lineage-horizon-advance! := lineage-horizon-advance!)
  (lineage-horizon-seal-milestone! := lineage-horizon-seal-milestone!)
  (lineage-horizon-excise-dead-branch! := lineage-horizon-excise-dead-branch!)
  (ascent-fixpoint-create := ascent-fixpoint-create)
  (ascent-fixpoint-delta-admit! := ascent-fixpoint-delta-admit!)
  (ascent-fixpoint-advance-stratum! := ascent-fixpoint-advance-stratum!)
  (ascent-fixpoint-lineage-retract! := ascent-fixpoint-lineage-retract!)
  (evolution-governor-create := evolution-governor-create)
  (evolution-pareto-dominates? := evolution-pareto-dominates?)
  (evolution-governor-evaluate! := evolution-governor-evaluate!)
  (evolution-governor-advance-epoch! := evolution-governor-advance-epoch!))

(def (EnableLongHorizonLineageAscentEvolution (inherited :~ object?))
  (.o (:: self inherited)
      (long-horizon-lineage-ascent-evolution :=
        long-horizon-lineage-ascent-evolution-feature)))
