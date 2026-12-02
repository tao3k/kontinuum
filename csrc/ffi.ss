;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Umbrella FFI Facade for Kontinuum's Unified C11 Engine ABI (ADR-0002,
;;; ADR-0006, ADR-0009, ADR-0013 Stage 1B).
;;; Re-exports domain-pure modules transparently so every caller imports only
;;; `:tao3k/kontinuum/csrc/ffi`:
;;;   - `:tao3k/kontinuum/csrc/ffi-platform` (OS/HW taxonomy, CPU SIMD, Metal PSO eval)
;;;   - `:tao3k/kontinuum/csrc/ffi-arena`    (COW slab arena, DRAM dedup pool, ring, bitset, DFA, radix, PLAS)
;;;   - `:tao3k/kontinuum/csrc/ffi-engine`   (registry, models, engine, tokenizer, spec, lineage, sampler)
;;;   - `:tao3k/kontinuum/csrc/ffi-looped`   (mmap weights, decoupled SSM pool, looped self-spec & dynamic depth)
;;;   - `:tao3k/kontinuum/csrc/ffi-verify`   (conformance verifiers, microbenchmarks, E2E fixture emitters)

(import :tao3k/kontinuum/csrc/ffi-platform
        :tao3k/kontinuum/csrc/ffi-arena
        :tao3k/kontinuum/csrc/ffi-engine
        :tao3k/kontinuum/csrc/ffi-looped
        :tao3k/kontinuum/csrc/ffi-verify)

(export (import: :tao3k/kontinuum/csrc/ffi-platform)
        (import: :tao3k/kontinuum/csrc/ffi-arena)
        (import: :tao3k/kontinuum/csrc/ffi-engine)
        (import: :tao3k/kontinuum/csrc/ffi-looped)
        (import: :tao3k/kontinuum/csrc/ffi-verify))
