;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" FeatureContract)
        (only-in "./objects.ss" EnableFeature))
(export Feature)

(.def Feature
  requires: '(delimited-control/streaming-emit)
  implied-modules: '()
  refine: EnableFeature
  contract: FeatureContract)
