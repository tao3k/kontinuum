;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(wave-compiler +gdn-chunk)` (ADR-0097).

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" WaveCompilerGdnChunkFeatureContract)
        (only-in "./objects.ss" EnableWaveCompilerGdnChunk))

(export Feature)

(.def Feature
  requires: '()
  implied-modules: '()
  refine: EnableWaveCompilerGdnChunk
  contract: WaveCompilerGdnChunkFeatureContract)
