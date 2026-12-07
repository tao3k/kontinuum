;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-3 (`mount: Server`) Transparent Re-Export of Canonical Plane-1
;;; `json-proto` Codec (`server/idwr-mesh/protocol-json-proto.ss`, `ADR-0144`,
;;; `REQ-JPROTO-24`).
;;;
;;; Three-in-one deduplication: delegates all `:clan/poo/type` algebraic
;;; contracts and `json-proto` decoder/serializer forms directly to the single
;;; canonical `:tao3k/kontinuum/profiles/inference/json-proto-codec` module
;;; with zero `:clan/poo/mop` overhead.

(import :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export Record
        String
        Bool
        Integer
        Real
        List
        Union
        Exactly
        OrFalse
        Enum
        validate
        element?
        TypeError?
        <-json
        json<-
        sexp<-
        :sexp
        json-proto
        json-proto-at
        json-proto-datum
        json-proto-text
        proto-compose
        proto->json-hash)
