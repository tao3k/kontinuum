;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compatibility SSOT facade re-exporting declarative Qwen Family
;;; `ModelGraphContract` prototypes from `:tao3k/kontinuum/profiles/inference/model-graph-families`.

(import (only-in :tao3k/kontinuum/profiles/inference/model-graph-families
                 QwenBase.
                 Qwen2Profile.
                 Qwen3Profile.
                 Qwen35Profile.
                 Qwen4Profile.))

(export QwenBase.
        Qwen2Profile.
        Qwen3Profile.
        Qwen35Profile.
        Qwen4Profile.)
