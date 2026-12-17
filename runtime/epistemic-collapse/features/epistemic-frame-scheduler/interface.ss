;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +epistemic-frame-scheduler)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeEpistemicFrameSchedulerFeatureContract)
        (only-in "./objects.ss" EnableDecodeEpistemicFrameScheduler))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableDecodeEpistemicFrameScheduler
  contract: DecodeEpistemicFrameSchedulerFeatureContract)
