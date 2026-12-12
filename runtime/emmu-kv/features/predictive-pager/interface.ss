;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu-kv +predictive-pager)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuKvPredictivePagerFeatureContract)
        (only-in "./objects.ss" EnableEmmuKvPredictivePager))

(export Feature)

(.def Feature
  requires: '(emmu-kv/bitplane-pager)
  implied-modules: '()
  refine: EnableEmmuKvPredictivePager
  contract: EmmuKvPredictivePagerFeatureContract)
