;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +superblock-tape-binding)`
;;; (`kernel/bitplane-dma/features/superblock-tape-binding/types.ss`, `< 400 LOC`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out SuperblockTapeBridgeFeatureIface)
  SuperblockTapeBridgeFeatureContract
  (struct-out superblock-command-tape-plan))

(declare (block) (standard-bindings) (extended-bindings))

(interface SuperblockTapeBridgeFeatureIface
  (compile-superblock-command-tape! ring backend wave-domain min-dred-epoch
                                    wf-frame stw-frame-opt)
  (verify-superblock-command-tape plan ring expected-domain min-dred-epoch)
  (recertify-superblock-tape-policy! obl-handle new-sram-cap-bytes
                                     new-max-cbs new-max-barriers))

(def SuperblockTapeBridgeFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/superblock-tape-binding
    'superblock-tape-binding
    'superblock-tape-binding-feature
    'zero-barrier-1cb-superblock-gpu-tape-bridge
    required-export-slot: 'superblock-tape-binding-iface))

(defstruct superblock-command-tape-plan
  ((admitted?                    : :boolean)
   (verdict-tag                  : :symbol)
   (backend                      : :symbol)
   (substrate-id                 : :symbol)
   (wave-domain                  : :fixnum)
   (ring-epoch                   : :fixnum)
   (dred-epoch                   : :fixnum)
   (emitted-rows                 : :fixnum)
   (command-buffers-emitted      : :fixnum)
   (host-sync-barriers           : :fixnum)
   (interstage-hbm-spill-bytes   : :fixnum)
   (tape-record-count            : :fixnum)
   (tape-byte-length             : :fixnum)
   (required-sram-bytes          : :fixnum)
   (hardware-sram-cap-bytes      : :fixnum)
   (sram-within-budget?          : :boolean)
   (zero-ulp-batch-invariant?    : :boolean)
   (source-wfl-seal-u60          : :integer)
   (source-stw-seal-u60          : :integer)
   (tape-digest-u60              : :integer)
   (coalesced-cb-cost-us         : :fixnum)
   (per-op-multi-cb-cost-us      : :fixnum)
   (shannon-tape-gain            : :flonum)
   (tape-u8                      : :u8vector)
   (descriptor-u64               : :u64vector)
   (seal-u60                     : :integer))
  transparent: #t final: #t)
