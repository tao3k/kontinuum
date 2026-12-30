;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Types & `:std/interface` Contract for
;;; `(inference-engine +cuda)`
;;; (`runtime/inference-engine/features/cuda/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CudaFeatureIface)
  CudaFeatureContract
  (struct-out cuda-compound-serve-receipt)
  (struct-out cuda-policy-recert-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(interface CudaFeatureIface
  (probe-silicon dev)
  (plan-overvram-residency vram-bytes fixed-bytes n-layers layer-bytes pin-req headroom-permille)
  (plan-host-pinned host-ram-bytes streamed-layers layer-bytes host-pin-req headroom-permille)
  (select-adaptive-prefill-path caps hidden-dim chunk-m)
  (make-spec-tree-plan tok-ids parents)
  (select-tree-winner plan preds)
  (propose-spec-tree drafter cur-tok remaining max-nodes)
  (propose-overvram-draft drafter cur-tok remaining)
  (recertify-policy! obl-handle new-max-tree-nodes new-max-overvram-m new-c-ffi-cap new-replay-cap)
  (compound-multiturn-tree-serve! bank tctx drafter full-prompt dred-epoch
                                  max-new-tokens save-prefix-len force-path max-nodes)
  (overvram-autonomous-generate! eng drafter first-tok pos0 max-new-tokens async-stream? use-vce?)
  (multisess-graph-slot-for-b b)
  (openai-format-sse-chunk req-id model content finish-reason)
  (openai-serve-batch! mctx pfx-seq reqs tok->piece use-graph?))

(def CudaFeatureContract
  (make-feature-scope-contract
    'inference-engine/cuda-feature
    'cuda
    'inference-engine-cuda
    'zero-hardcoding-cuda-shannon-acceleration-feature
    required-export-slot: 'cuda-iface))

(defstruct cuda-compound-serve-receipt
  ((turn-status                 : :symbol)
   (prefix-hit?                 : :boolean)
   (skipped-prefix-toks         : :fixnum)
   (prefill-routes              : :list)
   (end-pos                     : :fixnum)
   (tokens-generated            : :fixnum)
   (waves-m1                    : :fixnum)
   (waves-tree                  : :fixnum)
   (multi-branch-rescues        : :fixnum)
   (zero-replay-commits         : :fixnum)
   (kv-compactions              : :fixnum)
   (replay-fallbacks            : :fixnum)
   (mean-accepted-per-tree-wave : :flonum)
   (dred-epoch                  : :fixnum)
   (dred-invalidations          : :fixnum)
   (ttft-ms                     : :flonum)
   (decode-ms                   : :flonum)
   (total-e2e-ms                : :flonum)
   (decode-tok-per-sec          : :flonum)
   (e2e-tok-per-sec             : :flonum))
  id: tao3k/kontinuum/runtime/inference-engine/features/cuda#cuda-compound-serve-receipt
  transparent: #t
  final: #t)

(defstruct cuda-policy-recert-receipt
  ((admitted?           : :boolean)
   (pending-mask        : :fixnum)
   (cached-proofs-count : :fixnum)
   (max-tree-nodes      : :fixnum)
   (max-overvram-m      : :fixnum)
   (c-ffi-cap           : :fixnum)
   (replay-cap          : :fixnum))
  id: tao3k/kontinuum/runtime/inference-engine/features/cuda#cuda-policy-recert-receipt
  transparent: #t
  final: #t)
