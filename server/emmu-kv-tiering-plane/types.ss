;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: tao3k/kontinuum/server/emmu-kv-tiering-plane/types
;;; Feature:   ServerEmmuKvProjection

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Record Symbol String List))
(export DomainScopeType)

(define-type DomainScopeType
  (.cc (Record name: [Symbol]
               runtime-plane: [Symbol]
               kv-authority: [Symbol]
               emmu-kv-features: [(List Symbol)]
               library-roots: [(List String)])
       identity: 'server/emmu-kv-tiering-plane/scope
       sealed: #t))
