;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and Yuanxu `ScopeType` contract for `Router.epistemic-fabric-scheduler`
;;; (`router/epistemic-fabric-scheduler/types.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterEpistemicFabricSchedulerScopeType
  (struct-out fabric-peer-transfer-spec)
  (struct-out fabric-dispatch-decision)
  (struct-out router-tri-fabric-schedule-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterEpistemicFabricSchedulerScopeType
  (.cc (Record RouterEpistemicFabricSchedulerProto.:               [Object]
               router-epistemic-fabric-scheduler-metrics:          [ProcedureType]
               reset-router-epistemic-fabric-scheduler-metrics!:   [ProcedureType]
               make-fabric-peer-transfer:                          [ProcedureType]
               router-schedule-tri-fabric-with-vocab-epilogue!:    [ProcedureType]
               router-recertify-epistemic-fabric-policy!:          [ProcedureType])
       identity: 'router/epistemic-fabric-scheduler/scope
       sealed: #t))

(defstruct fabric-peer-transfer-spec
  ((peer-id               : :string)
   (transport-fabric      : :symbol)   ;; 'tb5 | 'rocev2 | 'hixl
   (tenant-id             : :string)
   (model-arch            : :symbol)   ;; 'hybrid-ssm | 'gqa-moe | 'mla-moe | 'jepa-world
   (track-kind            : :symbol)   ;; 'bucket1-lemma | 'bucket3-failover-cut
   (requested-uc-qps      : :fixnum)
   (payload-bytes         : :fixnum)
   (dense-baseline-bytes  : :fixnum)
   (claimed-margin-milli  : :fixnum)
   (reference-margin-milli : :fixnum)
   (eps-hw-milli          : :fixnum)
   (mac-valid?            : :boolean)
   (equivocating?         : :boolean)
   (dred-epoch            : :fixnum))
  transparent: #t final: #t)

(defstruct fabric-dispatch-decision
  ((peer-id                 : :string)
   (transport-fabric        : :symbol)
   (track-kind              : :symbol)
   (admitted?               : :boolean)
   (quarantined-honest-tie? : :boolean)
   (slashed-byzantine?      : :boolean)
   (tb5-overflow-deflected? : :boolean)
   (active-uc-qps-used      : :fixnum)
   (overflow-qps-deflected  : :fixnum)
   (verdict-tag             : :symbol)
   (wire-bytes              : :fixnum))
  transparent: #t final: #t)

(defstruct router-tri-fabric-schedule-receipt
  ((admitted?                     : :boolean)
   (verdict-tag                   : :symbol)
   (tenant-id                     : :string)
   (wave-domain                   : :fixnum)
   (min-dred-epoch                : :fixnum)
   (model-families-count          : :fixnum)
   (two-sort-codecs               : :fixnum)
   (pairwise-adapter-cost         : :fixnum)
   (two-sort-strictly-dominant?   : :boolean)
   (tb5-active-uc-qps             : :fixnum)
   (tb5-deflected-qps             : :fixnum)
   (tb5-qp-cap-respected?         : :boolean)
   (rocev2-admitted-count         : :fixnum)
   (hixl-admitted-count           : :fixnum)
   (bucket1-lemma-zero-wave-count : :fixnum)
   (bucket3-failover-cut-count    : :fixnum)
   (honest-tie-quarantined-count  : :fixnum)
   (honest-false-slashes          : :fixnum)
   (byzantine-slashed-count       : :fixnum)
   (tenant-or-epoch-blocked-count : :fixnum)
   (vocab-epilogue-pack           : :t)
   (vocab-epilogue-verified?      : :boolean)
   (total-fabric-wire-bytes       : :fixnum)
   (total-dense-baseline-bytes    : :fixnum)
   (shannon-fabric-gain           : :flonum)
   (decisions                     : :list))
  transparent: #t final: #t)
