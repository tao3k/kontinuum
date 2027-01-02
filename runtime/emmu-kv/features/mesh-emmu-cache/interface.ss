;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(emmu-kv +mesh-emmu-cache)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" EmmuKvMeshEmmuCacheFeatureContract)
        (only-in "./objects.ss" EnableEmmuKvMeshEmmuCache))

(export Feature)

(.def Feature
  requires: '(emmu-kv/spectral-basis)
  implied-modules: '()
  refine: EnableEmmuKvMeshEmmuCache
  contract: EmmuKvMeshEmmuCacheFeatureContract)
