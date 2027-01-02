;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; DFlash GPU Engine State, Struct Definitions, Constants, Ticket Drains,
;;; Allocation (`dflash-engine-create`), & Coordinate Rollback
;;; (`runtime/epistemic-collapse/dflash-engine-state.ss`).

(import :std/sync/concurrent
        (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface metal-splitk-wks-admissible?)
        :tao3k/kontinuum/std/algorithms/entropy-tree-governor
        (only-in :tao3k/kontinuum/profiles/inference/epistemic-collapse-think-oopp current-epistemic-collapse-think-oopp-spec)
        :tao3k/kontinuum/runtime/wavefront/device-program
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/contiguous-q6k-shortlist-and-dual-slot-policy
                   q6sl.)
        "eagle-keg3-codec.ss"
        (only-in "dflash-config-and-taps.ss" DFlashDrafterPolicy. dflash-coord-rollback-plan)
        "speculative-roi-gate.ss"
        "dflash-governance-policy.ss"
        (only-in "dflash-tree-builder.ss" +dflash-cal-b2-q16-init+ dflash-tree-scratch create-dflash-tree-scratch)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s))

(export
  +dflash-max-ram-mb+ +dflash-default-block-size+
  +dflash-tap-max-rows+ +dflash-real-tap-max-rows+
  +dflash-stash-base+ +dflash-stash-cap+ +dflash-tap-buf-rows+
  +dflash-ground-chunk-rows+ +dflash-max-frspec-k+ +dflash-q4gpu-tile-bytes+
  +dflash-splitk-scratch-bytes+
  %cdiv %h-dev %h-w %pso1 %now-ms %pack2d! %pack1d!
  (struct-out dflash-layer-bufs)
  (struct-out dflash-block-engine)
  %dflash-drain-prefetch!
  %dflash-drain-pending-ground!
  %frspec-pso-for-dtype
  %cbn-pso-for-dtype
  dflash-engine-create
  dflash-engine-wks-lin-flags
  dflash-engine-fr-q6kgpu-bid
  dflash-engine-fr-q6kgpu-len
  dflash-engine-fr-q6kgpu-pack-pso
  dflash-engine-set-fr-q6kgpu-arena!
  dflash-engine-apply-contig-tau16-prior!
  dflash-engine-sync-regime!
  dflash-engine-rollback-ctx!
  dflash-engine-clear-telemetry!)

(def +dflash-wks-lin-flags+ (make-concurrent-table 16 eq? eq?-hash))
(def +dflash-fr-q6kgpu-arenas+ (make-concurrent-table 16 eq? eq?-hash))

