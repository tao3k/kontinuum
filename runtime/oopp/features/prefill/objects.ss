;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(oopp +prefill)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        (prefix-in "./prefill.ss" impl.))

(export OoppPrefillFeatureExports
        EnableOoppPrefillFeature)

(defstruct prefill-obj-adapter () final: #t)
(defmethod {make-scheduler prefill-obj-adapter} (lambda (_s ct ml) (impl.make-scheduler chunk-tokens: ct max-layers: ml)))
(defmethod {plan-chunk prefill-obj-adapter} (lambda (_s w ph pr po bt ct cl rb ro) (impl.plan-chunk w ph pr po bt ct cl rb ro)))
(defmethod {slice-prompt-into-chunks prefill-obj-adapter} (lambda (_s sc tot pr) (impl.slice-prompt-into-chunks sc tot pr)))
(defmethod {sort-waves-out-of-order prefill-obj-adapter} (lambda (_s ws) (impl.sort-waves-out-of-order ws)))

(def OoppPrefillFeatureExports
  (.o (feature := 'oopp-prefill-feature)
      (implementation := 'oopp-out-of-order-pyramidal-chunk-prefill)
      (library := 'tao3k/kontinuum/runtime/oopp/features/prefill/interface)
      (prefill-iface := (OoppPrefillFeatureIface (make-prefill-obj-adapter)))
      (PrefillProto. := impl.PrefillProto.)
      (make-scheduler := impl.make-scheduler)
      (plan-chunk := impl.plan-chunk)
      (slice-prompt-into-chunks := impl.slice-prompt-into-chunks)
      (sort-waves-out-of-order := impl.sort-waves-out-of-order)))

(def (EnableOoppPrefillFeature (inherited :~ object?))
  (.o (:: self inherited)
      (prefill := OoppPrefillFeatureExports)))
