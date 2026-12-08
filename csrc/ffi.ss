;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Umbrella FFI Facade for Kontinuum's Minimal Hardware/OS Sidecar (ADR-0198).
;;; Re-exports strictly the surviving hardware/OS sidecar modules:
;;;   - `:tao3k/kontinuum/csrc/ffi-platform` (OS RSS probe, Metal PSO/cap actuators)
;;;   - `:tao3k/kontinuum/csrc/ffi-engine`   (stateless BPE tokenizer & UTF-8)

(import :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/csrc/ffi-engine)

(export (import: :tao3k/kontinuum/csrc/ffi-platform)
        (import: :tao3k/kontinuum/csrc/ffi-engine))
