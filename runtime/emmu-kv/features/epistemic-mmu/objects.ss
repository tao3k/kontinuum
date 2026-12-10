;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +epistemic-mmu)`.

(import (only-in :clan/poo/object .o object?)
        "./arena.ss"
        "./frame.ss"
        "./policy.ss")

(export EmmuKvEpistemicMmuExports
        EnableEmmuKvEpistemicMmu)

(def EmmuKvEpistemicMmuExports
  (.o (feature := 'emmu-kv-epistemic-mmu)
      (implementation := 'emmu-kv-unified-epistemic-mmu-arena-frame-and-policy)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/interface)
      (epistemic-mmu-iface := (make-epistemic-mmu-iface))
      (arena-create := emmu-arena-create)
      (arena-close! := emmu-arena-close!)
      (arena-planes-disjoint? := emmu-arena-planes-disjoint?)
      (domain-from-kv-scope := emmu-domain-from-kv-scope)
      (split-merkle := emmu-split-merkle)
      (publish! := emmu-publish!)
      (pcore-read := emmu-pcore-read)
      (shadow-price := emmu-shadow-price)
      (pricing-sweep! := emmu-pricing-sweep!)
      (dred-invalidate! := emmu-dred-invalidate!)
      (verify-milestone! := emmu-verify-milestone!)
      (symbolic-escape! := emmu-symbolic-escape!)
      (deterministic-recall! := emmu-deterministic-recall!)
      (super32-create := emmu-super32-create)
      (super32-close! := emmu-super32-close!)
      (super32-build-block! := emmu-super32-build-block!)
      (super32-prune-neon := emmu-super32-prune-neon)
      (super32-prune-scalar := emmu-super32-prune-scalar)
      (frame-valid? := emmu-frame-valid?)
      (frame->sexp := emmu-frame->sexp)
      (sexp->frame := sexp->emmu-frame)
      (EmmuBasePolicy. := EmmuBasePolicy.)
      (EmmuHybridGdnQsaPolicy. := EmmuHybridGdnQsaPolicy.)
      (EmmuSlidingGlobalKvPolicy. := EmmuSlidingGlobalKvPolicy.)
      (EmmuMlaLatentPolicy. := EmmuMlaLatentPolicy.)
      (EmmuPureAttentionPolicy. := EmmuPureAttentionPolicy.)
      (resolve-policy-proto := emmu-resolve-policy-proto)
      (project-model-policy := emmu-project-model-policy)))

(def (EnableEmmuKvEpistemicMmu (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-mmu := EmmuKvEpistemicMmuExports)))
