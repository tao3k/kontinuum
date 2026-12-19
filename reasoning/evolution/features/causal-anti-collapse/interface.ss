;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Declaration for Top-Level `(evolution +causal-anti-collapse)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" CausalAntiCollapseFeatureContract)
        (only-in "./objects.ss" EnableCausalAntiCollapse))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableCausalAntiCollapse
  contract: CausalAntiCollapseFeatureContract)
