;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +strat-gdn)` (ADR-0097).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuStratGdnFeatureContract)
        (only-in "./objects.ss" EnableEmmuStratGdn))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuStratGdn
  contract: EmmuStratGdnFeatureContract)
