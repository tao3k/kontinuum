;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu module declaration for `Scenarios.weaver-marlin-open-tuning`
;;; (`scenarios/weaver-marlin-open-tuning/interface.ss`).

(import (only-in :clan/poo/object .def .o)
        :tao3k/kontinuum/compiler/abi/interface-macro
        "types.ss"
        (prefix-in "objects.ss" impl.))

(export WeaverMarlinOpenTuning)

(.def WeaverMarlinOpenTuning
  identity: 'weaver-marlin-open-tuning
  tags: '(kontinuum
          kontinuum.layer.scenario
          kontinuum.cap.real-data-wave-tape-timing
          kontinuum.cap.weaver-marlin-open-tuning
          kontinuum.assurance.batch-invariant)
  core:
  (.o admissions: (.o)
      scope-contract: WeaverMarlinOpenTuningScopeType
      exports:
      (.o contracts:
          (.o fixture-report: impl.WeaverMarlinFixtureReportContract)
          run-weaver-marlin-open-tuning-fixture!: impl.run-weaver-marlin-open-tuning-fixture!
          weaver-marlin-fixture-report->hash:     impl.weaver-marlin-fixture-report->hash
          weaver-marlin-fixture-report->json:     impl.weaver-marlin-fixture-report->json))
  features: (.o))
