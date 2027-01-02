;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(bitplane-dma +cxl-ub-chained-dma)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./chained-dma.ss" impl.))

(export CxlUbChainedDmaFeatureExports
        EnableCxlUbChainedDmaFeature)

(def CxlUbChainedDmaFeatureExports
  (.o (feature := 'cxl-ub-chained-dma-feature)
      (implementation := 'optical-cxl-ub-hash-chained-256b-super32-dma)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/cxl-ub-chained-dma/interface)
      (cxl-ub-chained-dma-iface := (impl.make-cxl-ub-chained-dma-iface))
      (CxlUbChainedDmaProto. := impl.CxlUbChainedDmaProto.)
      (make-optical-hop-spec := impl.make-optical-hop-spec)
      (pack-chained-cxl-ub-descriptors! := impl.pack-chained-cxl-ub-descriptors!)
      (verify-chained-cxl-ub-pack := impl.verify-chained-cxl-ub-pack)
      (recertify-cxl-ub-chained-dma-policy! := impl.recertify-cxl-ub-chained-dma-policy!)))

(def (EnableCxlUbChainedDmaFeature (inherited :~ object?))
  (.o (:: self inherited)
      (cxl-ub-chained-dma := CxlUbChainedDmaFeatureExports)))
