;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +wavefront-epilogue-lowering)`
;;; (`kernel/bitplane-dma/features/wavefront-epilogue-lowering/types.ss`, `< 400 LOC`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out WavefrontEpilogueLoweringFeatureIface)
  WavefrontEpilogueLoweringFeatureContract
  (struct-out wavefront-epilogue-frame))

(declare (block) (standard-bindings) (extended-bindings))

(interface WavefrontEpilogueLoweringFeatureIface
  (lower-persistent-wavefront-epilogue-frame! ring backend wave-domain min-dred-epoch
                                              active-m-rows sg-pack vce-pack)
  (verify-wavefront-epilogue-frame frame ring expected-domain min-dred-epoch)
  (recertify-wavefront-lowering-policy! obl-handle new-sram-cap-bytes new-min-headroom-bytes
                                        new-max-spill-bytes))

(def WavefrontEpilogueLoweringFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/wavefront-epilogue-lowering
    'wavefront-epilogue-lowering
    'wavefront-epilogue-lowering-feature
    'persistent-tri-silicon-wavefront-epilogue-lowering
    required-export-slot: 'wavefront-epilogue-lowering-iface))

(defstruct wavefront-epilogue-frame
  ((admitted?                   : :boolean)
   (verdict-tag                 : :symbol)
   (backend                     : :symbol)
   (substrate-id                : :symbol)
   (wave-path                   : :symbol)
   (wave-domain                 : :fixnum)
   (ring-epoch                  : :fixnum)
   (dred-epoch                  : :fixnum)
   (active-m-rows               : :fixnum)
   (interstage-hbm-spill-bytes  : :fixnum)
   (required-sram-bytes         : :fixnum)
   (hardware-sram-cap-bytes     : :fixnum)
   (sram-within-budget?         : :boolean)
   (source-sg-seal-u60          : :integer)
   (source-vce-seal-u60         : :integer)
   (source-cxl-seal-u60         : :integer)
   (zero-ulp-parity-certified?  : :boolean)
   (winner-id                   : :fixnum)
   (epilogue-mode               : :symbol)
   (dfa-span-tokens             : :fixnum)
   (wavefront-dram-bytes        : :fixnum)
   (unfused-host-loop-bytes     : :fixnum)
   (shannon-wavefront-gain      : :flonum)
   (descriptor-u64              : :u64vector)
   (seal-u60                    : :integer))
  transparent: #t final: #t)
