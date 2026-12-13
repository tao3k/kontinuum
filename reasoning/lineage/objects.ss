;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Yuanxu `objects` role for `Reasoning.lineage` (Lineage Abstraction Layer).
;;; Sub-module compilation order is declared in `reasoning/lineage/build.ss`;
;;; this module exposes only the core bindings required by `LineageScopeType`.
(import (only-in "long-horizon-coordinator.ss"
                 make-long-horizon-coordinator
                 lh-coord-epoch
                 lh-coord-step!
                 lh-coord-seal-milestone!
                 lh-coord-summary)
        (only-in "long-horizon-resumable-coordinator.ss"
                 make-lh-resumable-runtime))

(export make-long-horizon-coordinator
        lh-coord-epoch
        lh-coord-step!
        lh-coord-seal-milestone!
        lh-coord-summary
        make-lh-resumable-runtime)
