;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Umbrella FFI Facade for Kontinuum's Minimal Hardware/OS Sidecar (ADR-0204).
;;; Re-exports strictly the OS process RSS probe (`csrc/ffi-platform.ss`).
;;; All BPE tokenization, UTF-8 codecs, models, engines, formats, and Metal
;;; evaluation live in pure Gerbil/Gambit Scheme (`runtime/inference-engine/`).

(import :tao3k/kontinuum/csrc/ffi-platform)

(export (import: :tao3k/kontinuum/csrc/ffi-platform))
