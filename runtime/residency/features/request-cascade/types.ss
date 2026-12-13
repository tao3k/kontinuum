;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(residency +request-cascade)`.

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out RequestCascadeIface)
  ResidencyRequestCascadeFeatureContract)

(interface RequestCascadeIface
  (stage-id->symbol sid)
  (select-stage sf-eligible? sf-hit? memo-avail prompt-tokens peer-match-blocks victim-queue-depth))

(def ResidencyRequestCascadeFeatureContract
  (make-feature-scope-contract
    'residency/request-cascade-feature
    'request-cascade
    'residency-request-cascade
    'residency-single-flight-memo-tree-and-request-cascade))
