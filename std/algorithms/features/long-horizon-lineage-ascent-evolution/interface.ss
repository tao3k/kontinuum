;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" LongHorizonLineageAscentEvolutionFeatureScopeType)
        (only-in "./objects.ss" EnableLongHorizonLineageAscentEvolution))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableLongHorizonLineageAscentEvolution
  contract: LongHorizonLineageAscentEvolutionFeatureScopeType)
