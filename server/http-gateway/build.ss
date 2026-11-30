;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Build role for `Server.http-gateway`.
;;; Declares `(.def Build defbuild-script: (.o spec: ...))` so the server's
;;; library modules and `(exe: "main" bin: "kontinuum-serve")` target merge
;;; cleanly into Kontinuum's top-level `std-make-spec`.

(import (only-in :clan/poo/object .def .o))
(export Build server-smp-targets)

(def server-smp-targets
  '((gxc: "http-json")
    (gxc: "fact-store")
    (gxc: "plan-owner")
    (gxc: "plan-repair")
    (gxc: "serve-types")
    (gxc: "joint-scheduler")
    (gxc: "merge-contract")
    (gxc: "scheduler-loop")
    (gxc: "tree-orchestrator")
    (gxc: "tree-search")
    (gxc: "live-evolution-routes")
    (gxc: "graph-kv-bridge-routes")
    (gxc: "http-routes")
    (exe: "main" bin: "kontinuum-serve")))

(def effective-targets
  (cond-expand
   (,(with-catch (lambda (_) #f) (lambda () (import-module ':std/control) #t))
    server-smp-targets)
   (else '())))

(.def Build
  defbuild-script: (.o spec: effective-targets))
