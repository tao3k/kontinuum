;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +device-async-ffn)` (ADR-0107).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuMetalAsyncFfnFeatureContract)
        (only-in "./objects.ss" EnableEmmuMetalAsyncFfn))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuMetalAsyncFfn
  contract: EmmuMetalAsyncFfnFeatureContract)
