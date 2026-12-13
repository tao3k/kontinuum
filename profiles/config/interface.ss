;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Top-Level Domain Declaration for `Profiles.Config`.

(import (only-in :clan/poo/object .def .o)
        (prefix-in "types.ss" t.)
        (prefix-in "objects.ss" impl.)
        (prefix-in "presets.ss" pr.))

(export Config)

(.def Config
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
          workload-preset->bundle-json: pr.workload-preset->bundle-json)))
