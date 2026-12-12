;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `+compiler-sync-governor`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" CompilerSyncGovernorFeatureScopeType)
        (only-in "./objects.ss" EnableCompilerSyncGovernor))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableCompilerSyncGovernor
  contract: CompilerSyncGovernorFeatureScopeType)
