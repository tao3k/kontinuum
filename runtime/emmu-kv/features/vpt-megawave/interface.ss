;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +vpt-megawave)` (ADR-0110).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuVptMegawaveFeatureContract)
        (only-in "./objects.ss" EnableEmmuVptMegawave))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuVptMegawave
  contract: EmmuVptMegawaveFeatureContract)
