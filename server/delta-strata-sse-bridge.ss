;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Stage-Ordered SSE-Disconnect Zero-Rollback Algebraic Effect Bridge
;;; (`server/delta-strata-sse-bridge.ss`, ADR-0066 x ADR-0094 x ADR-0099 x REQ-IDWR-36).
;;;
;;; Strictly ZERO new C / Metal / CUDA lines. Bridges:
;;;   1. Client disconnect / SSE socket close -> 1-shot SRFI-226 `abort-effect-k!`
;;;      via `'sse/check-alive` before Stages 2, 3, 4, and 5 (`commit_len = 0`,
;;;      GDN recurrent state `S_0` preserved literally `0-ULP` with zero 60 MiB
;;;      COW rollback copy, skipping `5 - k` downstream compute stages!).
;;;   2. Pre-cached `x_norm` pass-through (`"vocab_x_norm"`) eliminating duplicate
;;;      FP32 RMSNorm recomputation between base sparse LoRA & Episodic-TTT re-score.
;;;   3. OpenAI `"base:a1+a2"` multi-adapter live sparse `Q6_K` execution with
;;;      fail-closed HTTP `403` tenant isolation BEFORE touching any C11 kernel.

(import :clan/poo/object
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu/wave-executor
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/server/effect-handlers
        :tao3k/kontinuum/server/oopp-effect-handlers
        :tao3k/kontinuum/server/oopp-hybrid-wave-effects)

(export make-sse-disconnect-abort-handler
        compute-cached-rmsnorm-f32
        execute-unified-hybrid-oopp-wave/sse-guarded!
        execute-adapted-model-sparse-vocab!)

;; Compute post-RMSNorm FP32 activations ONCE so both base sparse `lm_head` LoRA
;; and on-demand Episodic-TTT re-scoring share the exact same buffer (zero duplicate scan).
(def (compute-cached-rmsnorm-f32 (x-f32 : :f32vector) (wn-f32 : :f32vector)
                                 (B : :fixnum) (K : :fixnum) (eps : :flonum)) => :f32vector
  (let ((out (make-f32vector (fx* B K) 0.0)))
    (let blp ((b 0))
      (when (fx< b B)
        (let* ((base (fx* b K))
               (ss   (let slp ((i 0) (acc 0.0))
                       (if (fx>= i K) acc
                         (let ((v (f32vector-ref x-f32 (fx+ base i))))
                           (slp (fx+ i 1) (fl+ acc (fl* v v)))))))
               (inv  (fl/ 1.0 (flsqrt (fl+ (fl/ ss (exact->inexact K)) eps)))))
          (let olp ((i 0))
            (when (fx< i K)
              (f32vector-set! out (fx+ base i)
                              (fl* (fl* (f32vector-ref x-f32 (fx+ base i)) inv)
                                   (f32vector-ref wn-f32 i)))
              (olp (fx+ i 1)))))
        (blp (fx+ b 1))))
    out))

