;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Continuous Multi-Session Weight-Shared (`B = 1..12`) `1-CB` /
;;; `CUgraph` Superwave Engine (`EMMU-KV` Paged COW Prefix Sharing x Parallel
;;; Multi-Session `GDN` State Pool x 8-Warp `float4` Block-Sparse `OOPP` x
;;; `DRed` Cross-Tenant Firewall, `0` C edits, `100%` literal `0-ULP`)
;;; (`runtime/inference-engine/features/cuda/multisess-batch-serve.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-blit-copy-256b! pack-gpu-blit-zero-256b!
                 u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le
                 +gpu-flag-graph-capture+ +gpu-flag-graph-replay+ +gpu-flag-graph-destroy+ tape-record-set-graph-mode!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in "./gguf-reader.ss" cuda-gguf-tensor-dims cuda-gguf-tensor-offset cuda-gguf-index-meta cuda-gguf-index-tensors)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine-dev cuda-whole-model-engine-idx cuda-whole-model-engine-layer-bufs
                 cuda-whole-model-engine-layer-base-offs cuda-whole-model-engine-layer-states cuda-whole-model-engine-emb-buf
                 cuda-whole-model-engine-out-w-buf cuda-whole-model-engine-out-norm-buf cuda-whole-model-engine-vce-bufs)
        (only-in "./ast/vce2-batch-spec.ss" cuda-vce2-batch-emit-lmhead!)
        (only-in "./spec-prefill.ss"
                 cuda-whole-model-spec-ctx cuda-whole-model-spec-ctx-base cuda-whole-model-spec-ctx-psos
                 cuda-whole-model-spec-ctx-bufs cuda-whole-model-spec-ctx-vce-batch-psos
                 cuda-whole-model-spec-ctx-vce-batch-bufs cuda-whole-model-spec-ctx-vce-tau-mnats cuda-whole-model-spec-ctx-vce-max-surv)
        (prefix-in "./paged-emmu-kv.ss" pg.)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-resolve-pso! blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export (struct-out cuda-multisess-ctx) (struct-out cuda-multisess-batch-stats)
        cuda-multisess-graph-slot-for-b cuda-multisess-attach!
        cuda-multisess-save-gdn-to-slot! cuda-multisess-copy-gdn-slot!
        cuda-multisess-zero-gdn-slot! cuda-multisess-seal-prefix!
        cuda-multisess-fork-session! cuda-multisess-step-wave!
        cuda-multisess-decode-loop! cuda-multisess-detach!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-multisess-ctx
  (spec-ctx kv-pool max-sessions max-blks pg-psos gdn-conv-pools gdn-state-pools gdn-layer-ids
   b-seq-pos b-gdn-slots b-blk-tbl b-bmask grp-bufs tape-cache graph-captured-vec
   host-bt-u8 host-bm-u8 last-seqs last-meta-gen total-waves total-tokens-decoded)
  transparent: #t final: #t)
(defstruct cuda-multisess-batch-stats
  (batch-size total-waves total-tokens wall-seconds agg-tok-per-sec per-sess-tok-per-sec
   kv-live-pages kv-zero-copy-shares kv-blit-bytes-saved kv-cow-splits dred-rejects)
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

(def (%gdn-slot-sizes idx)
  (let* ((cfg (%model-cfg idx)) (nk (vector-ref cfg 12)) (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14)))
    (values (* 3 (+ (* 2 nk dk) (* nv dk)) 4) (* nv dk dk 4))))

(def (%submit-and-wait! dev tape rc tag)
  (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
    (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0))
      (error tag tk rc))
    (blind-gpu-dev-release-tickets! dev)))

(def (cuda-multisess-graph-slot-for-b (b : :fixnum)) => :fixnum
  (unless (and (fx>= b 1) (fx<= b 12)) (error "cuda-multisess-graph-slot-for-b: batch size out of 1..12" b))
  (fx+ 3 b))

(def (cuda-multisess-attach! (spec-ctx : cuda-whole-model-spec-ctx)
                             max-sessions: (max-s-in : :fixnum := 8)
                             total-pages: (tpages : :fixnum := 256)
                             max-blks: (mblks : :fixnum := 128))
  => cuda-multisess-ctx
  (let* ((eng (cuda-whole-model-spec-ctx-base spec-ctx)) (dev (cuda-whole-model-engine-dev eng))
         (idx (cuda-whole-model-engine-idx eng)) (tmap (cuda-gguf-index-tensors idx))
         (cfg0 (%model-cfg idx)) (nl (vector-ref cfg0 0)) (H0 (vector-ref cfg0 1)) (tk0 (vector-ref cfg0 9))
         (max-s (max 1 (min 12 max-s-in))) (nsl (fx+ max-s 1)) (max-sl (* max-s tk0))
         (alloc (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0)))
                              (unless (fx>= b 0) (error "cuda-multisess-attach!: alloc failed" n b)) b)))
         (rp    (lambda (sl n) (let ((p (blind-gpu-dev-resolve-pso! dev sl n 0 0 0 0)))
                                 (unless (fx>= p 0) (error "cuda-multisess-attach!: PSO resolve failed" sl n p)) p)))
         (pg-psos (vector (rp 5 "kont_cuda_gdn_conv1d_silu_multisess_f32") (rp 5 "kont_cuda_gdn_state_multisess_f32")
                          (rp 5 "kont_cuda_qkv_prep_paged_multisess_f32") (rp 5 "kont_cuda_oopp_paged_multisess_q8_1_f32")
                          (rp 6 "kont_cuda_moe_group_experts_f32") (rp 6 "kont_cuda_moe_grouped_q4k_swiglu_f32")
                          (rp 6 "kont_cuda_moe_grouped_q5k_down_f32") (rp 6 "kont_cuda_moe_reduce_topk_add_f32")
                          (rp 6 "kont_cuda_q8_0_fused4_m8_f32") (rp 6 "kont_cuda_dp4a_gemm_q8_0_m8_f32")
                          (rp 6 "kont_cuda_router_logits_m8_f32")))
         (gbufs (vector (alloc 16) (alloc (* max-sl 4)) (alloc (* max-sl 4)) (alloc (* max-sl 8 4)) (alloc (* max-sl H0 4))))
         (kv-pool (pg.cuda-paged-pool-create! eng total-pages: tpages max-blks: mblks))
         (cpools (make-vector nl -1)) (spools (make-vector nl -1)) (gids '()))
    (let-values (((csz ssz) (%gdn-slot-sizes idx)))
      (let lp ((l 0))
        (when (fx< l nl)
          (when (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
            (vector-set! cpools l (alloc (* nsl csz))) (vector-set! spools l (alloc (* nsl ssz))) (set! gids (cons l gids)))
          (lp (fx+ l 1)))))
    (make-cuda-multisess-ctx
      spec-ctx kv-pool max-s mblks pg-psos cpools spools (list->vector (reverse gids))
      (alloc (* max-s 4)) (alloc (* max-s 4)) (alloc (* max-s mblks 4)) (alloc (* max-s mblks 4)) gbufs
      (make-vector (fx+ max-s 1) #f) (make-vector (fx+ max-s 1) #f)
      (make-u8vector (* max-s mblks 4) 0) (make-u8vector (* max-s mblks 4) 0) #f -1 0 0)))

(def (cuda-multisess-save-gdn-to-slot! (mctx : cuda-multisess-ctx) (dst-slot : :fixnum)) => :void
  (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx)))
         (dev (cuda-whole-model-engine-dev eng)) (lsts (cuda-whole-model-engine-layer-states eng))
         (cp (cuda-multisess-ctx-gdn-conv-pools mctx)) (sp (cuda-multisess-ctx-gdn-state-pools mctx))
         (gids (cuda-multisess-ctx-gdn-layer-ids mctx)) (ng (vector-length gids)) (tape (make-u8vector (* ng 2 256) 0)))
    (let-values (((csz ssz) (%gdn-slot-sizes (cuda-whole-model-engine-idx eng))))
      (let lp ((i 0) (rc 0))
        (when (fx< i ng)
          (let* ((l (vector-ref gids i)) (st (vector-ref lsts l)))
            (pack-gpu-blit-copy-256b! tape rc (car st) (vector-ref cp l) csz 0 (* dst-slot csz))
            (pack-gpu-blit-copy-256b! tape (fx+ rc 1) (cdr st) (vector-ref sp l) ssz 0 (* dst-slot ssz)))
          (lp (fx+ i 1) (fx+ rc 2)))))
    (%submit-and-wait! dev tape (* ng 2) "cuda-multisess-save-gdn-to-slot!: failed") (void)))

(def (cuda-multisess-copy-gdn-slot! (mctx : cuda-multisess-ctx) (src-slot : :fixnum) (dst-slot : :fixnum)) => :void
  (unless (fx= src-slot dst-slot)
    (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))) (dev (cuda-whole-model-engine-dev eng))
           (cp (cuda-multisess-ctx-gdn-conv-pools mctx)) (sp (cuda-multisess-ctx-gdn-state-pools mctx))
           (gids (cuda-multisess-ctx-gdn-layer-ids mctx)) (ng (vector-length gids)) (tape (make-u8vector (* ng 2 256) 0)))
      (let-values (((csz ssz) (%gdn-slot-sizes (cuda-whole-model-engine-idx eng))))
        (let lp ((i 0) (rc 0))
          (when (fx< i ng)
            (let ((l (vector-ref gids i)))
              (pack-gpu-blit-copy-256b! tape rc (vector-ref cp l) (vector-ref cp l) csz (* src-slot csz) (* dst-slot csz))
              (pack-gpu-blit-copy-256b! tape (fx+ rc 1) (vector-ref sp l) (vector-ref sp l) ssz (* src-slot ssz) (* dst-slot ssz)))
            (lp (fx+ i 1) (fx+ rc 2)))))
      (%submit-and-wait! dev tape (* ng 2) "cuda-multisess-copy-gdn-slot!: failed"))) (void))

(def (cuda-multisess-zero-gdn-slot! (mctx : cuda-multisess-ctx) (slot : :fixnum)) => :void
  (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))) (dev (cuda-whole-model-engine-dev eng))
         (cp (cuda-multisess-ctx-gdn-conv-pools mctx)) (sp (cuda-multisess-ctx-gdn-state-pools mctx))
         (gids (cuda-multisess-ctx-gdn-layer-ids mctx)) (ng (vector-length gids)) (tape (make-u8vector (* ng 2 256) 0)))
    (let-values (((csz ssz) (%gdn-slot-sizes (cuda-whole-model-engine-idx eng))))
      (let lp ((i 0) (rc 0))
        (when (fx< i ng)
          (let ((l (vector-ref gids i)))
            (pack-gpu-blit-zero-256b! tape rc (vector-ref cp l) csz (* slot csz))
            (pack-gpu-blit-zero-256b! tape (fx+ rc 1) (vector-ref sp l) ssz (* slot ssz)))
          (lp (fx+ i 1) (fx+ rc 2)))))
    (%submit-and-wait! dev tape (* ng 2) "cuda-multisess-zero-gdn-slot!: failed") (void)))

(def (cuda-multisess-seal-prefix! (mctx : cuda-multisess-ctx) (pfx-len : :fixnum))
  (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx)))
         (pslot (cuda-multisess-ctx-max-sessions mctx))
         (pseq (pg.cuda-paged-pool-import-flat-prefix! (cuda-multisess-ctx-kv-pool mctx) eng pfx-len seq-id: 0 tenant-id: 0)))
    (pg.cuda-paged-seq-gdn-slot-set! pseq pslot) (cuda-multisess-save-gdn-to-slot! mctx pslot) pseq))

(def (cuda-multisess-fork-session! (mctx : cuda-multisess-ctx) (pfx-seq : pg.cuda-paged-seq) (gdn-slot : :fixnum)
                                   seq-id: (sid : :fixnum := 0) tenant-id: (tid : :fixnum := 0) dred-epoch: (ep : :t := #f))
  (let ((child (pg.cuda-paged-seq-cow-fork! pfx-seq seq-id: sid tenant-id: tid dred-epoch: ep gdn-slot: gdn-slot)))
    (when child (cuda-multisess-copy-gdn-slot! mctx (pg.cuda-paged-seq-gdn-slot pfx-seq) gdn-slot)) child))

(def (%build-multisess-tape (mctx : cuda-multisess-ctx) (B-sz : :fixnum))
  (let* ((sctx  (cuda-multisess-ctx-spec-ctx mctx))
         (eng   (cuda-whole-model-spec-ctx-base sctx))
         (idx   (cuda-whole-model-engine-idx eng))
         (tmap  (cuda-gguf-index-tensors idx))
         (lbufs (cuda-whole-model-engine-layer-bufs eng))
         (lbases (cuda-whole-model-engine-layer-base-offs eng))
         (psos  (cuda-whole-model-spec-ctx-psos sctx))
         (pgps  (cuda-multisess-ctx-pg-psos mctx))
         (B     (cuda-whole-model-spec-ctx-bufs sctx))
         (kvp   (cuda-multisess-ctx-kv-pool mctx))
         (kpls  (pg.cuda-paged-kv-pool-k-pools kvp)) (vpls (pg.cuda-paged-kv-pool-v-pools kvp))
         (cpls  (cuda-multisess-ctx-gdn-conv-pools mctx)) (spls (cuda-multisess-ctx-gdn-state-pools mctx))
         (mblks (cuda-multisess-ctx-max-blks mctx)) (cfg (%model-cfg idx))
         (nl (vector-ref cfg 0)) (H (vector-ref cfg 1)) (nh (vector-ref cfg 2)) (nkv (vector-ref cfg 3))
         (hd (vector-ref cfg 4)) (rdim (vector-ref cfg 5)) (rbase (vector-ref cfg 6)) (eps (vector-ref cfg 7))
         (nexp (vector-ref cfg 8)) (topk (vector-ref cfg 9)) (mffn (vector-ref cfg 10)) (sffn (vector-ref cfg 11))
         (nk (vector-ref cfg 12)) (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14)) (V (vector-ref cfg 15))
         (conv-ch (+ (* 2 nk dk) (* nv dk))) (vdim (* nv dk)) (qdim (* nh hd)) (kvdim (* nkv hd))
         (b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2)) (b-qkv (vector-ref B 3))
         (b-gate (vector-ref B 4)) (b-al (vector-ref B 5)) (b-bt (vector-ref B 6)) (b-yraw (vector-ref B 7))
         (b-k (vector-ref B 8)) (b-v (vector-ref B 9)) (b-q (vector-ref B 10)) (b-rlog (vector-ref B 11))
         (b-tids (vector-ref B 12)) (b-tw (vector-ref B 13)) (b-shg (vector-ref B 14)) (b-mact (vector-ref B 15))
         (b-sact (vector-ref B 16)) (b-log (vector-ref B 17)) (b-bv (vector-ref B 18)) (b-bi (vector-ref B 19))
         (b-otok (vector-ref B 20)) (b-oval (vector-ref B 21)) (b-dum (vector-ref B 23)) (b-tin (vector-ref B 27))
         (b-spos (cuda-multisess-ctx-b-seq-pos mctx)) (b-gsl (cuda-multisess-ctx-b-gdn-slots mctx))
         (b-btbl (cuda-multisess-ctx-b-blk-tbl mctx)) (b-bm  (cuda-multisess-ctx-b-bmask mctx))
         (G (cuda-multisess-ctx-grp-bufs mctx))
         (b-ucnt (vector-ref G 0)) (b-ueid (vector-ref G 1)) (b-uscnt (vector-ref G 2))
         (b-usl  (vector-ref G 3)) (b-mout (vector-ref G 4))
         (gy4   (fxquotient (fx+ B-sz 3) 4)) (gy8 (fxquotient (fx+ B-sz 7) 8)) (nslots (* B-sz topk))
         (f4-p  (if (fx> B-sz 4) (vector-ref pgps 8) (vector-ref psos 4)))
         (q8-p  (if (fx> B-sz 4) (vector-ref pgps 9) (vector-ref psos 2)))
         (rt-p  (if (fx> B-sz 4) (vector-ref pgps 10) (vector-ref psos 14)))
         (gy-q  (if (fx> B-sz 4) gy8 gy4))
         (tape  (make-u8vector (* (+ (* nl 28) 24) 256) 0)) (rc 0)
         (emit-raw! (lambda (pso gx gy bx by bufs imms)
                      (pack-gpu-dispatch-256b! tape rc 0 pso gx gy 1 bx by 1 bufs imms) (set! rc (fx+ rc 1))))
         (emit! (lambda (pi gx gy bx by bufs imms) (emit-raw! (vector-ref psos pi) gx gy bx by bufs imms)))
         (eps-u (%f32->u32 eps)) (rb-u (%f32->u32 rbase)) (asc-u (%f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))
         (mgu-str (* mffn (fxquotient H 256) 144)) (mdn-str (* H (fxquotient mffn 256) 176)))
    (emit! 22 (fxquotient H 32) B-sz 32 1
           (list (list 0 (cuda-whole-model-engine-emb-buf eng)) (list 1 b-tin) (list 2 b-x))
           (list (list 3 (u32s->u8v-le (list H B-sz)))))
    (let lp ((l 0))
      (when (fx< l nl)
        (let* ((pfx (string-append "blk." (number->string l) "."))
               (lb (vector-ref lbufs l)) (base (vector-ref lbases l))
               (wref (lambda (s) (let ((t (hash-ref tmap (string-append pfx s)))) (list lb (- (cuda-gguf-tensor-offset t) base)))))
               (rec? (hash-get tmap (string-append pfx "ssm_a"))))
          (emit! 3 B-sz 1 256 1 (list (list 0 b-x) (cons 1 (wref "attn_norm.weight")) (list 2 b-h) (list 3 b-q8))
                 (list (list 4 (u32s->u8v-le (list H 0 B-sz eps-u)))))
          (if rec?
            (begin
              (emit-raw! f4-p (fxquotient (+ conv-ch vdim nv nv) 4) gy-q 32 4
                     (list (cons 0 (wref "attn_qkv.weight")) (cons 1 (wref "attn_gate.weight"))
                           (cons 2 (wref "ssm_alpha.weight")) (cons 3 (wref "ssm_beta.weight"))
                           (list 4 b-q8) (list 5 b-qkv) (list 6 b-gate) (list 7 b-al) (list 8 b-bt))
                     (list (list 9 (u32s->u8v-le (list conv-ch vdim nv nv H B-sz)))))
              (emit-raw! (vector-ref pgps 0) (fxquotient (+ conv-ch 255) 256) B-sz 256 1
                         (list (list 0 b-qkv) (list 1 (vector-ref cpls l)) (cons 2 (wref "ssm_conv1d.weight")) (list 3 b-gsl))
                         (list (list 4 (u32s->u8v-le (list conv-ch B-sz 0 0)))))
              (emit-raw! (vector-ref pgps 1) (* B-sz nv) (fxquotient (+ dk 3) 4) 32 4
                         (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a")) (cons 4 (wref "ssm_dt.bias"))
                               (list 5 (vector-ref spls l)) (list 6 b-gsl) (list 7 b-yraw))
                         (list (list 8 (u32s->u8v-le (list nk nv dk dk B-sz eps-u)))))
              (emit! 9 nv B-sz 32 1 (list (list 0 b-yraw) (list 1 b-gate) (cons 2 (wref "ssm_norm.weight")) (list 3 b-q8))
                     (list (list 4 (u32s->u8v-le (list nk nv dk dk B-sz 0 eps-u)))))
              (emit-raw! q8-p (fxquotient H 4) gy-q 32 4 (list (cons 0 (wref "ssm_out.weight")) (list 1 b-q8) (list 2 b-x))
                     (list (list 3 (u32s->u8v-le (list H vdim B-sz 1))))))
            (begin
              (emit-raw! f4-p (fxquotient (+ (* 2 qdim) kvdim kvdim) 4) gy-q 32 4
                     (list (cons 0 (wref "attn_q.weight")) (cons 1 (wref "attn_k.weight")) (cons 2 (wref "attn_v.weight"))
                           (list 3 b-dum) (list 4 b-q8) (list 5 b-qkv) (list 6 b-k) (list 7 b-v) (list 8 b-dum))
                     (list (list 9 (u32s->u8v-le (list (* 2 qdim) kvdim kvdim 0 H B-sz)))))
              (emit-raw! (vector-ref pgps 2) (+ nh nkv) B-sz 32 1
                         (list (list 0 b-qkv) (list 1 b-k) (list 2 b-v) (cons 3 (wref "attn_q_norm.weight"))
                               (cons 4 (wref "attn_k_norm.weight")) (list 5 b-spos) (list 6 b-btbl)
                               (list 7 b-q) (list 8 b-gate) (list 9 (vector-ref kpls l)) (list 10 (vector-ref vpls l)))
                         (list (list 11 (u32s->u8v-le (list nh nkv hd rdim B-sz mblks rb-u eps-u)))))
              (emit-raw! (vector-ref pgps 3) nh B-sz 32 8
                         (list (list 0 b-q) (list 1 b-gate) (list 2 (vector-ref kpls l)) (list 3 (vector-ref vpls l))
                               (list 4 b-spos) (list 5 b-btbl) (list 6 b-bm) (list 7 b-q8))
                         (list (list 8 (u32s->u8v-le (list nh nkv hd B-sz mblks 1 asc-u)))))
              (emit-raw! q8-p (fxquotient H 4) gy-q 32 4 (list (cons 0 (wref "attn_output.weight")) (list 1 b-q8) (list 2 b-x))
                     (list (list 3 (u32s->u8v-le (list H qdim B-sz 1)))))))
          (emit! 3 B-sz 1 256 1 (list (list 0 b-x) (cons 1 (wref "post_attention_norm.weight")) (list 2 b-h) (list 3 b-q8))
                 (list (list 4 (u32s->u8v-le (list H 1 B-sz eps-u)))))
          (emit-raw! rt-p (fx+ (fxquotient (fx+ nexp 3) 4) 1) gy-q 32 4
                 (list (list 0 b-h) (cons 1 (wref "ffn_gate_inp.weight")) (cons 2 (wref "ffn_gate_inp_shexp.weight")) (list 3 b-rlog) (list 4 b-shg))
                 (list (list 5 (u32s->u8v-le (list H nexp topk B-sz)))))
          (emit! 15 B-sz 1 32 1 (list (list 0 b-rlog) (list 1 b-tids) (list 2 b-tw)) (list (list 3 (u32s->u8v-le (list H nexp topk B-sz)))))
          (emit! 5 (fxquotient sffn 4) gy4 32 4
                 (list (cons 0 (wref "ffn_gate_shexp.weight")) (cons 1 (wref "ffn_up_shexp.weight")) (list 2 b-q8) (list 3 b-sact))
                 (list (list 4 (u32s->u8v-le (list sffn H B-sz 0)))))
          (if (fx>= B-sz 4)
            (begin
              (emit-raw! (vector-ref pgps 4) 1 1 256 1
                         (list (list 0 b-tids) (list 1 b-ucnt) (list 2 b-ueid) (list 3 b-uscnt) (list 4 b-usl))
                         (list (list 5 (u32s->u8v-le (list nslots nexp 8 0)))))
              (emit-raw! (vector-ref pgps 5) (fxquotient mffn 4) nslots 32 4
                         (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8)
                               (list 3 b-ucnt) (list 4 b-ueid) (list 5 b-uscnt) (list 6 b-usl) (list 7 b-mact))
                         (list (list 8 (u32s->u8v-le (list mffn H topk nslots mgu-str))))))
            (emit! 16 (fxquotient mffn 4) nslots 32 4
                   (list (cons 0 (wref "ffn_gate_exps.weight")) (cons 1 (wref "ffn_up_exps.weight")) (list 2 b-q8) (list 3 b-tids) (list 4 b-mact))
                   (list (list 5 (u32s->u8v-le (list mffn H topk B-sz mgu-str))))))
          (emit! 0 (fxquotient mffn 32) nslots 32 1 (list (list 0 b-mact) (list 1 b-q8)) (list (list 2 (u32s->u8v-le (list nslots mffn)))))
          (emit! 17 (fxquotient H 4) B-sz 32 4
                 (list (cons 0 (wref "ffn_down_exps.weight")) (list 1 b-q8) (list 2 b-tids) (list 3 b-tw) (list 4 b-x))
                 (list (list 5 (u32s->u8v-le (list H mffn topk B-sz mdn-str)))))
          (emit! 6 (fxquotient H 4) B-sz 32 4
                 (list (cons 0 (wref "ffn_down_shexp.weight")) (list 1 b-sact) (list 2 b-shg) (list 3 b-x))
                 (list (list 4 (u32s->u8v-le (list H sffn B-sz 0))))))
        (lp (fx+ l 1))))
    (emit! 3 B-sz 1 256 1 (list (list 0 b-x) (list 1 (cuda-whole-model-engine-out-norm-buf eng)) (list 2 b-h) (list 3 b-q8))
           (list (list 4 (u32s->u8v-le (list H 0 B-sz eps-u)))))
    (let ((vbp (cuda-whole-model-spec-ctx-vce-batch-psos sctx)) (vbb (cuda-whole-model-spec-ctx-vce-batch-bufs sctx)))
      (if (and vbp vbb)
        (cuda-vce2-batch-emit-lmhead! emit-raw! vbp vbb (cuda-whole-model-engine-vce-bufs eng)
                                      (cuda-whole-model-engine-out-w-buf eng) b-q8 b-log b-bv b-bi b-otok
                                      V H B-sz gy4 (cuda-whole-model-spec-ctx-vce-max-surv sctx)
                                      (cuda-whole-model-spec-ctx-vce-tau-mnats sctx))
        (begin
          (emit! 1 (fxquotient (+ V 3) 4) gy4 32 4
                 (list (list 0 (cuda-whole-model-engine-out-w-buf eng)) (list 1 b-q8) (list 2 b-log) (list 3 b-dum))
                 (list (list 4 (u32s->u8v-le (list V H B-sz 0)))))
          (emit! 12 256 B-sz 256 1 (list (list 0 b-log) (list 1 b-bv) (list 2 b-bi)) (list (list 3 (u32s->u8v-le (list V 256 B-sz 0))))))))
    (emit! 13 1 B-sz 256 1 (list (list 0 b-bv) (list 1 b-bi) (list 2 b-otok) (list 3 b-oval)) (list (list 4 (u32s->u8v-le (list V 256 B-sz 0)))))
    (cons tape rc)))

;; Execute ONE weight-shared `1-CB` / `CUgraph` superwave across `B` independent concurrent sessions!
(def (cuda-multisess-step-wave! (mctx : cuda-multisess-ctx) (seqs : :list) (tok-ids : :list)
                                use-graph?: (use-graph? : :boolean := #t))
  (let* ((B-sz  (length seqs)) (sctx (cuda-multisess-ctx-spec-ctx mctx))
         (dev   (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base sctx)))
         (B     (cuda-whole-model-spec-ctx-bufs sctx)) (mblks (cuda-multisess-ctx-max-blks mctx)))
    (unless (and (fx>= B-sz 1) (fx<= B-sz (cuda-multisess-ctx-max-sessions mctx)) (fx= B-sz (length tok-ids)))
      (error "cuda-multisess-step-wave!: invalid batch" B-sz (length tok-ids)))
    (let* ((kvp   (cuda-multisess-ctx-kv-pool mctx))
           (same? (eq? seqs (cuda-multisess-ctx-last-seqs mctx)))
           (pos-list (let lp ((ss seqs) (acc '()))
                       (if (null? ss) (reverse acc)
                         (lp (cdr ss) (cons (pg.cuda-paged-seq-append-token-slot! (car ss)) acc)))))
           (cur-gen (pg.cuda-paged-kv-pool-meta-gen kvp))
           (dirty?  (or (not same?) (not (fx= cur-gen (cuda-multisess-ctx-last-meta-gen mctx))))))
      (blind-gpu-dev-write-buf! dev (vector-ref B 27) 0 (u32s->u8v-le tok-ids) (* B-sz 4))
      (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-seq-pos mctx) 0 (u32s->u8v-le pos-list) (* B-sz 4))
      (when dirty?
        (let ((bt-u8 (cuda-multisess-ctx-host-bt-u8 mctx)) (bm-u8 (cuda-multisess-ctx-host-bm-u8 mctx))
              (gsl-list '()))
          (let lp ((ss seqs) (bi 0))
            (when (pair? ss)
              (let* ((sq (car ss)) (bt (pg.cuda-paged-seq-block-table sq))
                     (bm (pg.cuda-paged-seq-bmask sq)) (nb (pg.cuda-paged-seq-n-blks sq)))
                (set! gsl-list (cons (pg.cuda-paged-seq-gdn-slot sq) gsl-list))
                (let blp ((lb 0))
                  (when (fx< lb nb)
                    (let ((off (* (+ (* bi mblks) lb) 4)) (pb (max 0 (s32vector-ref bt lb))) (mv (s32vector-ref bm lb)))
                      (u8vector-set! bt-u8 off (bitwise-and pb 255))
                      (u8vector-set! bt-u8 (fx+ off 1) (bitwise-and (arithmetic-shift pb -8) 255))
                      (u8vector-set! bt-u8 (fx+ off 2) (bitwise-and (arithmetic-shift pb -16) 255))
                      (u8vector-set! bt-u8 (fx+ off 3) (bitwise-and (arithmetic-shift pb -24) 255))
                      (u8vector-set! bm-u8 off (if (fx> mv 0) 1 0)))
                    (blp (fx+ lb 1)))))
              (lp (cdr ss) (fx+ bi 1))))
          (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-gdn-slots mctx) 0 (u32s->u8v-le (reverse gsl-list)) (* B-sz 4))
          (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-blk-tbl mctx) 0 bt-u8 (* B-sz mblks 4))
          (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-bmask mctx) 0 bm-u8 (* B-sz mblks 4))
          (cuda-multisess-ctx-last-seqs-set! mctx seqs)
          (cuda-multisess-ctx-last-meta-gen-set! mctx cur-gen)))
      (let* ((tc (cuda-multisess-ctx-tape-cache mctx))
             (ent (or (vector-ref tc B-sz) (let ((e (%build-multisess-tape mctx B-sz))) (vector-set! tc B-sz e) e)))
             (tape (car ent)) (rc (cdr ent)))
        (when use-graph?
          (let ((gcv (cuda-multisess-ctx-graph-captured-vec mctx)) (gsl (cuda-multisess-graph-slot-for-b B-sz)))
            (if (vector-ref gcv B-sz)
              (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-replay+ gsl)
              (begin (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-capture+ gsl) (vector-set! gcv B-sz #t)))))
        (%submit-and-wait! dev tape rc "cuda-multisess-step-wave!: submit/wait failed")
        (cuda-multisess-ctx-total-waves-set! mctx (fx+ (cuda-multisess-ctx-total-waves mctx) 1))
        (cuda-multisess-ctx-total-tokens-decoded-set! mctx (fx+ (cuda-multisess-ctx-total-tokens-decoded mctx) B-sz))
        (let ((btok (make-u8vector (* B-sz 4) 0)) (bval (make-u8vector (* B-sz 4) 0)))
          (blind-gpu-dev-read-buf! dev (vector-ref B 20) 0 btok (* B-sz 4))
          (blind-gpu-dev-read-buf! dev (vector-ref B 21) 0 bval (* B-sz 4))
          (let ((pt (make-vector B-sz 0)) (pv (make-vector B-sz 0.0)))
            (let lp ((i 0))
              (when (fx< i B-sz)
                (vector-set! pt i (u8-ref-u32-le btok (* i 4)))
                (vector-set! pv i (u8-ref-f32-le bval (* i 4)))
                (lp (fx+ i 1))))
            (values pt pv)))))))

(def (cuda-multisess-decode-loop! (mctx : cuda-multisess-ctx) (seqs : :list) (first-toks : :list)
                                  (steps : :fixnum) use-graph?: (use-graph? : :boolean := #t))
  (let* ((B-sz (length seqs)) (outs (make-vector B-sz '())) (t0 (host-clock-now-s)))
    (let lp ((s 0) (cur first-toks))
      (when (fx< s steps)
        (let-values (((pt _pv) (cuda-multisess-step-wave! mctx seqs cur use-graph?: use-graph?)))
          (let ((nxt (let flp ((i 0) (acc '()))
                       (if (fx>= i B-sz) (reverse acc)
                         (let ((tk (vector-ref pt i)))
                           (vector-set! outs i (cons tk (vector-ref outs i)))
                           (flp (fx+ i 1) (cons tk acc)))))))
            (lp (fx+ s 1) nxt)))))
    (let* ((wall (max 1e-6 (- (host-clock-now-s) t0))) (tot (* B-sz steps))
           (agg (/ (exact->inexact tot) wall)) (kvp (cuda-multisess-ctx-kv-pool mctx)))
      (values (let gl ((i 0) (acc '()))
                (if (fx>= i B-sz) (reverse acc) (gl (fx+ i 1) (cons (reverse (vector-ref outs i)) acc))))
              (make-cuda-multisess-batch-stats
                B-sz steps tot wall agg (/ agg (exact->inexact (max 1 B-sz)))
                (pg.cuda-paged-pool-live-pages kvp)
                (pg.cuda-paged-kv-pool-zero-copy-prefix-shares kvp)
                (pg.cuda-paged-kv-pool-kv-blit-bytes-saved kvp)
                (pg.cuda-paged-kv-pool-cow-boundary-splits kvp)
                (pg.cuda-paged-kv-pool-dred-epoch-rejects kvp))))))

(def (cuda-multisess-detach! (mctx : cuda-multisess-ctx)) => :void
  (let* ((dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))))
         (gcv (cuda-multisess-ctx-graph-captured-vec mctx)) (tc (cuda-multisess-ctx-tape-cache mctx)))
    (let lp ((b 1))
      (when (fx<= b (cuda-multisess-ctx-max-sessions mctx))
        (when (and (vector-ref gcv b) (vector-ref tc b))
          (let ((t (make-u8vector 256 0)))
            (tape-record-set-graph-mode! t 0 +gpu-flag-graph-destroy+ (cuda-multisess-graph-slot-for-b b))
            (let ((tk (blind-gpu-dev-submit-tape! dev t 1)))
              (when (fx>= tk 0) (blind-gpu-dev-wait-ticket! dev tk) (blind-gpu-dev-release-tickets! dev))))
          (vector-set! gcv b #f))
        (lp (fx+ b 1))))
    (pg.cuda-paged-pool-close! (cuda-multisess-ctx-kv-pool mctx)) (void)))
