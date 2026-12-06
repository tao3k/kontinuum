;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

(export module-name module-runtime-plane library-roots formal-requirements)

(def module-name 'idwr-mesh)
(def module-runtime-plane 'true-smp)
(def library-roots
  '("actor-protocol/idwr-inline-router"
    "actor-protocol/idwr-sparse-pager"
    "actor-protocol/idwr-markov-moe-mesh"
    "actor-protocol/idwr-epoch-burst-decoder"
    "actor-protocol/idwr-remote-moe-worker"
    "actor-protocol/idwr-desktop-session"))
(def formal-requirements
  '("REQ-IDWR-19" "REQ-IDWR-20" "REQ-IDWR-21" "REQ-IDWR-22" "REQ-IDWR-23"
    "REQ-IDWR-24" "REQ-IDWR-25" "REQ-IDWR-26" "REQ-IDWR-27" "REQ-IDWR-28"))
