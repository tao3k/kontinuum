;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu +epistemic-tlb)` (ADR-0191).

(import (only-in :clan/poo/object .o object?)
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu)

(export EmmuEpistemicTlbExports
        EnableEmmuEpistemicTlb)

(def EmmuEpistemicTlbExports
  (.o (feature := 'epistemic-tlb)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/epistemic-tlb/interface)
      (tlb-mixin := EpistemicTlbMixin.)
      (persistence-mixin := EpistemicPersistenceMixin.)
      (short-circuit-emmu := ShortCircuitEmmu.)
      (l0-level := L0MorphismTlbLevel.)
      (l1-level := L1SlcMicroCoreLevel.)
      (l2-level := L2EpistemicFaultLevel.)
      (make-eva := make-eva)
      (make-slab := gambit-emmu-slab-create)
      (make-instance := make-short-circuit-emmu-instance)))

(def (EnableEmmuEpistemicTlb (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-tlb := EmmuEpistemicTlbExports)))
