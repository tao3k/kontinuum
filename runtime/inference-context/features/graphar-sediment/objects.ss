;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Objects for `Runtime.InferenceContext` Feature (`+graphar-sediment`).

(import (only-in :clan/poo/object .def .o .mix)
        "./org-mrr-graphar-sediment.ss"
        "./org-mrr-graphar-disk-store.ss"
        "./org-mrr-graphar-delta-store.ss"
        "./org-mrr-graphar-merkle-index.ss"
        "./org-mrr-graphar-merkle-store.ss"
        "./org-mrr-graphar-delta-compactor.ss"
        "./emmu-kv-disk-accelerator-port.ss"
        "./kontgar-streaming-sediment.ss")

(export
  GraphArSedimentFeature.
  graphar-sediment-feature
  EnableGraphArSediment
  (import: "./kontgar-streaming-sediment.ss"))

(.def GraphArSedimentFeature.
  sediment-adapter:  OrgMrrGraphArSedimentAdapter.
  duckdb-view:       MrrDataDuckDbViewDescriptor.
  disk-store:        PersistentMrrGraphArStore.
  emmu-slab-store:   PersistentEmmuKvSlabStore.
  kontgar-streaming: KontgarStreamingSediment.)

(.def graphar-sediment-feature
  feature:        'graphar-sediment
  implementation: 'mrr-graphar-merkle-delta-sediment-and-emmu-disk-accelerator
  sediment:       GraphArSedimentFeature.)

(def (EnableGraphArSediment scope)
  (.mix (.o graphar-sediment: graphar-sediment-feature)
        scope))
