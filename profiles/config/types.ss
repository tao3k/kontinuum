;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Configuration Interface Contracts (`Profiles.Config`, `profiles/config/types.ss`):
;;;
;;; Defines the pure, side-effect-free POO interface types for Kontinuum's
;;; top-level `Profiles.Config` domain. Structural evolution and user migration
;;; are expressed purely as declarative POO values inside the Interface:
;;;   - `ConfigDomainBase.`   : active open domain (contract, base POO, cold slots,
;;;                             declarative slot aliases, declarative retired tombstones)
;;;   - `ConfigDomainAlias.`  : declarative domain redirect (old-id -> target-id)
;;;   - `ConfigDomainRetired.`: declarative domain tombstone (reason + replacement)
;;;
;;; Zero runtime I/O, zero FFI, zero imperative migration scripts.

(import (only-in :clan/poo/object .cc .def .o .@ .slot? object?)
        (only-in :clan/poo/type define-type Record Function. Object Symbol List)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  ConfigDomainBase.
  ConfigDomainAlias.
  ConfigDomainRetired.
  make-config-domain-alias
  make-config-domain-retired
  config-domain-active?
  ProfilesConfigScopeType
  config-domain-alias?
  config-domain-retired?
  DynamicConfigInterfaceBase.)

;; Root prototype for an active declarative configuration domain.
(.def ConfigDomainBase.
  kind:           'domain-active
  domain-id:      'unnamed
  schema-version: 1
  contract:       #f
  base-proto:     #f
  validator:      #f
  ;; Slots that MUST NOT be hot-swapped while weights/arenas are live (`hot-swappable? = #f`).
  cold-slots:     '()
  ;; Declarative slot migration values:
  ;;   alist of `(old-slot-sym . (new-slot-sym . transform-fn-or-#f))`
  ;; Migrating an old JSON key is simply declaring its target value here!
  slot-aliases:   '()
  ;; Declarative slot tombstones:
  ;;   alist of `(old-slot-sym . (reason-str . replacement-sym-or-#f))`
  retired-slots:  '())

;; Declarative redirect prototype when a domain is renamed or consolidated.
(.def ConfigDomainAlias.
  kind:   'domain-alias
  target: #f
  reason: "")

;; Declarative tombstone prototype when a domain is retired.
(.def ConfigDomainRetired.
  kind:        'domain-retired
  reason:      ""
  replacement: #f)

(def (make-config-domain-alias tgt (why "domain redirected declaratively in Profiles.Config"))
  (.o (:: @ ConfigDomainAlias.)
      target: tgt
      reason: why))

(def (make-config-domain-retired why (repl #f))
  (.o (:: @ ConfigDomainRetired.)
      reason: why
      replacement: repl))

(def (config-domain-active? x)
  (and (object? x) (.slot? x 'kind) (eq? (.@ x kind) 'domain-active)))

(def (config-domain-alias? x)
  (and (object? x) (.slot? x 'kind) (eq? (.@ x kind) 'domain-alias)))

(def (config-domain-retired? x)
  (and (object? x) (.slot? x 'kind) (eq? (.@ x kind) 'domain-retired)))

;; Abstract Dynamic Configuration Interface protocol implemented by `Runtime.config`.
(.def DynamicConfigInterfaceBase.
  interface-kind: 'kontinuum-dynamic-config-interface
  sync-config-dir!:    (lambda (_self) (error "DynamicConfigInterface: sync-config-dir! unimplemented"))
  resolve-effective:   (lambda (_self _domain-id) (error "DynamicConfigInterface: resolve-effective unimplemented"))
  reload-json!:        (lambda (_self _domain-id _json-str) (error "DynamicConfigInterface: reload-json! unimplemented"))
  reload-scheme!:      (lambda (_self _domain-id _scheme-str) (error "DynamicConfigInterface: reload-scheme! unimplemented"))
  rollback!:           (lambda (_self _domain-id) (error "DynamicConfigInterface: rollback! unimplemented"))
  with-pinned-domain:  (lambda (_self _domain-id _thunk) (error "DynamicConfigInterface: with-pinned-domain unimplemented"))
  export-domain-json:  (lambda (_self _domain-id) (error "DynamicConfigInterface: export-domain-json unimplemented")))

(define-type ProfilesConfigScopeType
  (.cc (Record ConfigDomainBase.: [Object]
               ConfigDomainAlias.: [Object]
               ConfigDomainRetired.: [Object]
               DynamicConfigInterfaceBase.: [Object]
               HostSymbioticServingContract: [Object]
               HostSymbioticServingProfile.: [Object]
               ServingConfigDomain.: [Object]
               HeadroomConfigDomain.: [Object]
               ConcurrencyConfigDomain.: [Object]
               ModelCatalogContract: [Object]
               ModelCatalogProfile.: [Object]
               ModelCatalogConfigDomain.: [Object]
               GrammarCatalogContract: [Object]
               GrammarCatalogProfile.: [Object]
               GrammarCatalogConfigDomain.: [Object]
               TileCatalogContract: [Object]
               TileCatalogProfile.: [Object]
               TileCatalogConfigDomain.: [Object]
               EpistemicAnnihilationContract: [Object]
               EpistemicAnnihilationProfile.: [Object]
               EpistemicAnnihilationConfigDomain.: [Object]
               DefaultConfigInterface.: [Object]
               config-interface-domain-ids: [(.cc Function. inputs: [Object] outputs: [(List Symbol)])]
               resolve-config-domain-entry: [(.cc Function. inputs: [Object Symbol] outputs: [Object])]
               WorkloadPresetBase.: [Object]
               DefaultWorkloadPresetCatalog.: [Object]
               list-workload-presets: [ProcedureType]
               resolve-workload-preset: [ProcedureType]
               workload-preset->bundle-json: [ProcedureType])
       identity: 'profiles/config-scope
       sealed: #t))
