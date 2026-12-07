;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Plane-2 Transparent Re-Export of Canonical Plane-1 `json-proto` Codec
;;; (`runtime/residency/json-proto-codec.ss`, `ADR-0137..0138`, `REQ-JPROTO-1`,
;;; `REQ-JPROTO-6`).
;;;
;;; Canonical implementation lives in `:tao3k/kontinuum/profiles/inference/json-proto-codec`
;;; (Plane 1, `mount: Profiles`) so `profiles/`, `runtime/`, and `server/` share
;;; one single codec with strictly zero upward mount imports and
;;; `RUNTIME_IMPORTS_SERVER=0`.

(import :tao3k/kontinuum/profiles/inference/json-proto-codec)

(export (import: :tao3k/kontinuum/profiles/inference/json-proto-codec))
