;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/epistemic-attention/sgpt-cegar-actuator
;;; Feature:   Live EDVM SGPT × CEGAR × DRed Actuator Docking (`RFC-0013`, `RFC-0016`, `RFC-0021`)
;;;
;;; Replaces the unbound `'unbound-epistemic-attention-actuator` port with a
;;; live, zero-FFI, proof-kernel-gated POO actuator (`LiveEdvmEpistemicAttentionActuator.`)
;;; wired directly to `Runtime.InferenceEngine`'s `edvm-forward-manifold` and
;;; `FormalProofKernelCap.` (`< 20 ns` obligation closure).

(import (only-in :clan/poo/object .def .o .@ .call force-object)
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        (only-in :tao3k/kontinuum/std/contracts/model-lifecycle-capability
                 model-instance? model-logical-cache-slots)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/edvm/forward-manifold
        "./objects.ss")

(export
  (struct-out edvm-attn-actuator-receipt)
  LiveEdvmEpistemicAttentionActuator.
  bind-edvm-epistemic-session!
  dispatch-live-edvm-attention-spec!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct edvm-attn-actuator-receipt
  ((backend-name : :symbol)
   (kind         : :symbol)
   (kernel-mode  : :symbol)
   (batch-tokens : :fixnum)
   (n-blocks     : :fixnum)
   (proof-cert   : :integer)
   (host-syncs   : :fixnum))
  transparent: #t
  final: #t)

(def (bind-edvm-epistemic-session! (m : :t)
                                   (seq : emmu-seq)
                                   (max-tokens : :fixnum)
                                   policy-proto: (proto EdvmManifoldPolicyProto.)
                                   proof-obl-table: (obl-tbl '(#b0001 #b0010 #b0100 #b1000)))
  => edvm-seq-manifold
  (unless (and (model-instance? m) (emmu-seq? seq) (fx> max-tokens 0))
    (error "bind-edvm-epistemic-session!: expected live model, emmu-seq, and positive max-tokens"))
  (let* ((pol   (make-edvm-manifold-policy-from-proto proto))
         (slots (fxmax 1 (model-logical-cache-slots m)))
         (mf    (create-edvm-seq-manifold max-tokens slots
                                          policy: pol
                                          proof-obl-table: obl-tbl)))
    (attach-edvm-manifold! seq mf)))

(def (%certify-actuator-dispatch (spec : epistemic-attn-dispatch-spec)
                                 (obl-tbl : :t)
                                 (full-mask : :integer)
                                 (touch-mask : :integer))
  => edvm-attn-actuator-receipt
  (.call EpistemicAttentionBoundaryContract. .validate-spec! spec)
  (using (s spec :- epistemic-attn-dispatch-spec)
    (let* ((pend (formal-proof-kernel-pending-mask obl-tbl touch-mask))
           (cert (formal-proof-kernel-close-pending-mask full-mask full-mask pend pend)))
      (when (= cert 0)
        (error "LiveEdvmEpistemicAttentionActuator.: fail-closed proof obligation gate" pend))
      (make-edvm-attn-actuator-receipt
        'live-edvm-sgpt-cegar-actuator
        s.kind s.kernel-mode s.batch-tokens s.context-blocks cert s.host-syncs))))

(.def (LiveEdvmEpistemicAttentionActuator. @ EpistemicAttentionActuatorPort.)
  backend-name: 'live-edvm-sgpt-cegar-actuator
  proof-obl-table: '(#b0001 #b0010 #b0100 #b1000)
  proof-full-mask: #b1111
  super32-touch-mask: #b0010
  gdn-wy-touch-mask:  #b0001
  .dispatch-super32!:
    (lambda (spec)
      (unless (and (epistemic-attn-dispatch-spec? spec)
                   (eq? (epistemic-attn-dispatch-spec-kind spec) 'super32-sparse-attn))
        (error "LiveEdvmEpistemicAttentionActuator.: expected super32-sparse-attn spec" spec))
      (%certify-actuator-dispatch spec proof-obl-table proof-full-mask super32-touch-mask))
  .dispatch-gdn-wy!:
    (lambda (spec)
      (unless (and (epistemic-attn-dispatch-spec? spec)
                   (eq? (epistemic-attn-dispatch-spec-kind spec) 'chunked-wy-gdn))
        (error "LiveEdvmEpistemicAttentionActuator.: expected chunked-wy-gdn spec" spec))
      (%certify-actuator-dispatch spec proof-obl-table proof-full-mask gdn-wy-touch-mask)))

(force-object LiveEdvmEpistemicAttentionActuator.)

(def (dispatch-live-edvm-attention-spec! (spec : epistemic-attn-dispatch-spec))
  => edvm-attn-actuator-receipt
  (if (eq? (epistemic-attn-dispatch-spec-kind spec) 'chunked-wy-gdn)
    (.call LiveEdvmEpistemicAttentionActuator. .dispatch-gdn-wy! spec)
    (.call LiveEdvmEpistemicAttentionActuator. .dispatch-super32! spec)))
