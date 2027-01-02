;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +dual-view-isolation)`
;;; (`runtime/emmu-kv/features/dual-view-isolation/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EmuuDualViewIsolationIface)
  EmmuKvDualViewIsolationFeatureContract)

(interface EmuuDualViewIsolationIface
  (create-layout shared-prefix-len block-lengths)
  (retract-block! lay b)
  (restore-block! lay b)
  (set-audit-view! lay on?)
  (begin-think-span! lay start-pos)
  (close-think-span! lay end-pos retract?)
  (tombstone-branch-span! lay start-pos end-pos)
  (build-clause-filtered-cut src-arena src-seq peer-pool total-stamped-pos)
  (hydrate-clause-filtered-cut! dst-arena dst-seq peer-pool pkt))

(def EmmuKvDualViewIsolationFeatureContract
  (make-feature-scope-contract
    'emmu-kv/dual-view-isolation-feature
    'dual-view-isolation
    'emmu-kv-dual-view-isolation
    'emmu-kv-dual-view-ephemeral-think-and-clause-filtered-bitplane-cut
    required-export-slot: 'dual-view-isolation-iface))
