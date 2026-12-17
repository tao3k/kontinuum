;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(decode +spec-verify-lanes)`
;;; (`runtime/epistemic-collapse/features/spec-verify-lanes/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpecVerifyLanesIface)
  DecodeSpecVerifyLanesFeatureContract)

(interface SpecVerifyLanesIface
  (resolve-mask-outcome has-dfa? has-dfa-bs? has-base-m? has-inter? popcount)
  (waves-count)
  (reset-metrics!)
  (ensure-lanes! n)
  (fill-newest-first-hist! step-hist out-toks base step-i rev-hist))

(def DecodeSpecVerifyLanesFeatureContract
  (make-feature-scope-contract
    'decode/spec-verify-lanes-feature
    'spec-verify-lanes
    'decode-spec-verify-lanes
    'decode-per-lane-speculative-verification-scratch-and-pruning
    required-export-slot: 'spec-verify-lanes-iface))
