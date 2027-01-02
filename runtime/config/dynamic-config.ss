;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: Runtime.Config
;;; Feature:   DynamicConfigFacade
;;;
;;; Modular facade for Kontinuum's unified POO Dynamic Configuration Interface
;;; (`Profiles.Config` + `Runtime.config`), re-exporting:
;;;   - `dynamic-config-codec.ss` (declarative normalization, POO `$computed` compiler,
;;;     `interface.ss` parser, `ModelProfile.` projection)
;;;   - `dynamic-config-state.ss` (lock-free `:std/sync/atomic` reads, exception-safe
;;;     FIFO completion-gate writers, CAS shadow promotion, `O(1)` rollback ring,
;;;     and `models` catalog queries)
;;;   - `dynamic-config-io.ss`    (free-layout `<config-dir>` sync/load/watch/poll,
;;;     `tile-catalog` status introspection, and `/v1/admin/config/*` HTTP dispatch)
;;; 100% pure Gerbil/Gambit Scheme, ZERO raw mutex locking, ZERO C/FFI.

(import "dynamic-config-codec.ss"
        "dynamic-config-state.ss"
        "dynamic-config-coupled.ss"
        "dynamic-config-introspect.ss"
        "dynamic-config-io.ss")

(export
  dynamic-config-runtime?
  make-dynamic-config-runtime
  dynamic-config-interface
  dynamic-config-dir
  dynamic-config-domain-ids
  dynamic-config-domain-active?
  dynamic-config-parse-dir-interface
  dynamic-config-declared-evolution-path
  dynamic-config-sync-dir!
  dynamic-config-load-dir!
  dynamic-config-active-snapshot
  dynamic-config-active-gen
  dynamic-config-active-proto
  dynamic-config-active-desc
  dynamic-config-with-pinned
  dynamic-config-reload-json!
  dynamic-config-reload-json-file!
  dynamic-config-reload-evolution-json!
  dynamic-config-reload-case-json!
  dynamic-config-reload-scheme!
  dynamic-config-reload-scheme-file!
  dynamic-config-eval-shadow-candidate
  dynamic-config-promote-if-gen!
  dynamic-config-rollback!
  dynamic-config-export-json-hash
  dynamic-config-export-json-string
  dynamic-config-domains-manifest-hash
  dynamic-config-watch-dir!
  dynamic-config-poll-watched!
  dynamic-config-telemetry
  dynamic-config-active-model-profiles
  dynamic-config-default-model-id
  dynamic-config-active-model-catalog-hash
  dynamic-config-active-tile-catalog-status-hash
  dynamic-config-domain-schema-hash
  dynamic-config-explain-domain-hash
  dynamic-config-history-hash
  dynamic-config-plan-json-hash
  dynamic-config-plan-scheme-hash
  dynamic-config-plan-bundle-hash
  dynamic-config-apply-bundle!
  dynamic-config-plan-preset-hash
  dynamic-config-apply-preset!
  dynamic-config-bundle-digest
  dynamic-config-bundle-export-hash
  dynamic-config-doctor-hash
  dynamic-config-presets-catalog-hash
  make-dynamic-config-http-dispatch)
