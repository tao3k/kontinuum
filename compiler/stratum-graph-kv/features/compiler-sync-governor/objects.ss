;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Compiler.stratum-graph-kv` Feature (`+compiler-sync-governor`).

(import (only-in :clan/poo/object .def .o .mix)
        "../../compiler-sync-governor.ss")

(export
  compiler-sync-governor-feature
  EnableCompilerSyncGovernor)

(.def compiler-sync-governor-feature
  feature: 'compiler-sync-governor
  implementation: 'native-actor-sync-governed-compiler-epistemic-plane
  engine: CompilerSyncGovernorCoordinator.)

(def (EnableCompilerSyncGovernor scope)
  (.mix (.o compiler-sync-governor: compiler-sync-governor-feature)
        scope))
