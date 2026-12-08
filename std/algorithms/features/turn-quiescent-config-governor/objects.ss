;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Objects for `Std.Algorithms` Feature #28 (`+turn-quiescent-config-governor`).

(import :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        "types.ss")

(export
  +turn-quiescent-config-feature-id+
  TurnQuiescentConfigFence.
  TurnQuiescentConfigEngine.
  turn-config-fence-create
  turn-config-fence?
  turn-config-fence-open-turn!
  turn-config-fence-stage-tool!
  turn-config-fence-close-think!
  turn-config-fence-close-turn!
  turn-config-fence-apply-reload!
  turn-config-fence-begin-shadow!
  turn-config-fence-finalize-shadow!
  turn-config-fence-alloc-gdn-slot!
  turn-config-fence-release-gdn-slot!
  turn-config-fence-draining-pinned-count
  turn-config-fence-safe?
  turn-config-fence-stats)
