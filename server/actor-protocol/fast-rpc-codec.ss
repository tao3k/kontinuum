;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Bit-30 Typed Binary Fast-Lane Control RPC Codec Facade
;;; (`server/actor-protocol/fast-rpc-codec.ss`, Lever H4 / H22 `< 800L` split).
;;;
;;; Re-exports `fast-rpc-wire`, `fast-rpc-encode`, and `fast-rpc-decode` cleanly
;;; while keeping every module strictly `< 300L` (runway ready for Phase 2
;;; Ensemble `opcode 16`).

(import :tao3k/kontinuum/server/actor-protocol/fast-rpc-wire
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-encode
        :tao3k/kontinuum/server/actor-protocol/fast-rpc-decode)

(export (import: :tao3k/kontinuum/server/actor-protocol/fast-rpc-wire)
        (import: :tao3k/kontinuum/server/actor-protocol/fast-rpc-encode)
        (import: :tao3k/kontinuum/server/actor-protocol/fast-rpc-decode))
