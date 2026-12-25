;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Expert-Grouped Split Gate+Up 4-Slice (`12` bufs <= 12 ABI), Superblock
;;; Expert-Grouped Down 8-Slice (`12` bufs <= 12 ABI), & Superblock Single-CB
;;; Indirect Down (`6` bufs <= 12 ABI) Metal 3 Kernels
;;; (`kernel/tile-pipeline/features/graph-ast/per-expert-sliced-moe-split-grouped-tiles.ss`).
;;;
;;; Eliminates dead sparse threadgroup launches on `B > 1` prefill, ICS Causal-Cut
;;; mount, and native MTP verification waves for split-MoE (`qwen4exp`) and
;;; superblock Down (`Q4_K`, `Q5_K`, `Q6_K`) architectures while preserving
;;; exact 0-ULP ascending `k = 0..K-1` fold determinism via `mg_moe_reduce_k_f32`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export emit-per-expert-sliced-moe-split-grouped-tiles-ast)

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
;; 1. Split Gate+Up 4-Slice Expert-Grouped Kernel (`12` bufs <= 12,
;;    `grid=(ceil(ff_e/4), n_tiles, 1)`, `32t`)
;;    Processes `1 <= cnt <= 4` active `(b, k)` slots for ONE expert per tile.
;; ============================================================================
(def (%emit-moe-gu-split-4slice-grouped L kname dot4-sym blk-shift blk-bytes)
  (let ((ro  (.call L .gptr-ro 'uchar))
        (fro (.call L .gptr-ro 'float)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg ro 'g0 0) (.call L .buf-arg ro 'g1 1)
            (.call L .buf-arg ro 'g2 2) (.call L .buf-arg ro 'g3 3)
            (.call L .buf-arg ro 'u0 4) (.call L .buf-arg ro 'u1 5)
            (.call L .buf-arg ro 'u2 6) (.call L .buf-arg ro 'u3 7)
            (.call L .buf-arg fro 'x 8)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'moe_act 9)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'tile_meta 10)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'tile_bks 11)
            (.call L .const-arg 'uint 'H 12)
            (.call L .const-arg 'uint 'ff_e 13)
            (.call L .const-arg 'uint 'K 14)
            (.call L .const-arg 'uint 'act_kind 15))
      `((decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (if (>= r0 ff_e) ((return)))
        (decl uint meta  (ref tile_meta ,(.call L .gid-y)))
        (decl uint sl    (bit-and meta (u 7)))
        (decl uint cnt   (+ (bit-and (shr meta (int 3)) (u 7)) (u 1)))
        (decl uint off_t (shr meta (int 8)))
        (decl ulong rb (* (call ulong (shr H (int ,blk-shift))) (ul ,blk-bytes)))
        (decl ,ro wg ,(%select-4-ptr 'sl 'g0 'g1 'g2 'g3))
        (decl ,ro wu ,(%select-4-ptr 'sl 'u0 'u1 'u2 'u3))
        (for (decl uint ti (u 0)) (< ti cnt) (++ ti)
          (decl uint bk (ref tile_bks (+ off_t ti)))
          (decl uint b (/ bk K))
          (decl ,fro xb (+ x (* (call ulong b) (call ulong H))))
          (decl float4 gv (call ,dot4-sym wg rb r0 ff_e xb H lane))
          (decl float4 uv (call ,dot4-sym wu rb r0 ff_e xb H lane))
          (if (== lane (u 0))
            ((decl ulong ob (+ (* (call ulong bk) (call ulong ff_e)) (call ulong r0)))
             (if (< (+ r0 (u 0)) ff_e) ((set! (ref moe_act (+ ob (ul 0))) (* (call mg_act (field gv x) act_kind) (field uv x)))))
             (if (< (+ r0 (u 1)) ff_e) ((set! (ref moe_act (+ ob (ul 1))) (* (call mg_act (field gv y) act_kind) (field uv y)))))
             (if (< (+ r0 (u 2)) ff_e) ((set! (ref moe_act (+ ob (ul 2))) (* (call mg_act (field gv z) act_kind) (field uv z)))))
             (if (< (+ r0 (u 3)) ff_e) ((set! (ref moe_act (+ ob (ul 3))) (* (call mg_act (field gv w) act_kind) (field uv w))))))))))))

;; ============================================================================
;; 2. Superblock (256-elem) Down 8-Slice Expert-Grouped Kernel (`12` bufs <= 12,
;;    `grid=(ceil(H/4), n_tiles, 1)`, `32t`, writes `ym_part[bk * H + r0..r0+3]`)
;; ============================================================================
(def (%emit-moe-down-8slice-grouped-256b L kname dot4-sym blk-bytes)
  (let ((ro (.call L .gptr-ro 'uchar)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg ro 'w0 0) (.call L .buf-arg ro 'w1 1)
            (.call L .buf-arg ro 'w2 2) (.call L .buf-arg ro 'w3 3)
            (.call L .buf-arg ro 'w4 4) (.call L .buf-arg ro 'w5 5)
            (.call L .buf-arg ro 'w6 6) (.call L .buf-arg ro 'w7 7)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'moe_act 8)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'ym_part 9)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'tile_meta 10)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'tile_bks 11)
            (.call L .const-arg 'uint 'H 12)
            (.call L .const-arg 'uint 'ff_e 13))
      `((decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (if (>= r0 H) ((return)))
        (decl uint meta  (ref tile_meta ,(.call L .gid-y)))
        (decl uint sl    (bit-and meta (u 7)))
        (decl uint cnt   (+ (bit-and (shr meta (int 3)) (u 7)) (u 1)))
        (decl uint off_t (shr meta (int 8)))
        (decl ulong rb (* (call ulong (shr ff_e (int 8))) (ul ,blk-bytes)))
        (decl ,ro wd ,(%select-8-ptr 'sl))
        (for (decl uint ti (u 0)) (< ti cnt) (++ ti)
          (decl uint bk (ref tile_bks (+ off_t ti)))
          (decl float4 p (call ,dot4-sym wd rb r0 H
                               (+ moe_act (* (call ulong bk) (call ulong ff_e))) ff_e lane))
          (if (== lane (u 0))
            ((decl ulong ob (+ (* (call ulong bk) (call ulong H)) (call ulong r0)))
             (if (< (+ r0 (u 0)) H) ((set! (ref ym_part (+ ob (ul 0))) (field p x))))
             (if (< (+ r0 (u 1)) H) ((set! (ref ym_part (+ ob (ul 1))) (field p y))))
             (if (< (+ r0 (u 2)) H) ((set! (ref ym_part (+ ob (ul 2))) (field p z))))
             (if (< (+ r0 (u 3)) H) ((set! (ref ym_part (+ ob (ul 3))) (field p w)))))))))))

;; ============================================================================
;; 3. Superblock (256-elem) Single-CB GPU-Resident Indirect Down Kernel
;;    (`6` bufs <= 12, `grid=(ceil(H/4), B, 1)`, `256t`, exact mirror of Q4_0)
;; ============================================================================
(def (%emit-moe-down-ind-256b L kname dot4-sym blk-bytes)
  (let ((ro (.call L .gptr-ro 'uchar)))
    (.call L .kernel-2d kname
      (list (.call L .buf-arg (.call L .gptr-ro 'ulong) 'e2addr_dn 0)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'top_ids 1)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'moe_act 2)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'eff_w 3)
            (.call L .buf-arg (.call L .gptr-rw 'float) 'ym 4)
            (.call L .buf-arg (.call L .gptr-ro 'uint)  'miss_flag 5)
            (.call L .const-arg 'uint 'H 6)
            (.call L .const-arg 'uint 'ff_e 7)
            (.call L .const-arg 'uint 'E 8)
            (.call L .const-arg 'uint 'K 9))
      `((if (!= (ref miss_flag (u 0)) (u 0)) ((return)))
        (decl uint r0 (* ,(.call L .gid-x) (u 4)))
        (if (>= r0 H) ((return)))
        (decl uint b ,(.call L .gid-y))
        ,(.call L .local-arr 'float 'tg_part 32)
        (decl ulong rb (* (call ulong (shr ff_e (int 8))) (ul ,blk-bytes)))
        (if (< sg K)
          ((decl uint bk (+ (* b K) sg))
           (decl float w (ref eff_w bk))
           (decl uint eid (ref top_ids bk))
           (decl ulong addr (?: (< eid E) (ref e2addr_dn eid) (ul 0)))
           (decl float4 p (call float4 (f 0.0)))
           (if (and (> w (f 0.0)) (!= addr (ul 0)))
             ((decl ,ro wd (cast ,ro addr))
              (set! p (* w (call ,dot4-sym wd rb r0 H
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
           (if (< (+ r0 (u 0)) H) ((set! (ref ym (+ yo (ul 0))) (field sum x))))
           (if (< (+ r0 (u 1)) H) ((set! (ref ym (+ yo (ul 1))) (field sum y))))
           (if (< (+ r0 (u 2)) H) ((set! (ref ym (+ yo (ul 2))) (field sum z))))
           (if (< (+ r0 (u 3)) H) ((set! (ref ym (+ yo (ul 3))) (field sum w))))))))))

(def (emit-per-expert-sliced-moe-split-grouped-tiles-ast (lowering MetalTileLowering.))
  (list
    ;; Split Gate+Up 4-slice Expert-Grouped (`IQ4_XS`, `Q4_K`, `Q5_K`, `Q8_0`, `Q4_0`)
    (%emit-moe-gu-split-4slice-grouped lowering 'mg_moe_gu_split_4slice_grouped_iq4xs 'mg_dot4_iq4_xs 8 136)
    (%emit-moe-gu-split-4slice-grouped lowering 'mg_moe_gu_split_4slice_grouped_q4_k  'mg_dot4_q4_k   8 144)
    (%emit-moe-gu-split-4slice-grouped lowering 'mg_moe_gu_split_4slice_grouped_q5_k  'mg_dot4_q5_k   8 176)
    (%emit-moe-gu-split-4slice-grouped lowering 'mg_moe_gu_split_4slice_grouped_q8_0  'mg_dot4_q8_0   5 34)
    (%emit-moe-gu-split-4slice-grouped lowering 'mg_moe_gu_split_4slice_grouped_q4_0  'mg_dot4_q4_0   5 18)
    ;; Superblock Down 8-slice Expert-Grouped (`Q4_K`, `Q5_K`, `Q6_K`)
    (%emit-moe-down-8slice-grouped-256b lowering 'mg_moe_down_8slice_grouped_q4_k 'mg_dot4_q4_k 144)
    (%emit-moe-down-8slice-grouped-256b lowering 'mg_moe_down_8slice_grouped_q5_k 'mg_dot4_q5_k 176)
    (%emit-moe-down-8slice-grouped-256b lowering 'mg_moe_down_8slice_grouped_q6_k 'mg_dot4_q6_k 210)
    ;; Superblock Down Single-CB Indirect (`Q4_K`, `Q5_K`, `Q6_K`, `IQ4_XS`)
    (%emit-moe-down-ind-256b            lowering 'mg_moe_down_ind_q4_k            'mg_dot4_q4_k   144)
    (%emit-moe-down-ind-256b            lowering 'mg_moe_down_ind_q5_k            'mg_dot4_q5_k   176)
    (%emit-moe-down-ind-256b            lowering 'mg_moe_down_ind_q6_k            'mg_dot4_q6_k   210)
    (%emit-moe-down-ind-256b            lowering 'mg_moe_down_ind_iq4xs           'mg_dot4_iq4_xs 136)))
