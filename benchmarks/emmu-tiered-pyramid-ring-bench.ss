;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple M2 Pro Metal 3 Tiered Q4_K/Q2_EMMU Pyramidal Mega-Wave Ring Benchmark
;;; (`benchmarks/emmu-tiered-pyramid-ring-bench.ss`, `ADR-0111` x `REQ-EMMU-68..71`):
;;;   Measures ALL 6 whole-layer levers compounded live on Apple M2 Pro Metal 3 GPU:
;;;     1. Live On-GPU `Q4_K -> Q2_EMMU` Cold-Tail Requantization (`12/128` hot Q4_K,
;;;        `116/128` cold Q2_EMMU, `-40%` model weight RAM, zero offline tools).
;;;     2. Flat Audit-Exact Q4_K (`B=4,096`) vs Flat Merkle vs Pyramidal Q4_K vs
;;;        Tiered Q4_K/Q2_EMMU Pyramidal x `0-ULP` Merkle (`50% / 75% / 87.5%`) x
;;;        Open `N=2`-Bank Disjoint Async Ring (`kont_metal_vpt_execute_megawave_ring`).

(import :tao3k/kontinuum/runtime/emmu-kv/tiered-pyramid-ring
        (only-in :tao3k/kontinuum/runtime/substrate-bridge/emmu-arena-runtime host-hw-ram-mb host-hw-available-ram-bytes))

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
          (let* ((idx  (fx+ (fx* r seq-len) p))
                 (sh?  (fx< p shared-len))
                 (tok  (if sh? (fx+ 100 p) (fx+ 10000 (fx* r 256) p)))
                 (seed (if sh? p idx)))
            (u32vector-set! toks idx tok)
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
    (displayln "=== ADR-0111 Live Apple M2 Pro Metal 3 Tiered Q4_K/Q2_EMMU Pyramidal Ring Benchmark ===")
    (displayln "Live Host RAM: " avail-mb " / " total-mb " MiB"))

  (let* ((L 16) (E 128) (H 512) (SF 256) (SHF 256) (K 4) (N-BANKS 2) (N-WAVES 4)
         (n-reqs 64) (seq-len 64) (B (fx* n-reqs seq-len))
         (eng (open-tiered-pyramid-ring-engine! L E H SF SHF B K N-BANKS 512 2048)))
    (unless (tiered-pyramid-ring-engine? eng)
      (error "open-tiered-pyramid-ring-engine! refused by live RAM admission"))

    (unwind-protect
      (let* ((x-log (make-f32vector (fx* B H) 0.0))
             (y-out (make-f32vector (fx* B H) 0.0))
             (toks  (make-u32vector B 0))
             (doms  (make-u32vector n-reqs 7))
             (pols  (make-u64vector n-reqs 101))
             (spine (make-u32vector (fxarithmetic-shift-right (fx+ B 31) 5) 0))
             (surp  (make-f32vector B 0.08))
             (ep    0)
             (base-wall-ms 0.0))

        ;; Warmup + Online GPU ExFold self-learning
        (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H 0)
        (execute-tiered-pyramid-megawave-ring!
          eng 2 N-BANKS x-log toks doms pols spine surp y-out n-reqs seq-len 0 L 7
          base-epoch: ep audit-exact?: #t merkle-compact?: #f online-exfold?: #t n-hot-experts: 12)
        (set! ep (fx+ ep 2))

        (displayln "\n--- 1. Full Q4_K Baseline & Audit-Exact Merkle Ring (4 Waves x 4,096 tok, N=2 Banks) ---")
        (for-each
          (lambda (cfg)
            (let* ((label  (car cfg))
                   (sh-len (cadr cfg))
                   (mk?    (caddr cfg))
                   (aud?   (cadddr cfg)))
              (u32vector-fill! spine 0)
              (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H sh-len)
              (let ((res (execute-tiered-pyramid-megawave-ring!
                           eng N-WAVES N-BANKS x-log toks doms pols spine surp y-out
                           n-reqs seq-len 0 L 7
                           base-epoch: ep shallow-layers: 4 mid-end-layer: 10
                           min-survival-bps: 2500 sink-tokens: 16 local-tail-tokens: 16
                           waves-fused: 4 group-cap: 256
                           bypass-tau-bps: (if aud? 0 3500) tau-fold-bps: (if aud? 0 2000)
                           merkle-compact?: mk? serpentine-slc?: #t ws-shuf?: #t
                           audit-exact?: aud? online-exfold?: #f n-hot-experts: 12)))
                (set! ep (fx+ ep N-WAVES))
                (let* ((w-per (/ (tpr-ring-exec-result-wall-ms res) (exact->inexact N-WAVES)))
                       (g-per (/ (tpr-ring-exec-result-total-gpu-ms res) (exact->inexact N-WAVES)))
                       (toks-s (tpr-ring-exec-result-eff-tok-per-sec res)))
                  (when (= base-wall-ms 0.0) (set! base-wall-ms w-per))
                  (displayln "  " label
                             ": B=" (tpr-ring-exec-result-b-logical res)
                             "->" (tpr-ring-exec-result-b-unique res)
                             "->deep=" (tpr-ring-exec-result-b-final-layer res)
                             " | Wall/wave=" (fmt2 w-per) " ms (" (fmt0 toks-s) " 16L tok/s, "
                             (fmt2 (/ base-wall-ms w-per)) "x)"
                             " | 40L_eq=" (fmt0 (* toks-s 0.4)) " tok/s"
                             " | GPU/wave=" (fmt2 g-per) " ms"
                             " | prot_byp=" (tpr-ring-exec-result-prot-bypasses res)
                             " nan=" (tpr-ring-exec-result-nan-count res))))))
          '(("Q4K_Flat_Audit_4096      " 0  #f #t)
            ("Q4K_Flat_Audit_Merkle87  " 56 #t #t)
            ("Q4K_Pyramid_Uncompacted  " 0  #f #f)))

        ;; Live On-GPU Q4_K -> Q2_EMMU Cold-Tail Requantization (12 hot Q4_K, 116 cold Q2_EMMU)
        (let ((rq (requant-tiered-vpt-cold-to-q2! eng 12)))
          (displayln "\n--- 2. On-GPU Live Cold-Tail Q4_K -> Q2_EMMU Requantizer (12/128 Hot Q4_K) ---")
          (displayln "  GPU Requant Time (384 matrices): " (fmt2 (tpr-requant-report-gpu-ms rq)) " ms"
                     " | Full Q4_K=" (fmt2 (/ (exact->inexact (tpr-requant-report-full-q4k-bytes rq)) 1048576.0)) " MiB"
                     " -> Tiered=" (fmt2 (/ (exact->inexact (tpr-requant-report-tiered-bytes rq)) 1048576.0)) " MiB"
                     " (-" (fmt2 (tpr-requant-report-ram-savings-pct rq)) "% Weight RAM!)"))

        (displayln "\n--- 3. Tiered Q4_K/Q2_EMMU Pyramidal Mega-Wave x 0-ULP Merkle x Open 2-Bank Ring ---")
        (for-each
          (lambda (cfg)
            (let* ((label  (car cfg))
                   (sh-len (cadr cfg))
                   (mk?    (caddr cfg)))
              (u32vector-fill! spine 0)
              (build-cohort! x-log toks doms pols spine surp n-reqs seq-len H sh-len)
              (let ((res (execute-tiered-pyramid-megawave-ring!
                           eng N-WAVES N-BANKS x-log toks doms pols spine surp y-out
                           n-reqs seq-len 0 L 7
                           base-epoch: ep shallow-layers: 4 mid-end-layer: 10
                           min-survival-bps: 2500 sink-tokens: 16 local-tail-tokens: 16
                           waves-fused: 4 group-cap: 256
                           bypass-tau-bps: 3500 tau-fold-bps: 2000
                           merkle-compact?: mk? serpentine-slc?: #t ws-shuf?: #t
                           audit-exact?: #f online-exfold?: #f n-hot-experts: 12)))
                (set! ep (fx+ ep N-WAVES))
                (let* ((w-per (/ (tpr-ring-exec-result-wall-ms res) (exact->inexact N-WAVES)))
                       (g-per (/ (tpr-ring-exec-result-total-gpu-ms res) (exact->inexact N-WAVES)))
                       (toks-s (tpr-ring-exec-result-eff-tok-per-sec res)))
                  (displayln "  " label
                             ": B=" (tpr-ring-exec-result-b-logical res)
                             "->" (tpr-ring-exec-result-b-unique res)
                             "->deep=" (tpr-ring-exec-result-b-final-layer res)
                             " | Wall/wave=" (fmt2 w-per) " ms (" (fmt0 toks-s) " 16L tok/s, "
                             (fmt2 (/ base-wall-ms w-per)) "x)"
                             " | 40L_eq=" (fmt0 (* toks-s 0.4)) " tok/s"
                             " | GPU/wave=" (fmt2 g-per) " ms"
                             " | prot_byp=" (tpr-ring-exec-result-prot-bypasses res)
                             " nan=" (tpr-ring-exec-result-nan-count res))))))
          '(("Tiered_Q2_Pyramid_Uncomp " 0  #f)
            ("Tiered_Q2_Pyramid_Mk50   " 32 #t)
            ("Tiered_Q2_Pyramid_Mk75   " 48 #t)
            ("Tiered_Q2_Pyramid_Mk87   " 56 #t)))
        (displayln "TIERED_PYRAMID_RING_BENCH_OK"))
      (close-tiered-pyramid-ring-engine! eng))))
