;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots)

(def module-name 'speculative-plane)
(def module-runtime-plane 'actor-plane)
(def library-roots
  '("runtime-profile"
    "mode-selector"
    "spec-verify"
    "spec-batch"
    "self-spec"
    "spec-wave-cascade"
    "jepa-speculative-cascade"))
