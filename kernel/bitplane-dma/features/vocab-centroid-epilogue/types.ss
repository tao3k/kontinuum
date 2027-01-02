;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Types and `:std/interface` contract for `(bitplane-dma +vocab-centroid-epilogue)`
;;; (`kernel/bitplane-dma/features/vocab-centroid-epilogue/types.ss`, `< 400 LOC`).

(import :std/interface
        (only-in :tao3k/kontinuum/std/contracts/types make-feature-scope-contract))

(export
  (interface-out VocabCentroidEpilogueFeatureIface)
  VocabCentroidEpilogueFeatureContract
  (struct-out vocab-epilogue-descriptor-pack))

(declare (block) (standard-bindings) (extended-bindings))

(interface VocabCentroidEpilogueFeatureIface
  (pack-vocab-centroid-epilogue-descriptor! ring backend wave-domain dred-epoch active-m-rows
                                            vq-idx w-flat h-vec)
  (verify-vocab-centroid-epilogue-pack pack ring expected-domain min-dred-epoch)
  (recertify-vocab-centroid-epilogue-policy! obl-handle new-outward-guard-ppm new-min-dfa-span))

(def VocabCentroidEpilogueFeatureContract
  (make-feature-scope-contract
    'bitplane-dma/vocab-centroid-epilogue
    'vocab-centroid-epilogue
    'vocab-centroid-epilogue-feature
    'outward-cauchy-schwarz-256b-vocab-epilogue
    required-export-slot: 'vocab-centroid-epilogue-iface))

(defstruct vocab-epilogue-descriptor-pack
  ((admitted?                   : :boolean)
   (verdict-tag                 : :symbol)
   (backend                     : :symbol)
   (wave-path                   : :symbol)
   (wave-domain                 : :fixnum)
   (ring-epoch                  : :fixnum)
   (dred-epoch                  : :fixnum)
   (outward-rounding-certified? : :boolean)
   (outward-guard-ppm           : :fixnum)
   (zero-ulp-argmax-verified?   : :boolean)
   (winner-id                   : :fixnum)
   (winner-logit                : :flonum)
   (mode                        : :symbol)
   (dfa-span-tokens             : :fixnum)
   (hot-rows-evaluated          : :fixnum)
   (cold-clusters-total         : :fixnum)
   (cold-clusters-pruned        : :fixnum)
   (cold-clusters-scanned       : :fixnum)
   (rows-evaluated              : :fixnum)
   (epilogue-dram-bytes         : :fixnum)
   (dense-lmhead-bytes          : :fixnum)
   (shannon-epilogue-gain       : :flonum)
   (descriptor-u64              : :u64vector)
   (seal-u60                    : :integer))
  transparent: #t final: #t)
