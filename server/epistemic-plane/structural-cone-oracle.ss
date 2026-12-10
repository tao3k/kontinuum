;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Thin leaf adapter for `(decode +structural-cone-spec)` causal cone oracle.
;;; Canonical single authority lives in
;;; `:tao3k/kontinuum/runtime/decode/features/structural-cone-spec/oracle`.

(import :tao3k/kontinuum/runtime/decode/features/structural-cone-spec/types
        :tao3k/kontinuum/runtime/decode/features/structural-cone-spec/oracle)

(export (import: :tao3k/kontinuum/runtime/decode/features/structural-cone-spec/types)
        (import: :tao3k/kontinuum/runtime/decode/features/structural-cone-spec/oracle))
