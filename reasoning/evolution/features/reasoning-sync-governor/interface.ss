;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `+reasoning-sync-governor`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" ReasoningSyncGovernorFeatureScopeType)
        (only-in "./objects.ss" EnableReasoningSyncGovernor))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableReasoningSyncGovernor
  contract: ReasoningSyncGovernorFeatureScopeType)
