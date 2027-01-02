;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(emmu-kv +emmu-scope-runtime)`
;;; (`runtime/emmu-kv/features/emmu-scope-runtime/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out EmmuScopeRuntimeIface)
  EmmuKvEmmuScopeRuntimeFeatureContract)

(interface EmmuScopeRuntimeIface
  (open-rt gguf-path head-path)
  (close-rt! rt)
  (open-scope rt slot domain)
  (fork-scope parent-scope child-slot)
  (publish-scope! scope spine-sig tokens ghost-sig)
  (scope-len scope)
  (scope-h-spine scope)
  (close-scope! scope)
  (open-packstore path)
  (close-packstore! pack)
  (park-pack! scope pack)
  (recall-pack! scope pack req-domain)
  (retract-compact! scope pack req-domain))

(def EmmuKvEmmuScopeRuntimeFeatureContract
  (make-feature-scope-contract
    'emmu-kv/emmu-scope-runtime-feature
    'emmu-scope-runtime
    'emmu-kv-emmu-scope-runtime
    'emmu-kv-pure-scheme-cow-scope-memtree-and-packstore
    required-export-slot: 'emmu-scope-runtime-iface))
