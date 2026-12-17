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

(import (only-in :clan/poo/object .cc .def .o .@ .slot? object? force-object)
        (only-in :clan/poo/type define-type Type. Record Function. Object Symbol List)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  +config-domain-kind-set+
  config-domain-kind
  ConfigDomainBase.
  ConfigDomainAlias.
  ConfigDomainRetired.
  make-config-domain-alias
  make-config-domain-retired
  config-domain-active?
  config-domain-alias?
  config-domain-retired?
  config-domain-active-coherent?
  config-domain-alias-valid?
  config-domain-retired-valid?
  ConfigDomainActiveType
  ConfigDomainAliasType
  ConfigDomainRetiredType
  ProfilesConfigScopeType
  DynamicConfigInterfaceBase.)

;; Load-time immutable O(1) eq? domain-kind membership table. Zero runtime mutation.
(def +config-domain-kind-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'domain-active #t)
    (hash-put! ht 'domain-alias #t)
    (hash-put! ht 'domain-retired #t)
    ht))

(def (%non-empty-symbol? x) => :boolean
  (and (symbol? x) (fx> (string-length (symbol->string x)) 0)))

(def (%non-empty-string? x) => :boolean
  (and (string? x) (fx> (string-length x) 0)))

(def (%symbol-list? xs) => :boolean
  (if (let lp ((cur xs))
        (cond
         ((null? cur) #t)
         ((pair? cur) (and (%non-empty-symbol? (car cur)) (lp (cdr cur))))
         (else #f)))
    #t #f))

;; Single-pass O(N) validator for `slot-aliases`:
;; each entry is `(old-sym . (new-sym . transform-fn-or-#f))` with `old-sym != new-sym`
;; and `new-sym` never pointing to a retired slot.
(def (%slot-aliases-valid? aliases retired) => :boolean
  (if (let lp ((xs aliases))
        (cond
         ((null? xs) #t)
         ((pair? xs)
          (let ((e (car xs)))
            (and (pair? e)
                 (let ((old-k (car e)) (spec (cdr e)))
                   (and (%non-empty-symbol? old-k)
                        (pair? spec)
                        (let ((new-k (car spec)) (xf (cdr spec)))
                          (and (%non-empty-symbol? new-k)
                               (not (eq? old-k new-k))
                               (or (not xf) (procedure? xf))
                               (not (assq new-k retired))))))
                 (lp (cdr xs)))))
         (else #f)))
    #t #f))

;; Single-pass O(N) validator for `retired-slots`:
;; each entry is `(old-sym . (non-empty-reason . replacement-sym-or-#f))`.
(def (%retired-slots-valid? retired) => :boolean
  (if (let lp ((xs retired))
        (cond
         ((null? xs) #t)
         ((pair? xs)
          (let ((e (car xs)))
            (and (pair? e)
                 (let ((old-k (car e)) (spec (cdr e)))
                   (and (%non-empty-symbol? old-k)
                        (pair? spec)
                        (%non-empty-string? (car spec))
                        (let ((repl (cdr spec)))
                          (or (not repl)
                              (and (%non-empty-symbol? repl)
                                   (not (eq? old-k repl)))))))
                 (lp (cdr xs)))))
         (else #f)))
    #t #f))

;; O(1) kind classifier via immutable eq? hash table (returns symbol or `#f`).
(def (config-domain-kind x)
  (and (object? x)
       (.slot? x 'kind)
       (let ((k (.@ x kind)))
         (and (symbol? k) (hash-get +config-domain-kind-set+ k) k))))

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
  (unless (and (%non-empty-symbol? tgt) (not (eq? tgt 'unnamed)))
    (error "make-config-domain-alias: target must be a concrete non-empty symbol" tgt))
  (unless (%non-empty-string? why)
    (error "make-config-domain-alias: reason must be a non-empty string" why))
  (let ((obj (.o (:: @ ConfigDomainAlias.)
                 target: tgt
                 reason: why)))
    (force-object obj)
    obj))

(def (make-config-domain-retired why (repl #f))
  (unless (%non-empty-string? why)
    (error "make-config-domain-retired: reason must be a non-empty string" why))
  (unless (or (not repl) (and (%non-empty-symbol? repl) (not (eq? repl 'unnamed))))
    (error "make-config-domain-retired: replacement must be #f or a concrete non-empty symbol" repl))
  (let ((obj (.o (:: @ ConfigDomainRetired.)
                 reason: why
                 replacement: repl)))
    (force-object obj)
    obj))

(def (config-domain-active? x) => :boolean
  (and (eq? (config-domain-kind x) 'domain-active)
       (.slot? x 'domain-id)
       (.slot? x 'schema-version)
       (.slot? x 'cold-slots)
       (.slot? x 'slot-aliases)
       (.slot? x 'retired-slots)
       (%non-empty-symbol? (.@ x domain-id))
       (let ((ver (.@ x schema-version)))
         (and (fixnum? ver) (fx> ver 0)))
       (%symbol-list? (.@ x cold-slots))
       (let ((ret (.@ x retired-slots)))
         (and (%retired-slots-valid? ret)
              (%slot-aliases-valid? (.@ x slot-aliases) ret)))))

;; Stricter check for concrete (non-abstract) active domains: forbids `'unnamed`.
(def (config-domain-active-coherent? x) => :boolean
  (and (config-domain-active? x)
       (not (eq? (.@ x domain-id) 'unnamed))))

(def (config-domain-alias? x) => :boolean
  (if (and (eq? (config-domain-kind x) 'domain-alias)
           (.slot? x 'target)
           (.slot? x 'reason))
    #t #f))

(def (config-domain-alias-valid? x) => :boolean
  (if (and (config-domain-alias? x)
           (let ((tgt (.@ x target)))
             (and (%non-empty-symbol? tgt) (not (eq? tgt 'unnamed))))
           (%non-empty-string? (.@ x reason)))
    #t #f))

(def (config-domain-retired? x) => :boolean
  (if (and (eq? (config-domain-kind x) 'domain-retired)
           (.slot? x 'reason)
           (.slot? x 'replacement))
    #t #f))

(def (config-domain-retired-valid? x) => :boolean
  (if (and (config-domain-retired? x)
           (%non-empty-string? (.@ x reason))
           (let ((repl (.@ x replacement)))
             (or (not repl) (and (%non-empty-symbol? repl) (not (eq? repl 'unnamed))))))
    #t #f))

(define-type (ConfigDomainActiveType @ Type.)
  identity: 'profiles/config-domain-active
  .element?: config-domain-active?)

(define-type (ConfigDomainAliasType @ Type.)
  identity: 'profiles/config-domain-alias
  .element?: config-domain-alias?)

(define-type (ConfigDomainRetiredType @ Type.)
  identity: 'profiles/config-domain-retired
  .element?: config-domain-retired?)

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
  (.cc (Record ConfigDomainBase.: [ConfigDomainActiveType]
               ConfigDomainAlias.: [ConfigDomainAliasType]
               ConfigDomainRetired.: [ConfigDomainRetiredType]
               DynamicConfigInterfaceBase.: [Object]
               HostSymbioticServingContract: [Object]
               HostSymbioticServingProfile.: [Object]
               ServingConfigDomain.: [ConfigDomainActiveType]
               HeadroomConfigDomain.: [ConfigDomainActiveType]
               ConcurrencyConfigDomain.: [ConfigDomainActiveType]
               ModelCatalogContract: [Object]
               ModelCatalogProfile.: [Object]
               ModelCatalogConfigDomain.: [ConfigDomainActiveType]
               GrammarCatalogContract: [Object]
               GrammarCatalogProfile.: [Object]
               GrammarCatalogConfigDomain.: [ConfigDomainActiveType]
               TileCatalogContract: [Object]
               TileCatalogProfile.: [Object]
               TileCatalogConfigDomain.: [ConfigDomainActiveType]
               EpistemicAnnihilationContract: [Object]
               EpistemicAnnihilationProfile.: [Object]
               EpistemicAnnihilationConfigDomain.: [ConfigDomainActiveType]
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

(for-each force-object
  (list ConfigDomainBase.
        ConfigDomainAlias.
        ConfigDomainRetired.
        DynamicConfigInterfaceBase.
        ConfigDomainActiveType
        ConfigDomainAliasType
        ConfigDomainRetiredType
        ProfilesConfigScopeType))
