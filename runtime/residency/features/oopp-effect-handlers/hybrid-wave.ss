;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Unified Zero-C Algebraic-Effect Hybrid Wave Orchestrator
;;; (`runtime/residency/features/oopp-effect-handlers/hybrid-wave.ss`, architectural contract x architectural contract..0099).
;;;
;;; Unites ALL FIVE real C11 native engines under ONE policy-blind SRFI-226
;;; algebraic-effect wave with STRICTLY ZERO new C / Metal / CUDA lines:
;;;   1. `gdn-chunk-wave-compiler.ss` (`architectural contract`): stateless Chunked-WY GDN
;;;      readonly speculative draft eval + zero-rollback prefix commit (`S_0`
;;;      untouched `0-ULP` when an effect handler aborts before commit!).
;;;   2. `emmu-wave-executor.ss` (`architectural contract/0096`): Red-Team hardened batched
;;;      EMMU Super32-pruned sparse block attention (`o_proj` PEFT LoRA).
;;;   3. `moe-exfold-tripath.ss` + `heterogeneous-wave-graph.ss` (`architectural contract/0097`):
;;;      OOPP-3 Protected-Spine ExFold tri-path MoE routing + real ARM64 I8MM
;;;      `Q4_K_M` native actor GEMM (`gate_proj` PEFT LoRA).
;;;   4. `vocab-wave-compiler.ss` (`architectural contract`): fused `RMSNorm -> Q8_0` +
;;;      zero-logit-DRAM sparse-candidate `Q6_K` `I8MM` vocab-head + candidate-
;;;      indexed sparse `lm_head` PEFT LoRA (ZERO `[B, V]` allocation!).
;;;   5. `peft-adapter-bundle.ss` (`architectural contract`): whole-adapter multi-layer
;;;      `F32`/`F16`/`BF16` PEFT bundles + single-base-pass RLVR sparse-KL +
;;;      on-demand Episodic-TTT `O(|C| * r)` candidate re-scoring.
;;;
;;; Four declarative algebraic effects (`ZERO if/else policy sprawl` in the wave):
;;;   - `'gdn/commit-decision`
;;;   - `'epistemic/attention-epilogue`
;;;   - `'epistemic/vocab-epilogue`
;;;   - `'epistemic/ttt-escalate`

(import :std/interface
        (only-in :tao3k/kontinuum/std/ops/tensor-ops rmsnorm-rows-f32)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline
        :tao3k/kontinuum/runtime/wave-compiler/heterogeneous-wave-graph
        :tao3k/kontinuum/runtime/wave-compiler/vocab-wave-compiler
        :tao3k/kontinuum/runtime/wave-compiler/gdn-chunk-wave-compiler
        :tao3k/kontinuum/runtime/emmu-kv/wave-executor
        :tao3k/kontinuum/runtime/residency/delta-strata-safetensors
        :tao3k/kontinuum/runtime/residency/peft-adapter-bundle
        :tao3k/kontinuum/runtime/continuation/features/effect-handlers/handlers
        "./handlers.ss"
        "./types.ss"
        :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/atomic-cell-ops atomic-box-update!))

(export compute-candidate-epistemic-stats
        compute-sparse-reverse-kl
        make-gdn-commit-policy-handler
        make-epistemic-attention-telemetry-handler
        make-epistemic-vocab-entropy-handler
        make-episodic-ttt-escalation-handler
        execute-sparse-q6k-vocab-with-delta-effects!
        execute-sparse-q6k-rlvr-kl-wave!
        execute-unified-hybrid-oopp-wave!
        (struct-out runtime-oopp-effect-handlers-adapter)
        make-oopp-effect-handlers-iface)

