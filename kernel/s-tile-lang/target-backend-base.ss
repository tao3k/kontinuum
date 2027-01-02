;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Symmetric Multi-Backend Target Contract (`kernel/s-tile-lang/backends/backend-base.ss`).
;;; Formally backed by `MultiBackendTopologyAndOpCatalogLaw.lean`:
;;; every hardware backend pack (`metal`, `cuda`, `rocm`, `vulkan`, `ascend`) implements
;;; `TargetBackendBase.` with a 1:1 `csrc/backends/<id>` native actuator mirror,
;;; canonical `lowering` (`TileLoweringBase.`), optional `pipe-lowering` (`BulkPipeTileLoweringBase.`),
;;; and canonical `physics` (`TargetPhysicsBase.`).

(import (only-in :clan/poo/object .def .@ .has? object?))

(export
  TargetBackendBase.
  target-backend-valid?)

(.def (TargetBackendBase. self)
  backend-id:       "abstract"
  backend-sym:      'abstract
  device-class:     'generic
  execution-models: '(simt-warp)
  lowering:         #f
  pipe-lowering:    #f
  physics:          #f
  physics-profiles: '()
  csrc-dir:         ""
  scheduler-caps:   '()
  certify-cst:      #f
  certify-ast:      #f
  knowledge-ledger: #f)

(def (target-backend-valid? b) => :boolean
  (if (and (object? b)
           (.has? b backend-id)
           (.has? b backend-sym)
           (.has? b execution-models)
           (.has? b lowering)
           (.has? b physics)
           (.has? b csrc-dir)
           (let ((bid (.@ b backend-id))
                 (cdir (.@ b csrc-dir))
                 (ems (.@ b execution-models)))
             (and (string? bid) (fx> (string-length bid) 0)
                  (string? cdir)
                  (string=? cdir (string-append "csrc/backends/" bid))
                  (pair? ems)
                  (object? (.@ b lowering))
                  (object? (.@ b physics)))))
    #t
    #f))
