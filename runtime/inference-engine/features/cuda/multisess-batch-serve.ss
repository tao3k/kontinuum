;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Continuous Multi-Session Weight-Shared (`B = 1..32`) `1-CB` /
;;; `CUgraph` Superwave Engine (`s-tile-lang` INT8 Tensor Core `m16n8k32` x
;;; `EMMU` `FP16`/`Q8` Paged `GDN` State Pool x `EMMU-KV` COW Prefix Sharing x
;;; Existing 5-Backend Holographic MoE Co-Router `prefix-in cert.` x `bit 56`
;;; L2 Activation Pinning x `DRed` Cross-Tenant Firewall, `0` C edits)
;;; (`runtime/inference-engine/features/cuda/multisess-batch-serve.ss`).

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! pack-gpu-blit-copy-256b! pack-gpu-blit-zero-256b!
                 u8-ref-f32-le u8-ref-u32-le u32s->u8v-le
                 +gpu-flag-graph-capture+ +gpu-flag-graph-replay+ +gpu-flag-graph-destroy+ tape-record-set-graph-mode!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        (only-in "./gguf-reader.ss" cuda-gguf-tensor-offset cuda-gguf-index-tensors)
        (only-in "./resident-graph.ss"
                 cuda-whole-model-engine-dev cuda-whole-model-engine-idx cuda-whole-model-engine-layer-bufs
                 cuda-whole-model-engine-layer-base-offs cuda-whole-model-engine-layer-states
                 cuda-whole-model-engine-emb-buf cuda-pin-buffer-l2!)
        (only-in "./spec-prefill.ss"
                 cuda-whole-model-spec-ctx cuda-whole-model-spec-ctx-base cuda-whole-model-spec-ctx-psos
                 cuda-whole-model-spec-ctx-bufs)
        (prefix-in :tao3k/kontinuum/kernel/s-tile-lang/features/cuda/interface stl-cuda.)
        (prefix-in :tao3k/kontinuum/runtime/epistemic-attention/information-certificate cert.)
        (prefix-in "./nvrtc-certify.ss" nvrtc.) (prefix-in "./multisess-ffn-emit.ss" ffn.) (prefix-in "./paged-emmu-kv.ss" pg.)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-resolve-pso! blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket! blind-gpu-dev-release-tickets!))

