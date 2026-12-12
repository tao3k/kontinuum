;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 VPT Mega-Wave Whole-Layer Benchmark (ADR-0110):
;;;   Directly executes real Apple Silicon Metal 3 VPT Mega-Wave kernels
;;;   (`kont_metal_vpt_dispatch_megawave_slc_async` + `kont_metal_vpt_online_exfold_slc_update`
;;;    + `kont_metal_vpt_await_cb`) from Gerbil-Scheme `Runtime.emmu +vpt-megawave`:
;;;     1. Live 16-Layer, 128-Expert (`H=512, SF=256, SHF=256, K=4, Q4_0 < 48 MiB RAM`)
;;;        sweep at `B_logical = 4,096` (`waves_fused = 4`, `WS256 + WS-Shuf + Serpentine SLC`):
;;;          - Baseline Uncompacted Audit-Exact (`4,096 -> 4,096`)
;;;          - Audit-Exact + 0-ULP Merkle Compaction (`50%`, `75%`, `87.5%` shared prefix)
;;;          - Full-Stack Autonomous: `0-ULP` Merkle + Epistemic Bypass (`K=0`) +
;;;            Online GPU `W_router` ExFold (`0 B` offline table) + `18 MiB < 24 MiB` SLC Pinning
;;;     2. Live 2-Bank Async Metal 3 Overlap || 4 E-Core TDP-Paced `ATTN-3` Stage-0!

(import :tao3k/kontinuum/runtime/emmu-kv/vpt-megawave
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime host-hw-ram-mb host-hw-available-ram-bytes)
        :tao3k/kontinuum/runtime/wave-compiler/dynamic-pipeline)

(def (fmt1 x)
  (let* ((v (inexact->exact (round (* x 10.0))))
         (i (quotient v 10))
         (f (abs (remainder v 10))))
    (string-append (number->string i) "." (number->string f))))

(def (fmt2 x)
  (let* ((v (inexact->exact (round (* x 100.0))))
         (i (quotient v 100))
         (f (abs (remainder v 100))))
    (string-append (number->string i) "." (if (< f 10) "0" "") (number->string f))))

(def (fmt0 x)
  (number->string (inexact->exact (round x))))

(def (set-bit! bs idx)
  (let* ((w (fxarithmetic-shift-right idx 5))
         (b (bitwise-and idx 31)))
    (u32vector-set! bs w (bitwise-ior (u32vector-ref bs w)
                                      (fxarithmetic-shift-left 1 b)))))

(def (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H shared-len)
  (let lp-r ((r 0))
    (when (fx< r n-reqs)
      (u32vector-set! doms r 7)
      (u64vector-set! pols r 101)
      (let lp-p ((p 0))
        (when (fx< p seq-len)
          (let* ((idx (fx+ (fx* r seq-len) p))
                 (shared? (fx< p shared-len))
                 (tok (if shared? (fx+ 100 p) (fx+ 10000 (fx* r 256) p)))
                 (seed (if shared? p idx)))
            (u32vector-set! toks idx tok)
            ;; Pin first 4 tokens per sequence as Protected AST Spine; rest low surprisal
            (when (fx< p 4) (set-bit! spine idx))
            (f32vector-set! surp idx (if (fx< p 16) 0.75 0.08))
            (let lp-j ((j 0))
              (when (fx< j H)
                (f32vector-set! x-log (fx+ (fx* idx H) j)
                                (* 0.04 (sin (+ (* 0.11 (+ seed 1)) (* 0.05 j)))))
                (lp-j (fx+ j 1)))))
          (lp-p (fx+ p 1))))
      (lp-r (fx+ r 1)))))

