;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import :std/test
        :clan/poo/object
        (only-in "../../../../init.ss" Server)
        (prefix-in :tao3k/kontinuum/server/wire/interface wire.)
        (prefix-in :tao3k/kontinuum/server/actor-protocol/interface ap.)
        (prefix-in :tao3k/kontinuum/server/scheduler-plane/interface sp.)
        (prefix-in :tao3k/kontinuum/server/http-plane/interface hp.))
(export server-module-test)

(def server-module-test
  (test-suite "Server.subpackages"
    (test-case "mounted Server layer exposes the 4 pure Yuanxu POO modules with Feature refinements and sole kontinuum exe slot"
      (let* ((spec (.get Server __std-make-spec))
             (exe-slots (filter (lambda (e) (and (pair? e) (eq? (car e) 'exe:))) spec)))
        (check (object? Server) => #t)
        (check (list? spec) => #t)
        (check (> (length spec) 100) => #t)
        ;; Every one of the 4 pure Yuanxu Server modules is compiled into the mounted Server closure
        (for-each
          (lambda (iface)
            (check (and (member iface spec) #t) => #t))
          '("server/wire/interface"
            "server/actor-protocol/interface"
            "server/scheduler-plane/interface"
            "server/http-plane/interface"))
        ;; Zero legacy pre-purification Server directories remain in the mounted spec
        (for-each
          (lambda (e)
            (when (string? e)
              (for-each
                (lambda (legacy)
                  (check (string-prefix? legacy e) => #f))
                '("server/server/" "server/http-gateway/" "server/serving-ingress/"
                  "server/serving-transport/" "server/scheduler/" "server/cluster-serving/"
                  "server/epistemic-cascade/" "server/delimited-control/" "server/protocol/"
                  "server/microkernel/" "server/mcone-serving/" "server/causal-operator/"))))
          spec)
        (check (wire.wire-plane-admissible?) => #t)
        (check (ap.actor-protocol-admissible?) => #t)
        (check (sp.scheduler-plane-admissible?) => #t)
        (check (hp.http-plane-admissible?) => #t)
        (check (object? (.@ hp.HttpPlaneWithFeatures. mcone-serving)) => #t)
        (check (object? (.@ hp.HttpPlaneWithFeatures. cluster-gateway)) => #t)
        (check (object? (.@ hp.HttpPlaneWithFeatures. delimited-gateway)) => #t)
        (check (object? (.@ hp.HttpPlaneWithFeatures. microkernel-gateway)) => #t)
        (check (length exe-slots) => 1)
        (let ((exe (car exe-slots)))
          (check (list (car exe) (cadr exe) (caddr exe) (cadddr exe))
                 => '(exe: "server/http-plane/kontinuum" bin: "kontinuum")))))))
