;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o object?))
(export FeatureExports EnableFeature)

(def FeatureExports
  (.o (feature := 'gguf-tokenizer)
      (owner-module := 'idwr-mesh)
      (requirement-id := "REQ-IDWR-34")
      (summary := "Native GGUF/HF BPE vocab loader, encoder & UTF-8 piece decoder")))

(def (EnableFeature (inherited :~ object?))
  (.o (:: self inherited)
      (gguf-tokenizer := FeatureExports)))
