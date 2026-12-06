;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Composable Gerbil-POO EMMU Policy Hierarchy (`REQ-EMMU-14`, ADR-0081, ADR-0013):
;;;   Clean separation between model architecture profiles (`ModelProfile.`) and
;;;   EMMU memory-plane optimization strategies via Gerbil-POO prototype
;;;   inheritance (`@`, `.def`, `.o`, `.@`, `.call`, `.has?`):
;;;     - `EmmuBasePolicy.`            — universal EMMU invariants shared by all models
;;;     - `EmmuHybridGdnQsaPolicy.`    — 75% GDN + 25% QSA hybrid (`Qwen4-35B-A3B`, `OpenJev-4B`)
;;;     - `EmmuSlidingGlobalKvPolicy.` — Sliding+Global K=V (`Gemma-4-26B-A4B`, `Gemma-4-31B`,
;;;                                      91.67% Tier-3 KV elided before Super32 d=512!)
;;;     - `EmmuMlaLatentPolicy.`       — MLA compressed latent (`DeepSeek-V3`)
;;;     - `EmmuPureAttentionPolicy.`   — standard GQA/MHA (`Llama-4-MoE`, `Qwen2/3`)
;;;
;;;   Adding or tuning ANY model requires ONLY editing profile slots or declaring
;;;   a 2-line POO child prototype (`(.def (Custom. @ EmmuSlidingGlobalKvPolicy.) ...)`),
;;;   with ZERO model-name switch tables and ZERO lines of C!

(import (only-in :clan/poo/object .def .o .@ .call .has?))

(export EmmuBasePolicy.
        EmmuHybridGdnQsaPolicy.
        EmmuSlidingGlobalKvPolicy.
        EmmuMlaLatentPolicy.
        EmmuPureAttentionPolicy.
        (struct-out emmu-model-policy)
        emmu-resolve-policy-proto
        emmu-project-model-policy)

