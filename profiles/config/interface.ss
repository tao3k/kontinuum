;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Top-Level Domain Declaration for `Profiles.Config`.

(import (only-in :clan/poo/object .def .o .@ force-object)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.)
        (prefix-in "presets.ss" pr.))
(export Config)

(.def (Config self)
  identity: 'config
  tags: '(kontinuum
          kontinuum.layer.profile
          kontinuum.config.interface
          kontinuum.config.declarative-migration)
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
          workload-preset->bundle-json: pr.workload-preset->bundle-json))
  tag-set:
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (tag) (hash-put! t tag #t)) (.@ self tags))
    t)
  export-lut:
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
    t)
  domain-id-set:
  (let ((t (make-hash-table-eq)))
    (for-each (lambda (id) (hash-put! t id #t)) (impl.config-interface-domain-ids))
    t)
  export-count: (hash-length (.@ self export-lut))
  tag-known?:
  (lambda (tag)
    (and (symbol? tag) (hash-key? (.@ self tag-set) tag)))
  export-known?:
  (lambda (name)
    (and (symbol? name) (hash-key? (.@ self export-lut) name)))
  export-get:
  (lambda (name)
    (and (symbol? name) (hash-get (.@ self export-lut) name)))
  export-ref:
  (lambda (name)
    (if (and (symbol? name) (hash-key? (.@ self export-lut) name))
      (hash-ref (.@ self export-lut) name)
      (error "profiles-config-export-ref: unknown config export" name)))
  domain-id-known?:
  (lambda (id)
    (and (symbol? id) (hash-key? (.@ self domain-id-set) id)))
  interface-sealed?:
  (lambda ()
    (let* ((core    (.@ self core))
           (adms    (.@ core admissions))
           (exports (.@ core exports)))
      (for-each force-object (list self core adms exports))
      (and (eq? (.@ self identity) 'config)
           (fx= (hash-length (.@ self tag-set)) 4)
           (fx= (.@ self export-count) 29)
           (fx> (hash-length (.@ self domain-id-set)) 0)))))
