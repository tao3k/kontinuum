;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Runtime.config`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "dynamic-config.ss" dc.)
        (prefix-in "config-evolution.ss" evo.)
        (rename-in "./features/governed-reload/interface.ss" (Feature GovernedReloadFeature)))

(export ConfigRuntime)

(.def ConfigRuntime
  identity: 'config
  tags: '(kontinuum
          kontinuum.layer.runtime
          kontinuum.runtime.dynamic-config
          kontinuum.runtime.config-evolution
          kontinuum.runtime.governed-reload)
  core:
  (.o admissions: (.o)
      scope-contract: ConfigRuntimeScopeType
      exports:
      (.o make-dynamic-config-runtime: dc.make-dynamic-config-runtime
          dynamic-config-sync-dir!: dc.dynamic-config-sync-dir!
          dynamic-config-load-dir!: dc.dynamic-config-load-dir!
          dynamic-config-reload-json!: dc.dynamic-config-reload-json!
          dynamic-config-reload-scheme!: dc.dynamic-config-reload-scheme!
          dynamic-config-rollback!: dc.dynamic-config-rollback!
          dynamic-config-with-pinned: dc.dynamic-config-with-pinned
          dynamic-config-active-model-profiles: dc.dynamic-config-active-model-profiles
          dynamic-config-default-model-id: dc.dynamic-config-default-model-id
          dynamic-config-active-model-catalog-hash: dc.dynamic-config-active-model-catalog-hash
          make-dynamic-config-http-dispatch: dc.make-dynamic-config-http-dispatch
          make-config-evolution-driver: evo.make-config-evolution-driver
          config-evo-adapt-case!: evo.config-evo-adapt-case!))
  features: (.o governed-reload: GovernedReloadFeature))
