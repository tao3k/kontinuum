;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +cxl-ub-chained-dma)`
;;; (`kernel/bitplane-dma/features/cxl-ub-chained-dma/types.ss`, `< 400 LOC`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out CxlUbChainedDmaFeatureIface)
  CxlUbChainedDmaFeatureContract
  (struct-out optical-cxl-hop-spec)
  (struct-out cxl-ub-chained-hop-entry)
  (struct-out cxl-ub-chained-dma-pack))

(declare (block) (standard-bindings) (extended-bindings))

(interface CxlUbChainedDmaFeatureIface
  (make-optical-hop-spec hop-index switch-fabric-id remote-pool-id remote-pool-epoch
                         link-ber-exp-neg hop-pj-per-bit page-requests)
  (pack-chained-cxl-ub-descriptors! ring backend wave-domain dred-epoch plasticity-epoch
                                    active-m-rows hop-specs)
  (verify-chained-cxl-ub-pack pack ring expected-domain min-dred-epoch pool-epoch-alist))

(def CxlUbChainedDmaFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/cxl-ub-chained-dma
    'cxl-ub-chained-dma
    'cxl-ub-chained-dma-feature
    'optical-cxl-ub-hash-chained-256b-super32-dma
    required-export-slot: 'cxl-ub-chained-dma-iface))

(defstruct optical-cxl-hop-spec
  ((hop-index         : :fixnum)
   (switch-fabric-id  : :fixnum)
   (remote-pool-id    : :fixnum)
   (remote-pool-epoch : :fixnum)
   (link-ber-exp-neg  : :fixnum)
   (hop-pj-per-bit    : :fixnum)
   (page-requests     : :list))
  transparent: #t final: #t)

(defstruct cxl-ub-chained-hop-entry
  ((hop-index              : :fixnum)
   (switch-fabric-id       : :fixnum)
   (remote-pool-id         : :fixnum)
   (remote-pool-epoch      : :fixnum)
   (prev-chain-seal-u60    : :integer)
   (chain-seal-u60         : :integer)
   (base-pack              : :t)
   (chained-descriptor-u64 : :u64vector))
  transparent: #t final: #t)

(defstruct cxl-ub-chained-dma-pack
  ((admitted?                  : :boolean)
   (fallback-local-s0-s1?      : :boolean)
   (verdict-tag                : :symbol)
   (backend                    : :symbol)
   (wave-domain                : :fixnum)
   (dred-epoch                 : :fixnum)
   (plasticity-epoch           : :fixnum)
   (genesis-seal-u60           : :integer)
   (terminal-chain-seal-u60    : :integer)
   (hop-count                  : :fixnum)
   (hop-entries                : :list)
   (zone0-local-pin-preserved? : :boolean)
   (dred-zombies-excluded      : :fixnum)
   (chained-sg-bytes           : :fixnum)
   (dense-remote-bytes         : :fixnum)
   (optical-chained-energy-pj  : :integer)
   (dense-remote-energy-pj     : :integer)
   (chained-shannon-gain       : :flonum)
   (energy-dominance-ratio     : :flonum))
  transparent: #t final: #t)