;; Exact numerically stable softmax epistemic statistics on row `row-idx` of
;; compact `[B, |C|]` candidate logits (ZERO `[B, V]` DRAM scan!).
;; Returns hash with `entropy_nats`, `entropy_milli`, `top1_prob`, `margin`,
;; `top1_cand_idx`, `top1_token_id`.
(def (compute-candidate-epistemic-stats (logits-f32 : :f32vector)
                                        (cand-ids : :u32vector)
                                        (cand-count : :fixnum)
                                        (row-idx : :fixnum))
  (let* ((base (fx* row-idx cand-count))
         (max1 -1.0e38)
         (max2 -1.0e38)
         (best-ci 0))
    (let lp-m ((i 0))
      (when (fx< i cand-count)
        (let ((v (f32vector-ref logits-f32 (fx+ base i))))
          (cond
           ((fl> v max1)
            (set! max2 max1)
            (set! max1 v)
            (set! best-ci i))
           ((fl> v max2)
            (set! max2 v))))
        (lp-m (fx+ i 1))))
    (let ((z (let lp-z ((i 0) (acc 0.0))
               (if (fx>= i cand-count)
                 acc
                 (lp-z (fx+ i 1)
                       (fl+ acc (flexp (fl- (f32vector-ref logits-f32 (fx+ base i)) max1))))))))
      (let* ((log-z (fllog (flmax z 1.0e-30)))
             (ent   (let lp-e ((i 0) (acc 0.0))
                      (if (fx>= i cand-count)
                        (flmax 0.0 acc)
                        (let* ((lp (fl- (fl- (f32vector-ref logits-f32 (fx+ base i)) max1) log-z))
                               (p  (flexp lp)))
                          (lp-e (fx+ i 1) (fl- acc (fl* p lp)))))))
             (p1    (fl/ 1.0 (flmax z 1.0e-30)))
             (marg  (if (fx> cand-count 1) (fl- max1 max2) 0.0)))
        (hash ("entropy_nats"  ent)
              ("entropy_milli" (inexact->exact (flround (fl* ent 1000.0))))
              ("top1_prob"     p1)
              ("margin"        marg)
              ("top1_cand_idx" best-ci)
              ("top1_token_id" (u32vector-ref cand-ids best-ci)))))))

;; Exact closed-form reverse KL `D_KL(pi_actor || pi_ref)` on compact `[B, |C|]` logits
;; for row `row-idx`. Guaranteed `0.0` when `actor` and `ref` logits are identical!
(def (compute-sparse-reverse-kl (actor-f32 : :f32vector) (ref-f32 : :f32vector)
                                (cand-count : :fixnum) (row-idx : :fixnum)) => :flonum
  (let* ((base (fx* row-idx cand-count))
         (ma (let lp ((i 0) (m -1.0e38))
               (if (fx>= i cand-count) m
                 (lp (fx+ i 1) (flmax m (f32vector-ref actor-f32 (fx+ base i)))))))
         (mr (let lp ((i 0) (m -1.0e38))
               (if (fx>= i cand-count) m
                 (lp (fx+ i 1) (flmax m (f32vector-ref ref-f32 (fx+ base i)))))))
         (za (let lp ((i 0) (s 0.0))
               (if (fx>= i cand-count) s
                 (lp (fx+ i 1) (fl+ s (flexp (fl- (f32vector-ref actor-f32 (fx+ base i)) ma)))))))
         (zr (let lp ((i 0) (s 0.0))
               (if (fx>= i cand-count) s
                 (lp (fx+ i 1) (fl+ s (flexp (fl- (f32vector-ref ref-f32 (fx+ base i)) mr)))))))
         (lza (fllog (flmax za 1.0e-30)))
         (lzr (fllog (flmax zr 1.0e-30))))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i cand-count)
        (flmax 0.0 acc)
        (let* ((la (fl- (fl- (f32vector-ref actor-f32 (fx+ base i)) ma) lza))
               (lr (fl- (fl- (f32vector-ref ref-f32 (fx+ base i)) mr) lzr))
               (pa (flexp la)))
          (lp (fx+ i 1) (fl+ acc (fl* pa (fl- la lr)))))))))

