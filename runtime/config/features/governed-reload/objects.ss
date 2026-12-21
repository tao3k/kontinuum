;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(config +governed-reload)`.
;;; Exposes the single authoritative Runtime Config Governance plane built
;;; natively on Gerbil Actor and `:std/sync` with zero raw mutexes.

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/config/governed-reload
        :tao3k/kontinuum/runtime/config/config-guard
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/runtime/config/active-snapshot)

(export ConfigGovernedReloadExports
        EnableConfigGovernedReload)

(def ConfigGovernedReloadExports
  (.o (feature := 'config-single-authority-governed-reload)
      (implementation := 'config-native-sync-governed-reload)
      (library := 'tao3k/kontinuum/runtime/config/features/governed-reload/interface)
      (governance-coordinator := ConfigGovernanceCoordinator.)
      (strict-cold-lock? := config-coordinator-strict-cold-lock?)
      (reload-json! := config-coordinator-reload-json!)
      (reload-scheme! := config-coordinator-reload-scheme!)
      (eval-shadow := config-coordinator-eval-shadow)
      (promote-shadow! := config-coordinator-promote-shadow!)
      (rollback! := config-coordinator-rollback!)
      (with-pinned := config-coordinator-with-pinned)
      (serve-snapshot := config-coordinator-serve-snapshot)
      (telemetry := config-coordinator-telemetry)
      (active-snapshot := dynamic-config-active-snapshot)
      (default-model-id := active-serve-default-model-id)
      (active-model-profile-ids := active-serve-model-profile-ids)
      (dynamic-config-runtime? := dynamic-config-runtime?)
      (make-runtime := make-dynamic-config-runtime)
      (active-serve-runtime := active-serve-dynamic-config-runtime)
      (dynamic-config-domain-ids := dynamic-config-domain-ids)
      (dynamic-config-active-gen := dynamic-config-active-gen)
      (dynamic-config-active-desc := dynamic-config-active-desc)
      (active-model-catalog-hash := dynamic-config-active-model-catalog-hash)
      (runtime-default-model-id := dynamic-config-default-model-id)
      (doctor-hash := dynamic-config-doctor-hash)
      (bundle-digest := dynamic-config-bundle-digest)
      (make-http-dispatch := make-dynamic-config-http-dispatch)
      (confine-path! := config-confine-path!)
      (atomic-write-string! := config-atomic-write-string!)
      (safe-identifier-symbol? := config-safe-identifier-symbol?)
      (verify-trial-metrics := config-verify-trial-metrics)
      (make-evolution-driver := make-config-evolution-driver)
      (trial-candidate! := config-evo-trial-candidate!)
      (evo-summary := config-evo-summary)
      (bootstrap-serve-config! := bootstrap-serve-dynamic-config!)
      (refresh-serve-cache! := refresh-serve-dynamic-config-cache!)
      (poll-serve-config! := poll-serve-dynamic-config!)
      (poll-serve-config-throttled! := poll-serve-dynamic-config-throttled!)))

(def (EnableConfigGovernedReload (inherited :~ object?))
  (.o (:: self inherited)
      (governed-reload := ConfigGovernedReloadExports)))