;; Materialized typed policy projected from any `(ModelProfile., EmmuPolicy.)` pair.
(defstruct emmu-model-policy
  ((profile-id             : :symbol)
   (state-kind             : :symbol)
   (payload-mode           : :symbol)
   (n-layers               : :fixnum)
   (global-layer-count     : :fixnum)
   (elided-layer-count     : :fixnum)
   (dual-plane-64b?        : :boolean)
   (split-merkle?          : :boolean)
   (neon-ghost-scan?       : :boolean)
   (anti-trap-breaker?     : :boolean)
   (gdn-stratified-cow?    : :boolean)
   (conv1d-seam-guard?     : :boolean)
   (k-eq-v-halving?        : :boolean)
   (block-diag-exact-100%? : :boolean)
   (super32-head-dim       : :fixnum)
   (super32-sink-blocks    : :fixnum)
   (super32-local-blocks   : :fixnum)
   (tier3-kv-retain-bps    : :fixnum)
   (raw-scope-bytes        : :fixnum)
   (est-emmu-scope-bytes   : :fixnum))
  transparent: #t
  final: #t)

(defrule (%slot-or obj key default)
  (if (.has? obj key) (.@ obj key) default))

(def (%align-dim8 (d : :fixnum))
  (if (<= d 0)
    128
    (* (quotient (+ d 7) 8) 8)))

(def (%calc-global-layers (n-layers : :fixnum) (every : :fixnum))
  (if (<= every 1)
    n-layers
    (max 1 (quotient n-layers every))))

(def (%calc-retain-bps (n-layers : :fixnum) (n-global : :fixnum) (k-eq-v? : :boolean))
  (if (<= n-layers 0)
    0
    (let ((denom (if k-eq-v? (* n-layers 2) n-layers)))
      (quotient (* 10000 n-global) denom))))

;; 1. Base POO prototype: universal EMMU invariants + default `.project` method.
(def EmmuBasePolicy.
  (.o
    payload-mode:           'pure-attn-block-diag
    dual-plane-64b?:        #t
    split-merkle?:          #t
    neon-ghost-scan?:       #t
    verified-escape-only?:  #t
    anti-trap-breaker?:     #t
    packstore-tenant-dedup?: #t
    super32-exact-bound?:   #t
    gdn-stratified-cow?:    #f
    conv1d-seam-guard?:     #f
    block-diag-exact-100%?: #t
    max-coupled-rollbacks:  2
    max-ghost-hamming:      32
    super32-block-tokens:   32
    super32-sink-blocks:    4
    super32-local-blocks:   32
    gdn-compress-divisor:   5

    ;; Virtual POO hooks overridable by any child prototype in 1 line:
    .global-interval:
      (lambda (prof)
        (cond
         ((.has? prof global-every) (.@ prof global-every))
         ((.has? prof qsa-every)    (.@ prof qsa-every))
         (else 1)))

    .k-eq-v?:
      (lambda (prof)
        (and (.has? prof attention-k-eq-v?) (.@ prof attention-k-eq-v?)))

    .super32-dim:
      (lambda (prof)
        (%align-dim8
         (cond
          ((.has? prof global-head-dim) (.@ prof global-head-dim))
          ((.has? prof head-dim)        (.@ prof head-dim))
          (else 128))))

    .sink-blocks:
      (lambda (prof)
        (if (.has? prof qsa-sink-blocks)
          (.@ prof qsa-sink-blocks)
          super32-sink-blocks))

    .local-blocks:
      (lambda (prof)
        (cond
         ((.has? prof qsa-local-blocks) (.@ prof qsa-local-blocks))
         ((and (.has? prof sliding-window) (> (.@ prof sliding-window) 0))
          (max 1 (quotient (.@ prof sliding-window) super32-block-tokens)))
         (else super32-local-blocks)))

    .project:
      (lambda (prof)
        (let* ((pid       (%slot-or prof profile-id 'unknown-profile))
               (skind     (%slot-or prof state-kind 'paged-kv))
               (nl        (max 1 (%slot-or prof n-layers 1)))
               (g-int     (.global-interval prof))
               (ng        (%calc-global-layers nl g-int))
               (ne        (- nl ng))
               (keqv?     (.k-eq-v? prof))
               (rbps      (%calc-retain-bps nl ng keqv?))
               (s32-dim   (.super32-dim prof))
               (s32-sink  (.sink-blocks prof))
               (s32-loc   (.local-blocks prof))
               (ssm-bytes (%slot-or prof ssm-slot-bytes 0))
               (kv-bytes  (%slot-or prof kv-block-bytes 65536))
               (raw-bytes (if (> ssm-bytes 0) (+ ssm-bytes kv-bytes) kv-bytes))
               (est-kv    (max 1 (quotient (* kv-bytes rbps) 10000)))
               (est-bytes (if gdn-stratified-cow?
                            (+ (quotient ssm-bytes gdn-compress-divisor) est-kv)
                            est-kv)))
          (make-emmu-model-policy
           pid skind payload-mode nl ng ne
           dual-plane-64b? split-merkle? neon-ghost-scan? anti-trap-breaker?
           gdn-stratified-cow? conv1d-seam-guard? keqv? block-diag-exact-100%?
           s32-dim s32-sink s32-loc rbps raw-bytes est-bytes)))))

;; 2. Hybrid GDN + QSA/GQA prototype (`Qwen4-35B-A3B`, `OpenJev-4B`, ...).
(.def (EmmuHybridGdnQsaPolicy. @ EmmuBasePolicy.)
  payload-mode:           'hybrid-gdn-plus-attn
  gdn-stratified-cow?:    #t
  conv1d-seam-guard?:     #t
  block-diag-exact-100%?: #f)

;; 3. Sliding-Window + Global Attention K=V prototype (`Gemma-4-26B-A4B`, `Gemma-4-31B`, ...).
;;    Inherits all universal invariants and automatically derives 91.67% Tier-3 KV
;;    elision (5/6 sliding layers elided + K=V 2x halving) + Super32 d=512!
(.def (EmmuSlidingGlobalKvPolicy. @ EmmuBasePolicy.)
  payload-mode:           'sliding-global-kv-block-diag
  gdn-stratified-cow?:    #f
  conv1d-seam-guard?:     #f
  block-diag-exact-100%?: #t)

;; 4. MLA Zero-RoPE Latent prototype (`DeepSeek-V3`, ...).
(.def (EmmuMlaLatentPolicy. @ EmmuBasePolicy.)
  payload-mode:           'mla-latent-zero-rope
  gdn-stratified-cow?:    #f
  conv1d-seam-guard?:     #f
  block-diag-exact-100%?: #t)

;; 5. Standard Pure-Attention GQA/MHA prototype (`Llama-4-MoE`, `Qwen2/3`, ...).
(.def (EmmuPureAttentionPolicy. @ EmmuBasePolicy.)
  payload-mode:           'pure-attn-block-diag
  gdn-stratified-cow?:    #f
  conv1d-seam-guard?:     #f
  block-diag-exact-100%?: #t)

;; Resolve capability prototype purely from orthogonal POO slots (zero model-name switches).
;; Honors any profile-embedded `emmu-policy:` POO slot directly!
(def (emmu-resolve-policy-proto prof)
  (cond
   ((.has? prof emmu-policy)
    (.@ prof emmu-policy))
   ((and (.has? prof ssm-slot-bytes) (> (.@ prof ssm-slot-bytes) 0))
    EmmuHybridGdnQsaPolicy.)
   ((and (.has? prof state-kind) (eq? (.@ prof state-kind) 'mla-latent))
    EmmuMlaLatentPolicy.)
   ((and (.has? prof sliding-window) (> (.@ prof sliding-window) 0)
         (.has? prof global-every) (> (.@ prof global-every) 1))
    EmmuSlidingGlobalKvPolicy.)
   (else
    EmmuPureAttentionPolicy.)))

;; Universal zero-hardcoding POO projection; optional `policy-override` accepts
;; any caller-extended POO child prototype (`@ EmmuSlidingGlobalKvPolicy.`, etc.).
(def (emmu-project-model-policy prof (policy-override #f))
  (let ((proto (or policy-override (emmu-resolve-policy-proto prof))))
    (.call proto .project prof)))
