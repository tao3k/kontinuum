;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Legacy Compatibility Alias Facade (`runtime/inference-engine/block-isolated-kv-attention`).
;;; Preserves Gerbil first-class `class-type-info` via `rename-in` while active
;;; modules consume `(emmu-kv +dual-view-isolation)` and
;;; `(oopp +block-isolated-attention)` directly via `prefix-in`.

(import :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout
        (rename-in :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout
                   (dual-view-layout block-isolated-kv-layout)
                   (dual-view-layout::t block-isolated-kv-layout::t)
                   (dual-view-layout? block-isolated-kv-layout?)
                   (make-dual-view-layout make-block-isolated-kv-layout)
                   (dual-view-layout-shared-prefix-len block-isolated-kv-layout-shared-prefix-len)
                   (dual-view-layout-block-starts block-isolated-kv-layout-block-starts)
                   (dual-view-layout-block-ends block-isolated-kv-layout-block-ends)
                   (dual-view-layout-block-count block-isolated-kv-layout-block-count)
                   (dual-view-layout-total-fact-end block-isolated-kv-layout-total-fact-end)
                   (dual-view-layout-active-mask block-isolated-kv-layout-active-mask)
                   (dual-view-layout-audit-mask block-isolated-kv-layout-audit-mask)
                   (dual-view-layout-audit-view? block-isolated-kv-layout-audit-view?)
                   (dual-view-layout-think-start block-isolated-kv-layout-think-start)
                   (dual-view-layout-think-end block-isolated-kv-layout-think-end)
                   (dual-view-layout-think-span-active? block-isolated-kv-layout-think-span-active?)
                   (dual-view-layout-think-retracted? block-isolated-kv-layout-think-retracted?)
                   (dual-view-layout-think-audit-retained? block-isolated-kv-layout-think-audit-retained?)
                   (dual-view-layout-dead-branch-starts block-isolated-kv-layout-dead-branch-starts)
                   (dual-view-layout-dead-branch-ends block-isolated-kv-layout-dead-branch-ends)
                   (dual-view-layout-dead-branch-count block-isolated-kv-layout-dead-branch-count)
                   (dual-view-layout-archived-think-starts block-isolated-kv-layout-archived-think-starts)
                   (dual-view-layout-archived-think-ends block-isolated-kv-layout-archived-think-ends)
                   (dual-view-layout-archived-think-count block-isolated-kv-layout-archived-think-count)
                   (create-layout create-block-isolated-kv-layout)
                   (retract-block! block-isolated-retract-block!)
                   (restore-block! block-isolated-restore-block!)
                   (purge-block! block-isolated-purge-block!)
                   (set-audit-view! block-isolated-set-audit-view!)
                   (block-active? block-isolated-block-active?)
                   (block-auditable? block-isolated-block-auditable?)
                   (begin-think-span! block-isolated-begin-think-span!)
                   (close-think-span! block-isolated-close-think-span!)
                   (retract-think-span! block-isolated-retract-think-span!)
                   (restore-think-span! block-isolated-restore-think-span!)
                   (think-span-retracted? block-isolated-think-span-retracted?)
                   (tombstone-branch-span! block-isolated-tombstone-branch-span!)
                   (dead-branch-count block-isolated-dead-branch-count)
                   (dead-branch-retracted-at? block-isolated-dead-branch-retracted-at?)
                   (archive-think-span! block-isolated-archive-think-span!)
                   (archived-think-count block-isolated-archived-think-count)
                   (retracted-think-spans block-isolated-retracted-think-spans)
                   (clone-layout block-isolated-clone-layout)
                   (attach-seq-layout! attach-seq-block-isolated-layout!)
                   (detach-seq-layout! detach-seq-block-isolated-layout!)
                   (seq-layout seq-block-isolated-layout))
        (rename-in :tao3k/kontinuum/runtime/oopp/features/block-isolated-attention/attention
                   (allows-key? block-isolated-allows-key?)))

(export
  block-isolated-kv-layout
  block-isolated-kv-layout::t
  block-isolated-kv-layout?
  make-block-isolated-kv-layout
  block-isolated-kv-layout-shared-prefix-len
  block-isolated-kv-layout-block-starts
  block-isolated-kv-layout-block-ends
  block-isolated-kv-layout-block-count
  block-isolated-kv-layout-total-fact-end
  block-isolated-kv-layout-active-mask
  block-isolated-kv-layout-audit-mask
  block-isolated-kv-layout-audit-view?
  block-isolated-kv-layout-think-start
  block-isolated-kv-layout-think-end
  block-isolated-kv-layout-think-span-active?
  block-isolated-kv-layout-think-retracted?
  block-isolated-kv-layout-think-audit-retained?
  block-isolated-kv-layout-dead-branch-starts
  block-isolated-kv-layout-dead-branch-ends
  block-isolated-kv-layout-dead-branch-count
  block-isolated-kv-layout-archived-think-starts
  block-isolated-kv-layout-archived-think-ends
  block-isolated-kv-layout-archived-think-count
  create-block-isolated-kv-layout
  block-isolated-retract-block! block-isolated-restore-block! block-isolated-purge-block!
  block-isolated-set-audit-view! block-isolated-block-active? block-isolated-block-auditable?
  block-isolated-begin-think-span! block-isolated-close-think-span!
  block-isolated-retract-think-span! block-isolated-restore-think-span!
  block-isolated-think-span-retracted?
  block-isolated-tombstone-branch-span! block-isolated-dead-branch-count
  block-isolated-dead-branch-retracted-at?
  block-isolated-archive-think-span! block-isolated-archived-think-count
  block-isolated-retracted-think-spans
  block-isolated-clone-layout block-isolated-allows-key?
  attach-seq-block-isolated-layout! detach-seq-block-isolated-layout!
  seq-block-isolated-layout)
