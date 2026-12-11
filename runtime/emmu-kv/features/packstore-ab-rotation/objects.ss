;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +packstore-ab-rotation)`.

(import (only-in :clan/poo/object .o object?)
        "./rotation.ss")

(export EmmuKvPackstoreAbRotationExports
        EnableEmmuKvPackstoreAbRotation)

(def EmmuKvPackstoreAbRotationExports
  (.o (feature := 'emmu-kv-packstore-ab-rotation)
      (implementation := 'emmu-kv-dual-slot-ab-manifest-rotation-and-primary-self-healing)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/packstore-ab-rotation/interface)
      (packstore-ab-rotation-iface := (make-packstore-ab-rotation-iface))
      (MeshPackstoreAbRotation. := MeshPackstoreAbRotation.)
      (packstore-ab-prev-path := packstore-ab-prev-path)
      (packstore-ab-read-file-string := packstore-ab-read-file-string)
      (packstore-ab-write-atomic-bytes! := packstore-ab-write-atomic-bytes!)
      (packstore-ab-rotate-before-write! := packstore-ab-rotate-before-write!)
      (packstore-ab-self-heal-primary! := packstore-ab-self-heal-primary!)
      (packstore-ab-rotation-contract-admitted? := packstore-ab-rotation-contract-admitted?)))

(def (EnableEmmuKvPackstoreAbRotation (inherited :~ object?))
  (.o (:: self inherited)
      (packstore-ab-rotation := EmmuKvPackstoreAbRotationExports)))
