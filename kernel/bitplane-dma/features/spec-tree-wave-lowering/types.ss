;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +spec-tree-wave-lowering)`
;;; (`kernel/bitplane-dma/features/spec-tree-wave-lowering/types.ss`, `< 400 LOC`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SpecTreeWaveLoweringFeatureIface)
  SpecTreeWaveLoweringFeatureContract
  (struct-out spec-tree-branch-node)
  (struct-out spec-tree-wave-frame))

(declare (block) (standard-bindings) (extended-bindings))

(interface SpecTreeWaveLoweringFeatureIface
  (lower-spec-tree-wave-frame! ring backend wave-domain min-dred-epoch
                               sg-pack wf-frame branches)
  (verify-spec-tree-wave-frame frame ring expected-domain min-dred-epoch)
  (recertify-spec-tree-lowering-policy! obl-handle new-sram-cap-bytes
                                        new-max-branches new-max-spill-bytes))

(def SpecTreeWaveLoweringFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/spec-tree-wave-lowering
    'spec-tree-wave-lowering
    'spec-tree-wave-lowering-feature
    'persistent-speculative-tree-wave-lowering
    required-export-slot: 'spec-tree-wave-lowering-iface))

(defstruct spec-tree-branch-node
  ((branch-id           : :fixnum)
   (parent-id           : :fixnum)
   (depth               : :fixnum)
   (dred-refuted?       : :boolean)
   (dred-epoch          : :fixnum)
   (cow-kv-block-id     : :fixnum)
   (shared-weight-bytes : :fixnum)
   (branch-kv-bytes     : :fixnum)
   (branch-risk-mnats   : :fixnum))
  transparent: #t final: #t)

(defstruct spec-tree-wave-frame
  ((admitted?                    : :boolean)
   (verdict-tag                  : :symbol)
   (backend                      : :symbol)
   (substrate-id                 : :symbol)
   (wave-path                    : :symbol)
   (wave-domain                  : :fixnum)
   (ring-epoch                   : :fixnum)
   (dred-epoch                   : :fixnum)
   (total-branches               : :fixnum)
   (emitted-branches             : :fixnum)
   (pruned-refuted-branches      : :fixnum)
   (refuted-branch-waves-emitted : :fixnum)
   (topo-order-violations        : :fixnum)
   (emitted-branch-ids           : :list)
   (interstage-hbm-spill-bytes   : :fixnum)
   (required-sram-bytes          : :fixnum)
   (hardware-sram-cap-bytes      : :fixnum)
   (sram-within-budget?          : :boolean)
   (source-sg-seal-u60           : :integer)
   (source-wfl-seal-u60          : :integer)
   (zero-ulp-lse-certified?      : :boolean)
   (shared-wave-dram-bytes       : :fixnum)
   (unshared-branch-dram-bytes   : :fixnum)
   (shannon-tree-gain            : :flonum)
   (descriptor-u64               : :u64vector)
   (seal-u60                     : :integer))
  transparent: #t final: #t)
