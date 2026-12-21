;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .@ object?)
        "../../objects.ss")

(export std-decoding-eagle3-feature EnableStdDecodingEagle3)

(.def std-decoding-eagle3-feature
  feature: 'std-decoding-eagle3
  implementation: 'pure-eagle3-feature-tree-decoding-spec
  (Eagle3DecodingProto. := Eagle3DecodingProto.)
  (eagle-adaptive-tree-width := eagle-adaptive-tree-width)
  (rule-pack := (.@ Eagle3DecodingProto. rule-pack))
  (tunable-schema := (.@ Eagle3DecodingProto. tunable-schema)))

(def (EnableStdDecodingEagle3 (inherited :~ object?))
  (.o (:: self inherited)
      (eagle3 := std-decoding-eagle3-feature)))
