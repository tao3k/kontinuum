;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .@ object?)
        "../../objects.ss")

(export std-decoding-eagle4-feature EnableStdDecodingEagle4)

(.def std-decoding-eagle4-feature
  feature: 'std-decoding-eagle4
  implementation: 'pure-eagle4-scalable-tree-decoding-spec
  (Eagle4DecodingProto. := Eagle4DecodingProto.)
  (eagle-adaptive-tree-width := eagle-adaptive-tree-width)
  (rule-pack := (.@ Eagle4DecodingProto. rule-pack))
  (tunable-schema := (.@ Eagle4DecodingProto. tunable-schema)))

(def (EnableStdDecodingEagle4 (inherited :~ object?))
  (.o (:: self inherited)
      (eagle4 := std-decoding-eagle4-feature)))
