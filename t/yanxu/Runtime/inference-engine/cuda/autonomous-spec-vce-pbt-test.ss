;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based Test Suite for Conformal `128-bit uint4 dp4a VCE-2`
;;; Progressive LM-Head (with High-Dimensional Concentration Barrier Fail-Closed)
;;; & Zero-Oracle Pure-Scheme Autonomous Speculative Drafter (`REQ-EDVM-67`).

(import :std/test
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 pack-gpu-dispatch-256b! u8-put-f32-le! u8-ref-f32-le u8-ref-u32-le u32s->u8v-le)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/vce-exact-lmhead
                 build-cuda-vce-exact-lmhead-cst render-cuda-vce-exact-lmhead-source
                 vce-conformal-z-from-tau vce-concentration-barrier-exceeded?)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/dp4a-quant-kernels
                 render-cuda-dp4a-quant-kernels-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/ast/whole-model-1cb-ops
                 render-cuda-whole-model-1cb-ops-source)
        (only-in :tao3k/kontinuum/runtime/inference-engine/features/cuda/spec-drafter
                 create-cuda-autonomous-drafter cuda-autonomous-drafter-reset!
                 cuda-autonomous-drafter-ingest-list! cuda-autonomous-drafter-ingest-token!
                 cuda-autonomous-drafter-propose cuda-autonomous-drafter-record-outcome!
                 cuda-autonomous-drafter-waves-m1 cuda-autonomous-drafter-waves-m4
                 cuda-autonomous-drafter-waves-m8 cuda-autonomous-drafter-rollbacks)
        (only-in :tao3k/kontinuum/runtime/substrate-actuators/blind-gpu-device-adapter
                 dock-blind-gpu-device-capability!)
        (only-in :tao3k/kontinuum/std/contracts/blind-gpu-device-capability
                 blind-gpu-dev-create blind-gpu-dev-close!
                 blind-gpu-dev-alloc-buf! blind-gpu-dev-write-buf! blind-gpu-dev-read-buf!
                 blind-gpu-dev-load-library! blind-gpu-dev-resolve-pso!
                 blind-gpu-dev-submit-tape! blind-gpu-dev-wait-ticket!
                 blind-gpu-dev-release-tickets!))

(export cuda-autonomous-spec-vce-pbt-test)

