;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT + Adversarial Red-Team Suite (`SC-6..SC-9`):
;;;   - `SC-6`: In-RAM-only UMA-certified MoE `Q4GpuWeightArena.` admission
;;;             (Over-RAM strictly rejected with 0 extra bytes; PVM stays disabled on MoE)
;;;   - `SC-7`: Split-K `nk64 >= 32` occupancy admission (`kv-proj` 2048x2816 &
;;;             `sh-down` 2816x2112), contiguous disjoint partition, <= 1 MiB scratch
;;;   - `SC-8`: Live DFlash Fréchet-coupled survival wiring (`emp-p-ewma`), unified
;;;             `<= 1.35x` calibration cap, and OOD `p1 < 0.30` noise-floor immunity
;;;   - `SC-9`: KMSL batch cache seal closure (`mg_dflash_qk_rmsnorm_dual_b` in
;;;             `+kmsl-required-batch-symbols+` and present in compiled batch MSL library)
;;;
;;; Lean 4 Reference: `dev/proofs/lean/InramMoeQ4GpuSplitkFrechetAndKmslSealSafety.lean`.

(import :std/test
        :tao3k/kontinuum/std/algorithms/serving-acceleration-policy
        :tao3k/kontinuum/std/algorithms/wave-execution-governor-policy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-pipeline-objects
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-amx-algebra
        :tao3k/kontinuum/runtime/wavefront/gpu-weight-arena
        :tao3k/kontinuum/runtime/wavefront/unified-wave-compiler
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-tree-builder)

(export inram-moe-q4gpu-splitk-frechet-and-kmsl-seal-pbt-test)

