;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +request-cascade)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./cascade.ss")

(export make-request-cascade-iface
        ResidencyRequestCascadeExports
        EnableResidencyRequestCascade)

(defstruct request-cascade-adapter () final: #t)
(defmethod {stage-id->symbol request-cascade-adapter}
  (lambda (_self sid) (cascade-stage-id->symbol sid)))
(defmethod {select-stage request-cascade-adapter}
  (lambda (_self sf-eligible? sf-hit? memo-avail prompt-tokens peer-match-blocks victim-queue-depth)
    (select-cluster-cascade-stage
      sf-eligible?: sf-eligible?
      sf-hit?: sf-hit?
      memo-avail: memo-avail
      prompt-tokens: prompt-tokens
      peer-match-blocks: peer-match-blocks
      victim-queue-depth: victim-queue-depth)))

(def (make-request-cascade-iface)
  (RequestCascadeIface (make-request-cascade-adapter)))

(def ResidencyRequestCascadeExports
  (.o (feature := 'residency-request-cascade)
      (implementation := 'residency-single-flight-memo-tree-and-request-cascade)
      (library := 'tao3k/kontinuum/runtime/residency/features/request-cascade/interface)
      (request-cascade-iface := (make-request-cascade-iface))
      (cascade-stage-id->symbol := cascade-stage-id->symbol)
      (select-cluster-cascade-stage := select-cluster-cascade-stage)
      (cluster-cascade-plan := cluster-cascade-plan)
      (cluster-cascade-dispatch-local! := cluster-cascade-dispatch-local!)))

(def (EnableResidencyRequestCascade (inherited :~ object?))
  (.o (:: self inherited)
      (request-cascade := ResidencyRequestCascadeExports)))
