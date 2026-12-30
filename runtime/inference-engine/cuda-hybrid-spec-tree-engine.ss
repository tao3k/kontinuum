;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Hybrid `GDN + OOPP` Multi-Branch Speculative Tree Verification
;;; & Autonomous Suffix-Trie Tree Drafter (`SRFI-226` Continuation Tree on
;;; Physical CUDA Silicon): zero extra weight/snapshot VRAM, cached per-`M`
;;; `1-CB` tapes, hazard-free in-place KV path compaction, zero-replay `GDN`
;;; winner commit, and `100%` literal `0-ULP` parity across every branch
;;; (`runtime/inference-engine/cuda-hybrid-spec-tree-engine.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-gguf-reader
                 cuda-gguf-tensor-dims cuda-gguf-tensor-offset
                 cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-resident-whole-model-graph
                 cuda-whole-model-engine-dev cuda-whole-model-engine-idx
                 cuda-whole-model-engine-layer-bufs cuda-whole-model-engine-layer-base-offs
                 cuda-whole-model-engine-layer-states cuda-whole-model-engine-emb-buf
                 cuda-whole-model-engine-out-w-buf cuda-whole-model-engine-out-norm-buf
                 cuda-whole-model-engine-vce-bufs cuda-whole-model-step!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-vce2-batch-spec-ast
                 cuda-vce2-batch-emit-lmhead!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-whole-model-spec-prefill-engine
                 cuda-whole-model-spec-ctx cuda-whole-model-spec-ctx-base
                 cuda-whole-model-spec-ctx-psos cuda-whole-model-spec-ctx-bufs
                 cuda-whole-model-spec-ctx-snap-states cuda-whole-model-spec-ctx-snap-slots
                 cuda-whole-model-spec-ctx-vce-batch-psos cuda-whole-model-spec-ctx-vce-batch-bufs
                 cuda-whole-model-spec-ctx-vce-tau-mnats cuda-whole-model-spec-ctx-vce-max-surv
                 cuda-whole-model-spec-ctx-replay-fallbacks cuda-whole-model-spec-rollback!)
        (only-in :tao3k/kontinuum/runtime/inference-engine/cuda-autonomous-spec-drafter
                 cuda-autonomous-drafter cuda-autonomous-drafter-hist cuda-autonomous-drafter-len
                 cuda-autonomous-drafter-idx4 cuda-autonomous-drafter-idx3 cuda-autonomous-drafter-idx2
                 cuda-autonomous-drafter-trans cuda-autonomous-drafter-ingest-token!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-resolve-pso! blind-gpu-dev-submit-tape!
                 blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export (struct-out cuda-spec-tree-plan) (struct-out cuda-hybrid-tree-ctx) (struct-out cuda-hybrid-tree-gen-stats)
        cuda-make-spec-tree-plan cuda-spec-tree-select-winner cuda-tree-drafter-propose-tree
        cuda-hybrid-spec-tree-attach! cuda-hybrid-spec-tree-reset-telemetry!
        cuda-hybrid-spec-tree-wave! cuda-hybrid-spec-tree-verify-and-commit!
        cuda-hybrid-tree-generate! cuda-hybrid-spec-tree-detach!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-spec-tree-plan (tok-ids parents depths anc-masks n-branches max-depth) transparent: #t final: #t)

(defstruct cuda-hybrid-tree-ctx
  (spec-ctx psos tree-meta-buf compact-tape compact-n tape-cache
   tree-waves multi-branch-rescues total-tree-drafted total-tree-accepted
   zero-replay-commits kv-compactions)
  transparent: #t final: #t)

(defstruct cuda-hybrid-tree-gen-stats
  (tokens-generated waves-m1 waves-tree total-drafted total-accepted
   multi-branch-rescues zero-replay-commits kv-compactions replay-fallbacks
   mean-accepted-per-tree-wave wall-seconds tok-per-sec)
  transparent: #t final: #t)

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def (%model-cfg idx)
  (let* ((meta (cuda-gguf-index-meta idx)) (tmap (cuda-gguf-index-tensors idx))
         (arch (or (hash-get meta "general.architecture") "qwen35moe"))
         (mp   (lambda (k d) (or (hash-get meta (string-append arch "." k)) d))))
    (vector (mp "block_count" 40) (mp "embedding_length" 2048) (mp "attention.head_count" 16)
            (mp "attention.head_count_kv" 2) (mp "attention.key_length" 256) (mp "rope.dimension_count" 64)
            (exact->inexact (mp "rope.freq_base" 10000000.0)) (exact->inexact (mp "attention.layer_norm_rms_epsilon" 1e-6))
            (mp "expert_count" 256) (mp "expert_used_count" 8) (mp "expert_feed_forward_length" 512)
            (mp "expert_shared_feed_forward_length" 512) (mp "ssm.group_count" 16) (mp "ssm.time_step_rank" 32)
            (mp "ssm.state_size" 128) (cadr (cuda-gguf-tensor-dims (hash-ref tmap "output.weight"))))))

;; Validate topological tree (`parent[0] = -1, 0 <= parent[m] < m`) & compute depths/ancestor masks.
(def (cuda-make-spec-tree-plan (tok-ids : :list) (parents : :list)) => cuda-spec-tree-plan
  (let* ((M (length tok-ids)) (tv (list->vector tok-ids)) (pv (list->vector parents)))
    (unless (and (fx>= M 1) (fx<= M 8) (fx= (vector-length pv) M) (fx= (vector-ref pv 0) -1))
      (error "cuda-make-spec-tree-plan: invalid tree topology" M parents))
    (let ((depths (make-vector M 0)) (masks (make-vector M 0)) (has-ch (make-vector M #f)) (max-d 0))
      (vector-set! masks 0 1)
      (let lp ((m 1))
        (when (fx< m M)
          (let ((p (vector-ref pv m)))
            (unless (and (fx>= p 0) (fx< p m)) (error "cuda-make-spec-tree-plan: parent not topological" m p))
            (let ((d (fx+ (vector-ref depths p) 1)))
              (vector-set! depths m d)
              (vector-set! masks m (bitwise-ior (vector-ref masks p) (arithmetic-shift 1 m)))
              (vector-set! has-ch p #t) (when (fx> d max-d) (set! max-d d))))
          (lp (fx+ m 1))))
      (let ((n-leaves (let gl ((i 0) (c 0)) (if (fx>= i M) c (gl (fx+ i 1) (if (vector-ref has-ch i) c (fx+ c 1)))))))
        (make-cuda-spec-tree-plan tv pv depths masks n-leaves max-d)))))

;; Pure-Scheme winner-path selector: returns `(values acc-toks win-path win-slot nacc branch-rescued?)`.
(def (cuda-spec-tree-select-winner (plan : cuda-spec-tree-plan) (preds : :vector))
  (let* ((tv (cuda-spec-tree-plan-tok-ids plan)) (pv (cuda-spec-tree-plan-parents plan)) (M (vector-length tv)))
    (let lp ((cur 0) (acc '()) (path '()) (rescued? #f))
      (let* ((pred (vector-ref preds cur)) (acc2 (cons pred acc)) (path2 (cons cur path))
             (res2 (or rescued? (not (fx= cur (length path)))))
             (hit  (let f ((c (fx+ cur 1)))
                     (cond ((fx>= c M) #f)
                           ((and (fx= (vector-ref pv c) cur) (fx= (vector-ref tv c) pred)) c)
                           (else (f (fx+ c 1)))))))
        (if hit (lp hit acc2 path2 res2)
          (let ((wp (reverse path2))) (values (reverse acc2) wp cur (length wp) res2)))))))

(def (%top-k-trans tbl tok (k : :fixnum))
  (let ((al (hash-get tbl tok)))
    (if (not (pair? al)) '()
      (let lp ((xs al) (res '()))
        (if (or (null? xs) (fx>= (length res) k)) (map car res)
          (let* ((best (let f ((ys xs) (b (car xs))) (if (null? ys) b (f (cdr ys) (if (fx> (cdar ys) (cdr b)) (car ys) b)))))
                 (rest (let r ((ys xs) (o '())) (if (null? ys) (reverse o) (if (eq? (car ys) best) (r (cdr ys) o) (r (cdr ys) (cons (car ys) o)))))))
            (lp rest (append res (list best)))))))))

;; Zero-Oracle Multi-Branch Suffix-Trie Tree Proposer (`M <= 8`, deduplicated DFS prefix-tree!).
(def (cuda-tree-drafter-propose-tree (d : cuda-autonomous-drafter) (cur-tok : :fixnum)
                                     remaining: (rem : :fixnum := 64) max-nodes: (max-n-in : :fixnum := 8))
  (let* ((n (cuda-autonomous-drafter-len d)) (h (cuda-autonomous-drafter-hist d))
         (max-n (min 8 (max 1 (min max-n-in rem)))) (end-i (fx- n 1)))
    (if (or (fx<= max-n 1) (fx< n 2))
      (cuda-make-spec-tree-plan (list cur-tok) (list -1))
      (let* ((t-1 (vector-ref h (fx- n 2)))
             (t-2 (if (fx>= n 3) (vector-ref h (fx- n 3)) -1))
             (t-3 (if (fx>= n 4) (vector-ref h (fx- n 4)) -1))
             (valid-ps (lambda (ps) (let lp ((xs (or ps '())) (o '()))
                                      (if (null? xs) (reverse o) (lp (cdr xs) (if (fx< (car xs) end-i) (cons (car xs) o) o))))))
             (p4s (if (fx>= n 4) (valid-ps (hash-get (cuda-autonomous-drafter-idx4 d) (list t-3 t-2 t-1 cur-tok))) '()))
             (p3s (if (fx>= n 3) (valid-ps (hash-get (cuda-autonomous-drafter-idx3 d) (list t-2 t-1 cur-tok))) '()))
             (p2s (valid-ps (hash-get (cuda-autonomous-drafter-idx2 d) (cons t-1 cur-tok))))
             ;; Longest-Match-Tier Exclusivity: fan out ONLY across genuinely competing continuations
             ;; at the highest matching suffix tier (eliminates stale lower-tier noise when a unique
             ;; high-order match exists, while rescuing all multi-branch ambiguities in 1 wave!).
             (tier-ps (cond ((pair? p4s) p4s) ((pair? p3s) p3s) (else p2s)))
             (extract (lambda (pos len) (let lp ((k 1) (o '())) (if (or (fx> k len) (fx>= (fx+ pos k) n)) (reverse o) (lp (fx+ k 1) (cons (vector-ref h (fx+ pos k)) o))))))
             (chains (let lp ((ps tier-ps) (seen '()) (out '()))
                       (if (or (null? ps) (fx>= (length out) 3)) (reverse out)
                         (let ((ch (extract (car ps) (fx- max-n 1))))
                           (if (or (null? ch) (member ch seen)) (lp (cdr ps) seen out) (lp (cdr ps) (cons ch seen) (cons ch out)))))))
             (chains2 chains))
        (if (null? chains2)
          (cuda-make-spec-tree-plan (list cur-tok) (list -1))
          (let* ((nb (length chains2))
                 (cap-per (cond ((fx<= nb 1) (fx- max-n 1)) ((fx= nb 2) (fxquotient (fx- max-n 1) 2)) (else (max 2 (fxquotient (fx- max-n 1) 3)))))
                 (toks (vector cur-tok 0 0 0 0 0 0 0)) (pars (vector -1 0 0 0 0 0 0 0)) (cnt 1)
                 (find-ch (lambda (par tk) (let f ((i 1)) (cond ((fx>= i cnt) #f) ((and (fx= (vector-ref pars i) par) (fx= (vector-ref toks i) tk)) i) (else (f (fx+ i 1)))))))
                 (ins! (lambda (ch lim)
                         (let lp ((xs ch) (par 0) (added 0))
                           (when (and (pair? xs) (fx< added lim) (fx< cnt max-n))
                             (let ((ex (find-ch par (car xs))))
                               (if ex (lp (cdr xs) ex added)
                                 (let ((id cnt))
                                   (vector-set! toks id (car xs)) (vector-set! pars id par) (set! cnt (fx+ cnt 1))
                                   (lp (cdr xs) id (fx+ added 1))))))))))
            (for-each (lambda (ch) (ins! ch (if (eq? ch (car chains2)) (fx+ cap-per 1) cap-per))) chains2)
            (ins! (car chains2) (fx- max-n 1))
            (cuda-make-spec-tree-plan
              (let g ((i 0) (o '())) (if (fx>= i cnt) (reverse o) (g (fx+ i 1) (cons (vector-ref toks i) o))))
              (let g ((i 0) (o '())) (if (fx>= i cnt) (reverse o) (g (fx+ i 1) (cons (vector-ref pars i) o)))))))))))

(def (cuda-hybrid-spec-tree-attach! (sctx : cuda-whole-model-spec-ctx)) => cuda-hybrid-tree-ctx
  (let* ((eng (cuda-whole-model-spec-ctx-base sctx)) (dev (cuda-whole-model-engine-dev eng))
         (idx (cuda-whole-model-engine-idx eng)) (tmap (cuda-gguf-index-tensors idx))
         (lsts (cuda-whole-model-engine-layer-states eng)) (cfg (%model-cfg idx))
         (nl (vector-ref cfg 0)) (kvdim (* (vector-ref cfg 3) (vector-ref cfg 4)))
         (rp (lambda (n) (let ((p (blind-gpu-dev-resolve-pso! dev 5 n 0 0 0 0)))
                           (unless (fx>= p 0) (error "cuda-hybrid-tree-attach!: resolve failed" n p)) p)))
         (psos (vector (rp "kont_cuda_gdn_conv1d_tree_f32") (rp "kont_cuda_gdn_state_tree_f32")
                       (rp "kont_cuda_qwen35_qkv_prep_tree_f32") (rp "kont_cuda_oopp_gqa_tree_q8_1_f32")
                       (rp "kont_cuda_kv_tree_compact_f32")))
         (tmb (blind-gpu-dev-alloc-buf! dev (* 40 4) 0)) (ctape (make-u8vector (* nl 256) 0)) (crc 0))
    (unless (fx>= tmb 0) (error "cuda-hybrid-tree-attach!: TreeMeta alloc failed" tmb))
    (let lp ((l 0))
      (when (fx< l nl)
        (unless (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
          (let ((st (vector-ref lsts l)))
            (pack-gpu-dispatch-256b! ctape crc 0 (vector-ref psos 4) (fxquotient (+ kvdim 31) 32) 1 1 32 1 1
              (list (list 0 (car st)) (list 1 (cdr st)) (list 2 tmb)) (list (list 3 (u32s->u8v-le (list kvdim 0)))))
            (set! crc (fx+ crc 1))))
        (lp (fx+ l 1))))
    (make-cuda-hybrid-tree-ctx sctx psos tmb ctape crc (make-hash-table) 0 0 0 0 0 0)))

(def (cuda-hybrid-spec-tree-reset-telemetry! (tctx : cuda-hybrid-tree-ctx))
  (cuda-hybrid-tree-ctx-tree-waves-set! tctx 0) (cuda-hybrid-tree-ctx-multi-branch-rescues-set! tctx 0)
  (cuda-hybrid-tree-ctx-total-tree-drafted-set! tctx 0) (cuda-hybrid-tree-ctx-total-tree-accepted-set! tctx 0)
  (cuda-hybrid-tree-ctx-zero-replay-commits-set! tctx 0) (cuda-hybrid-tree-ctx-kv-compactions-set! tctx 0))

(def (%get-or-build-tree-tape (tctx : cuda-hybrid-tree-ctx) (M : :fixnum))
  (let ((hit (hash-get (cuda-hybrid-tree-ctx-tape-cache tctx) M)))
    (if hit (values (car hit) (cdr hit))
      (let* ((sctx (cuda-hybrid-tree-ctx-spec-ctx tctx)) (eng (cuda-whole-model-spec-ctx-base sctx))
             (idx (cuda-whole-model-engine-idx eng)) (tmap (cuda-gguf-index-tensors idx))
             (lbufs (cuda-whole-model-engine-layer-bufs eng)) (lbases (cuda-whole-model-engine-layer-base-offs eng))
             (lsts (cuda-whole-model-engine-layer-states eng)) (snaps (cuda-whole-model-spec-ctx-snap-states sctx))
             (psos (cuda-whole-model-spec-ctx-psos sctx)) (tpsos (cuda-hybrid-tree-ctx-psos tctx))
             (B (cuda-whole-model-spec-ctx-bufs sctx)) (tmb (cuda-hybrid-tree-ctx-tree-meta-buf tctx))
             (cfg (%model-cfg idx)) (nl (vector-ref cfg 0)) (H (vector-ref cfg 1))
             (nh (vector-ref cfg 2)) (nkv (vector-ref cfg 3)) (hd (vector-ref cfg 4))
             (rdim (vector-ref cfg 5)) (rbase (vector-ref cfg 6)) (eps (vector-ref cfg 7))
             (nexp (vector-ref cfg 8)) (topk (vector-ref cfg 9)) (mffn (vector-ref cfg 10))
             (sffn (vector-ref cfg 11)) (nk (vector-ref cfg 12)) (nv (vector-ref cfg 13))
             (dk (vector-ref cfg 14)) (V (vector-ref cfg 15))
             (conv-ch (+ (* 2 nk dk) (* nv dk))) (vdim (* nv dk)) (qdim (* nh hd)) (kvdim (* nkv hd))
             (b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2)) (b-qkv (vector-ref B 3))
             (b-gate (vector-ref B 4)) (b-al (vector-ref B 5)) (b-bt (vector-ref B 6)) (b-yraw (vector-ref B 7))
             (b-k (vector-ref B 8)) (b-v (vector-ref B 9)) (b-q (vector-ref B 10)) (b-rlog (vector-ref B 11))
             (b-tids (vector-ref B 12)) (b-tw (vector-ref B 13)) (b-shg (vector-ref B 14)) (b-mact (vector-ref B 15))
             (b-sact (vector-ref B 16)) (b-log (vector-ref B 17)) (b-bv (vector-ref B 18)) (b-bi (vector-ref B 19))
             (b-otok (vector-ref B 20)) (b-oval (vector-ref B 21)) (b-dum (vector-ref B 23)) (b-tin (vector-ref B 27))
             (gy4 (fxquotient (fx+ M 3) 4)) (tape (make-u8vector (* (+ (* nl 24) 20) 256) 0)) (rc 0)
             (emit-raw! (lambda (pso gx gy bx by bufs imms) (pack-gpu-dispatch-256b! tape rc 0 pso gx gy 1 bx by 1 bufs imms) (set! rc (fx+ rc 1))))
             (emit! (lambda (pi gx gy bx by bufs imms) (emit-raw! (vector-ref psos pi) gx gy bx by bufs imms)))
             (eps-u (%f32->u32 eps)) (rb-u (%f32->u32 rbase)) (asc-u (%f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))
             (mgu-str (* mffn (fxquotient H 256) 144)) (mdn-str (* H (fxquotient mffn 256) 176)))
        (emit! 22 (fxquotient H 32) M 32 1 (list (list 0 (cuda-whole-model-engine-emb-buf eng)) (list 1 b-tin) (list 2 b-x)) (list (list 3 (u32s->u8v-le (list H M)))))
        (let lp ((l 0))
          (when (fx< l nl)
            (let* ((pfx (string-append "blk." (number->string l) "."))
                   (lb (vector-ref lbufs l)) (base (vector-ref lbases l))
                   (wref (lambda (s) (let ((t (hash-ref tmap (string-append pfx s)))) (list lb (- (cuda-gguf-tensor-offset t) base)))))
                   (st (vector-ref lsts l)) (rec? (hash-get tmap (string-append pfx "ssm_a"))))
              (emit! 3 M 1 256 1 (list (list 0 b-x) (cons 1 (wref "attn_norm.weight")) (list 2 b-h) (list 3 b-q8)) (list (list 4 (u32s->u8v-le (list H 0 M eps-u)))))
              (if rec?
                (let ((sn (vector-ref snaps l)))
                  (emit! 4 (fxquotient (+ conv-ch vdim nv nv) 4) gy4 32 4
                         (list (cons 0 (wref "attn_qkv.weight")) (cons 1 (wref "attn_gate.weight"))
                               (cons 2 (wref "ssm_alpha.weight")) (cons 3 (wref "ssm_beta.weight"))
                               (list 4 b-q8) (list 5 b-qkv) (list 6 b-gate) (list 7 b-al) (list 8 b-bt))
                         (list (list 9 (u32s->u8v-le (list conv-ch vdim nv nv H M)))))
                  (emit-raw! (vector-ref tpsos 0) (fxquotient (+ conv-ch 255) 256) 1 256 1
                             (list (list 0 b-qkv) (list 1 (car st)) (list 2 (car sn)) (cons 3 (wref "ssm_conv1d.weight")) (list 4 tmb))
                             (list (list 5 (u32s->u8v-le (list conv-ch M 0 0)))))
                  (emit-raw! (vector-ref tpsos 1) nv (fxquotient (+ dk 3) 4) 32 4
                             (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a")) (cons 4 (wref "ssm_dt.bias"))
                                   (list 5 (cdr st)) (list 6 (cdr sn)) (list 7 b-yraw) (list 8 tmb))
                             (list (list 9 (u32s->u8v-le (list nk nv dk dk M eps-u)))))
                  (emit! 9 nv M 32 1 (list (list 0 b-yraw) (list 1 b-gate) (cons 2 (wref "ssm_norm.weight")) (list 3 b-q8)) (list (list 4 (u32s->u8v-le (list nk nv dk dk M 0 eps-u)))))
                  (emit! 2 (fxquotient H 4) gy4 32 4 (list (cons 0 (wref "ssm_out.weight")) (list 1 b-q8) (list 2 b-x)) (list (list 3 (u32s->u8v-le (list H vdim M 1))))))
                (begin
                  (emit! 4 (fxquotient (+ (* 2 qdim) kvdim kvdim) 4) gy4 32 4
                         (list (cons 0 (wref "attn_q.weight")) (cons 1 (wref "attn_k.weight")) (cons 2 (wref "attn_v.weight"))
                               (list 3 b-dum) (list 4 b-q8) (list 5 b-qkv) (list 6 b-k) (list 7 b-v) (list 8 b-dum))
                         (list (list 9 (u32s->u8v-le (list (* 2 qdim) kvdim kvdim 0 H M)))))
                  (emit-raw! (vector-ref tpsos 2) (+ nh nkv) M 32 1
                             (list (list 0 b-qkv) (list 1 b-k) (list 2 b-v) (cons 3 (wref "attn_q_norm.weight")) (cons 4 (wref "attn_k_norm.weight"))
                                   (list 5 tmb) (list 6 b-q) (list 7 b-gate) (list 8 (car st)) (list 9 (cdr st)))
                             (list (list 10 (u32s->u8v-le (list nh nkv hd rdim M rb-u eps-u)))))
                  (emit-raw! (vector-ref tpsos 3) nh M 32 1
                             (list (list 0 b-q) (list 1 b-gate) (list 2 (car st)) (list 3 (cdr st)) (list 4 tmb) (list 5 b-dum) (list 6 b-q8))
                             (list (list 7 (u32s->u8v-le (list nh nkv hd M 0 asc-u)))))
                  (emit! 2 (fxquotient H 4) gy4 32 4 (list (cons 0 (wref "attn_output.weight")) (list 1 b-q8) (list 2 b-x)) (list (list 3 (u32s->u8v-le (list H qdim M 1)))))))
              (emit! 3 M 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h) (list 3 b-q8)) (list (list 4 (u32s->u8v-le (list H 1 M eps-u)))))
              (emit! 14 (fx+ (fxquotient (fx+ nexp 3) 4) 1) gy4 32 4 (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight")) (list 3 b-rlog) (list 4 b-shg)) (list (list 5 (u32s->u8v-le (list H nexp topk M)))))
              (emit! 15 M 1 32 1 (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw)) (list (list 3 (u32s->u8v-le (list H nexp topk M)))))
              (emit! 5 (fxquotient sffn 4) gy4 32 4 (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact)) (list (list 4 (u32s->u8v-le (list sffn H M 0)))))
              (emit! 16 (fxquotient mffn 4) (* M topk) 32 4 (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8) (list 3 b-tids) (list 4 b-mact)) (list (list 5 (u32s->u8v-le (list mffn H topk M mgu-str)))))
              (emit! 0 (fxquotient mffn 32) (* M topk) 32 1 (list (list 0 b-mact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list (* M topk) mffn)))))
              (emit! 17 (fxquotient H 4) M 32 4 (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x)) (list (list 5 (u32s->u8v-le (list H mffn topk M mdn-str)))))
              (emit! 6 (fxquotient H 4) M 32 4 (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-sact) (list 2 b-shg) (list 3 b-x)) (list (list 4 (u32s->u8v-le (list H sffn M 0))))))
            (lp (fx+ l 1))))
        (emit! 3 M 1 256 1 (list (list 0 b-x) (list 1 (cuda-whole-model-engine-out-norm-buf eng)) (list 2 b-h) (list 3 b-q8)) (list (list 4 (u32s->u8v-le (list H 0 M eps-u)))))
        (let ((vbp (cuda-whole-model-spec-ctx-vce-batch-psos sctx)) (vbb (cuda-whole-model-spec-ctx-vce-batch-bufs sctx)))
          (if (and vbp vbb)
            (cuda-vce2-batch-emit-lmhead! emit-raw! vbp vbb (cuda-whole-model-engine-vce-bufs eng)
                                          (cuda-whole-model-engine-out-w-buf eng) b-q8 b-log b-bv b-bi b-otok
                                          V H M gy4 (cuda-whole-model-spec-ctx-vce-max-surv sctx) (cuda-whole-model-spec-ctx-vce-tau-mnats sctx))
            (begin
              (emit! 1 (fxquotient (+ V 3) 4) gy4 32 4 (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-log) (list 3 b-dum)) (list (list 4 (u32s->u8v-le (list V H M 0)))))
              (emit! 12 256 M 256 1 (list (list 0 b-log) (list 1 b-bv) (list 2 b-bi)) (list (list 3 (u32s->u8v-le (list V 256 M 0))))))))
        (emit! 13 1 M 256 1 (list (list 0 b-bv) (list 1 b-bi) (list 2 b-otok) (list 3 b-oval)) (list (list 4 (u32s->u8v-le (list V 256 M 0)))))
        (hash-put! (cuda-hybrid-tree-ctx-tape-cache tctx) M (cons tape rc))
        (values tape rc)))))

(def (%pack-tree-meta (plan : cuda-spec-tree-plan) (pos0 : :fixnum))
  (let* ((pv (cuda-spec-tree-plan-parents plan)) (dv (cuda-spec-tree-plan-depths plan))
         (mv (cuda-spec-tree-plan-anc-masks plan)) (M (vector-length pv)) (u (make-vector 25 0)))
    (let lp ((i 0))
      (when (fx< i M)
        (let ((p (vector-ref pv i)))
          (vector-set! u i (if (fx< p 0) #xffffffff p))
          (vector-set! u (fx+ 8 i) (vector-ref dv i)) (vector-set! u (fx+ 16 i) (vector-ref mv i)))
        (lp (fx+ i 1))))
    (vector-set! u 24 pos0) (u32s->u8v-le (vector->list u))))

(def (cuda-hybrid-spec-tree-wave! (tctx : cuda-hybrid-tree-ctx) (plan : cuda-spec-tree-plan) (pos0 : :fixnum))
  (let* ((sctx (cuda-hybrid-tree-ctx-spec-ctx tctx)) (eng (cuda-whole-model-spec-ctx-base sctx))
         (dev (cuda-whole-model-engine-dev eng)) (B (cuda-whole-model-spec-ctx-bufs sctx))
         (tv (cuda-spec-tree-plan-tok-ids plan)) (M (vector-length tv)))
    (when (and (fx> M 1) (fx< (cuda-whole-model-spec-ctx-snap-slots sctx) (fx- M 1)))
      (error "cuda-hybrid-spec-tree-wave!: insufficient snap-slots" M (cuda-whole-model-spec-ctx-snap-slots sctx)))
    (blind-gpu-dev-write-buf! dev (vector-ref B 27) 0 (u32s->u8v-le (vector->list tv)) (* M 4))
    (blind-gpu-dev-write-buf! dev (cuda-hybrid-tree-ctx-tree-meta-buf tctx) 0 (%pack-tree-meta plan pos0) (* 25 4))
    (let-values (((tape rc) (%get-or-build-tree-tape tctx M)))
      (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
        (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0)) (error "cuda-hybrid-spec-tree-wave!: failed" tk))
        (blind-gpu-dev-release-tickets! dev)))
    (let ((tb (make-u8vector (* M 4) 0)) (vb (make-u8vector (* M 4) 0)) (ids (make-vector M 0)) (vals (make-vector M 0.0)))
      (blind-gpu-dev-read-buf! dev (vector-ref B 20) 0 tb (* M 4)) (blind-gpu-dev-read-buf! dev (vector-ref B 21) 0 vb (* M 4))
      (let lp ((i 0)) (when (fx< i M) (vector-set! ids i (u8-ref-u32-le tb (* i 4))) (vector-set! vals i (u8-ref-f32-le vb (* i 4))) (lp (fx+ i 1))))
      (values ids vals))))

(def (cuda-hybrid-spec-tree-verify-and-commit! (tctx : cuda-hybrid-tree-ctx) (plan : cuda-spec-tree-plan) (pos0 : :fixnum))
  (let* ((sctx (cuda-hybrid-tree-ctx-spec-ctx tctx)) (dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base sctx)))
         (M (vector-length (cuda-spec-tree-plan-tok-ids plan))))
    (let-values (((preds _vals) (cuda-hybrid-spec-tree-wave! tctx plan pos0)))
      (let-values (((acc-toks win-path win-slot nacc rescued?) (cuda-spec-tree-select-winner plan preds)))
        (cuda-hybrid-tree-ctx-tree-waves-set! tctx (fx+ (cuda-hybrid-tree-ctx-tree-waves tctx) 1))
        (cuda-hybrid-tree-ctx-total-tree-drafted-set! tctx (fx+ (cuda-hybrid-tree-ctx-total-tree-drafted tctx) M))
        (cuda-hybrid-tree-ctx-total-tree-accepted-set! tctx (fx+ (cuda-hybrid-tree-ctx-total-tree-accepted tctx) nacc))
        (when rescued?
          (cuda-hybrid-tree-ctx-multi-branch-rescues-set! tctx (fx+ (cuda-hybrid-tree-ctx-multi-branch-rescues tctx) 1))
          (blind-gpu-dev-write-buf! dev (cuda-hybrid-tree-ctx-tree-meta-buf tctx) (* 25 4)
                                    (u32s->u8v-le (cons nacc win-path)) (* (fx+ nacc 1) 4))
          (let ((tk (blind-gpu-dev-submit-tape! dev (cuda-hybrid-tree-ctx-compact-tape tctx) (cuda-hybrid-tree-ctx-compact-n tctx))))
            (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0)) (error "cuda-hybrid-tree: kv compact failed" tk))
            (blind-gpu-dev-release-tickets! dev))
          (cuda-hybrid-tree-ctx-kv-compactions-set! tctx (fx+ (cuda-hybrid-tree-ctx-kv-compactions tctx) 1)))
        (when (fx< win-slot (fx- M 1))
          (cuda-whole-model-spec-rollback! sctx slot: win-slot)
          (cuda-hybrid-tree-ctx-zero-replay-commits-set! tctx (fx+ (cuda-hybrid-tree-ctx-zero-replay-commits tctx) 1)))
        (values acc-toks (fx+ pos0 nacc) nacc win-path rescued?)))))

(def (cuda-hybrid-tree-generate! (tctx : cuda-hybrid-tree-ctx) (drafter : cuda-autonomous-drafter)
                                 (first-tok : :fixnum) (pos0 : :fixnum) (max-new-tokens : :fixnum)
                                 stop-toks: (stop-toks : :list := '()) max-nodes: (max-n : :fixnum := 8)
                                 use-graph-m1?: (ug1? : :boolean := #t))
  (let* ((sctx (cuda-hybrid-tree-ctx-spec-ctx tctx)) (eng (cuda-whole-model-spec-ctx-base sctx))
         (t0 (##current-time-point)) (tw0 (cuda-hybrid-tree-ctx-tree-waves tctx))
         (br0 (cuda-hybrid-tree-ctx-multi-branch-rescues tctx)) (td0 (cuda-hybrid-tree-ctx-total-tree-drafted tctx))
         (ta0 (cuda-hybrid-tree-ctx-total-tree-accepted tctx)) (zr0 (cuda-hybrid-tree-ctx-zero-replay-commits tctx))
         (kv0 (cuda-hybrid-tree-ctx-kv-compactions tctx)) (rf0 (cuda-whole-model-spec-ctx-replay-fallbacks sctx))
         (stop? (lambda (t) (and (pair? stop-toks) (memv t stop-toks) #t))))
    (let lp ((cur first-tok) (pos pos0) (gen (list first-tok)) (emitted 1) (wm1 0))
      (if (or (fx>= emitted max-new-tokens) (stop? cur))
        (let* ((dt (max 1e-6 (- (##current-time-point) t0))) (out (reverse gen)) (ntok (length out))
               (tw (fx- (cuda-hybrid-tree-ctx-tree-waves tctx) tw0))
               (ta (fx- (cuda-hybrid-tree-ctx-total-tree-accepted tctx) ta0))
               (mean (if (fx> tw 0) (/ (exact->inexact ta) (exact->inexact tw)) 1.0)))
          (values out (make-cuda-hybrid-tree-gen-stats
                        ntok wm1 tw (fx+ wm1 (fx- (cuda-hybrid-tree-ctx-total-tree-drafted tctx) td0)) (fx+ wm1 ta)
                        (fx- (cuda-hybrid-tree-ctx-multi-branch-rescues tctx) br0)
                        (fx- (cuda-hybrid-tree-ctx-zero-replay-commits tctx) zr0)
                        (fx- (cuda-hybrid-tree-ctx-kv-compactions tctx) kv0)
                        (fx- (cuda-whole-model-spec-ctx-replay-fallbacks sctx) rf0)
                        mean dt (/ (exact->inexact (fx- ntok 1)) dt))))
        (let* ((rem (fx- max-new-tokens emitted))
               (plan (cuda-tree-drafter-propose-tree drafter cur remaining: rem max-nodes: max-n))
               (M (vector-length (cuda-spec-tree-plan-tok-ids plan))))
          (if (fx<= M 1)
            (let-values (((nt _nv) (cuda-whole-model-step! eng cur pos use-graph?: ug1?)))
              (cuda-autonomous-drafter-ingest-token! drafter nt)
              (lp nt (fx+ pos 1) (cons nt gen) (fx+ emitted 1) (fx+ wm1 1)))
            (let-values (((acc-toks new-pos _nacc _wp _res?) (cuda-hybrid-spec-tree-verify-and-commit! tctx plan pos)))
              (let clp ((xs acc-toks) (g gen) (em emitted) (last cur))
                (if (or (null? xs) (fx>= em max-new-tokens)) (lp last new-pos g em wm1)
                  (let ((tk (car xs)))
                    (cuda-autonomous-drafter-ingest-token! drafter tk)
                    (if (stop? tk) (lp tk new-pos (cons tk g) (fx+ em 1) wm1)
                      (clp (cdr xs) (cons tk g) (fx+ em 1) tk))))))))))))

(def (cuda-hybrid-spec-tree-detach! (tctx : cuda-hybrid-tree-ctx))
  (let ((dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base (cuda-hybrid-tree-ctx-spec-ctx tctx))))
        (b   (cuda-hybrid-tree-ctx-tree-meta-buf tctx)))
    (when (fx>= b 0) (blind-gpu-dev-alloc-buf! dev 0 b))))
