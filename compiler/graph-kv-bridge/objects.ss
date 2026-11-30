;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Thin zero-duplication Graph-KV bridge facade (`compiler/graph-kv-bridge/objects.ss`).
;;; Re-exports Tier 0/1 (Shared Org-mode Peer Epoch CAS + Decoupled Consultation &
;;; Anti-LWW Writeback) and Tier 2 Lever B (0-ULP Proactive Zombie-KV HBM Reclaim).

(import "./epoch-router.ss"
        "./zombie-reclaim.ss")

(export (import: "./epoch-router.ss")
        (import: "./zombie-reclaim.ss"))
