;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +holographic-evolution)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuHolographicEvolutionFeatureContract)
        (only-in "./objects.ss" EnableEmmuHolographicEvolution))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuHolographicEvolution
  contract: EmmuHolographicEvolutionFeatureContract)
