;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Sealed POO contracts & scope for the external Weaver + Marlin Three-Horizon
;;; Open-Tuning, Multi-Operator Wave & Three-Tier EMMU Residency Fixture
;;; (`scenarios/weaver-marlin-open-tuning/types.ss`, ZERO `Any`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type
                 define-type Type Function. Record Symbol String Bool Keyword Or)
        :tao3k/kontinuum/std/contracts/types)

(export
  WeaverMarlinFixtureReportContract
  WeaverMarlinOpenTuningContractsType
  WeaverMarlinOpenTuningScopeType)

(define-type WeaverMarlinFixtureReportContract
  (.cc (Record ok?:                                 [Bool]
               wave-winner-mode:                    [Symbol]
               drain-baseline-us:                   [NonNegativeReal]
               winner-wave-us:                      [NonNegativeReal]
               speedup-vs-drain:                    [NonNegativeReal]
               sparse-moe-lamport-us:               [PositiveReal]
               gdn-cow-lamport-us:                  [PositiveReal]
               super-attn-lamport-us:               [PositiveReal]
               cow-parent-states-intact?:           [Bool]
               cross-tier-transitions-verified:     [PositiveInt]
               cross-tier-all-silent-blocked?:      [Bool]
               cross-tier-all-digest-parity?:       [Bool]
               cross-tier-staging-bytes-saved:      [PositiveInt]
               real-uploaded-bytes:                 [PositiveInt]
               output-nonzero-words:                [PositiveInt]
               output-nan-inf-words:                [NonNegativeInt]
               megakernel-422-blocked?:             [Bool]
               reward-hack-422-blocked?:            [Bool]
               cow-destructive-fusion-422-blocked?: [Bool]
               silent-cross-tier-422-blocked?:      [Bool]
               revoked-marlin-422-blocked?:         [Bool]
               stale-cas-409-blocked?:              [Bool]
               mid-turn-staged?:                    [Bool]
               mid-turn-zero-tears?:                [Bool]
               formal-l1-cas-skip?:                 [Bool]
               tcp-wire-roundtrip-ok?:              [Bool]
               initial-epoch:                       [PositiveInt]
               epoch-after-weaver:                  [PositiveInt]
               epoch-after-cow-gdn:                 [PositiveInt]
               epoch-after-marlin:                  [PositiveInt]
               final-donor-rows:                    [PositiveInt]
               final-m-cone-rows:                   [PositiveInt]
               weight-reloads:                      [NonNegativeInt]
               torn-reads:                          [NonNegativeInt])
       identity: 'kontinuum.scenarios.weaver-marlin-open-tuning.report))

(define-type WeaverMarlinOpenTuningContractsType
  (.cc (Record fixture-report: [Type])
       identity: 'weaver-marlin-open-tuning/contracts
       sealed: #t))

(define-type WeaverMarlinOpenTuningScopeType
  (.cc (Record contracts: [WeaverMarlinOpenTuningContractsType]
               run-weaver-marlin-open-tuning-fixture!:
               [(.cc Function. inputs: []
                               rest: (Or Keyword DomainValueType)
                               outputs: [WeaverMarlinFixtureReportContract])]
               weaver-marlin-fixture-report->hash:
               [(.cc Function. inputs: [WeaverMarlinFixtureReportContract]
                               outputs: [DomainValueType])]
               weaver-marlin-fixture-report->json:
               [(.cc Function. inputs: [WeaverMarlinFixtureReportContract]
                               outputs: [String])])
       identity: 'weaver-marlin-open-tuning/scope
       sealed: #t))