(export (struct-out cuda-multisess-ctx) (struct-out cuda-multisess-batch-stats)
        cuda-multisess-graph-slot-for-b cuda-multisess-dynamic-graph-slot cuda-multisess-attach!
        cuda-multisess-save-gdn-to-slot! cuda-multisess-copy-gdn-slot!
        cuda-multisess-zero-gdn-slot! cuda-multisess-seal-prefix!
        cuda-multisess-fork-session! cuda-multisess-step-wave!
        cuda-multisess-decode-loop! cuda-multisess-holo-stats cuda-multisess-entropy-stats cuda-multisess-detach!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct cuda-multisess-ctx
  (spec-ctx kv-pool max-sessions max-blks pg-psos gdn-conv-pools gdn-state-pools gdn-scale-pools gdn-layer-ids
   b-seq-pos b-gdn-slots b-blk-tbl b-bmask grp-bufs tape-cache graph-captured-vec
   host-bt-u8 host-bm-u8 last-seqs last-meta-gen total-waves total-tokens-decoded
   stile-physics slot-owner-vec fp16-gdn? q8-gdn? holo-bufs active-cert)
  transparent: #t final: #t)
(defstruct cuda-multisess-batch-stats
  (batch-size total-waves total-tokens wall-seconds agg-tok-per-sec per-sess-tok-per-sec
   kv-live-pages kv-zero-copy-shares kv-blit-bytes-saved kv-cow-splits dred-rejects)
  transparent: #t final: #t)

(def (%gdn-slot-sizes idx (fp16? : :boolean := #f) (q8? : :boolean := #f))
  (let* ((cfg (ffn.cuda-multisess-model-cfg idx)) (nk (vector-ref cfg 12)) (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14)))
    (values (* 3 (+ (* 2 nk dk) (* nv dk)) 4) (* nv dk dk (cond (q8? 1) (fp16? 2) (else 4))) (if q8? (* nv dk 4) 0))))

(def (%submit-and-wait! dev tape rc tag)
  (let ((tk (blind-gpu-dev-submit-tape! dev tape rc)))
    (unless (and (fx>= tk 0) (fx= (blind-gpu-dev-wait-ticket! dev tk) 0)) (error tag tk rc))
    (blind-gpu-dev-release-tickets! dev)))

(def (cuda-multisess-graph-slot-for-b (b : :fixnum)) => :fixnum
  (unless (and (fx>= b 1) (fx<= b 12)) (error "cuda-multisess-graph-slot-for-b: batch size out of 1..12" b))
  (fx+ 3 b))

(def (cuda-multisess-dynamic-graph-slot (b : :fixnum)) => :fixnum
  (unless (and (fx>= b 1) (fx<= b 32)) (error "cuda-multisess-dynamic-graph-slot: batch size out of 1..32" b))
  (if (fx<= b 11) (fx+ 3 b) 14))

(def (cuda-multisess-attach! (spec-ctx : cuda-whole-model-spec-ctx)
                             max-sessions: (max-s-in : :fixnum := 8) total-pages: (tpages : :fixnum := 256)
                             max-blks: (mblks : :fixnum := 128) gdn-storage: (gdn-st : :symbol := 'auto)
                             kv-dtype: (kv-dt-in : :symbol := 'fp32))
  => cuda-multisess-ctx
  (let* ((eng (cuda-whole-model-spec-ctx-base spec-ctx)) (dev (cuda-whole-model-engine-dev eng))
         (idx (cuda-whole-model-engine-idx eng)) (tmap (cuda-gguf-index-tensors idx))
         (cfg0 (ffn.cuda-multisess-model-cfg idx)) (nl (vector-ref cfg0 0)) (H0 (vector-ref cfg0 1)) (tk0 (vector-ref cfg0 9))
         (nv0 (vector-ref cfg0 13)) (dk0 (vector-ref cfg0 14))
         (max-s (max 1 (min 32 max-s-in))) (nsl (fx+ max-s 1)) (max-sl (* max-s tk0))
         (phys (nvrtc.cuda-probe-live-stile-physics dev)) (want-q8? (eq? gdn-st 'q8-emmu-store))
         (fp16-gdn? (cond (want-q8? #f) ((eq? gdn-st 'fp16-emmu-store) #t) ((eq? gdn-st 'fp32-store) #f)
                          (else (eq? 'fp16-emmu-store (stl-cuda.cuda-gdn-state-storage-mode (* 2048 1048576) max-s (* 30 nv0 dk0 dk0 4))))))
         (alloc (lambda (n) (let ((b (blind-gpu-dev-alloc-buf! dev n 0))) (unless (fx>= b 0) (error "cuda-multisess-attach!: alloc failed" n b)) b)))
         (rp (lambda (sl n) (let ((p (blind-gpu-dev-resolve-pso! dev sl n 0 0 0 0))) (unless (fx>= p 0) (error "cuda-multisess-attach!: PSO failed" sl n p)) p)))
         (ro (lambda (sl n) (blind-gpu-dev-resolve-pso! dev sl n 0 0 0 0)))
         (pg-psos (vector (rp 5 "kont_cuda_gdn_conv1d_silu_multisess_f32") (rp 5 "kont_cuda_gdn_state_multisess_f32")
                          (rp 5 "kont_cuda_qkv_prep_paged_multisess_f32") (rp 5 "kont_cuda_oopp_paged_multisess_q8_1_f32")
                          (rp 6 "kont_cuda_moe_group_experts_f32") (rp 6 "kont_cuda_moe_grouped_q4k_swiglu_f32")
                          (rp 6 "kont_cuda_moe_grouped_q5k_down_f32") (rp 6 "kont_cuda_moe_reduce_topk_add_f32")
                          (rp 6 "kont_cuda_q8_0_fused4_m8_f32") (rp 6 "kont_cuda_dp4a_gemm_q8_0_m8_f32")
                          (rp 6 "kont_cuda_router_logits_m8_f32") (rp 6 "kont_cuda_q8_0_fused4_m16_f32")
                          (rp 6 "kont_cuda_dp4a_gemm_q8_0_m16_f32") (rp 6 "kont_cuda_router_logits_m16_f32")
                          (rp 6 "kont_cuda_shexp_q8_0_gu_m16_f32") (rp 6 "kont_cuda_shexp_q8_0_down_m16_f32")
                          (ro 7 "kont_stile_tc_int8_q8_0_fused4_f32") (ro 7 "kont_stile_tc_int8_q8_0_gemm_f32")
                          (ro 7 "kont_stile_tc_int8_shexp_gu_f32") (ro 7 "kont_stile_tc_int8_shexp_down_f32")
                          (ro 7 "kont_stile_gdn_f32_to_f16_slot") (ro 7 "kont_stile_gdn_state_multisess_f16store_f32")
                          (ro 7 "kont_holo_moe_coroute_b") (ro 7 "kont_logit_entropy_b")
                          (ro 7 "kont_gqa_certified_env_range_f16") (ro 7 "kont_gqa_certified_super32_f16_d256")
                          (ro 7 "kont_stile_moe_group_experts_m24_f32") (ro 7 "kont_stile_tc_int8_moe_grouped_q4k_swiglu_m24_f32")
                          (ro 7 "kont_stile_tc_int8_moe_grouped_q5k_down_m24_f32") (ro 7 "kont_stile_tc_int8_lmhead_q6k_argmax_f32")
                          (ro 7 "kont_stile_gdn_state_multisess_spec_f16store_f32") (ro 7 "kont_stile_router_logits_m24_f32")
                          (ro 7 "kont_stile_tc_int8_shexp_gu_m8_f32") (ro 7 "kont_stile_tc_int8_q8_0_gemm_m8_f32")
                          (ro 7 "kont_stile_gdn_f32_to_q8_slot") (ro 7 "kont_stile_gdn_state_multisess_q8store_f32")
                          (ro 7 "kont_stile_gdn_conv1d_silu_hetero_spec_f32") (ro 7 "kont_stile_gdn_state_hetero_spec_f16store_f32")
                          (ro 7 "kont_stile_gdn_state_hetero_spec_q8store_f32") (ro 7 "kont_gqa_certified_super32_batch_f16_d256")
                          (ro 7 "kont_stile_tc_int8_lmhead_q6k_argmax_m8_f32") (ro 7 "kont_stile_holo_moe_coroute_fast_b")
                          (ro 7 "kont_stile_flat_f32_to_paged_f16_kv") (ro 7 "kont_stile_qkv_prep_paged_f16_f32")
                          (ro 7 "kont_stile_paged_kv_env_f16") (ro 7 "kont_stile_oopp_paged_certified_f16_q8_1_f32")))
         (eff-q8?   (and want-q8? (fx>= (vector-ref pg-psos 34) 0) (fx>= (vector-ref pg-psos 35) 0)))
         (eff-fp16? (and (not eff-q8?) fp16-gdn? (fx>= (vector-ref pg-psos 20) 0) (fx>= (vector-ref pg-psos 21) 0)))
         (eff-kv-dt (if (and (eq? kv-dt-in 'fp16) (fx>= (vector-ref pg-psos 43) 0) (fx>= (vector-ref pg-psos 45) 0)) 'fp16 'fp32))
         (gbufs (vector (alloc 16) (alloc (* max-sl 4)) (alloc (* max-sl 4)) (alloc (* max-sl 32 4)) (alloc (* max-sl H0 4))))
         (hbufs (ffn.cuda-multisess-alloc-holo-bufs! dev nl max-s))
         (kv-pool (pg.cuda-paged-pool-create! eng total-pages: tpages max-blks: mblks kv-dtype: eff-kv-dt))
         (cpools (make-vector nl -1)) (spools (make-vector nl -1)) (scpools (if eff-q8? (make-vector nl -1) #f)) (gids '()))
    (cuda-pin-buffer-l2! dev (vector-ref (cuda-whole-model-spec-ctx-bufs spec-ctx) 2) (* max-s 128 40) 1000)
    (let-values (((csz ssz scsz) (%gdn-slot-sizes idx eff-fp16? eff-q8?)))
      (let lp ((l 0))
        (when (fx< l nl)
          (when (hash-get tmap (string-append "blk." (number->string l) ".ssm_a"))
            (vector-set! cpools l (alloc (* nsl csz))) (vector-set! spools l (alloc (* nsl ssz)))
            (when eff-q8? (vector-set! scpools l (alloc (* nsl scsz)))) (set! gids (cons l gids)))
          (lp (fx+ l 1)))))
    (make-cuda-multisess-ctx
      spec-ctx kv-pool max-s mblks pg-psos cpools spools scpools (list->vector (reverse gids))
      (alloc (* max-s 4)) (alloc (* max-s 4)) (alloc (* max-s mblks 4)) (alloc (* max-s mblks 4)) gbufs
      (make-vector (fx+ max-s 1) #f) (make-vector (fx+ max-s 1) #f)
      (make-u8vector (* max-s mblks 4) 0) (make-u8vector (* max-s mblks 4) 0) #f -1 0 0
      phys (make-vector 16 #f) eff-fp16? eff-q8? hbufs #f)))

(def (cuda-multisess-save-gdn-to-slot! (mctx : cuda-multisess-ctx) (dst-slot : :fixnum)) => :void
  (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx)))
         (dev (cuda-whole-model-engine-dev eng)) (lsts (cuda-whole-model-engine-layer-states eng))
         (cfg (ffn.cuda-multisess-model-cfg (cuda-whole-model-engine-idx eng))) (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14))
         (cp (cuda-multisess-ctx-gdn-conv-pools mctx)) (sp (cuda-multisess-ctx-gdn-state-pools mctx))
         (scp (cuda-multisess-ctx-gdn-scale-pools mctx)) (gids (cuda-multisess-ctx-gdn-layer-ids mctx))
         (ng (vector-length gids)) (fp16? (cuda-multisess-ctx-fp16-gdn? mctx)) (q8? (cuda-multisess-ctx-q8-gdn? mctx))
         (pgps (cuda-multisess-ctx-pg-psos mctx)) (tape (make-u8vector (* ng 2 256) 0)))
    (let-values (((csz ssz _sc) (%gdn-slot-sizes (cuda-whole-model-engine-idx eng) fp16? q8?)))
      (let ((elems (fxquotient ssz (if fp16? 2 4))))
        (let lp ((i 0) (rc 0))
          (when (fx< i ng)
            (let* ((l (vector-ref gids i)) (st (vector-ref lsts l)))
              (pack-gpu-blit-copy-256b! tape rc (car st) (vector-ref cp l) csz 0 (* dst-slot csz))
              (cond
                (q8? (pack-gpu-dispatch-256b! tape (fx+ rc 1) 0 (vector-ref pgps 34) nv dk 1 32 1 1
                       (list (list 0 (cdr st)) (list 1 (vector-ref sp l)) (list 2 (vector-ref scp l)))
                       (list (list 3 (u32s->u8v-le (list nv dk dk dst-slot))))))
                (fp16? (pack-gpu-dispatch-256b! tape (fx+ rc 1) 0 (vector-ref pgps 20) (fxquotient (+ elems 255) 256) 1 1 256 1 1
                         (list (list 0 (cdr st)) (list 1 (vector-ref sp l))) (list (list 2 (u32s->u8v-le (list elems dst-slot 0 0))))))
                (else (pack-gpu-blit-copy-256b! tape (fx+ rc 1) (cdr st) (vector-ref sp l) ssz 0 (* dst-slot ssz)))))
            (lp (fx+ i 1) (fx+ rc 2))))))
    (%submit-and-wait! dev tape (* ng 2) "cuda-multisess-save-gdn-to-slot!: failed") (void)))

(def (cuda-multisess-copy-gdn-slot! (mctx : cuda-multisess-ctx) (src-slot : :fixnum) (dst-slot : :fixnum)) => :void
  (unless (fx= src-slot dst-slot)
    (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))) (dev (cuda-whole-model-engine-dev eng))
           (cp (cuda-multisess-ctx-gdn-conv-pools mctx)) (sp (cuda-multisess-ctx-gdn-state-pools mctx))
           (scp (cuda-multisess-ctx-gdn-scale-pools mctx)) (q8? (cuda-multisess-ctx-q8-gdn? mctx))
           (gids (cuda-multisess-ctx-gdn-layer-ids mctx)) (ng (vector-length gids)) (step (if q8? 3 2))
           (tape (make-u8vector (* ng step 256) 0)))
      (let-values (((csz ssz scsz) (%gdn-slot-sizes (cuda-whole-model-engine-idx eng) (cuda-multisess-ctx-fp16-gdn? mctx) q8?)))
        (let lp ((i 0) (rc 0))
          (when (fx< i ng)
            (let ((l (vector-ref gids i)))
              (pack-gpu-blit-copy-256b! tape rc (vector-ref cp l) (vector-ref cp l) csz (* src-slot csz) (* dst-slot csz))
              (pack-gpu-blit-copy-256b! tape (fx+ rc 1) (vector-ref sp l) (vector-ref sp l) ssz (* src-slot ssz) (* dst-slot ssz))
              (when q8? (pack-gpu-blit-copy-256b! tape (fx+ rc 2) (vector-ref scp l) (vector-ref scp l) scsz (* src-slot scsz) (* dst-slot scsz))))
            (lp (fx+ i 1) (fx+ rc step)))))
      (%submit-and-wait! dev tape (* ng step) "cuda-multisess-copy-gdn-slot!: failed"))) (void))

(def (cuda-multisess-zero-gdn-slot! (mctx : cuda-multisess-ctx) (slot : :fixnum)) => :void
  (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))) (dev (cuda-whole-model-engine-dev eng))
         (cp (cuda-multisess-ctx-gdn-conv-pools mctx)) (sp (cuda-multisess-ctx-gdn-state-pools mctx))
         (scp (cuda-multisess-ctx-gdn-scale-pools mctx)) (q8? (cuda-multisess-ctx-q8-gdn? mctx))
         (gids (cuda-multisess-ctx-gdn-layer-ids mctx)) (ng (vector-length gids)) (step (if q8? 3 2))
         (tape (make-u8vector (* ng step 256) 0)))
    (let-values (((csz ssz scsz) (%gdn-slot-sizes (cuda-whole-model-engine-idx eng) (cuda-multisess-ctx-fp16-gdn? mctx) q8?)))
      (let lp ((i 0) (rc 0))
        (when (fx< i ng)
          (let ((l (vector-ref gids i)))
            (pack-gpu-blit-zero-256b! tape rc (vector-ref cp l) csz (* slot csz))
            (pack-gpu-blit-zero-256b! tape (fx+ rc 1) (vector-ref sp l) ssz (* slot ssz))
            (when q8? (pack-gpu-blit-zero-256b! tape (fx+ rc 2) (vector-ref scp l) scsz (* slot scsz))))
          (lp (fx+ i 1) (fx+ rc step)))))
    (%submit-and-wait! dev tape (* ng step) "cuda-multisess-zero-gdn-slot!: failed") (void)))

(def (cuda-multisess-seal-prefix! (mctx : cuda-multisess-ctx) (pfx-len : :fixnum))
  (let* ((eng (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx)))
         (pslot (cuda-multisess-ctx-max-sessions mctx)) (pgps (cuda-multisess-ctx-pg-psos mctx))
         (cvt-p (if (fx> (vector-length pgps) 42) (vector-ref pgps 42) -1))
         (pseq (pg.cuda-paged-pool-import-flat-prefix! (cuda-multisess-ctx-kv-pool mctx) eng pfx-len seq-id: 0 tenant-id: 0 f32->f16-pso: cvt-p)))
    (pg.cuda-paged-seq-gdn-slot-set! pseq pslot) (cuda-multisess-save-gdn-to-slot! mctx pslot) pseq))

(def (cuda-multisess-fork-session! (mctx : cuda-multisess-ctx) (pfx-seq : pg.cuda-paged-seq) (gdn-slot : :fixnum)
                                   seq-id: (sid : :fixnum := 0) tenant-id: (tid : :fixnum := 0) dred-epoch: (ep : :t := #f))
  (let ((child (pg.cuda-paged-seq-cow-fork! pfx-seq seq-id: sid tenant-id: tid dred-epoch: ep gdn-slot: gdn-slot)))
    (when child (cuda-multisess-copy-gdn-slot! mctx (pg.cuda-paged-seq-gdn-slot pfx-seq) gdn-slot)) child))

(def (%build-multisess-tape (mctx : cuda-multisess-ctx) (B-sz : :fixnum) (grp-q5k? : :boolean)
                            (oopp-eps : :flonum := 0.0) (oopp-z : :flonum := 2.0))
  (let* ((sctx (cuda-multisess-ctx-spec-ctx mctx)) (eng (cuda-whole-model-spec-ctx-base sctx))
         (idx (cuda-whole-model-engine-idx eng)) (tmap (cuda-gguf-index-tensors idx))
         (lbufs (cuda-whole-model-engine-layer-bufs eng)) (lbases (cuda-whole-model-engine-layer-base-offs eng))
         (psos (cuda-whole-model-spec-ctx-psos sctx)) (pgps (cuda-multisess-ctx-pg-psos mctx))
         (phys (cuda-multisess-ctx-stile-physics mctx)) (fp16? (cuda-multisess-ctx-fp16-gdn? mctx)) (q8? (cuda-multisess-ctx-q8-gdn? mctx))
         (hbufs (cuda-multisess-ctx-holo-bufs mctx)) (B (cuda-whole-model-spec-ctx-bufs sctx))
         (kvp (cuda-multisess-ctx-kv-pool mctx)) (kv16? (eq? (pg.cuda-paged-kv-pool-kv-dtype kvp) 'fp16))
         (kpls (pg.cuda-paged-kv-pool-k-pools kvp)) (vpls (pg.cuda-paged-kv-pool-v-pools kvp))
         (kmpls (pg.cuda-paged-kv-pool-kmu-pools kvp)) (kvpls (pg.cuda-paged-kv-pool-kvar-pools kvp))
         (kcpls (pg.cuda-paged-kv-pool-kcrest-pools kvp)) (ostb (pg.cuda-paged-kv-pool-oopp-stats-buf kvp))
         (cpls (cuda-multisess-ctx-gdn-conv-pools mctx)) (spls (cuda-multisess-ctx-gdn-state-pools mctx)) (scpls (cuda-multisess-ctx-gdn-scale-pools mctx))
         (mblks (cuda-multisess-ctx-max-blks mctx)) (cfg (ffn.cuda-multisess-model-cfg idx))
         (nl (vector-ref cfg 0)) (H (vector-ref cfg 1)) (nh (vector-ref cfg 2)) (nkv (vector-ref cfg 3))
         (hd (vector-ref cfg 4)) (rdim (vector-ref cfg 5)) (rbase (vector-ref cfg 6)) (eps (vector-ref cfg 7))
         (nexp (vector-ref cfg 8)) (topk (vector-ref cfg 9)) (mffn (vector-ref cfg 10)) (sffn (vector-ref cfg 11))
         (nk (vector-ref cfg 12)) (nv (vector-ref cfg 13)) (dk (vector-ref cfg 14)) (V (vector-ref cfg 15))
         (conv-ch (+ (* 2 nk dk) (* nv dk))) (vdim (* nv dk)) (qdim (* nh hd)) (kvdim (* nkv hd))
         (b-x (vector-ref B 0)) (b-h (vector-ref B 1)) (b-q8 (vector-ref B 2)) (b-qkv (vector-ref B 3))
         (b-gate (vector-ref B 4)) (b-al (vector-ref B 5)) (b-bt (vector-ref B 6)) (b-yraw (vector-ref B 7))
         (b-k (vector-ref B 8)) (b-v (vector-ref B 9)) (b-q (vector-ref B 10)) (b-dum (vector-ref B 23)) (b-tin (vector-ref B 27))
         (b-spos (cuda-multisess-ctx-b-seq-pos mctx)) (b-gsl (cuda-multisess-ctx-b-gdn-slots mctx))
         (b-btbl (cuda-multisess-ctx-b-blk-tbl mctx)) (b-bm (cuda-multisess-ctx-b-bmask mctx))
         (G (cuda-multisess-ctx-grp-bufs mctx)) (tape (make-u8vector (* (+ (* nl 30) 28) 256) 0)) (rc 0)
         (emit-raw! (lambda (pso gx gy bx by bufs imms) (pack-gpu-dispatch-256b! tape rc 0 pso gx gy 1 bx by 1 bufs imms) (set! rc (fx+ rc 1))))
         (emit! (lambda (pi gx gy bx by bufs imms) (emit-raw! (vector-ref psos pi) gx gy bx by bufs imms)))
         (eps-u (ffn.cuda-multisess-f32->u32 eps)) (rb-u (ffn.cuda-multisess-f32->u32 rbase))
         (asc-u (ffn.cuda-multisess-f32->u32 (/ 1.0 (sqrt (exact->inexact hd)))))
         (oeps-u (ffn.cuda-multisess-f32->u32 oopp-eps)) (oz-u (ffn.cuda-multisess-f32->u32 oopp-z))
         (oflags (bitwise-ior 1 (arithmetic-shift 4 8) (arithmetic-shift 8 16)))
         (mgu-str (* mffn (fxquotient H 256) 144)) (mdn-str (* H (fxquotient mffn 256) 176))
         (gdn-p (cond (q8? (vector-ref pgps 35)) (fp16? (vector-ref pgps 21)) (else (vector-ref pgps 1))))
         (gdn-bx (if (or q8? fp16?) 128 32)) (gdn-by (if (or q8? fp16?) 1 4)))
    (let-values (((f4-p q8-p rt-p gy-q rpc bx-q by-q gy-rt) (ffn.cuda-multisess-select-q80-plan B-sz phys psos pgps)))
      (emit! 22 (fxquotient H 32) B-sz 32 1 (list (list 0 (cuda-whole-model-engine-emb-buf eng)) (list 1 b-tin) (list 2 b-x)) (list (list 3 (u32s->u8v-le (list H B-sz)))))
      (let lp ((l 0))
        (when (fx< l nl)
          (let* ((pfx (string-append "blk." (number->string l) ".")) (lb (vector-ref lbufs l)) (base (vector-ref lbases l))
                 (wref (lambda (s) (let ((t (hash-ref tmap (string-append pfx s)))) (list lb (- (cuda-gguf-tensor-offset t) base)))))
                 (rec? (hash-get tmap (string-append pfx "ssm_a"))))
            (emit! 3 B-sz 1 256 1 (list (list 0 b-x) (cons 1 (wref "attn_norm.weight")) (list 2 b-h) (list 3 b-q8)) (list (list 4 (u32s->u8v-le (list H 0 B-sz eps-u)))))
            (if rec?
              (begin
                (emit-raw! f4-p (fxquotient (+ (+ conv-ch vdim nv nv) (fx- rpc 1)) rpc) gy-q bx-q by-q
                       (list (cons 0 (wref "attn_qkv.weight")) (cons 1 (wref "attn_gate.weight")) (cons 2 (wref "ssm_alpha.weight")) (cons 3 (wref "ssm_beta.weight"))
                             (list 4 b-q8) (list 5 b-qkv) (list 6 b-gate) (list 7 b-al) (list 8 b-bt))
                       (list (list 9 (u32s->u8v-le (list conv-ch vdim nv nv H B-sz)))))
                (emit-raw! (vector-ref pgps 0) (fxquotient (+ conv-ch 255) 256) B-sz 256 1
                           (list (list 0 b-qkv) (list 1 (vector-ref cpls l)) (cons 2 (wref "ssm_conv1d.weight")) (list 3 b-gsl))
                           (list (list 4 (u32s->u8v-le (list conv-ch B-sz 0 0)))))
                (if q8?
                  (emit-raw! gdn-p (* B-sz nv) (fxquotient (+ dk 15) 16) gdn-bx gdn-by
                             (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a")) (cons 4 (wref "ssm_dt.bias"))
                                   (list 5 (vector-ref spls l)) (list 6 (vector-ref scpls l)) (list 7 b-gsl) (list 8 b-yraw))
                             (list (list 9 (u32s->u8v-le (list nk nv dk dk B-sz eps-u)))))
                  (emit-raw! gdn-p (* B-sz nv) (fxquotient (+ dk 3) 4) gdn-bx gdn-by
                             (list (list 0 b-qkv) (list 1 b-al) (list 2 b-bt) (cons 3 (wref "ssm_a")) (cons 4 (wref "ssm_dt.bias"))
                                   (list 5 (vector-ref spls l)) (list 6 b-gsl) (list 7 b-yraw))
                             (list (list 8 (u32s->u8v-le (list nk nv dk dk B-sz eps-u))))))
                (emit! 9 nv B-sz 32 1 (list (list 0 b-yraw) (list 1 b-gate) (cons 2 (wref "ssm_norm.weight")) (list 3 b-q8)) (list (list 4 (u32s->u8v-le (list nk nv dk dk B-sz 0 eps-u)))))
                (emit-raw! q8-p (fxquotient (+ H (fx- rpc 1)) rpc) gy-q bx-q by-q (list (cons 0 (wref "ssm_out.weight")) (list 1 b-q8) (list 2 b-x)) (list (list 3 (u32s->u8v-le (list H vdim B-sz 1))))))
              (begin
                (emit-raw! f4-p (fxquotient (+ (+ (* 2 qdim) kvdim kvdim) (fx- rpc 1)) rpc) gy-q bx-q by-q
                       (list (cons 0 (wref "attn_q.weight")) (cons 1 (wref "attn_k.weight")) (cons 2 (wref "attn_v.weight")) (list 3 b-dum)
                             (list 4 b-q8) (list 5 b-qkv) (list 6 b-k) (list 7 b-v) (list 8 b-dum))
                       (list (list 9 (u32s->u8v-le (list (* 2 qdim) kvdim kvdim 0 H B-sz)))))
                (emit-raw! (if kv16? (vector-ref pgps 43) (vector-ref pgps 2)) (+ nh nkv) B-sz 32 1
                           (list (list 0 b-qkv) (list 1 b-k) (list 2 b-v) (cons 3 (wref "attn_q_norm.weight")) (cons 4 (wref "attn_k_norm.weight"))
                                 (list 5 b-spos) (list 6 b-btbl) (list 7 b-q) (list 8 b-gate) (list 9 (vector-ref kpls l)) (list 10 (vector-ref vpls l)))
                           (list (list 11 (u32s->u8v-le (list nh nkv hd rdim B-sz mblks rb-u eps-u)))))
                (if kv16?
                  (emit-raw! (vector-ref pgps 45) nh B-sz 256 1
                             (list (list 0 b-q) (list 1 b-gate) (list 2 (vector-ref kpls l)) (list 3 (vector-ref vpls l))
                                   (list 4 (vector-ref kmpls l)) (list 5 (vector-ref kvpls l)) (list 6 (vector-ref kcpls l))
                                   (list 7 b-spos) (list 8 b-btbl) (list 9 b-bm) (list 10 b-q8) (list 11 ostb))
                             (list (list 12 (u32s->u8v-le (list nh nkv hd B-sz mblks oflags asc-u oeps-u oz-u 0)))))
                  (emit-raw! (vector-ref pgps 3) nh B-sz 32 8
                             (list (list 0 b-q) (list 1 b-gate) (list 2 (vector-ref kpls l)) (list 3 (vector-ref vpls l)) (list 4 b-spos) (list 5 b-btbl) (list 6 b-bm) (list 7 b-q8))
                             (list (list 8 (u32s->u8v-le (list nh nkv hd B-sz mblks 1 asc-u))))))
                (emit-raw! q8-p (fxquotient (+ H (fx- rpc 1)) rpc) gy-q bx-q by-q (list (cons 0 (wref "attn_output.weight")) (list 1 b-q8) (list 2 b-x)) (list (list 3 (u32s->u8v-le (list H qdim B-sz 1)))))))
            (ffn.cuda-multisess-emit-layer-ffn! emit! emit-raw! wref pgps B G rt-p gy-rt rpc B-sz H nexp topk mffn sffn eps-u mgu-str mdn-str grp-q5k? layer-idx: l holo-bufs: hbufs))
          (lp (fx+ l 1))))
      (ffn.cuda-multisess-emit-lmhead! emit! emit-raw! eng sctx B b-dum V H B-sz eps-u
        lm-tc-pso: (vector-ref pgps 29) lm-m8-pso: (if (fx> (vector-length pgps) 40) (vector-ref pgps 40) -1)
        ent-pso: (vector-ref pgps 23) holo-bufs: hbufs))
    (cons tape rc)))

(def (cuda-multisess-step-wave! (mctx : cuda-multisess-ctx) (seqs : :list) (tok-ids : :list)
                                use-graph?: (use-graph? : :boolean := #t) use-grouped-q5k?: (grp-opt : :t := 'auto)
                                certificate: (cert-in : :t := cert.ZeroUlpExactCert.) spine-rows: (spine-r : :fixnum := 1))
  (let* ((B-sz (length seqs)) (sctx (cuda-multisess-ctx-spec-ctx mctx))
         (dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base sctx)))
         (B (cuda-whole-model-spec-ctx-bufs sctx)) (mblks (cuda-multisess-ctx-max-blks mctx)))
    (unless (and (fx>= B-sz 1) (fx<= B-sz (cuda-multisess-ctx-max-sessions mctx)) (fx= B-sz (length tok-ids)))
      (error "cuda-multisess-step-wave!: invalid batch" B-sz (length tok-ids)))
    (let* ((cert-obj (cert.coerce-information-certificate cert-in)) (ckey (cons cert-obj spine-r))
           (oopp-eps (cert.cert-effective-super32-eps-mass cert-obj))
           (oopp-z   (cert.cert-effective-super32-z-alpha cert-obj))
           (pgps     (cuda-multisess-ctx-pg-psos mctx)))
      (unless (equal? ckey (cuda-multisess-ctx-active-cert mctx))
        (ffn.cuda-multisess-write-holo-ctrl! dev (cuda-multisess-ctx-holo-bufs mctx) cert-obj spine-rows: spine-r)
        (cuda-multisess-ctx-active-cert-set! mctx ckey))
      (when (and (> oopp-eps 0.0) (fx> (vector-length pgps) 44))
        (pg.cuda-paged-pool-sync-envelopes! (cuda-multisess-ctx-kv-pool mctx) seqs (vector-ref pgps 44)))
      (let* ((kvp (cuda-multisess-ctx-kv-pool mctx)) (same? (eq? seqs (cuda-multisess-ctx-last-seqs mctx)))
             (pos-list (let lp ((ss seqs) (acc '())) (if (null? ss) (reverse acc) (lp (cdr ss) (cons (pg.cuda-paged-seq-append-token-slot! (car ss)) acc)))))
             (cur-gen (pg.cuda-paged-kv-pool-meta-gen kvp)) (dirty? (or (not same?) (not (fx= cur-gen (cuda-multisess-ctx-last-meta-gen mctx))))))
        (blind-gpu-dev-write-buf! dev (vector-ref B 27) 0 (u32s->u8v-le tok-ids) (* B-sz 4))
        (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-seq-pos mctx) 0 (u32s->u8v-le pos-list) (* B-sz 4))
        (when dirty?
          (let ((bt-u8 (cuda-multisess-ctx-host-bt-u8 mctx)) (bm-u8 (cuda-multisess-ctx-host-bm-u8 mctx)) (gsl-list '()))
            (let lp ((ss seqs) (bi 0))
              (when (pair? ss)
                (let* ((sq (car ss)) (bt (pg.cuda-paged-seq-block-table sq)) (bm (pg.cuda-paged-seq-bmask sq)) (nb (pg.cuda-paged-seq-n-blks sq)))
                  (set! gsl-list (cons (pg.cuda-paged-seq-gdn-slot sq) gsl-list))
                  (let blp ((lb 0))
                    (when (fx< lb nb)
                      (let ((off (* (+ (* bi mblks) lb) 4)) (pb (max 0 (s32vector-ref bt lb))) (mv (s32vector-ref bm lb)))
                        (u8vector-set! bt-u8 off (bitwise-and pb 255)) (u8vector-set! bt-u8 (fx+ off 1) (bitwise-and (arithmetic-shift pb -8) 255))
                        (u8vector-set! bt-u8 (fx+ off 2) (bitwise-and (arithmetic-shift pb -16) 255)) (u8vector-set! bt-u8 (fx+ off 3) (bitwise-and (arithmetic-shift pb -24) 255))
                        (u8vector-set! bm-u8 off (if (fx> mv 0) 1 0)))
                      (blp (fx+ lb 1)))))
                (lp (cdr ss) (fx+ bi 1))))
            (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-gdn-slots mctx) 0 (u32s->u8v-le (reverse gsl-list)) (* B-sz 4))
            (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-blk-tbl mctx) 0 bt-u8 (* B-sz mblks 4))
            (blind-gpu-dev-write-buf! dev (cuda-multisess-ctx-b-bmask mctx) 0 bm-u8 (* B-sz mblks 4))
            (cuda-multisess-ctx-last-seqs-set! mctx seqs) (cuda-multisess-ctx-last-meta-gen-set! mctx cur-gen)))
        (let* ((tc (cuda-multisess-ctx-tape-cache mctx))
               (cfg0 (ffn.cuda-multisess-model-cfg (cuda-whole-model-engine-idx (cuda-whole-model-spec-ctx-base sctx))))
               (mdn-b (* (vector-ref cfg0 1) (fxquotient (vector-ref cfg0 10) 256) 176))
               (grp? (if (eq? grp-opt 'auto)
                       (let ((gm (stl-cuda.cuda-select-moe-down-grouping (* B-sz (vector-ref cfg0 9)) mdn-b (cuda-multisess-ctx-stile-physics mctx) grouped-0ulp-ready?: #t)))
                         (or (eq? gm 'grouped-q5k-0ulp) (eq? gm 'grouped-q5k-spillover)))
                       (and grp-opt #t)))
               (tkey (list grp? oopp-eps oopp-z))
               (ent (let ((c (vector-ref tc B-sz)))
                      (if (and c (equal? (car c) tkey)) (cdr c)
                        (let ((e (%build-multisess-tape mctx B-sz grp? oopp-eps oopp-z)))
                          (vector-set! tc B-sz (cons tkey e)) (vector-set! (cuda-multisess-ctx-graph-captured-vec mctx) B-sz #f) e))))
               (tape (car ent)) (rc (cdr ent)))
          (when use-graph?
            (let* ((gcv (cuda-multisess-ctx-graph-captured-vec mctx)) (sov (cuda-multisess-ctx-slot-owner-vec mctx))
                   (gsl (cuda-multisess-dynamic-graph-slot B-sz)) (own (vector-ref sov gsl)))
              (if (and (vector-ref gcv B-sz) (equal? own (cons B-sz tkey)))
                (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-replay+ gsl)
                (begin
                  (when own (let ((dt (make-u8vector 256 0))) (tape-record-set-graph-mode! dt 0 +gpu-flag-graph-destroy+ gsl) (%submit-and-wait! dev dt 1 "graph destroy")))
                  (tape-record-set-graph-mode! tape 0 +gpu-flag-graph-capture+ gsl) (vector-set! gcv B-sz #t) (vector-set! sov gsl (cons B-sz tkey))))))
          (%submit-and-wait! dev tape rc "cuda-multisess-step-wave!: submit/wait failed")
          (cuda-multisess-ctx-total-waves-set! mctx (fx+ (cuda-multisess-ctx-total-waves mctx) 1))
          (cuda-multisess-ctx-total-tokens-decoded-set! mctx (fx+ (cuda-multisess-ctx-total-tokens-decoded mctx) B-sz))
          (let ((btok (make-u8vector (* B-sz 4) 0)) (bval (make-u8vector (* B-sz 4) 0)))
            (blind-gpu-dev-read-buf! dev (vector-ref B 20) 0 btok (* B-sz 4)) (blind-gpu-dev-read-buf! dev (vector-ref B 21) 0 bval (* B-sz 4))
            (let ((pt (make-vector B-sz 0)) (pv (make-vector B-sz 0.0)))
              (let lp ((i 0)) (when (fx< i B-sz) (vector-set! pt i (u8-ref-u32-le btok (* i 4))) (vector-set! pv i (u8-ref-f32-le bval (* i 4))) (lp (fx+ i 1))))
              (values pt pv))))))))

(def (cuda-multisess-decode-loop! (mctx : cuda-multisess-ctx) (seqs : :list) (first-toks : :list) (steps : :fixnum)
                                  use-graph?: (use-graph? : :boolean := #t) use-grouped-q5k?: (grp-opt : :t := 'auto)
                                  certificate: (cert-in : :t := cert.ZeroUlpExactCert.) spine-rows: (spine-r : :fixnum := 1))
  (let* ((B-sz (length seqs)) (outs (make-vector B-sz '())) (t0 (host-clock-now-s)))
    (let lp ((s 0) (cur first-toks))
      (when (fx< s steps)
        (let-values (((pt _pv) (cuda-multisess-step-wave! mctx seqs cur use-graph?: use-graph? use-grouped-q5k?: grp-opt certificate: cert-in spine-rows: spine-r)))
          (lp (fx+ s 1) (let flp ((i 0) (acc '()))
                          (if (fx>= i B-sz) (reverse acc)
                            (let ((tk (vector-ref pt i))) (vector-set! outs i (cons tk (vector-ref outs i))) (flp (fx+ i 1) (cons tk acc)))))))))
    (let* ((wall (max 1e-6 (- (host-clock-now-s) t0))) (tot (* B-sz steps)) (agg (/ (exact->inexact tot) wall)) (kvp (cuda-multisess-ctx-kv-pool mctx)))
      (values (let gl ((i 0) (acc '())) (if (fx>= i B-sz) (reverse acc) (gl (fx+ i 1) (cons (reverse (vector-ref outs i)) acc))))
              (make-cuda-multisess-batch-stats B-sz steps tot wall agg (/ agg (exact->inexact (max 1 B-sz)))
                (pg.cuda-paged-pool-live-pages kvp) (pg.cuda-paged-kv-pool-zero-copy-prefix-shares kvp)
                (pg.cuda-paged-kv-pool-kv-blit-bytes-saved kvp) (pg.cuda-paged-kv-pool-cow-boundary-splits kvp)
                (pg.cuda-paged-kv-pool-dred-epoch-rejects kvp))))))

(def (cuda-multisess-holo-stats (mctx : cuda-multisess-ctx))
  (ffn.cuda-multisess-read-holo-stats (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))) (cuda-multisess-ctx-holo-bufs mctx)))

(def (cuda-multisess-entropy-stats (mctx : cuda-multisess-ctx) (B-sz : :fixnum))
  (ffn.cuda-multisess-read-entropy-stats (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))) (cuda-multisess-ctx-holo-bufs mctx) B-sz))

(def (cuda-multisess-detach! (mctx : cuda-multisess-ctx)) => :void
  (let* ((dev (cuda-whole-model-engine-dev (cuda-whole-model-spec-ctx-base (cuda-multisess-ctx-spec-ctx mctx))))
         (sov (cuda-multisess-ctx-slot-owner-vec mctx))
         (free-b (lambda (b) (when (and (fixnum? b) (fx>= b 0)) (blind-gpu-dev-alloc-buf! dev 0 b))))
         (free-v (lambda (v) (when (vector? v) (let lp ((i 0)) (when (fx< i (vector-length v)) (free-b (vector-ref v i)) (lp (fx+ i 1))))))))
    (let lp ((sl 4))
      (when (fx< sl 15)
        (when (vector-ref sov sl)
          (let ((t (make-u8vector 256 0))) (tape-record-set-graph-mode! t 0 +gpu-flag-graph-destroy+ sl)
            (let ((tk (blind-gpu-dev-submit-tape! dev t 1))) (when (fx>= tk 0) (blind-gpu-dev-wait-ticket! dev tk) (blind-gpu-dev-release-tickets! dev))))
          (vector-set! sov sl #f))
        (lp (fx+ sl 1))))
    (for-each free-v (list (cuda-multisess-ctx-gdn-conv-pools mctx) (cuda-multisess-ctx-gdn-state-pools mctx)
                           (cuda-multisess-ctx-gdn-scale-pools mctx) (cuda-multisess-ctx-grp-bufs mctx)))
    (let ((hb (cuda-multisess-ctx-holo-bufs mctx))) (when (vector? hb) (for-each (lambda (i) (free-b (vector-ref hb i))) '(0 1 2 3 5 6 7))))
    (for-each free-b (list (cuda-multisess-ctx-b-seq-pos mctx) (cuda-multisess-ctx-b-gdn-slots mctx) (cuda-multisess-ctx-b-blk-tbl mctx) (cuda-multisess-ctx-b-bmask mctx)))
    (pg.cuda-paged-pool-close! (cuda-multisess-ctx-kv-pool mctx)) (void)))
