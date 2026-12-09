;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Interface for `+epistemic-silicon-synthesis`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EsjsFeatureScopeType)
        (only-in "./objects.ss" EnableEpistemicSiliconSynthesis))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEpistemicSiliconSynthesis
  contract: EsjsFeatureScopeType)
