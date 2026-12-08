;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Umbrella FFI Facade for Kontinuum's Hardware-Only C11 Engine ABI (ADR-0189).
;;; Re-exports surviving hardware/engine modules transparently:
;;;   - `:tao3k/kontinuum/csrc/ffi-platform` (OS RSS/RAM probes, Metal PSO/cap actuators)
;;;   - `:tao3k/kontinuum/csrc/ffi-engine`   (registry, models, engine, tokenizer, sampler)
;;;   - `:tao3k/kontinuum/csrc/ffi-looped`   (mmap weights, plan bytecode, WBT, layer-slice)
;;;
;;; Excised from C/FFI into pure Gerbil/Gambit Scheme (`runtime/emmu-kv/`):
;;;   `ffi-arena.ss`, `ffi-idwr-emmu.ss`, `ffi-vpt-megawave.ss`,
;;;   `ffi-convergence-zerospill-wave.ss`, `ffi-unified-end-to-end-wave.ss`,
;;;   `ffi-tiered-pyramid-ring.ss`, `ffi-superwave.ss`,
;;;   `ffi-escape-residency-wave.ss`, `ffi-ctx-governed-wave.ss`,
;;;   `ffi-graded-sparse-serving.ss`.

(import :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped)

(export (import: :tao3k/kontinuum/csrc/ffi-platform)
        (import: :tao3k/kontinuum/csrc/ffi-engine)
        (import: :tao3k/kontinuum/csrc/ffi-looped))
