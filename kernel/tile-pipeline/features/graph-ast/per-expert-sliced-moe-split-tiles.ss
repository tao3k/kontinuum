;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Split Gate+Up 4-Slice (`<= 11` buffers) & Superblock Down 8-Slice (`<= 12`
;;; buffers) Per-Expert Sliced Metal 3 Kernels (`IQ4_XS`, `Q4_K`, `Q5_K`,
;;; `Q6_K`, `Q8_0`, `Q4_0`) for split-tensor Sparse-MoE architectures
;;; (e.g. `qwen4exp` `Qwen4-35B-A3B`) under Law 29/31/32/36 zero-copy slicing.
;;;
;;; Every kernel adheres strictly to `KONT_GPU_DISP_MAX_BUFS = 12`, reuses the
;;; battle-tested 0-ULP `mg_dot4_*` inline helpers from `quant-dequant.ss`,
;;; and preserves exact ascending `k = 0..K-1` fold determinism in SRAM.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export emit-per-expert-sliced-moe-split-tiles-ast)

(def (%select-4-ptr idx p0 p1 p2 p3)
  `(?: (== ,idx (u 0)) ,p0
     (?: (== ,idx (u 1)) ,p1
       (?: (== ,idx (u 2)) ,p2 ,p3))))

(def (%select-8-ptr idx)
  `(?: (== ,idx (u 0)) w0
     (?: (== ,idx (u 1)) w1
       (?: (== ,idx (u 2)) w2
         (?: (== ,idx (u 3)) w3
           (?: (== ,idx (u 4)) w4
             (?: (== ,idx (u 5)) w5
               (?: (== ,idx (u 6)) w6 w7))))))))

