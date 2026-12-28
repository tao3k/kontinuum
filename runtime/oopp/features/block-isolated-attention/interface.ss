;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(oopp +block-isolated-attention)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" OoppBlockIsolatedAttentionFeatureContract)
        (only-in "./objects.ss" EnableOoppBlockIsolatedAttention))

(export Feature)

(.def Feature
  requires: '(oopp/prefill emmu-kv/dual-view-isolation)
  implied-modules: '()
  refine: EnableOoppBlockIsolatedAttention
  contract: OoppBlockIsolatedAttentionFeatureContract)
