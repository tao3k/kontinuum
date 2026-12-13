;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +incremental-witness)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./witness.ss")

(export make-incremental-witness-iface
        ResidencyIncrementalWitnessExports
        EnableResidencyIncrementalWitness)

(defstruct incremental-witness-adapter () final: #t)
(defmethod {make-audit-cache incremental-witness-adapter}
  (lambda (_self max-entries)
    (make-snapshot-audit-cache max-entries: max-entries)))
(defmethod {audit-cache-stats incremental-witness-adapter}
  (lambda (_self cache)
    (snapshot-audit-cache-stats cache)))
(defmethod {audit-cache-clear! incremental-witness-adapter}
  (lambda (_self cache)
    (snapshot-audit-cache-clear! cache)))
(defmethod {patch-dirty-cone incremental-witness-adapter}
  (lambda (_self audit-pre seed-keys digest-updater verify-against-rebuild?)
    (patch-policy-timeline-witness-dirty-cone
      audit-pre seed-keys digest-updater
      verify-against-rebuild?: verify-against-rebuild?)))
(defmethod {diff-snapshots incremental-witness-adapter}
  (lambda (_self src-left src-right domain-tag audit-cache)
    (diff-policy-timeline-snapshots src-left src-right domain-tag: domain-tag audit-cache: audit-cache)))

(def (make-incremental-witness-iface)
  (IncrementalWitnessIface (make-incremental-witness-adapter)))

(def ResidencyIncrementalWitnessExports
  (.o (feature := 'residency-incremental-witness)
      (implementation := 'residency-incremental-witness-dirty-cone-and-snapshot-diff-engine)
      (library := 'tao3k/kontinuum/runtime/residency/features/incremental-witness/interface)
      (incremental-witness-iface := (make-incremental-witness-iface))
      (make-snapshot-audit-cache := make-snapshot-audit-cache)
      (snapshot-audit-cache-stats := snapshot-audit-cache-stats)
      (snapshot-audit-cache-clear! := snapshot-audit-cache-clear!)
      (patch-policy-timeline-witness-dirty-cone := patch-policy-timeline-witness-dirty-cone)
      (diff-policy-timeline-snapshots := diff-policy-timeline-snapshots)))

(def (EnableResidencyIncrementalWitness (inherited :~ object?))
  (.o (:: self inherited)
      (incremental-witness := ResidencyIncrementalWitnessExports)))
