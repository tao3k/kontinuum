;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature interface for `(emmu-kv +endogenous-self-gate)`.

(import (only-in :clan/poo/object .def)
        "./types.ss"
        "./objects.ss")

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuKvEndogenousSelfGate
  contract: EmmuKvEndogenousSelfGateFeatureContract)