;; Algebraic effect handler for `'sse/check-alive`.
;; Payload: `(list stage-k stage-label trace-hash)`.
;; When `(client-alive?-fn stage-k)` returns `#f`, immediately aborts via 1-shot
;; `abort-effect-k!`, skipping all `5 - stage-k` remaining stages (`commit_len = 0`)!
(def (make-sse-disconnect-abort-handler client-alive?-fn
                                        abort-count-box: (ab-b #f))
  (cons 'sse/check-alive
        (lambda (payload ek)
          (let ((stage-k (list-ref payload 0))
                (label   (list-ref payload 1))
                (trace   (list-ref payload 2)))
            (if (and (procedure? client-alive?-fn) (not (client-alive?-fn stage-k)))
              (begin
                (when (box? ab-b) (set-box! ab-b (+ (unbox ab-b) 1)))
                (abort-effect-k! ek)
                (hash ("status"            'aborted-sse-disconnect)
                      ("abort_after_stage" stage-k)
                      ("abort_label"       label)
                      ("stages_skipped"    (max 0 (- 5 stage-k)))
                      ("committed_len"     0)
                      ("trace"             trace)))
              (resume-effect-k! ek 'alive))))))

(def (%batch-epistemic-summary (logits : :f32vector) (cand-ids : :u32vector)
                               (B : :fixnum) (C : :fixnum))
  (let lp ((b 0) (max-em 0) (min-mg 1.0e38))
    (if (fx>= b B)
      (hash ("max_entropy_milli" max-em)
            ("min_margin"        (if (fx> B 0) min-mg 0.0)))
      (let ((st (compute-candidate-epistemic-stats logits cand-ids C b)))
        (lp (fx+ b 1)
            (max max-em (hash-get st "entropy_milli"))
            (flmin min-mg (hash-get st "margin")))))))

;; 5-Stage SSE-Guarded Unified Hybrid OOPP Wave (policy-blind SRFI-226 body!):
;;   Stage 1: Real C11 Chunked-WY GDN readonly draft eval (`S_0` immutable)
;;     -> perform! `'sse/check-alive` (1 'after-gdn-eval)   [skips 4 stages]
;;   Stage 2: Real C11 Batched EMMU Super32 sparse attention + `o_proj` PEFT LoRA
;;     -> perform! `'sse/check-alive` (2 'after-super32)    [skips 3 stages]
;;   Stage 3: OOPP-3 ExFold routing + real C11 `Q4_K_M` I8MM FFN + `gate_proj` LoRA
;;     -> perform! `'sse/check-alive` (3 'after-q4k-ffn)    [skips 2 stages]
;;   Stage 4: Real C11 fused `RMSNorm->Q8_0` + sparse `Q6_K` vocab + cached `x_norm` LoRA
;;     -> Epistemic vocab epilogue (may abort or escalate Episodic-TTT reusing `x_norm`!)
;;     -> perform! `'sse/check-alive` (4 'before-gdn-commit) [skips 1 stage]
;;   Stage 5: `'gdn/commit-decision` -> `execute-gdn-wy-commit-prefix-smp!` (`0..T`)
(def (execute-unified-hybrid-oopp-wave/sse-guarded! cfg)
  (let* ((pool        (hash-get cfg "slab_pool"))
         (dtag        (hash-get cfg "domain_tag"))
         (gdn-plan    (hash-get cfg "gdn_plan"))
         (gdn-s       (hash-get cfg "gdn_s"))
         (gdn-q       (hash-get cfg "gdn_q"))
         (gdn-k       (hash-get cfg "gdn_k"))
         (gdn-v       (hash-get cfg "gdn_v"))
         (gdn-a       (hash-get cfg "gdn_alpha"))
         (gdn-b       (hash-get cfg "gdn_beta"))
         (gdn-delta   (hash-get cfg "gdn_delta"))
         (gdn-out     (hash-get cfg "gdn_out"))
         (prop-commit (hash-get cfg "proposed_commit_len"))
         (attn-plan   (hash-get cfg "attn_plan"))
         (attn-q      (hash-get cfg "attn_q"))
         (attn-k      (hash-get cfg "attn_k"))
         (attn-v      (hash-get cfg "attn_v"))
         (attn-rdoms  (hash-get cfg "attn_rdoms"))
         (attn-kept   (hash-get cfg "attn_kept"))
         (attn-vis    (hash-get cfg "attn_vis"))
         (attn-out    (hash-get cfg "attn_out"))
         (oproj-ids   (or (hash-get cfg "oproj_delta_ids") '()))
         (moe-probes  (or (hash-get cfg "moe_probes") '()))
         (ffn-plan    (hash-get cfg "ffn_plan"))
         (ffn-x       (hash-get cfg "ffn_x"))
         (ffn-wq4k    (hash-get cfg "ffn_wq4k"))
         (ffn-out     (hash-get cfg "ffn_out"))
         (ffn-mode    (or (hash-get cfg "ffn_mode") 0))
         (ffn-ids     (or (hash-get cfg "ffn_delta_ids") '()))
         (voc-plan    (hash-get cfg "vocab_plan"))
         (voc-x       (hash-get cfg "vocab_x"))
         (voc-wn      (hash-get cfg "vocab_wn"))
         (voc-eps     (or (hash-get cfg "vocab_eps") 1.0e-6))
         (voc-xnorm-in (hash-get cfg "vocab_x_norm"))
         (voc-pre     (hash-get cfg "vocab_prepack"))
         (voc-wq6k    (hash-get cfg "vocab_wq6k"))
         (voc-cands   (hash-get cfg "vocab_cands"))
         (voc-out     (hash-get cfg "vocab_out"))
         (voc-mode    (or (hash-get cfg "vocab_mode") -1))
         (voc-ids     (or (hash-get cfg "vocab_delta_ids") '()))
         (bcalls-b    (hash-get cfg "vocab_base_calls_box"))
         (B-attn      (emmu-batched-super32-plan-batch-size attn-plan))
         (B-ffn       (fused-ffn-wave-plan-batch ffn-plan))
         (B-voc       (vocab-wave-plan-batch voc-plan))
         (K-voc       (vocab-wave-plan-hidden-dim voc-plan))
         (C-voc       (vocab-wave-plan-cand-count voc-plan))
         (trace       (let ((h (make-hash-table)))
                        (hash-put! h "gdn_eval_ran" #f)
                        (hash-put! h "super32_ran" #f)
                        (hash-put! h "ffn_ran" #f)
                        (hash-put! h "vocab_ran" #f)
                        (hash-put! h "gdn_commit_ran" #f)
                        (hash-put! h "xnorm_computed_count" 0)
                        h)))
    ;; Stage 1: Readonly GDN WY speculative draft evaluation (`S_0` untouched!)
    (execute-gdn-wy-eval-smp! gdn-plan gdn-s gdn-q gdn-k gdn-v gdn-a gdn-b gdn-delta gdn-out pool)
    (hash-put! trace "gdn_eval_ran" #t)
    (perform! 'sse/check-alive (list 1 'after-gdn-eval trace))

    ;; Stage 2: Batched EMMU Super32 sparse attention + optional `o_proj` PEFT LoRA
    (execute-emmu-super32-batched-attn-smp!
      attn-plan attn-q attn-k attn-v attn-rdoms attn-kept attn-vis attn-out pool)
    (when (pair? oproj-ids)
      (let ((ds (perform! 'resolve-delta-strata (list dtag oproj-ids))))
        (apply-composed-deltas-batch-f32! ds attn-q attn-out B-attn)))
    (hash-put! trace "super32_ran" #t)
    (perform! 'epistemic/attention-epilogue
              (hash ("n_blocks" (emmu-batched-super32-plan-n-blocks attn-plan))
                    ("n_kept"   (emmu-batched-super32-plan-n-kept attn-plan))
                    ("compound_saving_milli" (emmu-batched-super32-plan-compound-saving-milli attn-plan))))
    (perform! 'sse/check-alive (list 2 'after-super32 trace))

    ;; Stage 3: OOPP-3 MoE ExFold + real C11 Q4_K_M I8MM FFN + `gate_proj` PEFT LoRA
    (let ((moe-routes (map (lambda (p) (perform! 'cold-expert-miss p)) moe-probes))
          (ffn-specs  (let lp ((b 0) (acc '()))
                        (if (fx>= b B-ffn) (reverse acc)
                          (lp (fx+ b 1) (cons (cons dtag ffn-ids) acc))))))
      (execute-q4k-gemm-with-delta-effects! ffn-plan ffn-x ffn-wq4k ffn-out pool ffn-specs ffn-mode)
      (hash-put! trace "ffn_ran" #t)
      (perform! 'sse/check-alive (list 3 'after-q4k-ffn trace))

      ;; Stage 4: Fused RMSNorm->Q8_0 + sparse Q6_K vocab + single cached `x_norm`
      (execute-rmsnorm-to-q8-smp! voc-x voc-wn B-voc K-voc voc-eps voc-pre pool
                                  (vocab-wave-plan-workers voc-plan))
      (execute-vocab-sparse-rows-smp! voc-plan voc-pre voc-wq6k voc-cands voc-out pool voc-mode)
      (when (box? bcalls-b) (set-box! bcalls-b (+ (unbox bcalls-b) 1)))
      (let ((xnorm-cache voc-xnorm-in))
        (def (get-xnorm!)
          (unless xnorm-cache
            (set! xnorm-cache (compute-cached-rmsnorm-f32 voc-x voc-wn B-voc K-voc voc-eps))
            (hash-put! trace "xnorm_computed_count" (+ (hash-get trace "xnorm_computed_count") 1)))
          xnorm-cache)
        (when (pair? voc-ids)
          (let ((ds (perform! 'resolve-delta-strata (list dtag voc-ids))))
            (apply-composed-sparse-vocab-deltas-batch-f32! ds (get-xnorm!) voc-cands C-voc voc-out B-voc)))
        (hash-put! trace "vocab_ran" #t)
        (let* ((epi0   (%batch-epistemic-summary voc-out voc-cands B-voc C-voc))
               (action (perform! 'epistemic/vocab-epilogue epi0))
               (ttt?   #f)
               (epi1
                 (if (eq? action 'escalate-ttt)
                   (let* ((esc   (perform! 'epistemic/ttt-escalate (list dtag epi0)))
                          (tdtag (car esc))
                          (tids  (cadr esc)))
                     (when (pair? tids)
                       (let ((tds (perform! 'resolve-delta-strata (list tdtag tids))))
                         (apply-composed-sparse-vocab-deltas-batch-f32!
                           tds (get-xnorm!) voc-cands C-voc voc-out B-voc)
                         (set! ttt? #t)))
                     (%batch-epistemic-summary voc-out voc-cands B-voc C-voc))
                   epi0)))
          ;; Final SSE guard right BEFORE mutating GDN recurrent state `S_0`!
          (perform! 'sse/check-alive (list 4 'before-gdn-commit trace))
          ;; Stage 5: Commit exact accepted prefix into `gdn-s`
          (let* ((T      (gdn-chunk-wave-plan-chunk-len gdn-plan))
                 (commit (perform! 'gdn/commit-decision (list T prop-commit epi1))))
            (execute-gdn-wy-commit-prefix-smp! gdn-plan gdn-s gdn-k gdn-delta gdn-a commit pool)
            (hash-put! trace "gdn_commit_ran" #t)
            (hash ("status"           'committed)
                  ("committed_len"    commit)
                  ("stages_skipped"   0)
                  ("ttt_escalated"    ttt?)
                  ("moe_routes"       moe-routes)
                  ("initial_epilogue" epi0)
                  ("final_epilogue"   epi1)
                  ("trace"            trace))))))))

;; Execute OpenAI `model: "base:a1+a2"` sparse `Q6_K` vocab-head through the REST
;; control plane. Fails closed with HTTP `403` BEFORE invoking any C11 kernel if
;; ANY adapter belongs to another tenant!
(def (execute-adapted-model-sparse-vocab! cp (model-spec : :string) (req-domain : :integer)
                                          (plan : vocab-wave-plan)
                                          (x-f32 : :f32vector) (wn-f32 : :f32vector)
                                          (eps : :flonum) (prepack-u8 : :u8vector)
                                          (w-q6k-u8 : :u8vector) (cand-ids : :u32vector)
                                          (out-cand-f32 : :f32vector) (slab-pool : worker-slab-pool)
                                          (override-mode : :fixnum := -1)
                                          base-calls-box: (bcalls-b #f))
  (let-values (((ok? code base-or-rsn dids)
                (.call cp .resolve-model-deltas model-spec req-domain -1 'lm_head)))
    (if (not ok?)
      (values code base-or-rsn #f)
      (let* ((B   (vocab-wave-plan-batch plan))
             (rs  (let lp ((b 0) (acc '()))
                    (if (fx>= b B) (reverse acc) (lp (fx+ b 1) (cons (cons req-domain dids) acc)))))
             (hdl (list (make-delta-strata-resolver-handler (.call cp .registry)))))
        (with-oopp-effect-policy hdl
          (lambda ()
            (execute-sparse-q6k-vocab-with-delta-effects!
              plan x-f32 wn-f32 eps prepack-u8 w-q6k-u8 cand-ids out-cand-f32 slab-pool rs
              override-mode base-calls-box: bcalls-b)))
        (values 200 base-or-rsn dids)))))
