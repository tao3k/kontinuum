;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +super32-scatter-gather)`
;;; (`kernel/bitplane-dma/features/super32-scatter-gather/types.ss`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out Super32ScatterGatherFeatureIface)
  Super32ScatterGatherFeatureContract
  (struct-out super32-page-dma-request)
  (struct-out super32-sealed-dma-pack))

(declare (block) (standard-bindings) (extended-bindings))

(interface Super32ScatterGatherFeatureIface
  (make-page-request page-id zone0-anchor? dred-retracted? msb-bytes lsb-bytes margin-certified? slab-offset)
  (pack-scatter-gather-descriptor! ring backend wave-domain dred-epoch plasticity-epoch active-m-rows page-requests)
  (verify-sealed-dma-pack pack ring expected-domain min-dred-epoch))

(def Super32ScatterGatherFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/super32-scatter-gather
    'super32-scatter-gather
    'super32-scatter-gather-feature
    'sealed-256b-super32-progressive-bitplane-scatter-gather-dma
    required-export-slot: 'scatter-gather-iface))

(defstruct super32-page-dma-request
  ((page-id                    : :fixnum)
   (zone0-anchor?              : :boolean)
   (dred-retracted?            : :boolean)
   (msb-bytes                  : :fixnum)
   (lsb-bytes                  : :fixnum)
   (margin-certified-msb-only? : :boolean)
   (slab-offset                : :fixnum))
  transparent: #t final: #t)

(defstruct super32-sealed-dma-pack
  ((admitted?                : :boolean)
   (backend                  : :symbol)
   (substrate-id             : :symbol)
   (compute-wave-path        : :symbol)
   (descriptor-bytes         : :fixnum)
   (descriptor-u64           : :u64vector)
   (seal-digest-u64          : :integer)
   (ring-epoch               : :fixnum)
   (ring-enqueued?           : :boolean)
   (wave-domain              : :fixnum)
   (dred-epoch               : :fixnum)
   (plasticity-epoch         : :fixnum)
   (zone0-pinned-preserved?  : :boolean)
   (dred-zombies-excluded    : :fixnum)
   (msb-only-segments        : :fixnum)
   (lsb-escalated-segments   : :fixnum)
   (live-segments            : :fixnum)
   (scatter-gather-dma-bytes : :fixnum)
   (dense-full-dma-bytes     : :fixnum)
   (dma-shannon-gain         : :flonum)
   (pingpong-zero-hbm?       : :boolean)
   (breaks-roofline-ceiling? : :boolean))
  transparent: #t final: #t)
