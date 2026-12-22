;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Yanxu PBT for Shannon Paired-K AMX Shortlist, Realized-Acceptance DFlash
;;; Horizon, & Dual-Weight Superblock SwiGLU Law (`SL-1`..`SL-3`).
;;; Attack catalog: `dev/proofs/attacks/shannon-amx-shortlist-realized-horizon-and-dual-glu-attack.json`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/std/algorithms/expert-slab-single-cb-and-cold-boot-policy
        :tao3k/kontinuum/runtime/epistemic-collapse/dflash-governance-policy
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        :tao3k/kontinuum/profiles/platforms/objects)

(export shannon-amx-shortlist-realized-horizon-and-dual-glu-pbt-test)

(def shannon-amx-shortlist-realized-horizon-and-dual-glu-pbt-test
  (test-suite "shannon-amx-shortlist-realized-horizon-and-dual-glu-pbt"
    (test-case "SL-ATK-1..3: Paired-K AMX shortlist guard & fail-closed boundaries"
      ;; SL-ATK-1: Tiny R1 closed-set shortlists (< 256) stay on scalar mg_lmhead_shortlist
      (for-each
        (lambda (sl)
          (check (lmhead-shortlist-amx-admissible? #t 0 sl 262144 14 2816 8) => #f))
        '(0 2 16 64 255))
      ;; SL-ATK-2: Non-64-aligned H or unsupported dtype fails closed
      (check (lmhead-shortlist-amx-admissible? #t 0 32768 262144 14 2800 8) => #f)
      (check (lmhead-shortlist-amx-admissible? #t 0 32768 262144 14 0 8) => #f)
      (check (lmhead-shortlist-amx-admissible? #t 0 32768 262144 8 2816 8) => #f)
      (check (lmhead-shortlist-amx-admissible? #f 0 32768 262144 14 2816 8) => #f)
      (check (lmhead-shortlist-amx-admissible? #t -1 32768 262144 14 2816 8) => #f)
      (check (lmhead-shortlist-amx-admissible? #t 0 300000 262144 14 2816 8) => #f)
      ;; SL-ATK-3: Large FR-Spec Q6_K & Q4_0 shortlists admit Paired-K AMX across B=1..16
      (for-each
        (lambda (B)
          (check (lmhead-shortlist-amx-admissible? #t 0 32768 262144 14 2816 B) => #t)
          (check (lmhead-shortlist-amx-admissible? #t 0 16384 262144 2 2816 B) => #t))
        '(1 2 4 6 8 16)))

    (test-case "SL-ATK-4..5: Shannon realized-acceptance horizon refutes SQ-4 dark-slot stall"
      ;; SL-ATK-4: propN=8 quantum-filled wave with nAcc=4 yields realized demand 4 <= 6 -> shrinks 16 -> 8
      (let ((nk (dflash-horizon-realized-demand 4 8)))
        (check nk => 4)
        (check (dflash-adaptive-diffusion-block-size 16 16 nk 4 0) => 8))
      ;; Exhaustive check: any nAcc <= 6 under any dark-slot propN >= nAcc shrinks at obsWaves >= 4
      (for-each
        (lambda (n-acc)
          (for-each
            (lambda (prop-n)
              (let ((nk (dflash-horizon-realized-demand n-acc prop-n)))
                (check (<= nk n-acc) => #t)
                (check (<= nk prop-n) => #t)
                (check (dflash-adaptive-diffusion-block-size 16 16 nk 4 0) => 8)))
            '(6 8 12 16)))
        '(1 2 3 4 5 6))
      ;; SL-ATK-5: Sustained realized saturation (nAcc >= 7, satStreak >= 3) recovers bd=16
      (let ((nk (dflash-horizon-realized-demand 7 8)))
        (check nk => 7)
        (check (dflash-adaptive-diffusion-block-size 16 8 nk 8 2) => 8)
        (check (dflash-adaptive-diffusion-block-size 16 8 nk 8 3) => 16)))

    (test-case "SL-ATK-6: Dual-weight superblock-staged SwiGLU forfeits single-weight bonus"
      (check (tile-solver-zshift-coal-factor #t 1 4 256 0.78) => 0.78)
      (check (tile-solver-zshift-coal-factor #t 2 2 256 0.78) => 0.78)
      (check (tile-solver-zshift-coal-factor #t 2 4 32 0.78) => 0.78)
      (check (tile-solver-zshift-coal-factor #t 2 4 256 0.78) => 1.65)
      (check (tile-solver-zshift-coal-factor #t 2 8 256 0.78) => 1.65)
      ;; Verify live solver promotes Paired-K AMX over zshift_m4 for Q4_K SwiGLU at B=4 while keeping m2 at B=2
      (let* ((hw  (.@ (active-machine-profile) hardware))
             (p2  (solve-tile-dispatch-plan hw 'gated-linear-unit 'q4_k 2 2112 2816 #t #f))
             (p4  (solve-tile-dispatch-plan hw 'gated-linear-unit 'q4_k 4 2112 2816 #t #f))
             (q4  (solve-tile-dispatch-plan hw 'linear            'q4_k 4 4096 2816 #t #f)))
        (check (tile-dispatch-plan-pso-name p2) => "mg_glu_zshift_q4_k_m2")
        (check (tile-dispatch-plan-pso-name p4) => "mg_glu_pk_v8_f32_q4_k")
        (check (tile-dispatch-plan-pso-name q4) => "mg_qmm_zshift_q4_k_m4")))))
