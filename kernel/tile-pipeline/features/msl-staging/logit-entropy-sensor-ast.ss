;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 × Law 7 × Law 8 Portable 5-Backend Tile-Lang AST for Zero-Extra-Weight-DRAM
;;; In-Silicon Live Logit Entropy Sensing (`logit-entropy-sensor-ast.ss`).
;;;
;;; Formal Proofs:
;;;   - `LiveEntropyFeedbackAndValuePerByteCoRoutingSafety.lean` (Theorems LE-0..LE-5 & `[RED-NEG-LE-1..5]`)
;;;   - `IcsLiveEntropyFeedbackCoRoutingSpec.lean` (`LeanPoo.Quint` unbounded `Protocol` + 4 delta mutants).
;;;
;;; Kernel `kont_logit_entropy_b` (`grid = (B, 1, 1)`, `tg = (256, 1, 1)`):
;;;   - Runs inside the SAME decode Command Buffer immediately after `+mg-op-lm-head-argmax+`
;;;     (op `20`, via `post-op-hook`), reading ONLY the ALREADY-COMPUTED L2-resident `blk_val`
;;;     buffer (`[B x nb]` float32 block-max logits, `0 B` extra weight DRAM!).
;;;   - 100% READ-ONLY on `blk_val`, `out_tok`, `out_val` (Law 2 `0-ULP` target distribution sanctity!).
;;;   - 100% Dyadic Tape-Cache Compatible (`gx = B` patched in-place via `tape-patch-record-batch-mul!`,
;;;     `0` extra tape compiles across `B = 1` and `M-Cone` trailing compaction `B = 8 -> 5`!).
;;;   - Computes per-row exact Block-Max Shannon Entropy `H_blk(b)` (in bits) AND exact
;;;     Inter-Block Top-1/Top-2 Margin `M_{(1)} - M_{(2)}` (`out_ent[b]`, `out_mrg[b]`),
;;;     with fail-closed NaN/Inf detection (`16.0 bits` -> immediate `0`-wave snap to
;;;     `ZeroUlpExactCert.`) and monotonic per-wave GPU nonce `stats[0]` (`Theorem LE-3`).
;;;   - TG SRAM: `3 * 256 * 4 = 3,072 B` (`<< 32 KiB`), `0` DRAM stack spill.
;;;   - Strictly pure Gerbil Scheme + `:tao3k/kontinuum/kernel/s-tile-lang/objects`.

(import (only-in :clan/poo/object .call)
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  emit-logit-entropy-sensor-kernels)

