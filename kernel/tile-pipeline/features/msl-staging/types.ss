;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed Yuanxu Feature scope contract for `(tile-pipeline +msl-staging)`.

(import (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export TilePipelineMslStagingFeatureContract)

(def TilePipelineMslStagingFeatureContract
  (make-feature-scope-contract
    'tile-pipeline/msl-staging-feature
    'msl-staging
    'tile-pipeline-msl-staging
    'tile-pipeline-homoiconic-msl-and-cross-backend-staging))
