;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(oopp +prefill)`
;;; (`runtime/oopp/features/prefill/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out OoppPrefillFeatureIface)
  OoppPrefillFeatureContract)

(interface OoppPrefillFeatureIface
  (make-scheduler chunk-tokens max-layers)
  (plan-chunk wave-id phase arrival-priority prompt-offset batch-tokens chunk-tokens commit-len retention-bps read-only?)
  (slice-prompt-into-chunks sched total-tokens arrival-priority)
  (sort-waves-out-of-order waves))

(def OoppPrefillFeatureContract
  (make-feature-scope-contract
    'oopp/prefill-feature
    'prefill
    'oopp-prefill-feature
    'oopp-out-of-order-pyramidal-chunk-prefill
    required-export-slot: 'prefill-iface))
