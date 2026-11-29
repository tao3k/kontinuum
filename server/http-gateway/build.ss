;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Build role for `Server.http-gateway`.
;;; Declares `(.def Build defbuild-script: (.o spec: ...))` so the server's
;;; library modules and `(exe: "main" bin: "kontinuum-serve")` target merge
;;; cleanly into Kontinuum's top-level `std-make-spec` on True-SMP Gerbil.

(import (only-in :clan/poo/object .def .o))
(export Build server-smp-targets)

(def server-smp-targets
  '((gxc: "http-json" "-O")
    (gxc: "fact-store" "-O")
    (gxc: "plan-owner" "-O")
    (gxc: "plan-repair" "-O")
    (gxc: "serve-types" "-O")
    (gxc: "joint-scheduler" "-O")
    (exe: "main" bin: "kontinuum-serve")))

(def effective-targets
  (if (file-exists? (path-expand "lib/std/control.ssi" (gerbil-home)))
    server-smp-targets
    '()))

(.def Build
  defbuild-script: (.o spec: effective-targets))