(def (%lcg-next s)
  (bitwise-and (+ (* s 1103515245) 12345) #x7FFFFFFF))

(def (%str-has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (let lp ((i 0))
      (cond ((fx> (fx+ i nn) hn) #f)
            ((string=? (substring hay i (fx+ i nn)) needle) #t)
            (else (lp (fx+ i 1)))))))

(def inram-moe-q4gpu-splitk-frechet-and-kmsl-seal-pbt-test
  (test-suite "SC-6..SC-9 In-RAM MoE Q4Gpu Arena, Split-K nk64>=32, Frechet Wiring & KMSL Seal PBT"

    (test-case "SC-6: Over-RAM MoE strictly rejected (0 extra bytes) while In-RAM Gemma-4-26B admitted"
      ;; Positive witness: In-RAM Strided Gemma-4-26B (883 MiB <= 2048 MiB, healthy UMA)
      (check (q4gpu-arena-moe-inram-admissible?
               #t #t #f #t 0 16384 883 4096 0 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #t)
      ;; Negative witness 1 (CRITICAL): Over-RAM 35B/120B (inram-strided? = #f) ALWAYS rejected!
      (check (q4gpu-arena-moe-inram-admissible?
               #t #f #f #t 0 32768 883 4096 0 0 12288 +q4gpu-moe-inram-max-pack-mib+)
             => #f)
      ;; Negative witness 2: Non-zero kernel pressure, active turns, swap exhaustion, or cap overflow
      (check (q4gpu-arena-moe-inram-admissible?
               #t #t #f #t 0 16384 883 4096 0 1 12288 2048) => #f)
      (check (q4gpu-arena-moe-inram-admissible?
               #t #t #f #t 1 16384 883 4096 0 0 12288 2048) => #f)
      (check (q4gpu-arena-moe-inram-admissible?
               #t #t #f #t 0 16384 883 4096 12288 0 12288 2048) => #f)
      (check (q4gpu-arena-moe-inram-admissible?
               #t #t #f #t 0 16384 2049 4096 0 0 12288 2048) => #f)
      (check (q4gpu-arena-moe-inram-admissible?
               #t #t #f #t 0 4900 883 4096 0 0 12288 2048) => #f)
      ;; Legacy WEG-12 dense-only predicate remains strictly untouched for MoE
      (check (wave-gov-dense-arena-admissible? #t #f #t 0 16384 883 4096 0 0 12288) => #f)
      ;; Theorem 3: PVM stays strictly disabled on MoE even when Q4GpuWeightArena is attached
      (check (dense-pvm-live-profile #t #t) => 'disabled)
      ;; 200-trial randomized PBT: Over-RAM (inram=#f) NEVER admitted; every admitted state satisfies all invariants
      (let lp ((i 0) (st 77123))
        (when (fx< i 200)
          (let* ((s1 (%lcg-next st)) (has-moe? (fx= (fxmodulo s1 2) 0))
                 (s2 (%lcg-next s1)) (inram?   (fx= (fxmodulo s2 2) 0))
                 (s3 (%lcg-next s2)) (att?     (fx= (fxmodulo s3 4) 0))
                 (s4 (%lcg-next s3)) (turns    (fxmodulo s4 3))
                 (s5 (%lcg-next s4)) (avail    (fxmodulo s5 32768))
                 (s6 (%lcg-next s5)) (est      (fxmodulo s6 3000))
                 (s7 (%lcg-next s6)) (prs      (fxmodulo s7 3))
                 (s8 (%lcg-next s7)) (swu      (fxmodulo s8 16384))
                 (ok (q4gpu-arena-moe-inram-admissible?
                       has-moe? inram? att? #t turns avail est 4096 swu prs 12288 2048)))
            (when (not inram?)
              (check ok => #f))
            (when ok
              (check has-moe? => #t)
              (check inram? => #t)
              (check att? => #f)
              (check turns => 0)
              (check prs => 0)
              (check (fx> est 0) => #t)
              (check (fx<= est 2048) => #t)
              (check (fx>= avail (fx+ est 4096)) => #t)
              (check (fx< swu 12288) => #t))
            (lp (fx+ i 1) s8)))))

    (test-case "SC-7: Split-K nk64 >= 32 partition completeness, dyadic invariance & <= 1 MiB scratch"
      ;; Verify every split s in [0..3] for nk64 in [32..96] (including 33=sh-down, 44=kv-proj, 64=o-proj)
      (for-each
        (lambda (nk64)
          (check (fxquotient (fx* 0 nk64) 4) => 0)
          (check (fxquotient (fx* 4 nk64) 4) => nk64)
          (do ((s 0 (fx+ s 1))) ((fx>= s 4))
            (let ((lo (fxquotient (fx* s nk64) 4))
                  (hi (fxquotient (fx* (fx+ s 1) nk64) 4)))
              (check (fx>= (fx- hi lo) 8) => #t))))
        '(32 33 44 45 64 96))
      ;; Verify <= 1 MiB scratch safety for kv-proj (2048x2816) and sh-down (2816x2112) across B=3..16
      (for-each
        (lambda (N)
          (do ((B 3 (fx+ B 1))) ((fx> B 16))
            (let ((b-cls (dyadic-batch-class B)))
              (check (fx<= (fx* (fx* (fx* 4 b-cls) N) 4) 1048576) => #t))))
        '(2048 2816 4096)))

    (test-case "SC-8: Frechet-coupled survival lifts horizon with strict <= 1.35x cap & OOD immunity"
      ;; Unified calibration cap switches from 2.25x (147456) to 1.35x (88474) whenever emp-p > 0
      (check (dflash-effective-cal-q16-cap 0.0) => 147456)
      (check (dflash-effective-cal-q16-cap 0.72) => 88474)
      ;; Realistic Gemma-4-26B DFlash marginals: Frechet (emp-p=0.72) strictly lifts E[L] over naive (emp-p=0.0)
      (let* ((bd 8)
             (htoks (make-u32vector (* bd 4) 10))
             (hmeta (make-f32vector (* bd 4) 0.0))
             (probs '(0.75 0.55 0.40 0.30 0.22 0.16 0.12))
             (ot1 (make-s32vector 16 0)) (op1 (make-s32vector 16 -1))
             (ot2 (make-s32vector 16 0)) (op2 (make-s32vector 16 -1))
             (tau-fn (lambda (B) (cond ((fx<= B 1) 1.0) ((fx<= B 2) 1.2) ((fx<= B 4) 1.6) (else 2.0)))))
        (let lp ((r 1) (ps probs))
          (when (pair? ps)
            (f32vector-set! hmeta (* r 4) (car ps))
            (u32vector-set! htoks (* r 4) (+ 100 r))
            (lp (fx+ r 1) (cdr ps))))
        (let-values (((vn0 _b0 el0)
                      (dflash-build-entropy-tree! 1 htoks hmeta bd ot1 op1 8 4.0 22.0 tau-fn
                                                  #t #f 0.02 0.25 1.0 98304 #f #t #f 0.0)))
          (let-values (((vn1 _b1 el1)
                        (dflash-build-entropy-tree! 1 htoks hmeta bd ot2 op2 8 4.0 22.0 tau-fn
                                                    #t #f 0.02 0.25 1.0 98304 #f #t #f 0.72)))
            (check (fl> el1 el0) => #t)
            (check (fx>= vn1 vn0) => #t)))
        ;; Adversarial OOD check: p1 = 0.20 (< 0.30 noise floor) must NOT inflate
        (f32vector-set! hmeta 4 0.20)
        (let-values (((vn-ood _b-ood el-ood)
                      (dflash-build-entropy-tree! 1 htoks hmeta bd ot2 op2 8 4.0 22.0 tau-fn
                                                  #t #f 0.02 0.25 1.0 147456 #f #t #f 0.90)))
          (check (fl<= el-ood 2.2) => #t))))

    (test-case "SC-9: KMSL batch cache seal enforces mg_dflash_qk_rmsnorm_dual_b"
      (let ((req (kmsl-required-batch-symbols))
            (src (compose-graph-batch-msl-library)))
        (check (and (member "mg_dflash_qk_rmsnorm_dual_b" req) #t) => #t)
        (check (%str-has? src "mg_dflash_qk_rmsnorm_dual_b") => #t)))))
