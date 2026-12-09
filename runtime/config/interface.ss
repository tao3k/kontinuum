;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Runtime.config`.

(import (only-in :clan/poo/object .def .o)
        "dynamic-config.ss"
        "config-evolution.ss")

(export ConfigRuntime)

(.def ConfigRuntime
  identity: 'config
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.runtime.dynamic-config
          kontinuum.runtime.config-evolution)
  core:
  (.o admissions: (.o)
      exports:
      (.o make-dynamic-config-runtime: make-dynamic-config-runtime
          dynamic-config-sync-dir!: dynamic-config-sync-dir!
          dynamic-config-load-dir!: dynamic-config-load-dir!
          dynamic-config-reload-json!: dynamic-config-reload-json!
          dynamic-config-reload-scheme!: dynamic-config-reload-scheme!
          dynamic-config-rollback!: dynamic-config-rollback!
          dynamic-config-with-pinned: dynamic-config-with-pinned
          dynamic-config-active-model-profiles: dynamic-config-active-model-profiles
          dynamic-config-default-model-id: dynamic-config-default-model-id
          dynamic-config-active-model-catalog-hash: dynamic-config-active-model-catalog-hash
          make-dynamic-config-http-dispatch: make-dynamic-config-http-dispatch
          make-config-evolution-driver: make-config-evolution-driver
          config-evo-adapt-case!: config-evo-adapt-case!)))
