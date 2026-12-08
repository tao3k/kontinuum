;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Top-Level Domain Declaration for `Profiles.Config`.

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export Config)

(.def Config
  identity: 'config
  tags: '(kontinuum
          kontinuum.layer.profile
          kontinuum.config.interface
          kontinuum.config.declarative-migration)
  core:
  (.o admissions: (.o)
      exports:
      (.o ConfigDomainBase.: ConfigDomainBase.
          ConfigDomainAlias.: ConfigDomainAlias.
          ConfigDomainRetired.: ConfigDomainRetired.
          DynamicConfigInterfaceBase.: DynamicConfigInterfaceBase.
          HostSymbioticServingContract: impl.HostSymbioticServingContract
          HostSymbioticServingProfile.: impl.HostSymbioticServingProfile.
          ServingConfigDomain.: impl.ServingConfigDomain.
          HeadroomConfigDomain.: impl.HeadroomConfigDomain.
          ConcurrencyConfigDomain.: impl.ConcurrencyConfigDomain.
          DefaultConfigInterface.: impl.DefaultConfigInterface.
          config-interface-domain-ids: impl.config-interface-domain-ids
          resolve-config-domain-entry: impl.resolve-config-domain-entry)))