;; 1. GDN speculative prefix commit policy handler (`'gdn/commit-decision`).
;; Payload: `(list chunk-len proposed-commit-len epilogue-hash)`.
;; Clamps decision safely into `[0, chunk-len]`.
(def (make-gdn-commit-policy-handler decide-fn)
  (cons 'gdn/commit-decision
        (lambda (payload ek)
          (let* ((T    (list-ref payload 0))
                 (prop (list-ref payload 1))
                 (epi  (list-ref payload 2))
                 (req  (if (procedure? decide-fn) (decide-fn T prop epi) prop))
                 (safe (max 0 (min T req))))
            (resume-effect-k! ek safe)))))

;; 2. Super32 sparse attention telemetry observer (`'epistemic/attention-epilogue`).
(def (make-epistemic-attention-telemetry-handler sink-box)
  (cons 'epistemic/attention-epilogue
        (lambda (payload ek)
          (when (atomic-box? sink-box) (atomic-box-set! sink-box payload))
          (resume-effect-k! ek 'ok))))

;; 3. Vocab epistemic entropy gate (`'epistemic/vocab-epilogue`).
;; Mode:
;;   - `'allow`: always resume with `'commit`.
;;   - `'abort-on-high-entropy`: if `max_entropy_milli > max-ent-milli` or
;;     `min_margin < min-marg`, immediately aborts via one-shot `abort-effect-k!`
;;     BEFORE GDN commit (`S_0` stays `0-ULP` bit-identical, zero COW rollback!).
;;   - `'escalate-ttt`: if threshold tripped, resumes with `'escalate-ttt` so the
;;     wave invokes `'epistemic/ttt-escalate` and re-scores ONLY `|C|` candidates!
(def (make-epistemic-vocab-entropy-handler mode
                                           max-entropy-milli: (max-ent-milli 1000000)
                                           min-margin: (min-marg -1.0e9)
                                           record-box: (rec-b #f))
  (cons 'epistemic/vocab-epilogue
        (lambda (payload ek)
          (when (atomic-box? rec-b) (atomic-box-set! rec-b payload))
          (let* ((ent-m (hash-get payload "max_entropy_milli"))
                 (marg  (hash-get payload "min_margin"))
                 (trip? (or (> ent-m max-ent-milli) (fl< marg min-marg))))
            (cond
             ((and trip? (eq? mode 'abort-on-high-entropy))
              (abort-effect-k! ek)
              (hash ("status"            'aborted-entropy-prune)
                    ("committed_len"     0)
                    ("max_entropy_milli" ent-m)
                    ("min_margin"        marg)))
             ((and trip? (eq? mode 'escalate-ttt))
              (resume-effect-k! ek 'escalate-ttt))
             (else
              (resume-effect-k! ek 'commit)))))))

;; 4. Episodic-TTT fast-weight escalation handler (`'epistemic/ttt-escalate`).
;; Returns `(list domain-tag ttt-delta-ids)` to apply strictly on `cand-ids` in O(|C|*r).
(def (make-episodic-ttt-escalation-handler (ttt-delta-ids : :list)
                                           counter-box: (cnt-b #f))
  (cons 'epistemic/ttt-escalate
        (lambda (payload ek)
          (when (atomic-box? cnt-b) (atomic-box-update! cnt-b (lambda (cur) (+ cur 1))))
          (let ((dtag (car payload)))
            (resume-effect-k! ek (list dtag ttt-delta-ids))))))

;; Real C11 Fused `RMSNorm -> Q8_0` + Sparse-Candidate `Q6_K` `I8MM` Vocab-Head
;; + Candidate-Indexed Sparse `lm_head` PEFT LoRA (ZERO `[B, V]` materialization!).
;; Note: `x-norm-f32` (optional) supplies the FP32 post-norm hidden vector for LoRA;
;; if `#f`, computes exact inline RMSNorm on `x-f32` so LoRA sees the same space as Q8_0.
(def (%compute-rmsnorm-f32 (x-f32 : :f32vector) (wn-f32 : :f32vector)
                           (B : :fixnum) (K : :fixnum) (eps : :flonum)) => :f32vector
  (rmsnorm-rows-f32 x-f32 wn-f32 B K eps))

(def (execute-sparse-q6k-vocab-with-delta-effects! (plan : vocab-wave-plan)
                                                   (x-f32 : :f32vector)
                                                   (w-norm-f32 : :f32vector)
                                                   (eps : :flonum)
                                                   (prepack-u8 : :u8vector)
                                                   (w-q6k-u8 : :u8vector)
                                                   (cand-ids : :u32vector)
                                                   (out-cand-f32 : :f32vector)
                                                   (slab-pool : worker-slab-pool)
                                                   (row-specs : :list)
                                                   (override-mode : :fixnum := -1)
                                                   base-calls-box: (bcalls-b #f))
  (let* ((B (vocab-wave-plan-batch plan))
         (K (vocab-wave-plan-hidden-dim plan))
         (C (vocab-wave-plan-cand-count plan))
         (w (vocab-wave-plan-workers plan)))
    (execute-rmsnorm-to-q8-fanout! x-f32 w-norm-f32 B K eps prepack-u8 slab-pool w)
    (execute-vocab-sparse-rows-fanout! plan prepack-u8 w-q6k-u8 cand-ids out-cand-f32 slab-pool override-mode)
    (when (atomic-box? bcalls-b) (atomic-box-update! bcalls-b (lambda (cur) (+ cur 1))))
    (let ((any-delta? (let lp ((rs row-specs))
                        (and (pair? rs) (or (pair? (cdar rs)) (lp (cdr rs)))))))
      (when any-delta?
        (let ((x-norm (%compute-rmsnorm-f32 x-f32 w-norm-f32 B K eps)))
          (let lp ((rs row-specs) (b 0))
            (when (pair? rs)
              (let ((dtag (caar rs))
                    (ids  (cdar rs)))
                (when (pair? ids)
                  (let ((strata (perform! 'resolve-delta-strata (list dtag ids))))
                    (apply-composed-sparse-vocab-deltas-row-f32!
                      strata x-norm cand-ids C out-cand-f32 b))))
              (lp (cdr rs) (fx+ b 1)))))))
    out-cand-f32))

;; Single-Base-Pass Sparse-Vocab RLVR Actor vs Reference Dual-Evaluation over REAL
;; C11 Fused `RMSNorm -> Q8_0` + `Q6_K` `I8MM`!
;; Computes base sparse logits ONCE, applies `ref-ids` & `actor-ids` strictly over `|C|`
;; candidates, and returns `(values ref-out act-out kl-vec max-diff)`.
(def (execute-sparse-q6k-rlvr-kl-wave! (plan : vocab-wave-plan)
                                       (x-f32 : :f32vector)
                                       (w-norm-f32 : :f32vector)
                                       (eps : :flonum)
                                       (prepack-u8 : :u8vector)
                                       (w-q6k-u8 : :u8vector)
                                       (cand-ids : :u32vector)
                                       (slab-pool : worker-slab-pool)
                                       reg
                                       (domain-tag : :integer)
                                       (ref-ids : :list)
                                       (actor-ids : :list)
                                       (override-mode : :fixnum := -1)
                                       base-calls-box: (bcalls-b #f))
  (let* ((B       (vocab-wave-plan-batch plan))
         (K       (vocab-wave-plan-hidden-dim plan))
         (C       (vocab-wave-plan-cand-count plan))
         (n       (fx* B C))
         (ref-out (make-f32vector n 0.0))
         (act-out (make-f32vector n 0.0))
         (kl-vec  (make-f32vector B 0.0))
         (hdl     (list (make-delta-strata-resolver-handler reg))))
    (execute-rmsnorm-to-q8-fanout! x-f32 w-norm-f32 B K eps prepack-u8 slab-pool (vocab-wave-plan-workers plan))
    (execute-vocab-sparse-rows-fanout! plan prepack-u8 w-q6k-u8 cand-ids ref-out slab-pool override-mode)
    (when (atomic-box? bcalls-b) (atomic-box-update! bcalls-b (lambda (cur) (+ cur 1))))
    (subf32vector-move! ref-out 0 n act-out 0)
    (when (or (pair? ref-ids) (pair? actor-ids))
      (let ((x-norm (%compute-rmsnorm-f32 x-f32 w-norm-f32 B K eps)))
        (when (pair? ref-ids)
          (with-oopp-effect-policy hdl
            (lambda ()
              (let ((ds (perform! 'resolve-delta-strata (list domain-tag ref-ids))))
                (apply-composed-sparse-vocab-deltas-batch-f32! ds x-norm cand-ids C ref-out B)))))
        (when (pair? actor-ids)
          (with-oopp-effect-policy hdl
            (lambda ()
              (let ((ds (perform! 'resolve-delta-strata (list domain-tag actor-ids))))
                (apply-composed-sparse-vocab-deltas-batch-f32! ds x-norm cand-ids C act-out B)))))))
    (let ((max-diff (let lp ((i 0) (md 0.0))
                      (if (fx>= i n) md
                        (lp (fx+ i 1)
                            (flmax md (flabs (fl- (f32vector-ref act-out i)
                                                  (f32vector-ref ref-out i)))))))))
      (let blp ((b 0))
        (when (fx< b B)
          (f32vector-set! kl-vec b (compute-sparse-reverse-kl act-out ref-out C b))
          (blp (fx+ b 1))))
      (values ref-out act-out kl-vec max-diff))))

(def (%summarize-batch-epistemic (logits : :f32vector) (cand-ids : :u32vector)
                                 (B : :fixnum) (C : :fixnum))
  (let lp ((b 0) (max-em 0) (min-mg 1.0e38) (rows '()))
    (if (fx>= b B)
      (hash ("max_entropy_milli" max-em)
            ("min_margin"        (if (fx> B 0) min-mg 0.0))
            ("rows"              (reverse rows)))
      (let ((st (compute-candidate-epistemic-stats logits cand-ids C b)))
        (lp (fx+ b 1)
            (max max-em (hash-get st "entropy_milli"))
            (flmin min-mg (hash-get st "margin"))
            (cons st rows))))))

;; Full 4-Stage Zero-C Unified Hybrid OOPP Wave (policy-blind body driven strictly
;; by SRFI-226 algebraic effects!):
;;   stage: Real C11 Chunked-WY GDN readonly speculative draft eval (`S_0` immutable!)
;;   stage: Real C11 Batched EMMU Super32 sparse block attention + `o_proj` PEFT LoRA
;;   stage: OOPP-3 `'cold-expert-miss` routing + real C11 `Q4_K_M` I8MM GEMM + `gate_proj` LoRA
;;   stage: Real C11 fused `RMSNorm -> Q8_0` + sparse `Q6_K` vocab-head + `lm_head` sparse LoRA
;;   Epilogue: `'epistemic/vocab-epilogue` ->
;;     * `'abort-on-high-entropy` aborts BEFORE stage (`S_0` untouched `0-ULP`!)
;;     * `'escalate-ttt` applies `episodic-ttt` delta strictly on `cand-ids` (zero base rerun!)
;;   stage: `'gdn/commit-decision` -> `execute-gdn-wy-commit-prefix-fanout!` (`0..T`)
(def (execute-unified-hybrid-oopp-wave! cfg)
  (let* ((pool        (hash-get cfg "slab_pool"))
         (dtag        (hash-get cfg "domain_tag"))
         ;; stage: GDN WY readonly eval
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
         ;; stage: Batched EMMU Super32 sparse attention
         (attn-plan   (hash-get cfg "attn_plan"))
         (attn-q      (hash-get cfg "attn_q"))
         (attn-k      (hash-get cfg "attn_k"))
         (attn-v      (hash-get cfg "attn_v"))
         (attn-rdoms  (hash-get cfg "attn_rdoms"))
         (attn-kept   (hash-get cfg "attn_kept"))
         (attn-vis    (hash-get cfg "attn_vis"))
         (attn-out    (hash-get cfg "attn_out"))
         (oproj-ids   (or (hash-get cfg "oproj_delta_ids") '()))
         ;; stage: ExFold MoE probe + Q4_K_M I8MM FFN
         (moe-probes  (or (hash-get cfg "moe_probes") '()))
         (ffn-plan    (hash-get cfg "ffn_plan"))
         (ffn-x       (hash-get cfg "ffn_x"))
         (ffn-wq4k    (hash-get cfg "ffn_wq4k"))
         (ffn-out     (hash-get cfg "ffn_out"))
         (ffn-mode    (or (hash-get cfg "ffn_mode") 0))
         (ffn-ids     (or (hash-get cfg "ffn_delta_ids") '()))
         ;; stage: Fused RMSNorm->Q8_0 + Sparse Q6_K Vocab-Head
         (voc-plan    (hash-get cfg "vocab_plan"))
         (voc-x       (hash-get cfg "vocab_x"))
         (voc-wn      (hash-get cfg "vocab_wn"))
         (voc-eps     (or (hash-get cfg "vocab_eps") 1.0e-6))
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
         (C-voc       (vocab-wave-plan-cand-count voc-plan)))
    ;; stage: Readonly GDN WY speculative draft evaluation (`gdn-s` NOT mutated!)
    (execute-gdn-wy-eval-fanout! gdn-plan gdn-s gdn-q gdn-k gdn-v gdn-a gdn-b gdn-delta gdn-out pool)
    ;; stage: Batched EMMU Super32 sparse attention + optional `o_proj` PEFT LoRA
    (execute-emmu-super32-batched-attn-fanout!
      attn-plan attn-q attn-k attn-v attn-rdoms attn-kept attn-vis attn-out pool)
    (when (pair? oproj-ids)
      (let ((ds (perform! 'resolve-delta-strata (list dtag oproj-ids))))
        (apply-composed-deltas-batch-f32! ds attn-q attn-out B-attn)))
    (perform! 'epistemic/attention-epilogue
              (hash ("n_blocks"              (emmu-batched-super32-plan-n-blocks attn-plan))
                    ("n_kept"                (emmu-batched-super32-plan-n-kept attn-plan))
                    ("compound_saving_milli" (emmu-batched-super32-plan-compound-saving-milli attn-plan))))
    ;; stage: OOPP-3 MoE routing effect + Q4_K_M I8MM GEMM + `gate_proj` PEFT LoRA
    (let ((moe-routes (map (lambda (p) (perform! 'cold-expert-miss p)) moe-probes))
          (ffn-specs  (let lp ((b 0) (acc '()))
                        (if (fx>= b B-ffn) (reverse acc)
                          (lp (fx+ b 1) (cons (cons dtag ffn-ids) acc))))))
      (execute-q4k-gemm-with-delta-effects! ffn-plan ffn-x ffn-wq4k ffn-out pool ffn-specs ffn-mode)
      ;; stage: Fused RMSNorm->Q8_0 + Sparse Q6_K vocab-head + candidate-sparse `lm_head` LoRA
      (let ((voc-specs (let lp ((b 0) (acc '()))
                         (if (fx>= b B-voc) (reverse acc)
                           (lp (fx+ b 1) (cons (cons dtag voc-ids) acc))))))
        (execute-sparse-q6k-vocab-with-delta-effects!
          voc-plan voc-x voc-wn voc-eps voc-pre voc-wq6k voc-cands voc-out pool voc-specs voc-mode
          base-calls-box: bcalls-b)
        ;; Epistemic Vocab Epilogue: may abort via `abort-effect-k!` BEFORE GDN commit,
        ;; OR trigger `'escalate-ttt` to re-score ONLY `cand-ids` (ZERO base GEMM rerun!).
        (let* ((epi0   (%summarize-batch-epistemic voc-out voc-cands B-voc C-voc))
               (action (perform! 'epistemic/vocab-epilogue epi0))
               (ttt-used? #f)
               (epi-final
                 (if (eq? action 'escalate-ttt)
                   (let* ((esc   (perform! 'epistemic/ttt-escalate (list dtag epi0)))
                          (tdtag (car esc))
                          (tids  (cadr esc)))
                     (when (pair? tids)
                       (let ((tds    (perform! 'resolve-delta-strata (list tdtag tids)))
                             (x-norm (%compute-rmsnorm-f32 voc-x voc-wn B-voc K-voc voc-eps)))
                         (apply-composed-sparse-vocab-deltas-batch-f32!
                           tds x-norm voc-cands C-voc voc-out B-voc)
                         (set! ttt-used? #t)))
                     (%summarize-batch-epistemic voc-out voc-cands B-voc C-voc))
                   epi0))
               ;; stage: Commit accepted prefix `[0, T]` into GDN `S_0` (single write sweep!)
               (T      (gdn-chunk-wave-plan-chunk-len gdn-plan))
               (commit (perform! 'gdn/commit-decision (list T prop-commit epi-final))))
          (execute-gdn-wy-commit-prefix-fanout! gdn-plan gdn-s gdn-k gdn-delta gdn-a commit pool)
          (hash ("status"                'committed)
                ("committed_len"         commit)
                ("ttt_escalated"         ttt-used?)
                ("moe_routes"            moe-routes)
                ("initial_epilogue"      epi0)
                ("final_epilogue"        epi-final)
                ("gdn_cow_saved_bytes"   (gdn-chunk-wave-plan-cow-saved-bytes gdn-plan))
                ("gdn_sweeps_saved"      (gdn-chunk-wave-plan-sweeps-saved gdn-plan))
                ("attn_saving_milli"     (emmu-batched-super32-plan-compound-saving-milli attn-plan))
                ("vocab_dram_saved_bytes" (vocab-wave-plan-dram-saved-bytes voc-plan))))))))

(defstruct runtime-oopp-effect-handlers-adapter () final: #t)

(defmethod {make-exfold-handler runtime-oopp-effect-handlers-adapter}
  (lambda (_self spine-mask hot-expert-ids exfold-tbl)
    (make-exfold-cold-expert-handler spine-mask hot-expert-ids exfold-tbl)))
(defmethod {make-audit-handler runtime-oopp-effect-handlers-adapter}
  (lambda (_self hot-expert-ids)
    (make-audit-0ulp-cold-expert-handler hot-expert-ids)))
(defmethod {make-delta-resolver-handler runtime-oopp-effect-handlers-adapter}
  (lambda (_self reg)
    (make-delta-strata-resolver-handler reg)))
(defmethod {make-epistemic-alarm-handler runtime-oopp-effect-handlers-adapter}
  (lambda (_self)
    (make-epistemic-sink-alarm-handler)))
(defmethod {compute-epistemic-stats runtime-oopp-effect-handlers-adapter}
  (lambda (_self logits-f32 cand-ids-u32 cand-count row-idx)
    (compute-candidate-epistemic-stats logits-f32 cand-ids-u32 cand-count row-idx)))
(defmethod {compute-reverse-kl runtime-oopp-effect-handlers-adapter}
  (lambda (_self actor-f32 ref-f32 cand-count row-idx)
    (compute-sparse-reverse-kl actor-f32 ref-f32 cand-count row-idx)))

(def (make-oopp-effect-handlers-iface)
  (OoppEffectHandlersIface (make-runtime-oopp-effect-handlers-adapter)))
