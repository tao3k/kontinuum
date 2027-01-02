;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o)
        "types.ss"
        "objects.ss"
        (prefix-in "objects.ss" impl.))
(export ContractDecoder
        (import: "types.ss")
        (import: "objects.ss"))

(.def ContractDecoder
  identity: 'contract-decoder
  tags: '(kontinuum
          kontinuum.layer.compiler
          kontinuum.cap.structural-parser
          kontinuum.cap.poo-contract)
  core:
  (.o admissions: (.o)
      scope-contract: ContractDecoderScopeType
      exports:
      (.o parse-plan-source: impl.parse-plan-source
          project-plan-poo: impl.project-plan-poo
          validate-plan-poo: impl.validate-plan-poo
          lr-allowed-terminals-for-prefix: impl.lr-allowed-terminals-for-prefix
          decode-with-structural-contract: impl.decode-with-structural-contract
          baseline-generate-then-retry: impl.baseline-generate-then-retry
          run-adversarial-contract-benchmark: impl.run-adversarial-contract-benchmark
          run-dependent-sql-rollback-benchmark: impl.run-dependent-sql-rollback-benchmark
          run-dependent-json-plus-rollback-benchmark: impl.run-dependent-json-plus-rollback-benchmark
          run-dependent-typescript-rollback-benchmark: impl.run-dependent-typescript-rollback-benchmark
          contracts: (.o plan-step: impl.PlanStepContract
                         plan-budget: impl.PlanBudgetContract)))
  features: (.o))
