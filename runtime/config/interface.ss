;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Module Declaration for `Runtime.config`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "dynamic-config.ss" dc.)
        (prefix-in "config-evolution.ss" evo.)
        (rename-in "./features/governed-reload/interface.ss" (Feature GovernedReloadFeature))
        (rename-in "./features/policy-envelope/interface.ss" (Feature PolicyEnvelopeFeature)))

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
          dynamic-config-active-tile-catalog-status-hash: dc.dynamic-config-active-tile-catalog-status-hash
          dynamic-config-domain-schema-hash: dc.dynamic-config-domain-schema-hash
          dynamic-config-explain-domain-hash: dc.dynamic-config-explain-domain-hash
          dynamic-config-history-hash: dc.dynamic-config-history-hash
          dynamic-config-plan-json-hash: dc.dynamic-config-plan-json-hash
          dynamic-config-plan-scheme-hash: dc.dynamic-config-plan-scheme-hash
          dynamic-config-plan-bundle-hash: dc.dynamic-config-plan-bundle-hash
          dynamic-config-apply-bundle!: dc.dynamic-config-apply-bundle!
          dynamic-config-plan-preset-hash: dc.dynamic-config-plan-preset-hash
          dynamic-config-apply-preset!: dc.dynamic-config-apply-preset!
          dynamic-config-bundle-digest: dc.dynamic-config-bundle-digest
          dynamic-config-bundle-export-hash: dc.dynamic-config-bundle-export-hash
          dynamic-config-doctor-hash: dc.dynamic-config-doctor-hash
          dynamic-config-presets-catalog-hash: dc.dynamic-config-presets-catalog-hash
          make-dynamic-config-http-dispatch: dc.make-dynamic-config-http-dispatch
          make-config-evolution-driver: evo.make-config-evolution-driver
          config-evo-adapt-case!: evo.config-evo-adapt-case!))
  features: (.o governed-reload: GovernedReloadFeature
                policy-envelope: PolicyEnvelopeFeature))
