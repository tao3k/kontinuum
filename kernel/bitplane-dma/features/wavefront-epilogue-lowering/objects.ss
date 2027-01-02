;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(bitplane-dma +wavefront-epilogue-lowering)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./wavefront-lowering.ss" impl.))

(export WavefrontEpilogueLoweringFeatureExports
        EnableWavefrontEpilogueLoweringFeature)

(def WavefrontEpilogueLoweringFeatureExports
  (.o (feature := 'wavefront-epilogue-lowering-feature)
      (implementation := 'persistent-tri-silicon-wavefront-epilogue-lowering)
      (library := 'tao3k/kontinuum/kernel/bitplane-dma/features/wavefront-epilogue-lowering/interface)
      (wavefront-epilogue-lowering-iface := (impl.make-wavefront-epilogue-lowering-iface))
      (WavefrontEpilogueLoweringProto. := impl.WavefrontEpilogueLoweringProto.)
      (lower-persistent-wavefront-epilogue-frame! := impl.lower-persistent-wavefront-epilogue-frame!)
      (verify-wavefront-epilogue-frame := impl.verify-wavefront-epilogue-frame)
      (recertify-wavefront-lowering-policy! := impl.recertify-wavefront-lowering-policy!)))

(def (EnableWavefrontEpilogueLoweringFeature (inherited :~ object?))
  (.o (:: self inherited)
      (wavefront-epilogue-lowering := WavefrontEpilogueLoweringFeatureExports)))
