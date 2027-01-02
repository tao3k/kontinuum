;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +bitplane-pager)`.

(import (only-in :clan/poo/object .o object?)
        "./pager.ss")

(export EmmuKvBitplanePagerExports
        EnableEmmuKvBitplanePager)

(def EmmuKvBitplanePagerExports
  (.o (feature := 'emmu-kv-bitplane-pager)
      (implementation := 'emmu-kv-precision-bitplane-pager-and-residual-upgrade)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/bitplane-pager/interface)
      (bitplane-pager-iface := (make-bitplane-pager-iface))
      (BitplanePager. := BitplanePager.)
      (default-worker-threads := default-bitplane-worker-threads)
      (split-gguf-tensor! := bitplane-split-gguf-tensor!)
      (split-from-index! := bitplane-split-from-index!)
      (open-pager! := open-bitplane-pager!)
      (close-pager! := close-bitplane-pager!)
      (matmul-plane0! := bitplane-matmul-plane0!)
      (upgrade-plane1! := bitplane-upgrade-plane1!)
      (ref-q4-0-matmul! := bitplane-ref-q4-0-matmul!)
      (contract-admitted? := bitplane-5d-contract-admitted?)))

(def (EnableEmmuKvBitplanePager (inherited :~ object?))
  (.o (:: self inherited)
      (bitplane-pager := EmmuKvBitplanePagerExports)))
