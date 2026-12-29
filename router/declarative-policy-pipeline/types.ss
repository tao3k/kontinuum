;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and sealed Yuanxu `ScopeType` for `Router.declarative-policy-pipeline`
;;; (`router/declarative-policy-pipeline/types.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterDeclarativePolicyPipelineScopeType
  (struct-out policy-pipeline-stage-spec)
  (struct-out residual-feedback-observation)
  (struct-out declarative-policy-pipeline-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterDeclarativePolicyPipelineScopeType
  (.cc (Record RouterDeclarativePolicyPipelineProto.:             [Object]
               router-declarative-policy-pipeline-metrics:        [ProcedureType]
               reset-router-declarative-policy-pipeline-metrics!: [ProcedureType]
               make-default-router-declarative-policy-stages:     [ProcedureType]
               router-execute-declarative-policy-pipeline!:       [ProcedureType]
               router-recertify-declarative-policy-pipeline!:     [ProcedureType])
       sealed: #t))

(defstruct policy-pipeline-stage-spec
  ((stage-id      : :symbol)
   (stage-rank    : :fixnum)
   (invariant-tag : :symbol)
   (enabled?      : :boolean))
  transparent: #t final: #t)

(defstruct residual-feedback-observation
  ((base-telemetry               : :t)
   (post-wave-residual-drift-ppm : :fixnum)
   (residual-guard-ppm           : :fixnum)
   (layer-count                  : :fixnum))
  transparent: #t final: #t)

(defstruct declarative-policy-pipeline-receipt
  ((admitted?                      : :boolean)
   (verdict-tag                    : :symbol)
   (backend                        : :symbol)
   (tenant-id                      : :string)
   (wave-domain                    : :fixnum)
   (min-dred-epoch                 : :fixnum)
   (executed-stage-ids             : :list)
   (stage-order-monotone?          : :boolean)
   (residual-tightened?            : :boolean)
   (effective-bitplane-regime      : :symbol)
   (effective-active-planes        : :fixnum)
   (exact-lossless-fallback?       : :boolean)
   (stitched-layers                : :fixnum)
   (tau-cert-mnats                 : :fixnum)
   (admitted-risk-mnats            : :fixnum)
   (remaining-risk-mnats           : :fixnum)
   (risk-ledger-conserved?         : :boolean)
   (command-buffers-emitted        : :fixnum)
   (interlayer-host-bounces        : :fixnum)
   (slice-exit-flush-emitted?      : :boolean)
   (zone0-local-pin-preserved?     : :boolean)
   (tb5-active-uc-qps              : :fixnum)
   (tb5-deflected-qps              : :fixnum)
   (pipeline-effective-bytes       : :fixnum)
   (unoptimized-multilayer-bytes   : :fixnum)
   (multilayer-tape-gain           : :flonum)
   (pipeline-compound-shannon-gain : :flonum)
   (multilayer-tape-plan           : :t)
   (autotune-receipt               : :t))
  transparent: #t final: #t)
