;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +dual-view-isolation)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./layout.ss" impl.))

(export EmmuKvDualViewIsolationExports
        EnableEmmuKvDualViewIsolation)

(defstruct dual-view-isolation-obj-adapter () final: #t)
(defmethod {create-layout dual-view-isolation-obj-adapter} (lambda (_s p bl) (impl.create-layout p bl)))
(defmethod {retract-block! dual-view-isolation-obj-adapter} (lambda (_s l b) (impl.retract-block! l b)))
(defmethod {restore-block! dual-view-isolation-obj-adapter} (lambda (_s l b) (impl.restore-block! l b)))
(defmethod {set-audit-view! dual-view-isolation-obj-adapter} (lambda (_s l on?) (impl.set-audit-view! l on?)))
(defmethod {begin-think-span! dual-view-isolation-obj-adapter} (lambda (_s l sp) (impl.begin-think-span! l sp)))
(defmethod {close-think-span! dual-view-isolation-obj-adapter} (lambda (_s l ep r?) (impl.close-think-span! l ep retract?: r?)))
(defmethod {tombstone-branch-span! dual-view-isolation-obj-adapter} (lambda (_s l s e) (impl.tombstone-branch-span! l s e)))
(defmethod {build-clause-filtered-cut dual-view-isolation-obj-adapter} (lambda (_s sa ss pp tot) (impl.build-clause-filtered-cut sa ss pp tot)))
(defmethod {hydrate-clause-filtered-cut! dual-view-isolation-obj-adapter} (lambda (_s da ds pp pkt) (impl.hydrate-clause-filtered-cut! da ds pp pkt)))

(def EmmuKvDualViewIsolationExports
  (.o (feature := 'emmu-kv-dual-view-isolation)
      (implementation := 'emmu-kv-dual-view-ephemeral-think-and-clause-filtered-bitplane-cut)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/interface)
      (dual-view-isolation-iface := (EmuuDualViewIsolationIface (make-dual-view-isolation-obj-adapter)))
      (DualViewIsolationProto. := impl.DualViewIsolationProto.)
      (create-layout := impl.create-layout)
      (retract-block! := impl.retract-block!)
      (restore-block! := impl.restore-block!)
      (purge-block! := impl.purge-block!)
      (set-audit-view! := impl.set-audit-view!)
      (begin-think-span! := impl.begin-think-span!)
      (close-think-span! := impl.close-think-span!)
      (retract-think-span! := impl.retract-think-span!)
      (tombstone-branch-span! := impl.tombstone-branch-span!)
      (clone-layout := impl.clone-layout)
      (attach-seq-layout! := impl.attach-seq-layout!)
      (detach-seq-layout! := impl.detach-seq-layout!)
      (seq-layout := impl.seq-layout)
      (split-slab-cegar-bitplanes := impl.split-slab-cegar-bitplanes)
      (reconstruct-slab-from-bitplanes := impl.reconstruct-slab-from-bitplanes)
      (build-clause-filtered-cut := impl.build-clause-filtered-cut)
      (hydrate-clause-filtered-cut! := impl.hydrate-clause-filtered-cut!)))

(def (EnableEmmuKvDualViewIsolation (inherited :~ object?))
  (.o (:: self inherited)
      (dual-view-isolation := EmmuKvDualViewIsolationExports)))
