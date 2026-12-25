;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +semantic-repair-actor)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./actor.ss")

(export make-semantic-repair-actor-iface
        ResidencySemanticRepairActorExports
        EnableResidencySemanticRepairActor)

(defstruct semantic-repair-actor-adapter () final: #t)
(defmethod {has-scheduler-exclusive? semantic-repair-actor-adapter}
  (lambda (_self st) (has-scheduler-exclusive? st)))
(defmethod {has-scheduler-wave-quantum? semantic-repair-actor-adapter}
  (lambda (_self st) (has-scheduler-wave-quantum? st)))
(defmethod {has-active-vm-programs? semantic-repair-actor-adapter}
  (lambda (_self st) (has-active-vm-programs? st)))

(def (make-semantic-repair-actor-iface)
  (SemanticRepairActorIface (make-semantic-repair-actor-adapter)))

(def ResidencySemanticRepairActorExports
  (.o (feature := 'residency-semantic-repair-actor)
      (implementation := 'residency-delimited-continuation-dfa-cow-semantic-repair-actor)
      (library := 'tao3k/kontinuum/runtime/residency/features/semantic-repair-actor/interface)
      (semantic-repair-actor-iface := (make-semantic-repair-actor-iface))
      (run-continuation-dfa-cow-repair! := run-continuation-dfa-cow-repair!)
      (enqueue-scheduler-exclusive! := enqueue-scheduler-exclusive!)
      (enqueue-scheduler-wave-quantum! := enqueue-scheduler-wave-quantum!)))

(def (EnableResidencySemanticRepairActor (inherited :~ object?))
  (.o (:: self inherited)
      (semantic-repair-actor := ResidencySemanticRepairActorExports)))
