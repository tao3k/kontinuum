;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +wavefront-runtime)`
;;; (`runtime/wavefront/features/wavefront-runtime/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out WavefrontRuntimeIface)
  DecodeWavefrontRuntimeFeatureContract)

(interface WavefrontRuntimeIface
  (run-range! sw eids-u32 wts-f32 k-max k-min tau-milli max-cold align-mode))

(def DecodeWavefrontRuntimeFeatureContract
  (make-feature-scope-contract
    'decode/wavefront-runtime-feature
    'wavefront-runtime
    'decode-wavefront-runtime
    'decode-aot-scheme-moe-wavefront-scheduler-runtime
    required-export-slot: 'wavefront-runtime-iface))
