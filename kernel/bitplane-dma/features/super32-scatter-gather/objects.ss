;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(bitplane-dma +super32-scatter-gather)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./scatter-gather-dma.ss" impl.))

(export Super32ScatterGatherFeatureExports
        EnableSuper32ScatterGatherFeature)

(def Super32ScatterGatherFeatureExports
  (.o (feature := 'super32-scatter-gather-feature)
      (implementation := 'sealed-256b-super32-progressive-bitplane-scatter-gather-dma)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/super32-scatter-gather/interface)
      (scatter-gather-iface := (impl.make-super32-scatter-gather-iface))
      (Super32ScatterGatherProto. := impl.Super32ScatterGatherProto.)
      (make-page-request := impl.make-page-request)
      (pack-scatter-gather-descriptor! := impl.pack-scatter-gather-descriptor!)
      (verify-sealed-dma-pack := impl.verify-sealed-dma-pack)
      (recertify-bitplane-dma-policy! := impl.recertify-bitplane-dma-policy!)))

(def (EnableSuper32ScatterGatherFeature (inherited :~ object?))
  (.o (:: self inherited)
      (super32-scatter-gather := Super32ScatterGatherFeatureExports)))
