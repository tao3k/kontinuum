;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature declaration for `(decode +kbp-bilinear-decoder)`.

(import (only-in :clan/poo/object .def)
        (only-in "./types.ss" DecodeKbpBilinearDecoderFeatureContract)
        (only-in "./objects.ss" EnableDecodeKbpBilinearDecoder))

(export Feature)

(.def Feature
  requires: '(epistemic-collapse/bitplane-fastweight)
  implied-modules: '()
  refine: EnableDecodeKbpBilinearDecoder
  contract: DecodeKbpBilinearDecoderFeatureContract)
