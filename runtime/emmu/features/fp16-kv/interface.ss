;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu +fp16-kv)` (ADR-0101).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuFp16KvFeatureContract)
        (only-in "./objects.ss" EnableEmmuFp16Kv))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableEmmuFp16Kv
  contract: EmmuFp16KvFeatureContract)
