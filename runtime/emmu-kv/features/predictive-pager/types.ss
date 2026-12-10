;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +predictive-pager)`
;;; (`runtime/emmu-kv/features/predictive-pager/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out PredictivePagerIface)
  EmmuKvPredictivePagerFeatureContract)

(interface PredictivePagerIface
  (benchmark! pager eids-u32 total-layers wave-tokens k-max)
  (topk-refine! bp x-f32 wave-tokens row-start row-count topk-cand)
  (contract-admitted? anon-bytes lookahead-layers mincore-after-pct
                      evicted-pages topk-p1-saving-pct plane0-recomp-ops
                      exact-argmax-matched full-wave-tokens
                      top1-parity-ppm nan-inf))

(def EmmuKvPredictivePagerFeatureContract
  (make-feature-scope-contract
    'emmu-kv/predictive-pager-feature
    'predictive-pager
    'emmu-kv-predictive-pager
    'emmu-kv-actor-predictive-lookahead-pager-and-topk-refinement
    required-export-slot: 'predictive-pager-iface))
