;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(import (only-in :clan/poo/object .def .o .@ object?)
        "../../objects.ss")

(export std-decoding-jacobi-feature EnableStdDecodingJacobi)

(.def std-decoding-jacobi-feature
  feature: 'std-decoding-jacobi
  implementation: 'pure-jacobi-fixed-point-decoding-spec
  (JacobiDecodingProto. := JacobiDecodingProto.)
  (jacobi-adaptive-window-width := jacobi-adaptive-window-width)
  (rule-pack := (.@ JacobiDecodingProto. rule-pack))
  (tunable-schema := (.@ JacobiDecodingProto. tunable-schema)))

(def (EnableStdDecodingJacobi (inherited :~ object?))
  (.o (:: self inherited)
      (jacobi := std-decoding-jacobi-feature)))
