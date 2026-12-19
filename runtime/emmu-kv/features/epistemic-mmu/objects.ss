;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yuanxu Feature refinement object for `(emmu-kv +epistemic-mmu)`.

(import (only-in :clan/poo/object .o object?)
        "./types.ss"
        "./arena.ss"
        "./frame.ss"
        "./policy.ss"
        "./cst.ss"
        "./expert-vm.ss"
        "./coordinator.ss"
        "./agent-protocol.ss")

(export EmmuKvEpistemicMmuExports
        EnableEmmuKvEpistemicMmu
        make-epistemic-mmu-workflow-iface)

(defstruct epistemic-mmu-workflow-adapter () final: #t)

(defmethod {cst-from-plain-text epistemic-mmu-workflow-adapter}
  (lambda (_self domain-tag chunks toks-per-chunk)
    (emmu-cst-from-plain-text domain-tag chunks toks-per-chunk)))

(defmethod {cst-diff-and-plan epistemic-mmu-workflow-adapter}
  (lambda (_self old-root new-root)
    (emmu-cst-diff-and-plan old-root new-root)))

(defmethod {plan-host-residency epistemic-mmu-workflow-adapter}
  (lambda (_self prof host-ram-bytes policy-override)
    (emmu-plan-host-residency prof host-ram-bytes policy-override)))

(defmethod {agent-id-valid? epistemic-mmu-workflow-adapter}
  (lambda (_self s)
    (emmu-agent-id-valid? s)))

(defmethod {agent-request-valid? epistemic-mmu-workflow-adapter}
  (lambda (_self req)
    (emmu-agent-request-valid? req)))

(defmethod {agent-request->sexp epistemic-mmu-workflow-adapter}
  (lambda (_self req)
    (emmu-agent-request->sexp req)))

(defmethod {sexp->agent-request epistemic-mmu-workflow-adapter}
  (lambda (_self sx)
    (sexp->emmu-agent-request sx)))

(def (make-epistemic-mmu-workflow-iface)
  (EpistemicMmuWorkflowIface (make-epistemic-mmu-workflow-adapter)))

(def EmmuKvEpistemicMmuExports
  (.o (feature := 'emmu-kv-epistemic-mmu)
      (implementation := 'emmu-kv-unified-epistemic-mmu-arena-frame-and-policy)
      (library := 'tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/interface)
      (epistemic-mmu-iface := (make-epistemic-mmu-iface))
      (epistemic-mmu-workflow-iface := (make-epistemic-mmu-workflow-iface))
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
      (project-model-policy := emmu-project-model-policy)
      (cst-make-node := emmu-cst-make-node)
      (cst-edit-child := emmu-cst-edit-child)
      (cst-from-plain-text := emmu-cst-from-plain-text)
      (cst-diff-and-plan := emmu-cst-diff-and-plan)
      (cst-make-tok-cache := emmu-cst-make-tok-cache)
      (cst-tokenize-incremental! := emmu-cst-tokenize-incremental!)
      (EmmuMemoryResidencyPolicy. := EmmuMemoryResidencyPolicy.)
      (plan-host-residency := emmu-plan-host-residency)
      (vm-create := emmu-vm-create)
      (vm-close! := emmu-vm-close!)
      (pack-open := emmu-pack-open)
      (pack-close! := emmu-pack-close!)
      (coordinator-create := emmu-coordinator-create)
      (coordinator-create-for-profile := emmu-coordinator-create-for-profile)
      (coordinator-close! := emmu-coordinator-close!)
      (coordinator-admit-and-checkpoint! := emmu-coordinator-admit-and-checkpoint!)
      (coordinator-restore-and-prune := emmu-coordinator-restore-and-prune)
      (agent-id-valid? := emmu-agent-id-valid?)
      (agent-request-valid? := emmu-agent-request-valid?)
      (agent-request->sexp := emmu-agent-request->sexp)
      (sexp->agent-request := sexp->emmu-agent-request)
      (agent-protocol-handle := emmu-agent-protocol-handle)))

(def (EnableEmmuKvEpistemicMmu (inherited :~ object?))
  (.o (:: self inherited)
      (epistemic-mmu := EmmuKvEpistemicMmuExports)))
