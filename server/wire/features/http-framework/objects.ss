;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature Objects for `(server/wire +http-framework)`.

(import (only-in :clan/poo/object .o object?)
        "../../http-framework.ss")

(export HttpFrameworkExports
        EnableHttpFramework)

(def HttpFrameworkExports
  (.o (feature := 'http-framework)
      (implementation := 'gerbil-stdlib-poo-http-framework)
      (server-proto := HttpFrameworkServer.)
      (make-server := make-http-framework-server)
      (make-route := make-http-route)
      (make-mount := make-http-feature-mount)
      (mount! := http-framework-mount!)
      (unmount! := http-framework-unmount!)
      (sync-config! := http-framework-sync-config!)
      (dispatch-request! := http-framework-dispatch-request!)
      (dispatch-raw! := http-framework-dispatch-raw!)
      (start! := http-framework-start!)
      (stop! := http-framework-stop!)
      (telemetry := http-framework-telemetry)
      (pull-transport-config := http-framework-pull-transport-config)
      (send-json! := http-ctx-send-json!)
      (send-error! := http-ctx-send-error!)
      (read-json-strict := http-ctx-read-json-strict)
      (begin-sse! := http-ctx-begin-sse!)
      (send-sse-json! := http-ctx-send-sse-json!)
      (send-sse-delta! := http-ctx-send-sse-delta!)
      (send-sse-reasoning-delta! := http-ctx-send-sse-reasoning-delta!)
      (send-sse-done! := http-ctx-send-sse-done!)))

(def (EnableHttpFramework (inherited :~ object?))
  (.o (:: self inherited)
      (http-framework := HttpFrameworkExports)))
