;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu-kv +dual-view-isolation)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuKvDualViewIsolationFeatureContract)
        (only-in "./objects.ss" EnableEmmuKvDualViewIsolation))

(export Feature)

(.def Feature
  requires: '(emmu-kv/kv-scope)
  implied-modules: '()
  refine: EnableEmmuKvDualViewIsolation
  contract: EmmuKvDualViewIsolationFeatureContract)
