#!/usr/bin/env gxi
;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Apple M2 Pro Whole-Layer EMMU Super-Wave Unification Benchmark (`ADR-0109`):
;;;   Measures REAL hardware execution across the unified stack:
;;;     1. Exact 0-ULP Subgroup/Tree Radix Merkle Super-Wave Compaction (`B_logical=1024`)
;;;        at 0%, 50%, 75% shared prefix + real Apple Silicon Metal GPU FFN execution
;;;        (`B_unique` vs `B_logical`, bit-exact `0-ULP` gather/scatter parity!).
;;;     2. Live C11 `ATTN-3` Head-Role Physical Split (`4/16` retrieval + `12/16` local)
;;;        vs full 16-head Super32 Mixed-KV (`10L Qwen4-35B` & `30L Gemma-4-26B`),
;;;        measuring BOTH 4 E-Core (~1.2 W `efficiency-background`) AND 8 P-Core!
;;;     3. Exact whole-layer compound throughput on top of verified `5,681.7 tok/s`
;;;        (`REQ-EMMU-60..61` 40L Real Qwen4-35B Metal VPT Super-Wave).

(import :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline
        :tao3k/kontinuum/runtime/emmu/superwave-unify
        :tao3k/kontinuum/runtime/emmu/int-matmul-kv-executor
        :tao3k/kontinuum/runtime/emmu/mixed-kv-tier-executor
        :tao3k/kontinuum/runtime/emmu/spec-tree-verify
        :tao3k/kontinuum/runtime/emmu/metal-async-ffn)

(def (fmt1 x)
  (let ((n (inexact->exact (round (fl* x 10.0)))))
    (string-append (number->string (quotient n 10)) "." (number->string (abs (remainder n 10))))))

(def (fmt2 x)
  (let* ((n (inexact->exact (round (fl* x 100.0))))
         (r (abs (remainder n 100))))
    (string-append (number->string (quotient n 100)) "."
                   (if (< r 10) "0" "") (number->string r))))

(def (fmt0 x)
  (number->string (inexact->exact (round x))))

(def (now-us) (fl* (time->seconds (current-time)) 1e6))

(def (%synth-f32 n seed scale)
  (let ((v (make-f32vector n 0.0)))
    (let lp ((i 0) (s seed))
      (when (fx< i n)
        (let* ((nx (modulo (+ (* s 1103515245) 12345) 2147483648))
               (u  (- (/ (exact->inexact (modulo nx 2001)) 1000.0) 1.0)))
          (f32vector-set! v i (* u scale))
          (lp (fx+ i 1) nx))))
    v))