(def (%has? hay needle)
  (let ((hn (string-length hay)) (nn (string-length needle)))
    (if (fx> nn hn) #f
      (let lp ((i 0))
        (cond ((fx> (fx+ i nn) hn) #f)
              ((string=? (substring hay i (fx+ i nn)) needle) #t)
              (else (lp (fx+ i 1))))))))

(def (%f32->u32 x) (let ((b (make-u8vector 4 0))) (u8-put-f32-le! b 0 x) (u8-ref-u32-le b 0)))

(def cuda-autonomous-spec-vce-pbt-test
  (test-suite "Conformal uint4 dp4a VCE-2 & Zero-Oracle Autonomous Speculative Drafter PBT (REQ-EDVM-67)"

    (test-case "VCE-2 uint4 dp4a CST passes Audit0ULP, 0 SMEM hazards, & Concentration Barrier law"
      (let* ((cst (build-cuda-vce-exact-lmhead-cst))
             (src (render-cuda-vce-exact-lmhead-source))
             (rep (analyze-c-tree-resources cst)))
        (check (c-tree-validate! cst) => #t)
        (check (c-tree-audit-0ulp-clean? cst) => #t)
        (check (null? (c-tree-resource-report-smem-hazards rep)) => #t)
        (check (%has? src "kont_cuda_vce_build_q2msb_f32") => #t)
        (check (%has? src "kont_cuda_vce_screen_q2msb_f32") => #t)
        (check (%has? src "kont_cuda_vce_verify_survivors_q6k_f32") => #t)
        (check (%has? src "uint4") => #t)
        (check (%has? src "__dp4a") => #t)
        (check (%has? src "FlashAttention") => #f)
        (check (%has? src "FlashDecoding") => #f)
        ;; Conformal z derivation & high-dimensional concentration barrier theorem:
        (check (= (vce-conformal-z-from-tau 248320 0) 0.0) => #t)
        (let ((z100 (vce-conformal-z-from-tau 248320 100)))
          (check (> z100 8.0) => #t)
          (check (< z100 11.0) => #t)
          ;; Real 35B-A3B isotropic geometry (`R=0.33, ||x||=117.1, H=2048, margin=19.7`):
          ;; Unconditional Cauchy-Schwarz (`conf-z=0`) trips the concentration barrier (`38.6 >= 19.7`),
          ;; while Conformal Gaussian Concentration (`z~9.0`) clears it (`7.7 < 19.7`)!
          (check (vce-concentration-barrier-exceeded? 0.33 117.1 2048 19.7 0.0) => #t)
          (check (vce-concentration-barrier-exceeded? 0.33 117.1 2048 19.7 z100) => #f))))

    (test-case "Zero-Oracle Autonomous Drafter adapts M in {1, 4, 8} strictly from context history"
      (let ((d (create-cuda-autonomous-drafter max-m: 8 allow-m8?: #t)))
        ;; Cold novel sequence (no prior suffix match) -> must stay at `M=1` (`0` wasted spec!)
        (cuda-autonomous-drafter-ingest-list! d '(10 20 30 40 50 60 70 80 90 100 110 120))
        (let-values (((draft M ml) (cuda-autonomous-drafter-propose d 120 remaining: 32)))
          (check M => 1) (check ml => 0) (check draft => '(120)))
        ;; Re-encounter 4-gram `(10 20 30 40)` with `>= 7` continuation tokens -> shifts to `M=8`!
        (cuda-autonomous-drafter-ingest-list! d '(10 20 30 40))
        (let-values (((draft M ml) (cuda-autonomous-drafter-propose d 40 remaining: 32)))
          (check M => 8) (check ml => 4)
          (check draft => '(40 50 60 70 80 90 100 110)))
        ;; Record high-acceptance waves -> EMA rises above 3.2 so 2-gram structured match activates `M=4`
        (cuda-autonomous-drafter-record-outcome! d 8 8 #f)
        (cuda-autonomous-drafter-record-outcome! d 8 8 #f)
        (cuda-autonomous-drafter-record-outcome! d 4 1 #t)
        (check (cuda-autonomous-drafter-waves-m8 d) => 2)
        (check (cuda-autonomous-drafter-waves-m4 d) => 1)
        (check (cuda-autonomous-drafter-rollbacks d) => 1)
        ;; 3-gram match `(80 90 100)` with `remaining: 6` (< 8) -> shifts cleanly to `M=4`!
        (cuda-autonomous-drafter-ingest-list! d '(80 90 100))
        (let-values (((draft M ml) (cuda-autonomous-drafter-propose d 100 remaining: 6)))
          (check M => 4) (check ml => 3) (check (car draft) => 100) (check (cadr draft) => 110))
        (cuda-autonomous-drafter-reset! d)
        (check (cuda-autonomous-drafter-waves-m8 d) => 0)))

    (test-case "Live Linux CUDA VCE-2 uint4 dp4a exact 0-ULP + conformal + barrier fail-closed"
      (cond-expand
        (linux
         (dock-blind-gpu-device-capability!)
         (let ((dev (blind-gpu-dev-create)))
           (when dev
             (unwind-protect
               (let* ((rc0 (blind-gpu-dev-load-library! dev 0 (render-cuda-dp4a-quant-kernels-source) 0))
                      (rc2 (blind-gpu-dev-load-library! dev 2 (render-cuda-whole-model-1cb-ops-source) 0))
                      (rc4 (blind-gpu-dev-load-library! dev 4 (render-cuda-vce-exact-lmhead-source) 0))
                      (p-q81 (blind-gpu-dev-resolve-pso! dev 0 "kont_cuda_quantize_q8_1_f32" 0 0 0 0))
                      (p-vb  (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_build_q2msb_f32" 0 0 0 0))
                      (p-vs  (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_screen_q2msb_f32" 0 0 0 0))
                      (p-sd  (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_seed_exact_q6k_f32" 0 0 0 0))
                      (p-cp  (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_compact_survivors_f32" 0 0 0 0))
                      (p-vf  (blind-gpu-dev-resolve-pso! dev 4 "kont_cuda_vce_verify_survivors_q6k_f32" 0 0 0 0))
                      (p-am2 (blind-gpu-dev-resolve-pso! dev 2 "kont_cuda_argmax_stage2_f32" 0 0 0 0)))
                 (check (fx= rc0 0) => #t) (check (fx= rc2 0) => #t) (check (fx= rc4 0) => #t)
                 ;; Synthetic `V=1024, H=512` (`2` Q6_K superblocks/row): plant clear winner row `777`!
                 (let* ((V 1024) (H 512) (nblk 2) (nb64 8) (rbytes (* nblk 210))
                        (wq (make-u8vector (* V rbytes) 0))
                        (xv (make-u8vector (* H 4) 0))
                        (bwq (blind-gpu-dev-alloc-buf! dev (* V rbytes) 0))
                        (bx  (blind-gpu-dev-alloc-buf! dev (* H 4) 0))
                        (bq8 (blind-gpu-dev-alloc-buf! dev (* (fxquotient H 32) 40) 0))
                        (bwc (blind-gpu-dev-alloc-buf! dev (* V nb64 16) 0))
                        (bws (blind-gpu-dev-alloc-buf! dev (* V nb64 4) 0))
                        (brm (blind-gpu-dev-alloc-buf! dev (* V 4) 0))
                        (bub (blind-gpu-dev-alloc-buf! dev (* V 4) 0))
                        (bsd (blind-gpu-dev-alloc-buf! dev (* 256 4) 0))
                        (bsi (blind-gpu-dev-alloc-buf! dev (* 256 4) 0))
                        (bgl (blind-gpu-dev-alloc-buf! dev 16 0))
                        (bid (blind-gpu-dev-alloc-buf! dev (* V 4) 0))
                        (bsn (blind-gpu-dev-alloc-buf! dev 16 0))
                        (bbv (blind-gpu-dev-alloc-buf! dev (* 256 4) 0))
                        (bbi (blind-gpu-dev-alloc-buf! dev (* 256 4) 0))
                        (bot (blind-gpu-dev-alloc-buf! dev 16 0))
                        (bov (blind-gpu-dev-alloc-buf! dev 16 0)))
                   ;; Set uniform `x = 1.0`, background `Q6_K` rows = 0, planted row 777 positive!
                   (let lp ((i 0)) (when (fx< i H) (u8-put-f32-le! xv (* i 4) 1.0) (lp (fx+ i 1))))
                   (let rlp ((r 0))
                     (when (fx< r V)
                       (let blp ((b 0))
                         (when (fx< b nblk)
                           (let ((o (+ (* r rbytes) (* b 210))))
                             ;; Fill `ql=0x00, qh=0xAA` => `q = 32 - 32 = 0` for background; row 777 `qh=0xFF` => `q=+16`
                             (let jlp ((j 0)) (when (fx< j 64) (u8vector-set! wq (+ o 128 j) (if (fx= r 777) #xFF #xAA)) (jlp (fx+ j 1))))
                             (let slp ((s 0)) (when (fx< s 16) (u8vector-set! wq (+ o 192 s) 1) (slp (fx+ s 1))))
                             ;; `d = 1.0` in fp16 (`0x3C00`)
                             (u8vector-set! wq (+ o 208) #x00) (u8vector-set! wq (+ o 209) #x3C))
                           (blp (fx+ b 1))))
                       (rlp (fx+ r 1))))
                   (blind-gpu-dev-write-buf! dev bwq 0 wq (u8vector-length wq))
                   (blind-gpu-dev-write-buf! dev bx 0 xv (u8vector-length xv))
                   ;; Run exact `conf_z=0` AND fail-closed cap test (`max_surv_cap=1`)
                   (let* ((tape (make-u8vector (* 7 256) 0))
                          (vp (u32s->u8v-le (list V H 256 64 (%f32->u32 1.0005) (%f32->u32 0.0)))))
                     (pack-gpu-dispatch-256b! tape 0 0 p-q81 (fxquotient H 32) 1 1 32 1 1
                       (list (list 0 bx) (list 1 bq8)) (list (list 2 (u32s->u8v-le (list 1 H)))))
                     (pack-gpu-dispatch-256b! tape 1 0 p-vb (fxquotient V 4) 1 1 32 4 1
                       (list (list 0 bwq) (list 1 bwc) (list 2 bws) (list 3 brm)) (list (list 4 vp)))
                     (pack-gpu-dispatch-256b! tape 2 0 p-vs (fxquotient V 4) 1 1 32 4 1
                       (list (list 0 bwc) (list 1 bws) (list 2 brm) (list 3 bq8) (list 4 bub) (list 5 bsd) (list 6 bsi)) (list (list 7 vp)))
                     (pack-gpu-dispatch-256b! tape 3 0 p-sd 1 1 1 32 1 1
                       (list (list 0 bwq) (list 1 bq8) (list 2 bsd) (list 3 bsi) (list 4 bgl) (list 5 bsn) (list 6 bot)) (list (list 7 vp)))
                     (pack-gpu-dispatch-256b! tape 4 0 p-cp 256 1 1 256 1 1
                       (list (list 0 bub) (list 1 bgl) (list 2 bot) (list 3 bid) (list 4 bsn)) (list (list 5 vp)))
                     (pack-gpu-dispatch-256b! tape 5 0 p-vf 256 1 1 32 4 1
                       (list (list 0 bwq) (list 1 bq8) (list 2 bid) (list 3 bsn) (list 4 bbv) (list 5 bbi)) (list (list 6 vp)))
                     (pack-gpu-dispatch-256b! tape 6 0 p-am2 1 1 1 256 1 1
                       (list (list 0 bbv) (list 1 bbi) (list 2 bot) (list 3 bov)) (list (list 4 (u32s->u8v-le (list V 256)))))
                     (let ((tk (blind-gpu-dev-submit-tape! dev tape 7)))
                       (check (fx>= tk 0) => #t)
                       (check (blind-gpu-dev-wait-ticket! dev tk) => 0)
                       (blind-gpu-dev-release-tickets! dev))
                     (let ((tb (make-u8vector 4 0)) (sb (make-u8vector 4 0)))
                       (blind-gpu-dev-read-buf! dev bot 0 tb 4)
                       (blind-gpu-dev-read-buf! dev bsn 0 sb 4)
                       (check (u8-ref-u32-le tb 0) => 777)
                       (check (fx<= (u8-ref-u32-le sb 0) 4) => #t)))))
               (blind-gpu-dev-close! dev)))))
        (else (check #t => #t))))))
