;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(residency +idwr-mesh)`.

(import :std/interface
        (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./inline-router.ss"
        (only-in "./epoch-burst-decoder.ss" idwr-epoch-burst-decode-admitted? epoch-burst-decode-run!)
        (only-in "./full-rt-feature-assembly.ss" FullRtWorkerFeatures. full-rt-enabled-features)
        (only-in "./full-rt-rpc.ss" make-full-rt-worker-state full-rt-worker-handle-stream!))

(export make-idwr-mesh-iface
        ResidencyIdwrMeshExports
        EnableResidencyIdwrMesh)

(defstruct idwr-mesh-adapter () final: #t)
(defmethod {witness-pack idwr-mesh-adapter}
  (lambda (_self range-offset profile-slot confidence-u8 trigger-tag flags)
    (idwr-witness-pack range-offset profile-slot confidence-u8 trigger-tag flags)))
(defmethod {witness-unpack idwr-mesh-adapter}
  (lambda (_self witness-u64) (idwr-witness-unpack witness-u64)))

(def (make-idwr-mesh-iface)
  (IdwrMeshIface (make-idwr-mesh-adapter)))

(def ResidencyIdwrMeshExports
  (.o (feature := 'residency-idwr-mesh)
      (implementation := 'residency-inline-decision-wave-router-and-ascent-actor-mesh)
      (library := 'tao3k/kontinuum/runtime/residency/features/idwr-mesh/interface)
      (idwr-mesh-iface := (make-idwr-mesh-iface))
      (idwr-policy-admitted? := idwr-policy-admitted?)
      (idwr-witness-pack := idwr-witness-pack)
      (idwr-witness-unpack := idwr-witness-unpack)
      (idwr-route-wave! := idwr-route-wave!)
      (idwr-epoch-burst-decode-admitted? := idwr-epoch-burst-decode-admitted?)
      (epoch-burst-decode-run! := epoch-burst-decode-run!)
      (make-full-rt-worker-state := make-full-rt-worker-state)
      (full-rt-worker-handle-stream! := full-rt-worker-handle-stream!)
      (full-rt-features := FullRtWorkerFeatures.)
      (full-rt-enabled-features := full-rt-enabled-features)))

(def (EnableResidencyIdwrMesh (inherited :~ object?))
  (.o (:: self inherited)
      (idwr-mesh := ResidencyIdwrMeshExports)))