;; ============================================================================
;; 1. Split Gate+Up 4-Slice B=1 Kernel (`10` buffers <= 12, `grid=(ceil(ff_e/4), n_act, 1)`, `32t`)
;;    Computes `moe_act[(k_base + k) * ff_e + r0..r0+3] = act(dot(g_k, x)) * dot(u_k, x)`.
;; ============================================================================
(def (%emit-moe-gu-split-4slice L kname dot4-sym blk-shift blk-bytes)
  (let ((ro (.call L .gptr-ro 'uchar)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg ro 'g0 0) (.call L .buf-arg ro 'g1 1)
            (.call L .buf-arg ro 'g2 2) (.call L .buf-arg ro 'g3 3)
            (.call L .buf-arg ro 'u0 4) (.call L .buf-arg ro 'u1 5)
            (.call L .buf-arg ro 'u2 6) (.call L .buf-arg ro 'u3 7)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'x 8)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'moe_act 9)
            (.call L .const-arg 'uint 'H 10)
            (.call L .const-arg 'uint 'ff_e 11)
            (.call L .const-arg 'uint 'act_kind 12)
            (.call L .const-arg 'uint 'k_base 13))
      `((decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (decl uint k  ,(.call L .gid-y))
        (if (>= r0 ff_e) ((return)))
        (decl ulong rb (* (call ulong (shr H (int ,blk-shift))) (ul ,blk-bytes)))
        (decl ,ro wg ,(%select-4-ptr 'k 'g0 'g1 'g2 'g3))
        (decl ,ro wu ,(%select-4-ptr 'k 'u0 'u1 'u2 'u3))
        (decl float4 gv (call ,dot4-sym wg rb r0 ff_e x H lane))
        (decl float4 uv (call ,dot4-sym wu rb r0 ff_e x H lane))
        (if (== lane (u 0))
          ((decl ulong ob (+ (* (call ulong (+ k_base k)) (call ulong ff_e)) (call ulong r0)))
           (if (< (+ r0 (u 0)) ff_e) ((set! (ref moe_act (+ ob (ul 0))) (* (call mg_act (field gv x) act_kind) (field uv x)))))
           (if (< (+ r0 (u 1)) ff_e) ((set! (ref moe_act (+ ob (ul 1))) (* (call mg_act (field gv y) act_kind) (field uv y)))))
           (if (< (+ r0 (u 2)) ff_e) ((set! (ref moe_act (+ ob (ul 2))) (* (call mg_act (field gv z) act_kind) (field uv z)))))
           (if (< (+ r0 (u 3)) ff_e) ((set! (ref moe_act (+ ob (ul 3))) (* (call mg_act (field gv w) act_kind) (field uv w)))))))))))

;; ============================================================================
;; 2. Split Gate+Up 4-Slice Batched Kernel (`11` buffers <= 12, `grid=(ceil(ff_e/4), B*K, 1)`, `32t`)
;;    Active when `bk_slots[bk] < 4`; `b = bk / K`.
;; ============================================================================
(def (%emit-moe-gu-split-4slice-batch-clean L kname dot4-sym blk-shift blk-bytes)
  (let ((ro   (.call L .gptr-ro 'uchar))
        (fro  (.call L .gptr-ro 'float)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg ro 'g0 0) (.call L .buf-arg ro 'g1 1)
            (.call L .buf-arg ro 'g2 2) (.call L .buf-arg ro 'g3 3)
            (.call L .buf-arg ro 'u0 4) (.call L .buf-arg ro 'u1 5)
            (.call L .buf-arg ro 'u2 6) (.call L .buf-arg ro 'u3 7)
            (.call L .buf-arg fro 'x 8)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'moe_act 9)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'bk_slots 10)
            (.call L .const-arg 'uint 'H 11)
            (.call L .const-arg 'uint 'ff_e 12)
            (.call L .const-arg 'uint 'K 13)
            (.call L .const-arg 'uint 'act_kind 14))
      `((decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (if (>= r0 ff_e) ((return)))
        (decl uint bk ,(.call L .gid-y))
        (decl uint sl (ref bk_slots bk))
        (if (>= sl (u 4)) ((return)))
        (decl uint b (/ bk K))
        (decl ,fro xb (+ x (* (call ulong b) (call ulong H))))
        (decl ulong rb (* (call ulong (shr H (int ,blk-shift))) (ul ,blk-bytes)))
        (decl ,ro wg ,(%select-4-ptr 'sl 'g0 'g1 'g2 'g3))
        (decl ,ro wu ,(%select-4-ptr 'sl 'u0 'u1 'u2 'u3))
        (decl float4 gv (call ,dot4-sym wg rb r0 ff_e xb H lane))
        (decl float4 uv (call ,dot4-sym wu rb r0 ff_e xb H lane))
        (if (== lane (u 0))
          ((decl ulong ob (+ (* (call ulong bk) (call ulong ff_e)) (call ulong r0)))
           (if (< (+ r0 (u 0)) ff_e) ((set! (ref moe_act (+ ob (ul 0))) (* (call mg_act (field gv x) act_kind) (field uv x)))))
           (if (< (+ r0 (u 1)) ff_e) ((set! (ref moe_act (+ ob (ul 1))) (* (call mg_act (field gv y) act_kind) (field uv y)))))
           (if (< (+ r0 (u 2)) ff_e) ((set! (ref moe_act (+ ob (ul 2))) (* (call mg_act (field gv z) act_kind) (field uv z)))))
           (if (< (+ r0 (u 3)) ff_e) ((set! (ref moe_act (+ ob (ul 3))) (* (call mg_act (field gv w) act_kind) (field uv w)))))))))))

;; ============================================================================
;; 3. Superblock (256-elem) Down 8-Slice B=1 & Batched Kernels (`Q4_K`, `Q5_K`, `Q6_K`)
;;    Identical 8-warp `256t` `128 B` SRAM 0-ULP ascending fold to `Q4_0`/`Q5_0`/`Q8_0`.
;; ============================================================================
(def (%emit-moe-down-8slice-256b L kname dot4-sym blk-bytes)
  (let ((ro (.call L .gptr-ro 'uchar)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg ro 'w0 0) (.call L .buf-arg ro 'w1 1)
            (.call L .buf-arg ro 'w2 2) (.call L .buf-arg ro 'w3 3)
            (.call L .buf-arg ro 'w4 4) (.call L .buf-arg ro 'w5 5)
            (.call L .buf-arg ro 'w6 6) (.call L .buf-arg ro 'w7 7)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'moe_act 8)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'top_w 9)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'ym 10)
            (.call L .const-arg 'uint 'H 11)
            (.call L .const-arg 'uint 'ff_e 12)
            (.call L .const-arg 'uint 'K 13))
      `((decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (if (>= r0 H) ((return)))
        ,(.call L .local-arr 'float 'tg_part 32)
        (decl ulong rb (* (call ulong (shr ff_e (int 8))) (ul ,blk-bytes)))
        (if (< sg K)
          ((decl ,ro wd ,(%select-8-ptr 'sg))
           (decl float4 p (* (ref top_w sg)
                             (call ,dot4-sym wd rb r0 H
                                   (+ moe_act (* sg ff_e)) ff_e lane)))
           (if (== lane (u 0))
             ((decl uint po (shl sg (int 2)))
              (set! (ref tg_part (+ po (u 0))) (field p x))
              (set! (ref tg_part (+ po (u 1))) (field p y))
              (set! (ref tg_part (+ po (u 2))) (field p z))
              (set! (ref tg_part (+ po (u 3))) (field p w))))))
        ,(.call L .local-sync)
        (if (and (== sg (u 0)) (== lane (u 0)))
          ((decl float4 sum (call float4 (f 0.0)))
           (for (decl uint k (u 0)) (< k K) (++ k)
             (decl uint ko (shl k (int 2)))
             (+= sum (call float4 (ref tg_part (+ ko (u 0))) (ref tg_part (+ ko (u 1)))
                                  (ref tg_part (+ ko (u 2))) (ref tg_part (+ ko (u 3))))))
           (if (< (+ r0 (u 0)) H) ((set! (ref ym (+ r0 (u 0))) (field sum x))))
           (if (< (+ r0 (u 1)) H) ((set! (ref ym (+ r0 (u 1))) (field sum y))))
           (if (< (+ r0 (u 2)) H) ((set! (ref ym (+ r0 (u 2))) (field sum z))))
           (if (< (+ r0 (u 3)) H) ((set! (ref ym (+ r0 (u 3))) (field sum w))))))))))

(def (%emit-moe-down-8slice-batch-256b L kname dot4-sym blk-bytes)
  (let ((ro (.call L .gptr-ro 'uchar)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg ro 'w0 0) (.call L .buf-arg ro 'w1 1)
            (.call L .buf-arg ro 'w2 2) (.call L .buf-arg ro 'w3 3)
            (.call L .buf-arg ro 'w4 4) (.call L .buf-arg ro 'w5 5)
            (.call L .buf-arg ro 'w6 6) (.call L .buf-arg ro 'w7 7)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'moe_act 8)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'top_w 9)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'ym 10)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'bk_slots 11)
            (.call L .const-arg 'uint 'H 12)
            (.call L .const-arg 'uint 'ff_e 13)
            (.call L .const-arg 'uint 'K 14)
            (.call L .const-arg 'uint 'accum_flag 15))
      `((decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (if (>= r0 H) ((return)))
        (decl uint b ,(.call L .gid-y))
        ,(.call L .local-arr 'float 'tg_part 32)
        (decl ulong rb (* (call ulong (shr ff_e (int 8))) (ul ,blk-bytes)))
        (if (< sg K)
          ((decl uint bk (+ (* b K) sg))
           (decl uint sl (ref bk_slots bk))
           (decl float4 p (call float4 (f 0.0)))
           (if (< sl (u 8))
             ((decl ,ro wd ,(%select-8-ptr 'sl))
              (set! p (* (ref top_w bk)
                         (call ,dot4-sym wd rb r0 H
                               (+ moe_act (* (call ulong bk) (call ulong ff_e))) ff_e lane)))))
           (if (== lane (u 0))
             ((decl uint po (shl sg (int 2)))
              (set! (ref tg_part (+ po (u 0))) (field p x))
              (set! (ref tg_part (+ po (u 1))) (field p y))
              (set! (ref tg_part (+ po (u 2))) (field p z))
              (set! (ref tg_part (+ po (u 3))) (field p w))))))
        ,(.call L .local-sync)
        (if (and (== sg (u 0)) (== lane (u 0)))
          ((decl float4 sum (call float4 (f 0.0)))
           (for (decl uint k (u 0)) (< k K) (++ k)
             (decl uint ko (shl k (int 2)))
             (+= sum (call float4 (ref tg_part (+ ko (u 0))) (ref tg_part (+ ko (u 1)))
                                  (ref tg_part (+ ko (u 2))) (ref tg_part (+ ko (u 3))))))
           (decl ulong yo (+ (* (call ulong b) (call ulong H)) (call ulong r0)))
           (if (== accum_flag (u 0))
             ((if (< (+ r0 (u 0)) H) ((set! (ref ym (+ yo (ul 0))) (field sum x))))
              (if (< (+ r0 (u 1)) H) ((set! (ref ym (+ yo (ul 1))) (field sum y))))
              (if (< (+ r0 (u 2)) H) ((set! (ref ym (+ yo (ul 2))) (field sum z))))
              (if (< (+ r0 (u 3)) H) ((set! (ref ym (+ yo (ul 3))) (field sum w)))))
             ((if (< (+ r0 (u 0)) H) ((+= (ref ym (+ yo (ul 0))) (field sum x))))
              (if (< (+ r0 (u 1)) H) ((+= (ref ym (+ yo (ul 1))) (field sum y))))
              (if (< (+ r0 (u 2)) H) ((+= (ref ym (+ yo (ul 2))) (field sum z))))
              (if (< (+ r0 (u 3)) H) ((+= (ref ym (+ yo (ul 3))) (field sum w))))))))))))

(def (emit-per-expert-sliced-moe-split-tiles-ast (lowering MetalTileLowering.))
  (list
    ;; Split Gate+Up 4-slice B=1 & Batched (`IQ4_XS`, `Q4_K`, `Q5_K`, `Q8_0`, `Q4_0`)
    (%emit-moe-gu-split-4slice             lowering 'mg_moe_gu_split_4slice_iq4xs       'mg_dot4_iq4_xs 8 136)
    (%emit-moe-gu-split-4slice-batch-clean lowering 'mg_moe_gu_split_4slice_batch_iq4xs 'mg_dot4_iq4_xs 8 136)
    (%emit-moe-gu-split-4slice             lowering 'mg_moe_gu_split_4slice_q4_k        'mg_dot4_q4_k   8 144)
    (%emit-moe-gu-split-4slice-batch-clean lowering 'mg_moe_gu_split_4slice_batch_q4_k  'mg_dot4_q4_k   8 144)
    (%emit-moe-gu-split-4slice             lowering 'mg_moe_gu_split_4slice_q5_k        'mg_dot4_q5_k   8 176)
    (%emit-moe-gu-split-4slice-batch-clean lowering 'mg_moe_gu_split_4slice_batch_q5_k  'mg_dot4_q5_k   8 176)
    (%emit-moe-gu-split-4slice             lowering 'mg_moe_gu_split_4slice_q8_0        'mg_dot4_q8_0   5 34)
    (%emit-moe-gu-split-4slice-batch-clean lowering 'mg_moe_gu_split_4slice_batch_q8_0  'mg_dot4_q8_0   5 34)
    (%emit-moe-gu-split-4slice             lowering 'mg_moe_gu_split_4slice_q4_0        'mg_dot4_q4_0   5 18)
    (%emit-moe-gu-split-4slice-batch-clean lowering 'mg_moe_gu_split_4slice_batch_q4_0  'mg_dot4_q4_0   5 18)
    ;; Superblock Down 8-slice B=1 & Batched (`Q4_K`, `Q5_K`, `Q6_K`)
    (%emit-moe-down-8slice-256b            lowering 'mg_moe_down_8slice_q4_k            'mg_dot4_q4_k   144)
    (%emit-moe-down-8slice-batch-256b      lowering 'mg_moe_down_8slice_batch_q4_k      'mg_dot4_q4_k   144)
    (%emit-moe-down-8slice-256b            lowering 'mg_moe_down_8slice_q5_k            'mg_dot4_q5_k   176)
    (%emit-moe-down-8slice-batch-256b      lowering 'mg_moe_down_8slice_batch_q5_k      'mg_dot4_q5_k   176)
    (%emit-moe-down-8slice-256b            lowering 'mg_moe_down_8slice_q6_k            'mg_dot4_q6_k   210)
    (%emit-moe-down-8slice-batch-256b      lowering 'mg_moe_down_8slice_batch_q6_k      'mg_dot4_q6_k   210)))
