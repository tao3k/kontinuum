;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compatibility SSOT facade re-exporting declarative Gemma Family
;;; `ModelGraphContract` prototypes from `:tao3k/kontinuum/profiles/inference/model-graph-families`.

(import (only-in :tao3k/kontinuum/profiles/inference/model-graph-families
                 GemmaBase.
                 Gemma4Profile.))

(export GemmaBase.
        Gemma4Profile.)
