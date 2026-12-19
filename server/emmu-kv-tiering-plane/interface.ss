;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/server/emmu-kv-tiering-plane/interface
;;; Feature:   ServerEmmuKvProjection

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))
(export EmmuKvTieringPlane)

(.def EmmuKvTieringPlane
  identity: 'emmu-kv-tiering-plane
  tags: '(kontinuum
          kontinuum.layer.server
          kontinuum.cap.kv-tiering
          kontinuum.cap.emmu-kv-projection)
  core: (.o admissions: (.o)
            scope-contract: DomainScopeType
            exports: (.o name: impl.module-name
                         runtime-plane: impl.module-runtime-plane
                         kv-authority: impl.kv-authority
                         emmu-kv-features: impl.emmu-kv-features
                         library-roots: impl.library-roots))
  features: '(emmu-kv-projection))
