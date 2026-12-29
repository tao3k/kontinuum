;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and sealed Yuanxu `ScopeType` for `Router.compound-shannon-autotuner`
;;; (`router/compound-shannon-autotuner/types.ss`, `< 400 LOC`).

(import (only-in :clan/poo/object .cc)
        (only-in :clan/poo/type define-type Object Record)
        (only-in :tao3k/kontinuum/std/contracts/types ProcedureType))

(export
  RouterCompoundShannonAutotunerScopeType
  (struct-out compound-telemetry-observation)
  (struct-out compound-shannon-autotune-receipt))

(declare (block) (standard-bindings) (extended-bindings))

(define-type RouterCompoundShannonAutotunerScopeType
  (.cc (Record RouterCompoundShannonAutotunerProto.:             [Object]
               router-compound-shannon-autotuner-metrics:        [ProcedureType]
               reset-router-compound-shannon-autotuner-metrics!: [ProcedureType]
               router-autotune-compound-shannon-operating-point!: [ProcedureType]
               router-recertify-compound-autotuner-policy!:      [ProcedureType])
       sealed: #t))

(defstruct compound-telemetry-observation
  ((observed-entropy-mbits   : :fixnum)
   (confidence-margin-ppm    : :fixnum)
   (per-op-cb-overhead-us    : :fixnum)
   (dense-vocab-scan-bytes   : :fixnum)
   (zero-ulp-parity-ok?      : :boolean)
   (sub-shannon-spoof-claim? : :boolean))
  transparent: #t final: #t)

(defstruct compound-shannon-autotune-receipt
  ((admitted?                    : :boolean)
   (verdict-tag                  : :symbol)
   (backend                      : :symbol)
   (tenant-id                    : :string)
   (wave-domain                  : :fixnum)
   (min-dred-epoch               : :fixnum)
   (cegar-bitplane-regime        : :symbol)
   (bitplane-active-planes       : :fixnum)
   (exact-lossless-fallback?     : :boolean)
   (tau-cert-mnats               : :fixnum)
   (admitted-risk-mnats          : :fixnum)
   (remaining-risk-mnats         : :fixnum)
   (risk-ledger-conserved?       : :boolean)
   (command-buffers-emitted      : :fixnum)
   (host-sync-barriers           : :fixnum)
   (interstage-hbm-spill-bytes   : :fixnum)
   (emitted-branches             : :fixnum)
   (cross-tenant-branch-leaks    : :fixnum)
   (zone0-local-pin-preserved?   : :boolean)
   (tb5-active-uc-qps            : :fixnum)
   (tb5-deflected-qps            : :fixnum)
   (compound-effective-bytes     : :fixnum)
   (unoptimized-multi-cb-bytes   : :fixnum)
   (bitplane-stage-gain          : :flonum)
   (spec-tree-stage-gain         : :flonum)
   (superblock-tape-stage-gain   : :flonum)
   (compound-shannon-gain        : :flonum)
   (superblock-tape-plan         : :t)
   (forest-risk-receipt          : :t))
  transparent: #t final: #t)
