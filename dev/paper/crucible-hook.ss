;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Lock-Free On-Demand Empirical Crucible Registration Hook (`dev/paper/crucible-hook.ss`).
;;; Keeps `Dev.paper` load-time `.o1` fan-out at zero runtime modules while executing
;;; live in-process tensor, staging-ring, and `LeanPoo.FFI` crucibles on demand.

(import :std/sync/atomic)

(export
  paper-crucible-runner-registered?
  register-paper-crucible-runner!
  invoke-paper-crucible-runner)

(declare (block) (standard-bindings) (extended-bindings))

(def *paper-crucible-runner-box*
  (make-atomic-box #f))

(def (paper-crucible-runner-registered?) => :boolean
  (procedure? (atomic-box-ref *paper-crucible-runner-box* (memory-order acquire))))

(def (register-paper-crucible-runner! (fn : :procedure))
  (atomic-box-set! *paper-crucible-runner-box* fn (memory-order release))
  (void))

(def (invoke-paper-crucible-runner (study-id : :symbol) cfg)
  (let ((fn (atomic-box-ref *paper-crucible-runner-box* (memory-order acquire))))
    (unless (procedure? fn)
      (load-module "tao3k/kontinuum/dev/paper/empirical-crucible")
      (set! fn (atomic-box-ref *paper-crucible-runner-box* (memory-order acquire))))
    (if (procedure? fn)
      (fn study-id cfg)
      (error "Dev.paper empirical crucible runner failed to register" study-id))))
