;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +vpt-megawave-live)` (ADR-0110).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuVptMegawaveLiveFeatureContract)
        (only-in "./objects.ss" EnableEmmuVptMegawaveLive))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuVptMegawaveLive
  contract: EmmuVptMegawaveLiveFeatureContract)
