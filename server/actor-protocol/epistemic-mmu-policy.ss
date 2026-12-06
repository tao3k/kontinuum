;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Universal Model-Agnostic Gerbil-POO EMMU Policy Projection
;;; (`server/actor-protocol/epistemic-mmu-policy.ss`, ADR-0081, ADR-0013):
;;;   Derives an exact Epistemic MMU (EMMU) payload & compression policy for ANY
;;;   `ModelProfile.` (Qwen4-35B-A3B, Gemma-4, DeepSeek-V3, Llama-4, OpenJev-4B,
;;;   Qwen2/3, or any future model family) purely from its orthogonal POO slots
;;;   (`state-kind`, `ssm-slot-bytes`, `kv-block-bytes`, `n-layers`) with
;;;   ZERO model-name switch tables and ZERO lines of C per new model!

(import (only-in :clan/poo/object .o .@ .has?))

(export EmmuBasePolicy.
        (struct-out emmu-model-policy)
        emmu-project-model-policy)

;; Base POO prototype for universal EMMU invariants shared by ALL models.
(def EmmuBasePolicy.
  (.o dual-plane-64b?:       #t
      split-merkle?:         #t
      neon-ghost-scan?:      #t
      verified-escape-only?: #t
      anti-trap-breaker?:    #t
      max-coupled-rollbacks: 2
      max-ghost-hamming:     32))

;; Materialized typed policy projected from any `ModelProfile.` POO instance.
(defstruct emmu-model-policy
  ((profile-id             : :symbol)
   (state-kind             : :symbol)
   (payload-mode           : :symbol)  ; 'hybrid-gdn-plus-attn | 'mla-latent-zero-rope | 'pure-attn-block-diag
   (n-layers               : :fixnum)
   (dual-plane-64b?        : :boolean)
   (split-merkle?          : :boolean)
   (neon-ghost-scan?       : :boolean)
   (anti-trap-breaker?     : :boolean)
   (gdn-stratified-cow?    : :boolean)
   (conv1d-seam-guard?     : :boolean)
   (block-diag-exact-100%? : :boolean)
   (raw-scope-bytes        : :fixnum)
   (est-emmu-scope-bytes   : :fixnum))
  transparent: #t
  final: #t)

;; Universal zero-hardcoding projection from ANY `ModelProfile.` POO object.
(def (emmu-project-model-policy prof)
  (let* ((pid        (if (.has? prof profile-id) (.@ prof profile-id) 'unknown-profile))
         (skind      (if (.has? prof state-kind) (.@ prof state-kind) 'paged-kv))
         (nl         (if (.has? prof n-layers) (.@ prof n-layers) 1))
         (ssm-bytes  (if (.has? prof ssm-slot-bytes) (.@ prof ssm-slot-bytes) 0))
         (kv-bytes   (if (.has? prof kv-block-bytes) (.@ prof kv-block-bytes) 65536))
         (has-ssm?   (> ssm-bytes 0))
         (is-mla?    (and (not has-ssm?) (eq? skind 'mla-latent)))
         (pmode      (cond
                      (has-ssm? 'hybrid-gdn-plus-attn)
                      (is-mla?  'mla-latent-zero-rope)
                      (else     'pure-attn-block-diag)))
         (raw-bytes  (if has-ssm? (+ ssm-bytes kv-bytes) kv-bytes))
         ;; Stratified CoW GDN compresses recurrent state ~5x (REQ-EMMU-6);
         ;; pure Attention & MLA inherit exact 0-ULP block-diagonal / zero-RoPE sharing.
         (est-bytes  (if has-ssm?
                       (+ (quotient ssm-bytes 5) kv-bytes)
                       kv-bytes)))
    (make-emmu-model-policy
     pid skind pmode nl
     (.@ EmmuBasePolicy. dual-plane-64b?)
     (.@ EmmuBasePolicy. split-merkle?)
     (.@ EmmuBasePolicy. neon-ghost-scan?)
     (.@ EmmuBasePolicy. anti-trap-breaker?)
     has-ssm?
     has-ssm?
     (not has-ssm?)
     raw-bytes
     est-bytes)))
