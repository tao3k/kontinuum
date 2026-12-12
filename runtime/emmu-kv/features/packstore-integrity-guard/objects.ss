;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +packstore-integrity-guard)`.

(import (only-in :clan/poo/object .o object?)
        "./guard.ss")

(export EmmuKvPackstoreIntegrityGuardExports
        EnableEmmuKvPackstoreIntegrityGuard)

(def EmmuKvPackstoreIntegrityGuardExports
  (.o (feature := 'emmu-kv-packstore-integrity-guard)
      (implementation := 'emmu-kv-packstore-manifest-sha256-tamper-guard)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/packstore-integrity-guard/interface)
      (packstore-integrity-guard-iface := (make-packstore-integrity-guard-iface))
      (MeshPackstoreIntegrityGuard. := MeshPackstoreIntegrityGuard.)
      (canonical-bytes := packstore-manifest-canonical-bytes)
      (seal-digest := packstore-manifest-seal-digest)
      (parse-strict := packstore-manifest-parse-strict)
      (verify-doc := packstore-manifest-verify-doc)
      (contract-admitted? := packstore-integrity-guard-contract-admitted?)))

(def (EnableEmmuKvPackstoreIntegrityGuard (inherited :~ object?))
  (.o (:: self inherited)
      (packstore-integrity-guard := EmmuKvPackstoreIntegrityGuardExports)))
