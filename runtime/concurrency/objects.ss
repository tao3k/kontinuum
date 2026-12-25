;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Clean object-layer facade for `Runtime.concurrency`.
;;; Unconditionally exposes core control, atomic, nursery, and lock-free
;;; actor-mesh concurrency primitives backed directly by `:std/sync/concurrent`.

(import :tao3k/kontinuum/std/ops/atomic-cell-ops
        :tao3k/kontinuum/std/ops/control-ops
        "./continuation-core.ss"
        "./prompt-compiler.ss"
        "./nursery.ss"
        "./continuation-watch-index.ss"
        "./continuation-registry.ss"
        "./micro-stream.ss"
        "./topic-directory.ss"
        "./race-coordinator.ss"
        "./credit-stock.ss"
        "./staged-device-pipeline.ss")
(export (import: :tao3k/kontinuum/std/ops/atomic-cell-ops)
        (import: :tao3k/kontinuum/std/ops/control-ops)
        (import: "./continuation-core.ss")
        (import: "./prompt-compiler.ss")
        (import: "./nursery.ss")
        (import: "./continuation-watch-index.ss")
        (import: "./continuation-registry.ss")
        (import: "./micro-stream.ss")
        (import: "./topic-directory.ss")
        (import: "./race-coordinator.ss")
        (import: "./credit-stock.ss")
        (import: "./staged-device-pipeline.ss"))
