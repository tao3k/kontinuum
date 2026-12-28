;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(bitplane-dma +super32-scatter-gather)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" Super32ScatterGatherFeatureContract)
        (only-in "./objects.ss" EnableSuper32ScatterGatherFeature))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableSuper32ScatterGatherFeature
  contract: Super32ScatterGatherFeatureContract)
