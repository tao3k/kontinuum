;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Clean object-layer facade for `Runtime.concurrency`.
;;; Core control/atomic/nursery facades remain loadable under stock Gerbil for
;;; Yuanxu loader checks (`just test`), while native lock-free actor-mesh modules
;;; (`:std/sync/concurrent`) compile strictly fail-closed on Actor-Fanout toolchains
;;; with ZERO mutex-fallback clones.

(import "./atomic.ss"
        "./control.ss"
        "./continuation-core.ss"
        "./prompt-compiler.ss"
        "./nursery.ss")
(export (import: "./atomic.ss")
        (import: "./control.ss")
        (import: "./continuation-core.ss")
        (import: "./prompt-compiler.ss")
        (import: "./nursery.ss"))

(cond-expand
 (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/sync/concurrent) #t))
  (import "./continuation-watch-index.ss"
          "./continuation-registry.ss"
          "./micro-stream.ss"
          "./topic-directory.ss"
          "./race-coordinator.ss"
          "./credit-stock.ss")
  (export (import: "./continuation-watch-index.ss")
          (import: "./continuation-registry.ss")
          (import: "./micro-stream.ss")
          (import: "./topic-directory.ss")
          (import: "./race-coordinator.ss")
          (import: "./credit-stock.ss"))))
