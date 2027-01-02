;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +bitplane-pager)`
;;; (`runtime/emmu-kv/features/bitplane-pager/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out BitplanePagerIface)
  EmmuKvBitplanePagerFeatureContract)

(interface BitplanePagerIface
  (default-worker-threads)
  (split-gguf-tensor! gguf-path tensor-name kbp-path)
  (split-from-index! gidx tensor-name kbp-path)
  (open-pager! kbp-path)
  (close-pager! bp)
  (matmul-plane0! bp x-f32 wave-tokens row-start row-count)
  (upgrade-plane1! bp x-f32 dirty-mask-u32 wave-tokens row-start row-count io-y-f32)
  (ref-q4-0-matmul! gguf-path tensor-name x-f32 wave-tokens row-start row-count))

(def EmmuKvBitplanePagerFeatureContract
  (make-feature-scope-contract
    'emmu-kv/bitplane-pager-feature
    'bitplane-pager
    'emmu-kv-bitplane-pager
    'emmu-kv-precision-bitplane-pager-and-residual-upgrade
    required-export-slot: 'bitplane-pager-iface))
