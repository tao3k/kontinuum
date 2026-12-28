;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(bitplane-dma +cxl-ub-chained-dma)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" CxlUbChainedDmaFeatureContract)
        (only-in "./objects.ss" EnableCxlUbChainedDmaFeature))

(export Feature)

(.def Feature
  requires: '(bitplane-dma/super32-scatter-gather)
  implied-modules: '()
  refine: EnableCxlUbChainedDmaFeature
  contract: CxlUbChainedDmaFeatureContract)
