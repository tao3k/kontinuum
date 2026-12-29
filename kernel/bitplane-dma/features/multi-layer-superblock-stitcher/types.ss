;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +multi-layer-superblock-stitcher)`
;;; (`kernel/bitplane-dma/features/multi-layer-superblock-stitcher/types.ss`, `< 400 LOC`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out MultiLayerSuperblockStitcherFeatureIface)
  MultiLayerSuperblockStitcherFeatureContract
  (struct-out multilayer-superblock-tape-plan))

(declare (block) (standard-bindings) (extended-bindings))

(interface MultiLayerSuperblockStitcherFeatureIface
  (stitch-multilayer-superblock-tape! ring backend wave-domain min-dred-epoch layer-plans)
  (verify-multilayer-superblock-tape stitched ring expected-domain min-dred-epoch)
  (recertify-multilayer-superblock-policy! obl-handle new-sram-cap-bytes
                                           new-max-cbs new-max-bounces))

(def MultiLayerSuperblockStitcherFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/multi-layer-superblock-stitcher
    'multi-layer-superblock-stitcher
    'multi-layer-superblock-stitcher-feature
    'zero-bounce-1cb-multilayer-superblock-gpu-tape-stitcher
    required-export-slot: 'multi-layer-superblock-stitcher-iface))

(defstruct multilayer-superblock-tape-plan
  ((admitted?                    : :boolean)
   (verdict-tag                  : :symbol)
   (backend                      : :symbol)
   (substrate-id                 : :symbol)
   (wave-domain                  : :fixnum)
   (ring-epoch                   : :fixnum)
   (dred-epoch                   : :fixnum)
   (stitched-layers              : :fixnum)
   (emitted-rows                 : :fixnum)
   (command-buffers-emitted      : :fixnum)
   (interlayer-host-bounces      : :fixnum)
   (host-sync-barriers           : :fixnum)
   (interstage-hbm-spill-bytes   : :fixnum)
   (slice-exit-flush-emitted?    : :boolean)
   (tape-record-count            : :fixnum)
   (tape-byte-length             : :fixnum)
   (peak-sram-bytes              : :fixnum)
   (hardware-sram-cap-bytes      : :fixnum)
   (sram-within-budget?          : :boolean)
   (zero-ulp-batch-invariant?    : :boolean)
   (layer-chain-digest-u60       : :integer)
   (tape-digest-u60              : :integer)
   (stitched-1cb-cost-us         : :fixnum)
   (per-layer-multi-cb-cost-us   : :fixnum)
   (shannon-multilayer-tape-gain : :flonum)
   (tape-u8                      : :u8vector)
   (descriptor-u64               : :u64vector)
   (seal-u60                     : :integer))
  transparent: #t final: #t)
