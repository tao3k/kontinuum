;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +epistemic-mmu)`
;;; (`runtime/emmu-kv/features/epistemic-mmu/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EpistemicMmuIface)
  (interface-out EpistemicMmuWorkflowIface)
  EmmuKvEpistemicMmuFeatureContract)

(interface EpistemicMmuIface
  (arena-create capacity)
  (arena-close! a)
  (arena-planes-disjoint? a)
  (domain-from-kv-scope kv-scope)
  (split-merkle domain-tag spine-bytes body-bytes prev-h-spine)
  (shadow-price prefill-flops-k verified-work-us bytes graph-decay-sum)
  (crc32c buf)
  (super32-create capacity-blocks head-dim)
  (super32-close! s)
  (frame-valid? f)
  (frame->sexp f)
  (sexp->frame sexp)
  (resolve-policy-proto prof)
  (project-model-policy prof policy-override))

(interface EpistemicMmuWorkflowIface
  (cst-from-plain-text domain-tag chunks toks-per-chunk)
  (cst-diff-and-plan old-root new-root)
  (plan-host-residency prof host-ram-bytes policy-override)
  (agent-id-valid? s)
  (agent-request-valid? req)
  (agent-request->sexp req)
  (sexp->agent-request sx))

(def EmmuKvEpistemicMmuFeatureContract
  (make-feature-scope-contract
    'emmu-kv/epistemic-mmu-feature
    'epistemic-mmu
    'emmu-kv-epistemic-mmu
    'emmu-kv-unified-epistemic-mmu-arena-frame-and-policy
    required-export-slot: 'epistemic-mmu-iface))
