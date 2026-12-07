;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2.5 (`mount: Models`) Transparent Re-Export of Canonical Plane-1
;;; `json-proto` Codec (`models/mtl-graph/json-proto.ss`, `ADR-0144`,
;;; `REQ-JPROTO-24`).
;;;
;;; Eliminates the duplicate decoder and legacy `:clan/poo/mop` import:
;;; all 4 mounts (`Profiles < Runtime < Models < Server`) share the single
;;; `:clan/poo/type`-backed implementation in
;;; `:tao3k/kontinuum/profiles/inference/json-proto-codec`.

(import :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export json-proto
        json-proto-at
        json-proto-datum
        json-proto-text)
