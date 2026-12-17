;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +jacobi-lookahead)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeJacobiLookaheadFeatureContract)
        (only-in "./objects.ss" EnableDecodeJacobiLookahead))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableDecodeJacobiLookahead
  contract: DecodeJacobiLookaheadFeatureContract)
