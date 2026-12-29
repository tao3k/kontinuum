;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and sealed Yuanxu `ScopeType` for `Router.spec-forest-risk-governor`
;;; (`router/spec-forest-risk-governor/types.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterSpecForestRiskGovernorScopeType
  (struct-out spec-forest-tenant-request)
  (struct-out spec-forest-risk-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterSpecForestRiskGovernorScopeType
  (.cc (Record RouterSpecForestRiskGovernorProto.:             [Object]
               router-spec-forest-risk-governor-metrics:       [ProcedureType]
               reset-router-spec-forest-risk-governor-metrics!: [ProcedureType]
               router-govern-spec-forest-risk!:                [ProcedureType]
               router-recertify-spec-forest-risk-policy!:      [ProcedureType])
       sealed: #t))

(defstruct spec-forest-tenant-request
  ((tenant-id      : :string)
   (wave-domain    : :fixnum)
   (tau-cert-mnats : :fixnum)
   (dred-epoch     : :fixnum)
   (branches       : :list))
  transparent: #t final: #t)

(defstruct spec-forest-risk-receipt
  ((admitted?                    : :boolean)
   (verdict-tag                  : :symbol)
   (backend                      : :symbol)
   (tenant-id                    : :string)
   (wave-domain                  : :fixnum)
   (min-dred-epoch               : :fixnum)
   (tau-cert-mnats               : :fixnum)
   (admitted-risk-mnats          : :fixnum)
   (remaining-risk-mnats         : :fixnum)
   (risk-ledger-conserved?       : :boolean)
   (exact-fallback-branches      : :fixnum)
   (cross-tenant-blocked         : :fixnum)
   (cross-tenant-branch-leaks    : :fixnum)
   (emitted-branches             : :fixnum)
   (pruned-refuted-branches      : :fixnum)
   (refuted-branch-waves-emitted : :fixnum)
   (topo-order-violations        : :fixnum)
   (effective-tier               : :symbol)
   (zone0-local-pin-preserved?   : :boolean)
   (tb5-active-uc-qps            : :fixnum)
   (tb5-deflected-qps            : :fixnum)
   (honest-false-slashes         : :fixnum)
   (governed-wire-bytes          : :fixnum)
   (unshared-dense-bytes         : :fixnum)
   (shannon-forest-gain          : :flonum)
   (spec-tree-frame              : :t)
   (orchestrator-receipt         : :t))
  transparent: #t final: #t)
