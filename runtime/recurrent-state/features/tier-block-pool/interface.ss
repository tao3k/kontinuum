;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(recurrent-state +tier-block-pool)` (`REQ-DELC-69`).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" TierBlockPoolFeatureContract)
        (only-in "./objects.ss" EnableTierBlockPool))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableTierBlockPool
  contract: TierBlockPoolFeatureContract)