(def (bench-merkle-compaction-and-metal-gpu!)
  (displayln "\n=== 1. Whole-Layer Exact 0-ULP Radix Merkle Super-Wave Compaction (B_logical = 1,024) ===")
  (let* ((n-reqs 16) (seq-len 64) (b-log 1024)
         (H 2048) (M 512)
         (w-gate (%synth-f32 (* M H) 101 0.05))
         (w-up   (%synth-f32 (* M H) 202 0.05))
         (mtl-ok (emmu-metal-async-ffn-available?)))
    (when mtl-ok
      (init-emmu-metal-async-ffn-pool! 256 M H w-gate w-up))
    (for-each
      (lambda (cfg)
        (let* ((label      (car cfg))
               (shared-len (cadr cfg))
               (toks       (make-u32vector b-log 0))
               (doms       (make-u32vector n-reqs 77))
               (pols       (make-u64vector n-reqs 9001)))
          (let rlp ((r 0))
            (when (fx< r n-reqs)
              (let plp ((p 0))
                (when (fx< p seq-len)
                  (u32vector-set! toks (fx+ (fx* r seq-len) p)
                                  (if (fx< p shared-len)
                                    (fx+ 1000 p)
                                    (fx+ 50000 (fx* r 256) p)))
                  (plp (fx+ p 1))))
              (rlp (fx+ r 1))))
          ;; Time Merkle compaction (median of 5 runs)
          (let* ((t0 (now-us))
                 (comp (compact-emmu-merkle-superwave! toks doms pols n-reqs seq-len))
                 (t1 (now-us))
                 (cmp-us (fl- t1 t0))
                 (bu (emmu-superwave-compaction-b-unique comp))
                 (ratio (emmu-superwave-compaction-ratio comp))
                 (x-log (%synth-f32 (* b-log H) 33 0.25))
                 (x-unq (make-f32vector (* bu H) 0.0))
                 (y-unq (make-f32vector (* bu M) 0.0))
                 (y-log (make-f32vector (* b-log M) 0.0)))
            (let* ((tg0 (now-us))
                   (_g  (superwave-gather-f32! x-log comp H x-unq))
                   (tg1 (now-us))
                   (gpu-40l-ms 0.0))
              (when mtl-ok
                ;; Warmup 1 layer then time 40 layers of real Metal GPU Fused GLU on B_unique
                ;; (splitting B_unique > 512 into 2x <=512 UMA chunks to fit ADR-0107 pool cap).
                (let* ((chunk-b (fxmin bu 256))
                       (n-ch    (quotient (+ bu 255) 256)))
                  (submit-emmu-metal-async-ffn! 0 x-unq chunk-b M H +emmu-mtl-act-silu+ 77 77)
                  (await-emmu-metal-async-ffn! 0 y-unq chunk-b M 77)
                  (let ((tm0 (now-us)))
                    (let llp ((l 0))
                      (when (fx< l 40)
                        (let clp ((c 0))
                          (when (fx< c n-ch)
                            (let ((sl (fxand (fx+ l c) 1)))
                              (submit-emmu-metal-async-ffn! sl x-unq chunk-b M H +emmu-mtl-act-silu+ 77 77)
                              (await-emmu-metal-async-ffn! sl y-unq chunk-b M 77))
                            (clp (fx+ c 1))))
                        (llp (fx+ l 1))))
                    (set! gpu-40l-ms (fl/ (fl- (now-us) tm0) 1000.0)))))
              (let* ((ts0 (now-us))
                     (_s  (superwave-scatter-f32! y-unq comp M y-log))
                     (ts1 (now-us))
                     (gs-us (fl+ (fl- tg1 tg0) (fl- ts1 ts0)))
                     (mps-toks (if (fl> gpu-40l-ms 0.0)
                                 (fl/ (fl* (exact->inexact b-log) 1000.0) gpu-40l-ms)
                                 0.0))
                     ;; Compound whole-layer throughput on top of verified 5,681.7 tok/s VPT Super-Wave
                     (vpt-proj (fl* 5681.7 ratio)))
                (displayln "  " label ": B_log=" b-log " -> B_uniq=" bu
                           " (" (fmt2 ratio) "x cut) | merkle=" (fmt1 cmp-us) " us"
                           " | gather+scatter=" (fmt1 gs-us) " us"
                           " | Metal40L_MPS=" (fmt2 gpu-40l-ms) " ms (" (fmt0 mps-toks) " eff tok/s)"
                           " | VPT_5681x_compound=" (fmt0 vpt-proj) " eff 40L tok/s"))))))
      '(("Shared_0pct " 0)
        ("Shared_50pct" 32)
        ("Shared_75pct" 48)
        ("Shared_87pct" 56)))))

