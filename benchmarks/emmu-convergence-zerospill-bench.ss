;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Apple Silicon Metal 3 Roofline Benchmark for ADR-0112:
;;;   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
;;;   x Zero-Spill Paired-AMX x Compact FP16 Activation Pipe x Autonomous Single-CB
;;;   VPT Migration x Open N-Bank Disjoint Mega-Wave Ring (`16L x 128E, 4096 tok`).

(import :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave)

(export main)

(def (fmt2 x)
  (let* ((v (inexact->exact (round (* x 100.0))))
         (i (quotient v 100))
         (f (abs (remainder v 100))))
    (string-append (number->string i) "." (if (< f 10) "0" "") (number->string f))))

(def (fmt0 x)
  (number->string (inexact->exact (round x))))

(def (mk-bench-wave n-reqs seq-len hdim shared-len)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 7))
         (seals (make-u64vector n-reqs #xFEED0112))
         (words (quotient (+ b-log 31) 32))
         (spine (make-u32vector words 0))
         (surp  (make-f32vector b-log 0.08)))
    (let loop-r ((r 0))
      (when (< r n-reqs)
        (let loop-t ((t 0))
          (when (< t seq-len)
            (let* ((idx (+ (* r seq-len) t))
                   (tid (if (< t shared-len) (+ 10 t) (+ 20000 (* r 512) t)))
                   (is-prot (or (< t 4) (= (modulo t 64) 0))))
              (u32vector-set! toks idx tid)
              (when is-prot
                (let ((w (arithmetic-shift idx -5))
                      (b (bitwise-and idx 31)))
                  (u32vector-set! spine w
                    (bitwise-ior (u32vector-ref spine w) (arithmetic-shift 1 b)))))
              (f32vector-set! surp idx (if is-prot 0.95 0.05))
              (let loop-d ((d 0))
                (when (< d hdim)
                  (f32vector-set! x (+ (* idx hdim) d)
                    (* 0.04 (sin (+ (* 0.11 tid) (* 0.05 d)))))
                  (loop-d (+ d 1)))))
            (loop-t (+ t 1))))
        (loop-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def (run-regime label eng x toks doms seals spine surp n-reqs seq-len n-layers epoch pol hetero?)
  (execute-convergence-zerospill-wave-ring!
   eng x toks doms seals spine surp n-reqs seq-len 0 n-layers 7 epoch pol)
  (let* ((res (if hetero?
                  (execute-whole-layer-hetero-convergence-wave!
                   eng x toks doms seals spine surp n-reqs seq-len 0 n-layers 7 (+ epoch 10) pol)
                  (execute-convergence-zerospill-wave-ring!
                   eng x toks doms seals spine surp n-reqs seq-len 0 n-layers 7 (+ epoch 10) pol)))
         (n-waves (cdr (assq 'n-waves (plan-convergence-zerospill-wave pol 1024 n-layers 512 7))))
         (wall-w  (/ (cdr (assq 'wall-ms res)) n-waves))
         (gpu-w   (/ (cdr (assq 'total-gpu-ms res)) n-waves))
         (tps     (cdr (assq 'eff-tok-per-sec res)))
         (bu      (cdr (assq 'b-unique res)))
         (bf      (cdr (assq 'b-final-layer res)))
         (pyr?    (cdr (assq 'pyramid-active res)))
         (pb      (cdr (assq 'prot-bypasses res)))
         (nc      (cdr (assq 'nan-count res)))
         (sav-mb  (cdr (assq 'saved-act-mib res))))
    (displayln label " | B_u=" bu "->" bf " pyr=" (if pyr? "Y" "N")
               " | Wall/w=" (fmt2 wall-w) "ms GPU/w=" (fmt2 gpu-w) "ms"
               " | 16L=" (fmt0 tps) " tok/s (40L_eq=" (fmt0 (* tps (/ 16.0 40.0))) ")"
               " | actSave=" (fmt2 sav-mb) "MiB | pb=" pb " nan=" nc)
    res))

(def (main)
  (let* ((n-layers 16) (n-experts 128) (hdim 512) (sffn 256) (shffn 128)
         (n-reqs 32) (seq-len 128) (b-log (* n-reqs seq-len))
         (pol-base (make-convergence-zerospill-wave-policy
                    n-waves: 4 n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                    n-hot-experts: 12 min-hot-floor: 8
                    audit-exact?: #t enable-merkle?: #f
                    enable-decoupled-dag?: #f enable-par-zerospill?: #f enable-compact-act?: #f
                    ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-a111-mk75 (make-convergence-zerospill-wave-policy
                         n-waves: 4 n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                         n-hot-experts: 12 min-hot-floor: 8
                         enable-decoupled-dag?: #f enable-par-zerospill?: #f
                         enable-compact-act?: #f enable-adaptive-crossover?: #f
                         conv-skip-tau-bps: 0
                         ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-a112-mk75 (make-convergence-zerospill-wave-policy
                         n-waves: 4 n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                         n-hot-experts: 12 min-hot-floor: 8
                         min-pyramid-b-uniq: 768 conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                         ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-a112-mk87 (make-convergence-zerospill-wave-policy
                         n-waves: 4 n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                         n-hot-experts: 12 min-hot-floor: 8
                         min-pyramid-b-uniq: 768 conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                         ram-budget-mib: 640 min-headroom-mib: 1024))
         (pol-a112-aud (make-convergence-zerospill-wave-policy
                        n-waves: 4 n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                        n-hot-experts: 12 min-hot-floor: 8
                        audit-exact?: #t enable-merkle?: #t
                        ram-budget-mib: 640 min-headroom-mib: 1024))
         (eng (open-convergence-zerospill-wave-engine
               n-layers n-experts hdim sffn shffn b-log 4 pol-a112-mk75)))
    (dynamic-wind
      void
      (lambda ()
        (displayln "=== ADR-0112 Live M2 Pro Metal 3 11-Lever Roofline (16L x 128E, H=512, F=256, 4x4096 tok, N=2 Banks) ===")
        (let-values (((x0 t0 d0 s0 sp0 sr0) (mk-bench-wave n-reqs seq-len hdim 0))
                     ((x75 t75 d75 s75 sp75 sr75) (mk-bench-wave n-reqs seq-len hdim 96))
                     ((x87 t87 d87 s87 sp87 sr87) (mk-bench-wave n-reqs seq-len hdim 112)))
          (run-regime "1_Q4K_Flat_Audit_4096      " eng x0 t0 d0 s0 sp0 sr0 n-reqs seq-len n-layers 100 pol-base #f)
          (run-regime "2_ADR0112_Audit_ZeroSpill87" eng x87 t87 d87 s87 sp87 sr87 n-reqs seq-len n-layers 200 pol-a112-aud #f)
          (let ((mig (migrate-cold-tail-online! eng pol-a112-mk75)))
            (displayln "Single-CB On-GPU Cold Migration (REQ-EMMU-72): "
                       (fmt2 (cdr (assq 'single-cb-gpu-ms mig))) " ms | migrated="
                       (cdr (assq 'migrated-experts mig)) " experts | Weight RAM: "
                       (fmt2 (/ (cdr (assq 'full-q4k-bytes mig)) 1048576.0)) " -> "
                       (fmt2 (/ (cdr (assq 'tiered-bytes mig)) 1048576.0)) " MiB (-"
                       (fmt2 (cdr (assq 'ram-savings-pct mig))) "%)"))
          (run-regime "3_ADR0111_Ref_Pyr_Mk75     " eng x75 t75 d75 s75 sp75 sr75 n-reqs seq-len n-layers 300 pol-a111-mk75 #f)
          (run-regime "4_ADR0111_Cliff_Pyr_Mk87   " eng x87 t87 d87 s87 sp87 sr87 n-reqs seq-len n-layers 400 pol-a111-mk75 #f)
          (run-regime "5_ADR0112_11Lever_Pyr_Mk75 " eng x75 t75 d75 s75 sp75 sr75 n-reqs seq-len n-layers 500 pol-a112-mk75 #f)
          (run-regime "6_ADR0112_11Lever_Adp_Mk87 " eng x87 t87 d87 s87 sp87 sr87 n-reqs seq-len n-layers 600 pol-a112-mk87 #f)
          (run-regime "7_ADR0112_Hetero_E2E_Mk87  " eng x87 t87 d87 s87 sp87 sr87 n-reqs seq-len n-layers 700 pol-a112-mk87 #t)
          (let ((pol-a112-mk87-pyr (make-convergence-zerospill-wave-policy
                                    n-waves: 4 n-banks: 2 shallow-layers: 4 mid-end-layer: 8
                                    n-hot-experts: 12 min-hot-floor: 8
                                    min-pyramid-b-uniq: 512 conv-skip-tau-bps: 2500 conv-max-skip-streak: 2
                                    ram-budget-mib: 640 min-headroom-mib: 1024)))
            (run-regime "8_ADR0112_11Lever_Pyr_Mk87 " eng x87 t87 d87 s87 sp87 sr87 n-reqs seq-len n-layers 800 pol-a112-mk87-pyr #f)))
        (displayln "CONVERGENCE_ZEROSPILL_BENCH_OK"))
      (lambda ()
        (close-convergence-zerospill-wave-engine! eng)))))
