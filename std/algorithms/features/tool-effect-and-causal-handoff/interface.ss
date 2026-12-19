;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" ToolEffectAndCausalHandoffFeatureScopeType)
        (only-in "./objects.ss" EnableToolEffectAndCausalHandoff))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableToolEffectAndCausalHandoff
  contract: ToolEffectAndCausalHandoffFeatureScopeType)