(def (dflash-engine-fr-q6kgpu-bid eng) => :fixnum
  (let ((v (and eng (concurrent-table-ref +dflash-fr-q6kgpu-arenas+ eng #f))))
    (if (and (vector? v) (fx>= (vector-length v) 3)) (:- (vector-ref v 0) :fixnum) -1)))

(def (dflash-engine-fr-q6kgpu-len eng) => :fixnum
  (let ((v (and eng (concurrent-table-ref +dflash-fr-q6kgpu-arenas+ eng #f))))
    (if (and (vector? v) (fx>= (vector-length v) 3)) (:- (vector-ref v 1) :fixnum) 0)))

(def (dflash-engine-fr-q6kgpu-pack-pso eng) => :fixnum
  (let ((v (and eng (concurrent-table-ref +dflash-fr-q6kgpu-arenas+ eng #f))))
    (if (and (vector? v) (fx>= (vector-length v) 3)) (:- (vector-ref v 2) :fixnum) -1)))

(def (dflash-engine-set-fr-q6kgpu-arena! eng (bid : :fixnum) (len : :fixnum) (pack-pso : :fixnum)) => :void
  (when eng
    (if (and (fx>= bid 0) (fx> len 0))
      (concurrent-table-set! +dflash-fr-q6kgpu-arenas+ eng (vector bid len pack-pso))
      (concurrent-table-delete! +dflash-fr-q6kgpu-arenas+ eng)))
  (void))

(def +dflash-max-ram-mb+ 384) (def +dflash-default-block-size+ 8)
(def +dflash-tap-max-rows+ 128) (def +dflash-real-tap-max-rows+ 448)
(def +dflash-stash-base+ 448) (def +dflash-stash-cap+ 64) (def +dflash-tap-buf-rows+ 512)
(def +dflash-ground-chunk-rows+ 64) (def +dflash-max-frspec-k+ 131072) (def +dflash-q4gpu-tile-bytes+ 1152)
(def +dflash-splitk-scratch-bytes+ 2097152)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%pso1 prog fn) (gpu-prog-resolve-pso! prog 1 fn -1 0 0 0 0))
(def (%now-ms) (* 1000.0 (host-clock-now-s)))
(def (%pack2d! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))
(def (%pack1d! tape ci pso gx bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx 1 1 bx 1 1 bufs imms))

(defstruct dflash-layer-bufs
  ((wn-attn : :fixnum) (w-qkv : :fixnum) (w-kv : :fixnum) (wn-q : :fixnum) (wn-k : :fixnum)
   (w-o : :fixnum) (wn-ffn : :fixnum) (w-gate : :fixnum) (w-up : :fixnum) (w-down : :fixnum)
   (ctx-k : :fixnum) (ctx-v : :fixnum) (win-len : :fixnum))
  transparent: #t final: #t)

(defstruct dflash-block-engine
  (prog (taps : eagle-hidden-taps) (governor : entropy-tree-governor)
   (has-weights? : :boolean) (packed-q4gpu? : :boolean) (real-mtap? : :boolean)
   (fc-packed-q4gpu? : :boolean) (fc-bf16? : :boolean) (use-full-vocab? : :boolean)
   (H : :fixnum) (I-d : :fixnum) (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
   (n-layers : :fixnum) (block-size : :fixnum) (max-ctx : :fixnum) (ctx-len : :fixnum)
   (K-fr : :fixnum) (max-ram-mb : :fixnum) (max-obs-frac : :flonum) (eps : :flonum) (rope-theta : :flonum)
   (ram-mb : :fixnum) (tap-valid? : :boolean) (fc-in-mult : :fixnum)
   (mask-stride : :fixnum) (mask-token-id : :fixnum) (act-kind : :fixnum) (target-layer-ids : :t) (frspec-ids-u32 : :u32vector)
   (w-fc-bid : :fixnum) (wn-hid-bid : :fixnum) (w-ctx-kv-bid : :fixnum)
   (wn-ctx-k-bid : :fixnum) (mask-emb-bid : :fixnum) (wn-out-bid : :fixnum) (layers : :vector)
   (tap-lo-bid : :fixnum) (tap-mid-bid : :fixnum) (tap-hi-bid : :fixnum)
   (tap-mh-f16-bid : :fixnum) (tap-max-rows : :fixnum) (pending-stash : :fixnum) (acc-idx-bid : :fixnum)
   (ctx-3h-bid : :fixnum) (ctx-h-bid : :fixnum) (ctx-kv-tmp-bid : :fixnum)
   (ctx-k-bid : :fixnum) (ctx-v-bid : :fixnum)
   (tok1-bid : :fixnum) (emb-tmp-bid : :fixnum) (blk-h-bid : :fixnum) (blk-norm-bid : :fixnum)
   (blk-qkv-bid : :fixnum) (blk-attn-bid : :fixnum) (blk-proj-bid : :fixnum) (blk-ffn-bid : :fixnum)
   (split-o-bid : :fixnum) (split-ml-bid : :fixnum)
   (frspec-ids-bid : :fixnum) (fr-q4gpu-bid : :fixnum) (logits-bid : :fixnum)
   (splitk-f32-bid : :fixnum) (splitk-u32-bid : :fixnum)
   (sk-partial-bid : :fixnum) (sk-partial-bytes : :fixnum)
   (cbn-val-bid : :fixnum) (cbn-idx-bid : :fixnum) (cbn-n-blks : :fixnum)
   (out-toks-bid : :fixnum) (out-meta-bid : :fixnum)
   (p-tap : :fixnum) (p-concat : :fixnum) (p-ctx-concat : :fixnum) (p-embed : :fixnum)
   (p-seed : :fixnum) (p-norm : :fixnum) (p-qknorm : :fixnum) (p-lin : :fixnum) (p-glu : :fixnum)
   (p-pack-q4gpu : :fixnum) (p-q4-lin-m8 : :fixnum) (p-q4-lin-m16 : :fixnum)
   (p-q4-glu-m8 : :fixnum) (p-q4-glu-m16 : :fixnum) (p-ctx-kv : :fixnum) (p-bidir : :fixnum)
   (p-frspec : :fixnum) (p-frspec-blk : :fixnum) (p-frspec-pack : :fixnum) (p-topk : :fixnum)
   (p-topk-sk : :fixnum) (p-topk-mg : :fixnum)
   (p-bf16-q4 : :fixnum) (p-f32-q4 : :fixnum) (p-tap-sc : :fixnum) (p-gather : :fixnum) (p-ckv-f16 : :fixnum)
   (p-bidir-sw : :fixnum) (p-bidir-sw-amx : :fixnum)
   (p-bidir-sw-amx-sk : :fixnum) (p-bidir-sw-sk-red : :fixnum)
   (p-cbn-m8 : :fixnum) (p-cbn-m16 : :fixnum) (p-cbn-red : :fixnum)
   (p-q4-sk-m8 : :fixnum) (p-q4-sk-m16 : :fixnum) (p-sk-red : :fixnum) (p-qknorm-dual : :fixnum)
   (p-bf16-m8 : :fixnum)
   (tape-u8 : :u8vector) (host-tok1 : :u32vector) (host-acc-idx : :u32vector)
   (host-toks : :u32vector) (host-meta : :f32vector) (host-probs : :f32vector)
   (total-blocks : :fixnum) (total-proposed : :fixnum) (total-tree-forks : :fixnum)
   (entropy-blocked : :fixnum) (cooldown-rem : :fixnum) (veto-cooldown-rem : :fixnum) (backoff-h-mbits : :fixnum) (consec-blocks : :fixnum) (pre-draft-skips : :fixnum)
   (last-prop-n : :fixnum) (emp-p-ewma : :flonum) (diff-cal-q16 : :fixnum)
   (diff-cal-b2-q16 : :fixnum) (last-p1-prob : :flonum)
   (tau-b2-by-cert : :f64vector) (tau-b4-by-cert : :f64vector) (tau-b8-by-cert : :f64vector) (tau-b16-by-cert : :f64vector)
   (tau-inram-regime? : :boolean) (tau-coal-regime? : :boolean)
   (frspec-core-set : :t) (frspec-tail-repacks : :fixnum)
   (last-draft-ms : :flonum) (last-flush-ms : :flonum) (last-obs-ms : :flonum) (last-el : :flonum)
   (base-pos : :fixnum) (ctx-epoch : :fixnum) (ctx-rebases : :fixnum) (loop-vetoes : :fixnum)
   (tap-ema64 : :f32vector) (tap-cur64 : :f32vector) (tap-prev-sign64 : :u8vector) (tap-ema-init? : :boolean)
   (tap-write-epoch : :fixnum) (tap-sampled-epoch : :fixnum)
   (last-tap-rows : :fixnum) (tap-rows-min : :fixnum) (tap-rows-max : :fixnum)
   (pending-prefill-rows : :fixnum) (pending-prefill-end-pos : :fixnum)
   (pending-ground-tk : :fixnum)
   (prefetch-valid? : :boolean) (prefetch-anchor : :fixnum) (prefetch-epoch : :fixnum) (prefetch-tk : :fixnum) (prefetch-bd : :fixnum)
   (prefetch-hits : :fixnum) (prefetch-discards : :fixnum)
   (clean-diff-ms-ewma : :flonum)
   (roi-gate : speculative-roi-gate)
   (roi-backoff-h-mbits : :fixnum)
   (last-wave-eblk? : :boolean)
   (lane2-obs : :fixnum)
   (diff-tape-cache : :t)
   (frspec-plan-handle : :t)
   (frspec-plan-sig : :t)
   (tree-scratch : dflash-tree-scratch)
   (max-block-size : :fixnum)
   (horizon-obs-waves : :fixnum)
   (horizon-sat-streak : :fixnum)
   (prefill-chunk-grounded? : :boolean)
   (p-bf16-v4-m1 : :fixnum)
   (p-bf16-v4-m2 : :fixnum)
   (p-bf16-v4-m4 : :fixnum)
   (p-bf16-v4-m8 : :fixnum)
   (eblk-backoff-cur : :fixnum)
   (clean-ground-ms-ewma : :flonum)
   (last-prop-br : :fixnum)
   (frspec-tail-set : :t)
   (oov-pending-rev : :list)
   (oov-waves-since-repack : :fixnum)
   (ground-tape-cache : :t)
   (K-fr-draft : :fixnum)
   (tau16-obs-mask : :fixnum)
   (p-q4-top2-m8 : :fixnum)
   (p-q4-top2-m16 : :fixnum)
   (p-q4-top2-mg : :fixnum)
   (wks-sk-m8? : :boolean)
   (wks-sk-m16? : :boolean)
   (p-bidir-sw-amx-hd128 : :fixnum)
   (pass2-fires : :fixnum)
   (pass2-grafted-nodes : :fixnum)
   (last-shannon-h-mbits : :fixnum)
   (recent-oov-waves : :fixnum)
   (active-k-fr-draft : :fixnum))
  transparent: #t final: #t)

(def (dflash-engine-wks-lin-flags (e : dflash-block-engine))
  (concurrent-table-ref +dflash-wks-lin-flags+ e '(#f . #f)))

(def (%dflash-drain-prefetch! (e : dflash-block-engine)) => :void
  (when (fx>= e.prefetch-tk 0)
    (let ((tk e.prefetch-tk))
      (set! e.prefetch-tk -1)
      (set! e.prefetch-valid? #f)
      (set! e.prefetch-anchor -1)
      (set! e.prefetch-bd 0)
      (set! e.prefetch-discards (fx+ e.prefetch-discards 1))
      (gpu-prog-wait-ticket! e.prog tk)
      (gpu-prog-release-tickets! e.prog)))
  (set! e.prefetch-valid? #f)
  (set! e.prefetch-bd 0)
  (void))

(def (%dflash-drain-pending-ground! (e : dflash-block-engine)) => :void
  (%dflash-drain-prefetch! e)
  (when (fx>= e.pending-ground-tk 0)
    (let ((tk e.pending-ground-tk))
      (set! e.pending-ground-tk -1)
      (gpu-prog-wait-ticket! e.prog tk)
      (gpu-prog-release-tickets! e.prog)))
  (void))

(def (%frspec-pso-for-dtype prog (dt : :fixnum) (blk? : :boolean)) => :fixnum
  (if blk?
    (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_blk_q4_0_b"))
          ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_blk_q6_k_b"))
          ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_blk_q8_0_b"))
          (else -1))
    (cond ((fx= dt 2)  (%pso1 prog "mg_dflash_frspec_q4_0_b"))
          ((fx= dt 14) (%pso1 prog "mg_dflash_frspec_q6_k_b"))
          ((fx= dt 8)  (%pso1 prog "mg_dflash_frspec_q8_0_b"))
          (else -1))))

(def (%cbn-pso-for-dtype prog (dt : :fixnum) (m16? : :boolean)) => :fixnum
  (cond ((fx= dt 14) (%pso1 prog (if m16? "mg_lmhead_cbn_m16_q6_k" "mg_lmhead_cbn_m8_q6_k")))
        ((fx= dt 2)  (%pso1 prog (if m16? "mg_lmhead_cbn_m16_q4_0" "mg_lmhead_cbn_m8_q4_0")))
        (else -1)))

(def (dflash-engine-create prog governor: (gov #f) block-size: (block-size : :fixnum := +dflash-default-block-size+)
                           max-ctx: (max-ctx : :fixnum := 2048) max-frspec-k: (max-frspec-k : :fixnum := 8192) frspec-ids-opt: (fr-ids-opt #f))
  (let* ((taps (discover-eagle-hidden-taps prog)) (spec (current-epistemic-collapse-think-oopp-spec))
         (mram (:- (.@ spec dflash-max-ram-mib) :fixnum))
         (dkcap (:- (.@ spec dflash-draft-frspec-k) :fixnum))
         (mobs (fl/ (exact->inexact (:- (.@ spec dflash-max-obs-frac-pct) :fixnum)) 100.0))
         (fv?  (:- (.@ spec dflash-use-full-vocab-amx) :boolean))
         (bd   (cond ((fx>= block-size 16) 16) ((fx>= block-size 8) 8) (else 4))))
    (if (not (eagle-hidden-taps-supported? taps)) #f
      (using (tp taps :- eagle-hidden-taps)
        (let* ((H tp.hidden-dim) (V tp.vocab-size)
               (raw-k (if (and (u32vector? fr-ids-opt) (fx>= (u32vector-length fr-ids-opt) 256)) (u32vector-length fr-ids-opt) max-frspec-k))
               (kfr (fxmin V (fxmin +dflash-max-frspec-k+ (fxmax 256 (fx* (fxquotient raw-k 64) 64)))))
               (p-fr (%frspec-pso-for-dtype prog tp.lm-dtype #f)) (p-frb (%frspec-pso-for-dtype prog tp.lm-dtype #t))
               (p-frpk (cond ((fx= tp.lm-dtype 2) (%pso1 prog "mg_dflash_pack_frspec_q4gpu"))
                             ((fx= tp.lm-dtype 14) (%pso1 prog "mg_dflash_pack_frspec_q6k_q4gpu")) (else -1)))
               (kfr-draft (dflash-pcs-compact-draft-frspec-k (fx>= p-frpk 0) kfr V dkcap))
               (mctx (fxmax 64 (fxmin 4096 max-ctx))) (egov (or gov (create-entropy-tree-governor)))
               (p-tap (%pso1 prog "mg_eagle_tap_copy_b")) (p-cat (%pso1 prog "mg_eagle_concat_norm_b1"))
               (p-ccat (%pso1 prog "mg_dflash_ctx_concat_b")) (p-emb (%pso1 prog "mg_embed_gather_b"))
               (p-seed (%pso1 prog "mg_dflash_block_seed_b")) (p-norm (%pso1 prog "mg_dflash_rmsnorm_b"))
               (p-qkn (%pso1 prog "mg_dflash_qk_rmsnorm_b")) (p-lin (%pso1 prog "mg_dflash_q4_lin_b"))
               (p-glu (%pso1 prog "mg_dflash_q4_glu_b")) (p-pk4 (%pso1 prog "mg_pack_q4_gpu_tile"))
               (df-wks? (let ((ev (getenv "KONTINUUM_DFLASH_WKS" #f)))
                          (not (and (string? ev) (string=? ev "0")))))
               (p-wks-l8  (if df-wks? (%pso1 prog "mg_qmm_q4gpu_wks_m8_f16") -1))
               (p-wks-l16 (if df-wks? (%pso1 prog "mg_qmm_q4gpu_wks_m16_f16") -1))
               (p-wks-g16 (if df-wks? (%pso1 prog "mg_glu_q4gpu_wks_m16_f16") -1))
               (p-wks-s16 (if df-wks? (%pso1 prog "mg_qmm_q4gpu_wks_sk_m16_f16") -1))
               (p-ql8  (if (fx>= p-wks-l8 0) p-wks-l8 (%pso1 prog "mg_qmm_q4gpu_m8")))
               (p-ql16 (cond ((fx>= p-wks-l16 0) p-wks-l16)
                             (else (let ((p (%pso1 prog "mg_qmm_q4gpu_m16_f16")))
                                     (if (fx>= p 0) p (%pso1 prog "mg_qmm_q4gpu_m16"))))))
               (p-qg8  (let ((p1 (%pso1 prog "mg_glu_q4gpu_wks_m8_f16")))
                         (if (fx>= p1 0) p1
                           (let ((p2 (%pso1 prog "mg_glu_q4gpu_wks_m8")))
                             (if (fx>= p2 0) p2 (%pso1 prog "mg_glu_q4gpu_m8"))))))
               (p-qg16 (cond ((fx>= p-wks-g16 0) p-wks-g16)
                             (else (let ((p (%pso1 prog "mg_glu_q4gpu_m16_f16")))
                                     (if (fx>= p 0) p (%pso1 prog "mg_glu_q4gpu_m16"))))))
               (p-ckv (%pso1 prog "mg_dflash_ctx_kv_write_b")) (p-att (%pso1 prog "mg_dflash_bidir_attn_b"))
               (p-top (%pso1 prog "mg_dflash_block_topk_entropy_b"))
               (p-tsk (%pso1 prog "mg_dflash_topk_splitk_b")) (p-tmg (%pso1 prog "mg_dflash_topk_merge_b"))
               (p-b2q (%pso1 prog "mg_dflash_bf16_to_q4_0"))
               (p-f2q (%pso1 prog "mg_dflash_f32_to_q4_0")) (p-tsc (%pso1 prog "mg_dflash_tap_scatter_f16_b"))
               (p-gth (%pso1 prog "mg_dflash_gather_f16_to_f32_b")) (p-ck16 (%pso1 prog "mg_dflash_ctx_kv_write_f16_b"))
               (p-asw (%pso1 prog "mg_dflash_bidir_attn_sw_f16_b"))
               (p-aswa (%pso1 prog "mg_dflash_bidir_attn_sw_amx_f16_b"))
               (p-aswa128 (%pso1 prog "mg_dflash_bidir_attn_sw_amx_hd128_f16_b"))
               (p-aswsk (%pso1 prog "mg_dflash_bidir_attn_sw_amx_sk_f16_b"))
               (p-aswred (%pso1 prog "mg_dflash_bidir_attn_sw_sk_reduce_f16_b"))
               (p-cb8 (%cbn-pso-for-dtype prog tp.lm-dtype #f))
               (p-cb16 (%cbn-pso-for-dtype prog tp.lm-dtype #t)) (p-cbr (%pso1 prog "mg_dflash_cbn_reduce_top2_b")) (nblks (%cdiv V 32))
               (p-wks8 (let ((p (%pso1 prog "mg_qmm_q4gpu_wks_sk_m8_f16")))
                         (if (fx>= p 0) p (%pso1 prog "mg_qmm_q4gpu_wks_sk_m8"))))
               (p-sk8 (if (and (metal-splitk-wks-admissible? 8) (fx>= p-wks8 0)) p-wks8 (%pso1 prog "mg_qmm_q4gpu_sk_m8")))
               (p-sk16 (cond ((fx>= p-wks-s16 0) p-wks-s16)
                             (else (let ((p (%pso1 prog "mg_qmm_q4gpu_sk_m16_f16")))
                                     (if (fx>= p 0) p (%pso1 prog "mg_qmm_q4gpu_sk_m16"))))))
               (wks8? (and (metal-splitk-wks-admissible? 8) (fx>= p-wks8 0)))
               (wks16? (fx>= p-wks-s16 0))
               (p-top2-m8 (%pso1 prog "mg_dflash_lmhead_q4gpu_top2_m8"))
               (p-top2-m16 (%pso1 prog "mg_dflash_lmhead_q4gpu_top2_m16"))
               (p-top2-mg (%pso1 prog "mg_dflash_lmhead_top2_merge_b"))
               (p-skr (%pso1 prog "mg_splitk_reduce_f32")) (p-qknd (%pso1 prog "mg_dflash_qk_rmsnorm_dual_b"))
               (p-bf16m8 (%pso1 prog "mg_qmm_spec_bf16_m8"))
               (p-bf16v4-1 (%pso1 prog "mg_qmm_bf16_v4_m1"))
               (p-bf16v4-2 (%pso1 prog "mg_qmm_bf16_v4_m2"))
               (p-bf16v4-4 (%pso1 prog "mg_qmm_bf16_v4_m4"))
               (p-bf16v4-8 (%pso1 prog "mg_qmm_bf16_v4_m8")))
          (if (or (fx< p-fr 0) (fx< p-seed 0) (fx< p-norm 0) (fx< p-lin 0) (fx< p-glu 0) (fx< p-ckv 0) (fx< p-att 0) (fx< p-top 0)) #f
            (let* ((tap-b (fx* (fx* +dflash-tap-max-rows+ H) 4)) (fr-u32 (make-u32vector kfr 0))
                   (fr-bid (gpu-prog-alloc-raw-buf! prog (fx* kfr 4) 0))
                   (sk-bid (if (and (fx>= p-sk8 0) (fx>= p-sk16 0) (fx>= p-skr 0))
                             (gpu-prog-alloc-raw-buf! prog +dflash-splitk-scratch-bytes+ 0)
                             -1))
                   (sk-bytes (if (fx>= sk-bid 0) +dflash-splitk-scratch-bytes+ 0))
                   (use-cbn? (and fv? (fx>= p-cbr 0) (or (fx>= p-cb8 0) (fx>= p-cb16 0)))))
              (if (and (u32vector? fr-ids-opt) (fx>= (u32vector-length fr-ids-opt) kfr))
                (do ((i 0 (fx+ i 1))) ((fx>= i kfr)) (u32vector-set! fr-u32 i (u32vector-ref fr-ids-opt i)))
                (do ((i 0 (fx+ i 1))) ((fx>= i kfr)) (u32vector-set! fr-u32 i i)))
              (gpu-prog-write-u32! prog fr-bid 0 fr-u32 kfr)
              (let ((eng
                      (make-dflash-block-engine
                        prog taps egov #f #f #f #f #f use-cbn? H 0 0 0 0 0 bd mctx 0 kfr mram mobs 1e-6 1000000.0 0 #f 3 0 -1 1 #f fr-u32
                -1 -1 -1 -1 -1 -1 '#() (gpu-prog-alloc-raw-buf! prog tap-b 0) (gpu-prog-alloc-raw-buf! prog tap-b 0) (gpu-prog-alloc-raw-buf! prog tap-b 0)
                -1 +dflash-tap-max-rows+ 0 (gpu-prog-alloc-raw-buf! prog 256 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* +dflash-tap-max-rows+ (fx* 3 H)) 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* +dflash-tap-max-rows+ H) 4) 0) -1 -1 -1
                (gpu-prog-alloc-raw-buf! prog 64 0) (gpu-prog-alloc-raw-buf! prog (fx* H 4) 0)
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0) (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0)
                -1 -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd H) 4) 0) -1 -1 -1 fr-bid -1
                (if use-cbn? -1 (gpu-prog-alloc-raw-buf! prog (dflash-logits-buf-bytes bd kfr-draft) 0))
                (let ((sk-slots (if (and (fx>= p-top2-m8 0) (fx>= p-top2-m16 0) (fx>= p-top2-mg 0))
                                  (fxmax 32 (%cdiv kfr-draft 64))
                                  32)))
                  (if use-cbn? -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd sk-slots) 24) 0)))
                (let ((sk-slots (if (and (fx>= p-top2-m8 0) (fx>= p-top2-m16 0) (fx>= p-top2-mg 0))
                                  (fxmax 32 (%cdiv kfr-draft 64))
                                  32)))
                  (if use-cbn? -1 (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd sk-slots) 8) 0)))
                sk-bid sk-bytes
                (if use-cbn? (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd nblks) 4) 0) -1)
                (if use-cbn? (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd nblks) 4) 0) -1) nblks
                (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 2) 4) 0) (gpu-prog-alloc-raw-buf! prog (fx* (fx* bd 4) 4) 0)
                p-tap p-cat p-ccat p-emb p-seed p-norm p-qkn p-lin p-glu p-pk4 p-ql8 p-ql16 p-qg8 p-qg16
                p-ckv p-att p-fr p-frb p-frpk p-top p-tsk p-tmg p-b2q p-f2q p-tsc p-gth p-ck16 p-asw p-aswa p-aswsk p-aswred p-cb8 p-cb16 p-cbr
                p-sk8 p-sk16 p-skr p-qknd p-bf16m8
                (make-u8vector (fx* 256 +dev-disp-bytes+) 0) (make-u32vector 16 0) (make-u32vector 64 0)
                (make-u32vector (fx* bd 2) 0) (make-f32vector (fx* bd 4) 0.0) (make-f32vector bd 0.0)
                0 0 0 0 0 0 0 0 0 0 0.72 78643 +dflash-cal-b2-q16-init+ 0.5
                (let* ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog))
                       (sl-of (lambda (ln) (dflash-shortlist-tau-prior-active? ln (fx>= fr-bid 0) kfr V))))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 2 (sl-of 0))
                             (dflash-init-tau-for-regime ir? cr? 1 2 (sl-of 1))
                             (dflash-init-tau-for-regime ir? cr? 2 2 (sl-of 2))))
                (let* ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog))
                       (sl-of (lambda (ln) (dflash-shortlist-tau-prior-active? ln (fx>= fr-bid 0) kfr V))))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 4 (sl-of 0))
                             (dflash-init-tau-for-regime ir? cr? 1 4 (sl-of 1))
                             (dflash-init-tau-for-regime ir? cr? 2 4 (sl-of 2))))
                (let* ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog))
                       (sl-of (lambda (ln) (dflash-shortlist-tau-prior-active? ln (fx>= fr-bid 0) kfr V))))
                  (f64vector (dflash-init-tau-for-regime ir? cr? 0 8 (sl-of 0))
                             (dflash-init-tau-for-regime ir? cr? 1 8 (sl-of 1))
                             (dflash-init-tau-for-regime ir? cr? 2 8 (sl-of 2))))
                (let* ((ir? (%dflash-inram-strided? prog)) (cr? (%dflash-coal-ready? prog))
                       (t16-of (lambda (lane)
                                 (let* ((sl? (dflash-shortlist-tau-prior-active? lane (fx>= fr-bid 0) kfr V))
                                        (b8  (dflash-init-tau-for-regime ir? cr? lane 8 sl?))
                                        (b16 (dflash-init-tau-for-regime ir? cr? lane 16 sl?)))
                                   (if (and ir? cr?)
                                     (fl/ (exact->inexact
                                            (dflash-zpr-resident-coal-init-tau16-milli
                                              sl? lane
                                              (inexact->exact (round (fl* b8 1000.0)))
                                              (inexact->exact (round (fl* b16 1000.0)))))
                                          1000.0)
                                     b16)))))
                  (f64vector (t16-of 0) (t16-of 1) (t16-of 2)))
                (%dflash-inram-strided? prog) (%dflash-coal-ready? prog)
                (%build-frspec-core-set fr-u32 kfr-draft) 0
                0.0 0.0 0.0 1.0 0 1 0 0
                (make-f32vector 64 0.0) (make-f32vector 64 0.0) (make-u8vector 64 0) #f 0 0 0 0 0 0 -1 -1 #f -1 0 -1 0 0 0 0.0
                (make-speculative-roi-gate-from-policy
                  (if (%dflash-inram-strided? prog) InramDflashSpeculativeRoiPolicy. DflashSpeculativeRoiPolicy.))
                0
                #f
                0
                (make-hash-table)
                #f
                #f
                (create-dflash-tree-scratch 32 (fxmax 32 block-size))
                bd 0 0 #f
                p-bf16v4-1 p-bf16v4-2 p-bf16v4-4 p-bf16v4-8
                0 1.2 0 (make-hash-table-eqv) '() 8 (make-hash-table) kfr-draft 0
                p-top2-m8 p-top2-m16 p-top2-mg wks8? wks16? p-aswa128 0 0 -1 0 kfr-draft)))
                (concurrent-table-set! +dflash-wks-lin-flags+ eng
                  (cons (fx>= p-wks-l8 0) (fx>= p-wks-l16 0)))
                eng))))))))