(def (%emit-logit-entropy-kernel L)
  (let ((ro-f32 (.call L .gptr-ro 'float))
        (rw-f32 (.call L .gptr-rw 'float))
        (at-u32 (.call L .atomic-u32-ptr)))
    `(kernel kont_logit_entropy_b
       (,(.call L .buf-arg ro-f32 'blk_val 0)
        ,(.call L .buf-arg rw-f32 'out_ent 1)
        ,(.call L .buf-arg rw-f32 'out_mrg 2)
        ,(.call L .buf-arg at-u32 'stats   3)
        ,(.call L .const-arg 'uint4 'p0    4)
        (uint b   threadgroup_position_in_grid)
        (uint tid thread_index_in_threadgroup))
       ;; 3,072 B TG SRAM (reused across Pass 1 Top-2 & Pass 2 Softmax reduction).
       (tg-array float sh_v1  256)
       (tg-array float sh_v2  256)
       (tg-array uint  sh_nan 256)
       (decl uint nb    (field p0 x))
       (decl uint max_b (field p0 y))
       ;; Theorem LE-1c: Output slot bounds guard (`b < max_b`, `max_b = 64`).
       (if (or (>= b max_b) (== nb (u 0)))
         ((return)))
       (decl ,ro-f32 bv (+ blk_val (* b nb)))
       ;; Pass 1: Parallel Top-1 & Top-2 Block-Max Reduction + Non-Finite Detector.
       (decl float m1  (neg (f 1e+30)))
       (decl float m2  (neg (f 1e+30)))
       (decl uint  bad (u 0))
       (for (decl uint j tid) (< j nb) (+= j (u 256))
         (decl float v (ref bv j))
         ;; IEEE-754 integer exponent bitmask (`0x7F800000 = 2139095040`) detects NaN/Inf
         ;; deterministically even under GPU `-ffast-math` (`Theorem LE-2a`)!
         (decl uint vbits (call-t as_type (uint) v))
         (if (or (== (bit-and vbits (u 2139095040)) (u 2139095040)) (>= v (f 1e+29)))
           ((set! bad (u 1)))
           ((if (> v (neg (f 1e+29)))
              ((if (>= v m1)
                 ((set! m2 m1)
                  (set! m1 v))
                 ((if (> v m2)
                    ((set! m2 v))))))))))
       (set! (ref sh_v1 tid)  m1)
       (set! (ref sh_v2 tid)  m2)
       (set! (ref sh_nan tid) bad)
       (tg-barrier)
       (for (decl uint off (u 128)) (> off (u 0)) (>>= off (u 1))
         (if (< tid off)
           ((decl uint oidx (+ tid off))
            (set! (ref sh_nan tid) (bit-or (ref sh_nan tid) (ref sh_nan oidx)))
            (decl float a1 (ref sh_v1 tid))
            (decl float a2 (ref sh_v2 tid))
            (decl float b1 (ref sh_v1 oidx))
            (decl float b2 (ref sh_v2 oidx))
            (if (>= b1 a1)
              ((set! (ref sh_v1 tid) b1)
               (set! (ref sh_v2 tid) (call max a1 b2)))
              ((set! (ref sh_v2 tid) (call max a2 b1))))))
         (tg-barrier))
       (decl float g_m1  (ref sh_v1  (u 0)))
       (decl float g_m2  (ref sh_v2  (u 0)))
       (decl uint  g_nan (ref sh_nan (u 0)))
       ;; Theorem LE-2a: Fail-closed NaN / non-finite surprisal (`16.0 bits > 3.50 bits`).
       (if (or (!= g_nan (u 0)) (<= g_m1 (neg (f 1e+29))))
         ((if (== tid (u 0))
            ((set! (ref out_ent b) (f 16.0))
             (set! (ref out_mrg b) (f 0.0))
             (if (== b (u 0))
               ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) '(u 1)))))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(u 1)))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 2))) '(u 1)))))
          (return)))
       ;; Theorem LE-2b: Degenerate singleton block (`nb == 1`) has zero inter-block entropy.
       (if (<= nb (u 1))
         ((if (== tid (u 0))
            ((set! (ref out_ent b) (f 0.0))
             (set! (ref out_mrg b) (f 1e+6))
             (if (== b (u 0))
               ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) '(u 1)))))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(u 1)))
             (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 3))) '(u 1)))))
          (return)))
       ;; Pass 2: Shifted Softmax Partition `Z = sum exp(-(m1 - v))` & `W = sum exp(-d) * d`.
       (decl float sw  (f 0.0))
       (decl float swd (f 0.0))
       (for (decl uint j tid) (< j nb) (+= j (u 256))
         (decl float v (ref bv j))
         (if (> v (neg (f 1e+29)))
           ((decl float d (- g_m1 v))
            (if (< d (f 40.0))
              ((decl float w (call exp (neg d)))
               (+= sw w)
               (+= swd (* w d)))))))
       (tg-barrier)
       (set! (ref sh_v1 tid) sw)
       (set! (ref sh_v2 tid) swd)
       (tg-barrier)
       (for (decl uint off (u 128)) (> off (u 0)) (>>= off (u 1))
         (if (< tid off)
           ((decl uint oidx (+ tid off))
            (+= (ref sh_v1 tid) (ref sh_v1 oidx))
            (+= (ref sh_v2 tid) (ref sh_v2 oidx))))
         (tg-barrier))
       (if (== tid (u 0))
         ((decl float Z      (call max (f 1.0) (ref sh_v1 (u 0))))
          (decl float h_nats (+ (call log Z) (/ (ref sh_v2 (u 0)) Z)))
          (decl float h_bits (call max (f 0.0) (* h_nats (f 1.4426950408889634))))
          (decl float mrg    (?: (> g_m2 (neg (f 1e+29))) (call max (f 0.0) (- g_m1 g_m2)) (f 1e+6)))
          (decl uint hbits (call-t as_type (uint) h_bits))
          (if (== (bit-and hbits (u 2139095040)) (u 2139095040))
            ((set! h_bits (f 16.0))
             (set! mrg (f 0.0))))
          (set! (ref out_ent b) h_bits)
          (set! (ref out_mrg b) mrg)
          (if (== b (u 0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 0))) '(u 1)))))
          (expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 1))) '(u 1)))
          (if (> h_bits (f 3.5))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 2))) '(u 1)))))
          (if (<= h_bits (f 1.0))
            ((expr-stmt ,(.call L .atomic-add-u32 '(addr (ref stats (u 3))) '(u 1))))))))))

(def (emit-logit-entropy-sensor-kernels (L MetalTileLowering.)) => :list
  (list (%emit-logit-entropy-kernel L)))