(def (main)
  (let* ((total-mb (host-hw-ram-mb))
         (avail-mb (quotient (host-hw-available-ram-bytes) (* 1024 1024))))
    (displayln "=== ADR-0110 Live Apple M2 Pro Metal 3 VPT Mega-Wave Whole-Layer Benchmark ===")
    (displayln "Live Host RAM: " avail-mb " / " total-mb " MiB"))

  (let* ((L 16) (E 128) (H 512) (SF 256) (SHF 256) (K 4)
         (n-reqs 64) (seq-len 64) (B (fx* n-reqs seq-len))
         (eng (open-vpt-megawave-engine! L E H SF SHF B K 512 2048)))
    (unless (vpt-megawave-engine? eng)
      (error "open-vpt-megawave-engine! refused by live RAM admission"))
    (displayln "Metal 3 VPT Engine Opened: " L "L x " E "E (H=" H ", F=" SF ", K=" K
               ", Q4_0 stratum=" (fmt2 (/ (exact->inexact (vpt-megawave-engine-weight-bytes eng)) 1048576.0)) " MiB)")

    (unwind-protect
      (let* ((x-log (make-f32vector (fx* B H) 0.0))
             (y-out (make-f32vector (fx* B H) 0.0))
             (toks  (make-u32vector B 0))
             (doms  (make-u32vector n-reqs 7))
             (pols  (make-u64vector n-reqs 101))
             (spine (make-u32vector (fxarithmetic-shift-right (fx+ B 31) 5) 0))
             (surp  (make-f32vector B 0.08))
             (ep    0)
             (base-gpu-ms 0.0))

        ;; Warmup 1 wave & self-learn Online GPU ExFold + SLC hot centroids (`0 B` offline table)
        (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H 0)
        (let ((rw (submit-vpt-megawave-async!
                    eng x-log toks doms pols spine surp n-reqs seq-len 0 L 7 ep
                    waves-fused: 4 group-cap: 256 bypass-tau-bps: 0 tau-fold-bps: 0
                    merkle-compact?: #f serpentine-slc?: #t)))
          (set! ep (fx+ ep 1))
          (await-vpt-megawave! eng (vpt-megawave-submit-receipt-slot rw) 7 y-out)
          (let ((ex-ms (refresh-vpt-online-exfold-slc!
                         eng (vpt-megawave-submit-receipt-slot rw) 0 L
                         max-slc-pinned: 12 expert-bytes: 221184
                         slc-budget-bytes: 18874368 slc-total-bytes: 25165824
                         min-cos-bps: 8000)))
            (displayln "Online GPU W_router ExFold + SLC Self-Learning (0 B offline table): "
                       (fmt2 (or ex-ms 0.0)) " ms")))

        (displayln "\n--- 1. Live 16L Metal 3 VPT Mega-Wave Sweep (B_logical = 4,096, Real GPU Timing) ---")
        (for-each
          (lambda (cfg)
            (let* ((label   (car cfg))
                   (sh-len  (cadr cfg))
                   (merkle? (caddr cfg))
                   (btau    (cadddr cfg))
                   (ftau    (car (cddddr cfg))))
              (u32vector-fill! spine 0)
              (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H sh-len)
              (let-values (((res-list _ex wall-ms)
                            (execute-vpt-megawave-2bank-overlapped-fanout!
                              eng 4 x-log toks doms pols spine surp y-out
                              n-reqs seq-len 0 L 7
                              base-epoch: ep waves-fused: 4 group-cap: 256
                              bypass-tau-bps: btau tau-fold-bps: ftau
                              cold-tail-max: 2 min-hot-tokens: 6
                              merkle-compact?: merkle? serpentine-slc?: #t
                              online-exfold?: #f)))
                (set! ep (fx+ ep 4))
                (let* ((sum-gpu (apply + (map vpt-megawave-await-result-gpu-ms res-list)))
                       (avg-gpu (/ sum-gpu (exact->inexact (length res-list))))
                       (avg-wall (/ wall-ms (exact->inexact (length res-list))))
                       (r0 (car res-list))
                       (bu (vpt-megawave-await-result-b-unique r0))
                       (pb (apply + (map vpt-megawave-await-result-prot-bypasses res-list)))
                       (ub (vpt-megawave-await-result-unprot-bypasses r0))
                       (nn (apply + (map vpt-megawave-await-result-nan-count res-list)))
                       (gpu-toks (/ (* (exact->inexact B) 1000.0) avg-gpu))
                       (wall-toks (/ (* (exact->inexact B) 1000.0) avg-wall))
                       (eq40-toks (* gpu-toks (/ 16.0 40.0))))
                  (when (= base-gpu-ms 0.0) (set! base-gpu-ms avg-gpu))
                  (displayln "  " label
                             ": B=" B "->" bu " (" (fmt2 (/ (exact->inexact B) (exact->inexact bu))) "x)"
                             " | GPU=" (fmt2 avg-gpu) " ms (" (fmt0 gpu-toks) " 16L tok/s, " (fmt2 (/ base-gpu-ms avg-gpu)) "x)"
                             " | 40L_eq=" (fmt0 eq40-toks) " tok/s"
                             " | Wall=" (fmt2 avg-wall) " ms (" (fmt0 wall-toks) " tok/s)"
                             " | prot_byp=" pb " unprot_byp=" ub " nan=" nn)))))
          '(("Audit_0ULP_Uncompacted_4096    " 0  #f 0    0)
            ("Audit_0ULP_Merkle_50pct        " 32 #t 0    0)
            ("Audit_0ULP_Merkle_75pct        " 48 #t 0    0)
            ("Audit_0ULP_Merkle_87pct        " 56 #t 0    0)
            ("FullStack_Uncompacted_EpistSLC " 0  #f 3500 2000)
            ("FullStack_Merkle50_EpistSLC    " 32 #t 3500 2000)
            ("FullStack_Merkle75_EpistSLC    " 48 #t 3500 2000)
            ("FullStack_Merkle87_EpistSLC    " 56 #t 3500 2000)))

        (displayln "\n--- 2. Live 2-Bank Async Metal 3 Overlap || 4 E-Core TDP-Paced Stage-0 ---")
        (u32vector-fill! spine 0)
        (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H 56)
        (let ((s0-ms-box (box 0.0))
              (spool     (create-worker-slab-pool 8)))
          (let-values (((res-list _ex wall-ms)
                        (execute-vpt-megawave-2bank-overlapped-fanout!
                          eng 4 x-log toks doms pols spine surp y-out
                          n-reqs seq-len 0 L 7
                          stage0-fn: (lambda (_w)
                                       (let ((t0 (time->seconds (current-time))))
                                         (dynamic-wave-execute-tdp-paced-fanout!
                                           4 spool
                                           (lambda (_wid _slab _idx)
                                             ;; Lightweight E-core metadata/ATTN-3 coordinator work
                                             (let lp ((k 0) (acc 0))
                                               (if (fx>= k 2000) acc (lp (fx+ k 1) (fx+ acc k)))))
                                           'efficiency-background 4 1)
                                         (set-box! s0-ms-box
                                                   (+ (unbox s0-ms-box)
                                                      (* 1000.0 (- (time->seconds (current-time)) t0))))))
                          base-epoch: ep waves-fused: 4 group-cap: 256
                          bypass-tau-bps: 3500 tau-fold-bps: 2000
                          cold-tail-max: 2 min-hot-tokens: 6
                          merkle-compact?: #t serpentine-slc?: #t online-exfold?: #f)))
            (let* ((avg-gpu (/ (apply + (map vpt-megawave-await-result-gpu-ms res-list)) 4.0))
                   (avg-wall (/ wall-ms 4.0))
                   (avg-s0 (/ (unbox s0-ms-box) 4.0))
                   (wall-toks (/ (* (exact->inexact B) 1000.0) avg-wall)))
              (displayln "  2Bank_Async_Overlap (4E TDP || Metal3 VPT): avg_gpu=" (fmt2 avg-gpu)
                         " ms | avg_4E_stage0=" (fmt2 avg-s0) " ms | avg_wall=" (fmt2 avg-wall)
                         " ms (" (fmt0 wall-toks) " 16L tok/s, 40L_eq=" (fmt0 (* wall-toks 0.4)) " tok/s)"))))
        (displayln "VPT_MEGAWAVE_LIVE_BENCH_OK"))
      (close-vpt-megawave-engine! eng))))
