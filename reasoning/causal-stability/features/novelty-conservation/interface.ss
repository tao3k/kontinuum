;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(dynamical-stability +novelty-conservation)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" NoveltyConservationFeatureContract)
        (only-in "./objects.ss" EnableNoveltyConservationFeature))

(export Feature)

(.def Feature
  requires: '(causal-stability/budget-envelope)
  implied-modules: '()
  refine: EnableNoveltyConservationFeature
  contract: NoveltyConservationFeatureContract)