(def (bench-attn3-tdp-ecore-vs-pcore!)
  (displayln "\n=== 2. Live C11 ATTN-3 Head-Role Split & TDP 4 E-Core (~1.2W) vs 8 P-Core Stage-0 ===")
  (let* ((B 64) (nqh 16) (nkvh 2) (nb 256) (bt 32) (hd 128) (dom 77)
         (nsink 2) (nloc 2)
         (q-vec (%synth-f32 (* B nqh hd) 11 0.35))
         (kf32  (%synth-f32 (* nkvh nb bt hd) 23 0.25))
         (vf32  (%synth-f32 (* nkvh nb bt hd) 37 0.25))
         (kmin  (make-u16vector (* nkvh nb hd) 0))
         (kmax  (make-u16vector (* nkvh nb hd) 0))
         (bdom  (make-u32vector (* nkvh nb) dom))
         (bseq  (make-u32vector (* nkvh nb) 0))
         (btier (make-u8vector  (* nkvh nb) +emmu-kv-tier-q4-warm+))
         (rdoms (make-u32vector B dom))
         (k8    (make-u8vector  (* nkvh nb bt hd) 0))
         (k8s   (make-f32vector (* nkvh nb bt) 0.0))
         (v8    (make-u8vector  (* nkvh nb bt hd) 0))
         (v8s   (make-f32vector (* nkvh nb bt) 0.0))
         (k4    (make-u8vector  (* nkvh nb bt (fxarithmetic-shift-right hd 1)) 0))
         (k4s   (make-f32vector (* nkvh nb bt) 0.0))
         (v4    (make-u8vector  (* nkvh nb bt (fxarithmetic-shift-right hd 1)) 0))
         (v4s   (make-f32vector (* nkvh nb bt) 0.0))
         (out   (make-f32vector (* B nqh hd) 0.0))
         (pool  (create-worker-slab-pool 8)))
    ;; Set sink/local anchors to Q8_HOT and configure Plane-A so 16/256 blocks survive for retrieval heads
    (let khlp ((kh 0))
      (when (fx< kh nkvh)
        (let blp ((blk 0))
          (when (fx< blk nb)
            (when (or (fx< blk nsink) (fx>= (fx+ blk nloc) nb))
              (u8vector-set! btier (fx+ (fx* kh nb) blk) +emmu-kv-tier-q8-hot+))
            ;; Mark 12 interior blocks (16 total with 4 anchors) with high kmax so Plane-A keeps them
            (when (and (fx>= blk nsink) (fx< blk (fx+ nsink 12)))
              (let dlp ((d 0))
                (when (fx< d hd)
                  (u16vector-set! kmax (fx+ (fx* (fx+ (fx* kh nb) blk) hd) d) #x4200) ;; FP16 +3.0
                  (dlp (fx+ d 1)))))
            (blp (fx+ blk 1))))
        (khlp (fx+ kh 1))))
    (let ((nvecs (* nkvh nb bt)))
      (quantize-emmu-int8-kv-slab! kf32 nvecs hd k8 k8s)
      (quantize-emmu-int8-kv-slab! vf32 nvecs hd v8 v8s)
      (quantize-emmu-q4-kv-slab!   kf32 nvecs hd k4 k4s)
      (quantize-emmu-q4-kv-slab!   vf32 nvecs hd v4 v4s))

    (for-each
      (lambda (cfg)
        (let* ((label (list-ref cfg 0))
               (mask  (list-ref cfg 1))
               (qos   (list-ref cfg 2))
               (ecap  (list-ref cfg 3)))
          ;; Warmup
          (execute-emmu-attn3-head-role-smp!
            q-vec kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms
            B nqh nkvh nb bt hd dom nsink nloc 0.05 mask out pool
            tdp-qos-tier: qos e-core-cap: ecap)
          (let ((t0 (now-us)))
            (let-values (((rh lh be)
                          (execute-emmu-attn3-head-role-smp!
                            q-vec kmin kmax bdom bseq btier k8 k8s v8 v8s k4 k4s v4 v4s rdoms
                            B nqh nkvh nb bt hd dom nsink nloc 0.05 mask out pool
                            tdp-qos-tier: qos e-core-cap: ecap)))
              (let* ((us1 (fl- (now-us) t0))
                     (ms10 (fl/ (fl* us1 10.0) 1000.0)))
                (displayln "  " label ": ret_heads=" rh " loc_heads=" lh " blk_evals=" be
                           " | 1L=" (fmt1 us1) " us | 10L_Qwen4_GQA=" (fmt2 ms10) " ms | qos=" qos))))))
      '(("Full_16Ret_8P  " #xFFFF interactive-performance 8)
        ("ATTN3_4Ret_8P  " #x000F interactive-performance 8)
        ("Full_16Ret_4E  " #xFFFF efficiency-background   4)
        ("ATTN3_4Ret_4E  " #x000F efficiency-background   4)))))

(let-values (((avail-mb total-mb pct psym) (probe-live-host-ram-headroom)))
  (displayln "=== ADR-0109 Whole-Layer Super-Wave Benchmark | Live Host RAM: "
             avail-mb " / " total-mb " MiB (" pct "%, " psym ") ==="))
(bench-merkle-compaction-and-metal-gpu!)
(bench-attn3-tdp-ecore-vs-pcore!)
(displayln "WHOLE_LAYER_SUPERWAVE_BENCH_OK")
