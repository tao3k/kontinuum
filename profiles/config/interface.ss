;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Top-Level Domain Declaration for `Profiles.Config`.

(import (only-in :clan/poo/object .def .o .@ force-object)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.)
        (prefix-in "presets.ss" pr.))

(export Config
        +profiles-config-export-count+
        profiles-config-tag-known?
        profiles-config-export-known?
        profiles-config-export-get
        profiles-config-export-ref
        profiles-config-domain-id-known?
        profiles-config-interface-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

(def +profiles-config-tags+
  '(kontinuum
    kontinuum.layer.profile
    kontinuum.config.interface
    kontinuum.config.declarative-migration))

(.def Config
  identity: 'config
  tags: +profiles-config-tags+
  core:
  (.o admissions: (.o)
      scope-contract: t.ProfilesConfigScopeType
      exports:
      (.o ConfigDomainBase.: t.ConfigDomainBase.
          ConfigDomainAlias.: t.ConfigDomainAlias.
          ConfigDomainRetired.: t.ConfigDomainRetired.
          DynamicConfigInterfaceBase.: t.DynamicConfigInterfaceBase.
          HostSymbioticServingContract: impl.HostSymbioticServingContract
          HostSymbioticServingProfile.: impl.HostSymbioticServingProfile.
          ServingConfigDomain.: impl.ServingConfigDomain.
          HeadroomConfigDomain.: impl.HeadroomConfigDomain.
          ConcurrencyConfigDomain.: impl.ConcurrencyConfigDomain.
          ModelCatalogContract: impl.ModelCatalogContract
          ModelCatalogProfile.: impl.ModelCatalogProfile.
          ModelCatalogConfigDomain.: impl.ModelCatalogConfigDomain.
          GrammarCatalogContract: impl.GrammarCatalogContract
          GrammarCatalogProfile.: impl.GrammarCatalogProfile.
          GrammarCatalogConfigDomain.: impl.GrammarCatalogConfigDomain.
          TileCatalogContract: impl.TileCatalogContract
          TileCatalogProfile.: impl.TileCatalogProfile.
          TileCatalogConfigDomain.: impl.TileCatalogConfigDomain.
          EpistemicAnnihilationContract: impl.EpistemicAnnihilationContract
          EpistemicAnnihilationProfile.: impl.EpistemicAnnihilationProfile.
          EpistemicAnnihilationConfigDomain.: impl.EpistemicAnnihilationConfigDomain.
          DefaultConfigInterface.: impl.DefaultConfigInterface.
          config-interface-domain-ids: impl.config-interface-domain-ids
          resolve-config-domain-entry: impl.resolve-config-domain-entry
          WorkloadPresetBase.: pr.WorkloadPresetBase.
          DefaultWorkloadPresetCatalog.: pr.DefaultWorkloadPresetCatalog.
          list-workload-presets: pr.list-workload-presets
          resolve-workload-preset: pr.resolve-workload-preset
          workload-preset->bundle-json: pr.workload-preset->bundle-json)))

;; Eagerly materialize all nested POO domain prototypes at load time for multicore safety.
(let* ((core    (.@ Config core))
       (adms    (.@ core admissions))
       (exports (.@ core exports)))
  (for-each force-object (list Config core adms exports)))

;; Load-time immutable O(1) `eq?` LUTs for zero-alloc tag, export, and domain-ID dispatch.
(def +profiles-config-tag-set+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (tag) (hash-put! t tag #t)) +profiles-config-tags+)
    t))

(def +profiles-config-export-lut+
  (let ((t (make-hash-table-eq)))
    (for-each
      (lambda (kv) (hash-put! t (car kv) (cdr kv)))
      `((ConfigDomainBase.                  . ,t.ConfigDomainBase.)
        (ConfigDomainAlias.                 . ,t.ConfigDomainAlias.)
        (ConfigDomainRetired.               . ,t.ConfigDomainRetired.)
        (DynamicConfigInterfaceBase.        . ,t.DynamicConfigInterfaceBase.)
        (HostSymbioticServingContract       . ,impl.HostSymbioticServingContract)
        (HostSymbioticServingProfile.       . ,impl.HostSymbioticServingProfile.)
        (ServingConfigDomain.               . ,impl.ServingConfigDomain.)
        (HeadroomConfigDomain.              . ,impl.HeadroomConfigDomain.)
        (ConcurrencyConfigDomain.           . ,impl.ConcurrencyConfigDomain.)
        (ModelCatalogContract               . ,impl.ModelCatalogContract)
        (ModelCatalogProfile.               . ,impl.ModelCatalogProfile.)
        (ModelCatalogConfigDomain.          . ,impl.ModelCatalogConfigDomain.)
        (GrammarCatalogContract             . ,impl.GrammarCatalogContract)
        (GrammarCatalogProfile.             . ,impl.GrammarCatalogProfile.)
        (GrammarCatalogConfigDomain.        . ,impl.GrammarCatalogConfigDomain.)
        (TileCatalogContract                . ,impl.TileCatalogContract)
        (TileCatalogProfile.                . ,impl.TileCatalogProfile.)
        (TileCatalogConfigDomain.           . ,impl.TileCatalogConfigDomain.)
        (EpistemicAnnihilationContract      . ,impl.EpistemicAnnihilationContract)
        (EpistemicAnnihilationProfile.      . ,impl.EpistemicAnnihilationProfile.)
        (EpistemicAnnihilationConfigDomain. . ,impl.EpistemicAnnihilationConfigDomain.)
        (DefaultConfigInterface.            . ,impl.DefaultConfigInterface.)
        (config-interface-domain-ids        . ,impl.config-interface-domain-ids)
        (resolve-config-domain-entry        . ,impl.resolve-config-domain-entry)
        (WorkloadPresetBase.                . ,pr.WorkloadPresetBase.)
        (DefaultWorkloadPresetCatalog.      . ,pr.DefaultWorkloadPresetCatalog.)
        (list-workload-presets              . ,pr.list-workload-presets)
        (resolve-workload-preset            . ,pr.resolve-workload-preset)
        (workload-preset->bundle-json       . ,pr.workload-preset->bundle-json)))
    t))

(def +profiles-config-export-count+ (hash-length +profiles-config-export-lut+))

(def +profiles-config-domain-id-set+
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (id) (hash-put! t id #t))
              (impl.config-interface-domain-ids))
    t))

(def (profiles-config-tag-known? tag) => :boolean
  (and (symbol? tag) (hash-key? +profiles-config-tag-set+ tag)))

(def (profiles-config-export-known? name) => :boolean
  (and (symbol? name) (hash-key? +profiles-config-export-lut+ name)))

(def (profiles-config-export-get name)
  (and (symbol? name) (hash-get +profiles-config-export-lut+ name)))

;; Fail-closed O(1) export resolution.
(def (profiles-config-export-ref name)
  (if (and (symbol? name) (hash-key? +profiles-config-export-lut+ name))
    (hash-ref +profiles-config-export-lut+ name)
    (error "profiles-config-export-ref: unknown config export" name)))

(def (profiles-config-domain-id-known? id) => :boolean
  (and (symbol? id) (hash-key? +profiles-config-domain-id-set+ id)))

(def (profiles-config-interface-sealed?) => :boolean
  (and (eq? (.@ Config identity) 'config)
       (fx= (hash-length +profiles-config-tag-set+) 4)
       (fx= +profiles-config-export-count+ 29)
       (fx> (hash-length +profiles-config-domain-id-set+) 0)))
