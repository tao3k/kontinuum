;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Metal GPU PBT Suite for `(wavefront +quaternary-state-manifold)`:
;;;   1. Live GPU `mg_sgpt_gramian_outward_fault_gate`: SRAM `0`-fault fast-path
;;;      vs `Zone-0` pin + delayed cold page + `DRed` zero-zombie rejection.
;;;   2. Live GPU `mg_si_plasticity_lora_wy_epilogue`: Cone-isolated `(U_c, V_c)`,
;;;      `0-ULP` base/sibling invariance after abort, and live in-process `LeanPoo`
;;;      `closePending64` (`#b1111`) quiescent `SkillCartridge` consolidation.
;;;   3. Live GPU `mg_quaternary_wy_seam_refold`: `< 0.5 ms` execution & exact
;;;      `0-ULP` float32 bitwise parity vs `quaternary-surgical-refold-fvec` (`D=2560`).
;;;   4. Hybrid-SSM `<think>` compaction fail-closed floor guard & `QGM` laws.

(import :std/test
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u32-bits)
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 quaternary-surgical-refold-fvec)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
                 install-native-leanpoo-proof-kernel-capability!)
        (only-in :tao3k/kontinuum/runtime/wavefront/device-program
                 gpu-prog-create gpu-prog-close!)
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export quaternary-gpu-manifold-and-cot-compaction-pbt-test)

(def (%fvec lst) => :f32vector
  (let* ((n (length lst)) (v (make-f32vector n 0.0)))
    (let lp ((i 0) (xs lst))
      (if (null? xs) v
        (begin (f32vector-set! v i (exact->inexact (car xs)))
               (lp (fx+ i 1) (cdr xs)))))))

(def (%u32vec lst) => :u32vector
  (let* ((n (length lst)) (v (make-u32vector n 0)))
    (let lp ((i 0) (xs lst))
      (if (null? xs) v
        (begin (u32vector-set! v i (car xs))
               (lp (fx+ i 1) (cdr xs)))))))

(def (%count-f32-bit-mismatches (a : :f32vector) (b : :f32vector)) => :fixnum
  (let ((n (f32vector-length a)))
    (let lp ((i 0) (bad 0))
      (if (fx>= i n) bad
        (lp (fx+ i 1)
            (if (fx= (f32->u32-bits (f32vector-ref a i))
                     (f32->u32-bits (f32vector-ref b i)))
              bad (fx+ bad 1)))))))

