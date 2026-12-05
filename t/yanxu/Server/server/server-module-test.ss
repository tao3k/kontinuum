;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init)
(export server-module-test)

(def server-module-test
  (test-suite "Server.server"
    (test-case "published Server module exposes True-SMP runtime contract and leaf Build spec"
      (def srv (.get Server server))
      (check (.@ srv name) => 'kontinuum-serve)
      (check (.@ srv runtime-plane) => 'true-smp)
      (check (.@ srv entrypoint) => "bin/kontinuum-serve")
      (check (member "scheduler-core" (.@ srv library-roots))
             => (.@ srv library-roots))
      (check (equal? (.get srv __std-make-spec) (.@ srv library-roots)) => #t))))
