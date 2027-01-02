;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Public Interface for `Runtime.InferenceContext` Feature (`+memory-bench`).

(import (only-in :clan/poo/object .def)
        "./objects.ss")

(export Feature
        (import: "./objects.ss"))

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableMemoryBench)