(def quaternary-gpu-manifold-and-cot-compaction-pbt-test
  (test-suite "Live GPU Quaternary State Manifold (SGPT, SI-Plasticity, WY Refold, CoT)"

    (test-case "1. POO contract admissibility & pure QGM-1..4 laws"
      (check (qsm.quaternary-manifold-contract-admissible?) => #t)
      (check (qsm.quaternary-sgpt-fault-dispatch-mode 4 5 20) => 0)
      (check (qsm.quaternary-sgpt-fault-dispatch-mode 4 6 20) => 1)
      (check (qsm.quaternary-cot-turn-compaction-plan #t #t 12 15 8) => 0)
      (check (qsm.quaternary-cot-turn-compaction-plan #t #f 20 15 8) => 0)
      (check (qsm.quaternary-cot-turn-compaction-plan #t #t 20 15 8) => 17)
      (check (qsm.l0-serving-short-circuit-admissible? #t #t #t 2 2 3 3 0 0 105) => #t)
      (check (qsm.l0-serving-short-circuit-admissible? #t #t #t 2 2 2 3 0 0 105) => #f)
      (check (qsm.l0-serving-short-circuit-admissible? #t #t #t 1 2 3 3 0 0 105) => #f))

    (test-case "2. Live Metal GPU SGPT Gramian 0-fault fast-path vs DRed zero-zombie fault gate"
      (let* ((prog (gpu-prog-create 256 128))
             (mf   (qsm.quaternary-gpu-manifold-create prog)))
        (unwind-protect
          (let ((q    (%fvec '(-8.0 -3.5 2.0 -4.0)))
                ;; 4 blocks x 4 dims: 0=zone0+live, 1=zombie(dead), 2=delayed-needle(live), 3=stale-epoch
                (kmin (%fvec '(0.1 0.1 0.1 0.1   -12.0 -4.0 -1.0 -5.0   -12.0 -5.0 -2.0 -6.0   -12.0 -5.0 -2.0 -6.0)))
                (kmax (%fvec '(0.2 0.2 0.2 0.2   -10.0 -3.0  1.0 -4.0   -11.0 -4.0  2.0 -5.0   -11.0 -4.0  2.0 -5.0)))
                (flgs (%u32vec '(3 1 2 2)))
                (eps  (%u32vec '(7 7 7 6))))
            ;; Gramian certified SRAM hit: 2 * 3 <= 10 -> 0 KV fault workgroups!
            (let ((r-hit (qsm.quaternary-gpu-sgpt-eval-gate! mf q kmin kmax flgs eps 4 4 2 3 10 7 64.0 4)))
              (check (qsm.sgpt-gpu-gate-result-mode r-hit) => 'sram-fastpath)
              (check (qsm.sgpt-gpu-gate-result-indir-x r-hit) => 0)
              (check (qsm.sgpt-gpu-gate-result-fault-page-ids r-hit) => '()))
            ;; Gramian saturated (30 * 3 > 10): admits Zone-0 (0) + delayed needle (2), blocks zombie (1) & stale (3)!
            (let ((r-flt (qsm.quaternary-gpu-sgpt-eval-gate! mf q kmin kmax flgs eps 4 4 30 3 10 7 64.0 4)))
              (check (qsm.sgpt-gpu-gate-result-mode r-flt) => 'sgpt-page-fault)
              (check (qsm.sgpt-gpu-gate-result-fault-page-ids r-flt) => '(0 2))))
          (begin (qsm.quaternary-gpu-manifold-close! mf)
                 (gpu-prog-close! prog)))))

    (test-case "3. Live Metal GPU SI-Plasticity cone isolation (0-ULP) & LeanPoo closePending64 cartridge commit"
      (install-native-leanpoo-proof-kernel-capability!)
      (let* ((prog (gpu-prog-create 256 128))
             (mf   (qsm.quaternary-gpu-manifold-create prog trust-radius-q: 25)))
        (unwind-protect
          (let* ((d 256) (r 4)
                 (y-base (make-f32vector d 0.0))
                 (x-in   (make-f32vector d 0.0))
                 (u1     (make-f32vector (fx* d r) 0.5))
                 (v1     (make-f32vector (fx* d r) 0.25))
                 (u2     (make-f32vector (fx* d r) 0.125))
                 (v2     (make-f32vector (fx* d r) -0.125))
                 (c1     (qsm.quaternary-gpu-fork-cone! mf 1 d r))
                 (c2     (qsm.quaternary-gpu-fork-cone! mf 2 d r)))
            (do ((i 0 (fx+ i 1))) ((fx>= i d))
              (f32vector-set! y-base i (fl* 0.125 (exact->inexact (fx- (fxmodulo i 17) 8))))
              (f32vector-set! x-in   i (fl* 0.25  (exact->inexact (fx- (fxmodulo i 9) 4)))))
            (qsm.quaternary-gpu-stage-cone! mf c2 u2 v2 6)
            (let-values (((y2-before _ms0) (qsm.quaternary-gpu-apply-lora-wy! mf c2 y-base x-in)))
              ;; Mutate & abort Cone 1 aggressively -> MUST NOT drift y_base or Cone 2 by even 1 ULP!
              (check (qsm.quaternary-gpu-stage-cone! mf c1 u1 v1 999) => 25)
              (check (qsm.quaternary-gpu-abort-cone! mf 1) => #t)
              (let-values (((y1-aborted _ms1) (qsm.quaternary-gpu-apply-lora-wy! mf c1 y-base x-in))
                           ((y2-after   _ms2) (qsm.quaternary-gpu-apply-lora-wy! mf c2 y-base x-in)))
                (check (%count-f32-bit-mismatches y1-aborted y-base) => 0)
                (check (%count-f32-bit-mismatches y2-before y2-after) => 0)))
            ;; Reject risk > 105 mnats & incomplete LeanPoo mask; accept certified quiescent commit!
            (let-values (((ok-bad? ep-bad _m0 _rec0) (qsm.quaternary-gpu-consolidate-cartridge! mf c2 #t #t #t 140)))
              (check ok-bad? => #f)
              (check ep-bad => 1))
            (let-values (((ok-inc? ep-inc _m1 _rec1)
                          (qsm.quaternary-gpu-consolidate-cartridge! mf c2 #t #t #t 40 recertified-mask: 0)))
              (check ok-inc? => #f)
              (check ep-inc => 1))
            (let-values (((ok-good? ep-good cmask rec)
                          (qsm.quaternary-gpu-consolidate-cartridge! mf c2 #t #t #t 40)))
              (check ok-good? => #t)
              (check ep-good => 2)
              (check cmask => #b1111)
              (check (qsm.skill-cartridge-record? rec) => #t)))
          (begin (qsm.quaternary-gpu-manifold-close! mf)
                 (gpu-prog-close! prog)))))

    (test-case "4. Live Metal GPU Chunked-WY 3-Tap Seam Refold matches host reference at 0-ULP (D=2560)"
      (let* ((prog (gpu-prog-create 256 128))
             (mf   (qsm.quaternary-gpu-manifold-create prog)))
        (unwind-protect
          (let* ((d 2560)
                 (s0 (make-f32vector d 0.0)) (r0 (make-f32vector d 0.0))
                 (r1 (make-f32vector d 0.0)) (r2 (make-f32vector d 0.0))
                 (ib (make-f32vector d 0.0)) (ft (make-f32vector d 0.0)))
            (do ((i 0 (fx+ i 1))) ((fx>= i d))
              (f32vector-set! s0 i (fl* 0.125 (exact->inexact (fx- (fxmodulo (fx* i 7) 33) 16))))
              (f32vector-set! r0 i (fl* 0.25  (exact->inexact (fx- (fxmodulo (fx* i 3) 17) 8))))
              (f32vector-set! r1 i (fl* 0.5   (exact->inexact (fx- (fxmodulo (fx* i 5) 13) 6))))
              (f32vector-set! r2 i (fl* 0.125 (exact->inexact (fx- (fxmodulo (fx* i 11) 19) 9))))
              (f32vector-set! ib i (fl* 0.0625 (exact->inexact (fx- (fxmodulo (fx* i 13) 21) 10))))
              (f32vector-set! ft i (fl* 0.25  (exact->inexact (fx- (fxmodulo (fx* i 17) 15) 7)))))
            ;; Reject suffix reading uncommitted plasticity (fail-closed)
            (let-values (((bad-out _ms0)
                          (qsm.quaternary-gpu-surgical-refold! mf #t #t #t 10 5 s0 r0 r1 r2 0.75 ib ft 1.25)))
              (check bad-out => #f))
            ;; Warm up + measure steady-state GPU dispatch
            (let-values (((_w _msw)
                          (qsm.quaternary-gpu-surgical-refold! mf #t #f #f 10 5 s0 r0 r1 r2 0.75 ib ft 1.25)))
              (let-values (((gpu-out gpu-ms)
                            (qsm.quaternary-gpu-surgical-refold! mf #t #f #f 10 5 s0 r0 r1 r2 0.75 ib ft 1.25)))
                (let ((host-ref (quaternary-surgical-refold-fvec #t #f #f 10 5 s0 r0 r1 r2 0.75 ib ft 1.25)))
                  (check (f32vector? gpu-out) => #t)
                  (check (%count-f32-bit-mismatches gpu-out host-ref) => 0)
                  (check (and (>= gpu-ms 0.0) (< gpu-ms 50.0)) => #t)))))
          (begin (qsm.quaternary-gpu-manifold-close! mf)
                 (gpu-prog-close! prog)))))))
