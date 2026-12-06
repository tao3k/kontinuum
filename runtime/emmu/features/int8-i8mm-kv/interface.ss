;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +int8-i8mm-kv)` (ADR-0102).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuInt8I8mmKvFeatureContract)
        (only-in "./objects.ss" EnableEmmuInt8I8mmKv))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuInt8I8mmKv
  contract: EmmuInt8I8mmKvFeatureContract)