;; Sync DFlash regime-dependent `tau` tables and ROI gate whenever residency
;; transitions (e.g. Base Floor -> Tri-Tier Surge or Prefill ZeroUlp -> Decode BoundedKl).
(def (dflash-engine-sync-regime! (eng : dflash-block-engine)
                                 (rebuild-roi? : :boolean := #f)) => :void
  (using (e eng :- dflash-block-engine)
    (let ((ir? (%dflash-inram-strided? e.prog))
          (cr? (%dflash-coal-ready? e.prog)))
      (when (or (not (eq? ir? e.tau-inram-regime?))
                (not (eq? cr? e.tau-coal-regime?)))
        (set! e.tau-inram-regime? ir?)
        (set! e.tau-coal-regime? cr?)
        (set! e.tau16-obs-mask 0)
        (set! e.lane2-obs 0)
        (let ((vsz (eagle-hidden-taps-vocab-size e.taps)))
          (do ((k 0 (fx+ k 1))) ((fx>= k 3))
            (let* ((sl? (dflash-shortlist-tau-prior-active? k (fx>= e.frspec-ids-bid 0) e.K-fr vsz))
                   (b8  (dflash-init-tau-for-regime ir? cr? k 8 sl?))
                   (b16 (dflash-init-tau-for-regime ir? cr? k 16 sl?))
                   (t160 (if (and ir? cr?)
                           (fl/ (exact->inexact
                                  (dflash-zpr-resident-coal-init-tau16-milli
                                    sl? k
                                    (inexact->exact (round (fl* b8 1000.0)))
                                    (inexact->exact (round (fl* b16 1000.0)))))
                                1000.0)
                           b16))
                   (has-ctg? (or (fx>= (dflash-engine-fr-q6kgpu-bid eng) 0)
                                 (and (fx= (eagle-hidden-taps-lm-dtype e.taps) 2)
                                      (fx>= e.fr-q4gpu-bid 0))))
                   (t16 (fl/ (exact->inexact
                               (q6sl.shannon-contiguous-lmhead-tau16-prior-milli
                                 ir? cr? (and sl? has-ctg?)
                                 (inexact->exact (round (fl* b8 1000.0)))
                                 (inexact->exact (round (fl* t160 1000.0)))))
                             1000.0)))
              (f64vector-set! e.tau-b2-by-cert  k (dflash-init-tau-for-regime ir? cr? k 2 sl?))
              (f64vector-set! e.tau-b4-by-cert  k (dflash-init-tau-for-regime ir? cr? k 4 sl?))
              (f64vector-set! e.tau-b8-by-cert  k b8)
              (f64vector-set! e.tau-b16-by-cert k t16)))))
      (when rebuild-roi?
        (set! e.roi-gate
          (make-speculative-roi-gate-from-policy
            (if ir? InramDflashSpeculativeRoiPolicy. DflashSpeculativeRoiPolicy.))))))
  (void))

;; Apply scale-invariant contiguous-shortlist `tau16` prior once `fr-q6kgpu-bid`
;; (or `Q4_0` `fr-q4gpu-bid`) is packed & published (`0` hardcoded ms, Over-RAM identity).
(def (dflash-engine-apply-contig-tau16-prior! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (let* ((ir?  (%dflash-inram-strided? e.prog))
           (cr?  (%dflash-coal-ready? e.prog))
           (vsz  (eagle-hidden-taps-vocab-size e.taps))
           (ctg? (or (fx>= (dflash-engine-fr-q6kgpu-bid eng) 0)
                     (and (fx= (eagle-hidden-taps-lm-dtype e.taps) 2)
                          (fx>= e.fr-q4gpu-bid 0)))))
      (when (and ir? cr? ctg?)
        (do ((k 0 (fx+ k 1))) ((fx>= k 3))
          (let* ((sl? (dflash-shortlist-tau-prior-active? k (fx>= e.frspec-ids-bid 0) e.K-fr vsz))
                 (b8  (f64vector-ref e.tau-b8-by-cert k))
                 (b16 (f64vector-ref e.tau-b16-by-cert k))
                 (t16 (fl/ (exact->inexact
                             (q6sl.shannon-contiguous-lmhead-tau16-prior-milli
                               ir? cr? sl?
                               (inexact->exact (round (fl* b8 1000.0)))
                               (inexact->exact (round (fl* b16 1000.0)))))
                           1000.0)))
            (f64vector-set! e.tau-b16-by-cert k t16))))))
  (void))

;; Coordinate-aligned rollback (`ADS-DF-2` + `SB-20`) preserving `base-pos + ctx-len + pending-stash <= target-pos`.
(def (dflash-engine-rollback-ctx! (eng : dflash-block-engine) (target-pos : :fixnum)) => :void
  (using (e eng :- dflash-block-engine)
    (%dflash-drain-pending-ground! e)
    (let* ((tp (fxmax 0 target-pos)) (tot (fx+ e.base-pos (fx+ e.ctx-len e.pending-stash))))
      (set! e.pending-prefill-rows 0) (set! e.pending-prefill-end-pos -1)
      (set! e.consec-blocks 0) (set! e.last-wave-eblk? #f)
      (when (fx> tot tp)
        (let ((drop (fx- tot tp)))
          (if (fx<= drop e.pending-stash) (set! e.pending-stash (fx- e.pending-stash drop))
            (begin
              (set! e.pending-stash 0)
              (let-values (((nb nc keep-tap?) (dflash-coord-rollback-plan e.base-pos e.ctx-len tp)))
                (when (or (not (fx= nb e.base-pos)) (not (fx= nc e.ctx-len))) (set! e.ctx-epoch (fx+ e.ctx-epoch 1)))
                (set! e.base-pos nb) (set! e.ctx-len nc)
                (unless keep-tap? (set! e.tap-valid? #f)))))))))
  (void))

(def (dflash-engine-clear-telemetry! (eng : dflash-block-engine)) => :void
  (using (e eng :- dflash-block-engine)
    (set! e.total-blocks 0)
    (set! e.total-proposed 0)
    (set! e.total-tree-forks 0)
    (set! e.entropy-blocked 0)
    (set! e.ctx-rebases 0)
    (set! e.loop-vetoes 0)
    (set! e.pre-draft-skips 0)
    (set! e.prefetch-hits 0)
    (set! e.prefetch-discards 0)
    (set! e.last-draft-ms 0.0)
    (set! e.last-flush-ms 0.0)
    (set! e.last-obs-ms 0.0)
    (set! e.last-el 1.0)
    (set! e.pass2-fires 0)
    (set! e.pass2-grafted-nodes 0))
  (void))

