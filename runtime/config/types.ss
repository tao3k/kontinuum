;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and sealed POO scope contract for `Runtime.config`.

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Type. Function. Record Object Symbol String List OrFalse)
        (only-in :clan/poo/number Integer))

(export DynamicConfigRuntimeType
        ConfigEvolutionDriverType
        ConfigProcedureType
        ConfigValueType
        ConfigRuntimeScopeType)

(define-type (DynamicConfigRuntimeType @ Type.)
  .element?: (lambda (v) (or (##structure? v) (and (vector? v) (fx>= (vector-length v) 6)))))

(define-type (ConfigEvolutionDriverType @ Type.)
  .element?: (lambda (v) (or (##structure? v) (and (vector? v) (fx>= (vector-length v) 5)))))

(define-type (ConfigProcedureType @ Type.)
  .element?: procedure?)

(define-type (ConfigValueType @ Type.)
  .element?: (lambda (v) (not (void? v))))

(define-type ConfigRuntimeScopeType
  (.cc (Record make-dynamic-config-runtime:
               [(.cc Function. inputs: [] optional: [Object] outputs: [DynamicConfigRuntimeType])]
               dynamic-config-sync-dir!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] optional: [(OrFalse String)] outputs: [String])]
               dynamic-config-load-dir!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] optional: [(OrFalse String)] outputs: [Integer])]
               dynamic-config-reload-json!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol String] optional: [String] outputs: [ConfigValueType])]
               dynamic-config-reload-scheme!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol String] outputs: [ConfigValueType])]
               dynamic-config-rollback!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol] outputs: [ConfigValueType])]
               dynamic-config-with-pinned:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol ConfigProcedureType] outputs: [ConfigValueType])]
               dynamic-config-active-model-profiles:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [List])]
               dynamic-config-default-model-id:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [(OrFalse String)])]
               dynamic-config-active-model-catalog-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [ConfigValueType])]
               dynamic-config-active-tile-catalog-status-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [ConfigValueType])]
               dynamic-config-domain-schema-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol] outputs: [ConfigValueType])]
               dynamic-config-explain-domain-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol] outputs: [ConfigValueType])]
               dynamic-config-history-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol] outputs: [ConfigValueType])]
               dynamic-config-plan-json-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol String] optional: [String] outputs: [ConfigValueType])]
               dynamic-config-plan-scheme-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType Symbol String] outputs: [ConfigValueType])]
               dynamic-config-plan-bundle-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType String] outputs: [ConfigValueType])]
               dynamic-config-apply-bundle!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType String] outputs: [ConfigValueType])]
               dynamic-config-plan-preset-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType ConfigValueType] outputs: [ConfigValueType])]
               dynamic-config-apply-preset!:
               [(.cc Function. inputs: [DynamicConfigRuntimeType ConfigValueType] outputs: [ConfigValueType])]
               dynamic-config-bundle-digest:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [String])]
               dynamic-config-bundle-export-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [ConfigValueType])]
               dynamic-config-doctor-hash:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [ConfigValueType])]
               dynamic-config-presets-catalog-hash:
               [(.cc Function. inputs: [] optional: [Object] outputs: [ConfigValueType])]
               make-dynamic-config-http-dispatch:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [ConfigProcedureType])]
               make-config-evolution-driver:
               [(.cc Function. inputs: [DynamicConfigRuntimeType] outputs: [ConfigEvolutionDriverType])]
               config-evo-adapt-case!:
               [(.cc Function. inputs: [ConfigEvolutionDriverType Symbol Symbol List ConfigProcedureType] outputs: [List])]
               governed-reload: [Object optional: #t])
       identity: 'runtime/config-scope
       sealed: #t))
