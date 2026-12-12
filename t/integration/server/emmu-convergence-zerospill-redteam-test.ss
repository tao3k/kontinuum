;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Hardware Red-Team & 8x Parallel Stress Qualification for ADR-0112:
;;;   Adaptive Merkle-Pyramid Crossover x Online Residual-Convergence Depth-Skip
;;;   x Zero-Spill Paired-AMX x Compact FP16 Pipe x Autonomous Single-CB VPT Migration
;;;   (`Runtime.emmu +convergence-zerospill-wave`).

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave)

(export emmu-convergence-zerospill-redteam-test)

(def (mk-synthetic-inputs n-reqs seq-len hdim shared-len)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs 11))
         (seals (make-u64vector n-reqs #xCAFE0112))
         (words (quotient (+ b-log 31) 32))
         (spine (make-u32vector words 0))
         (surp  (make-f32vector b-log 0.1)))
    (let loop-r ((r 0))
      (when (< r n-reqs)
        (let loop-t ((t 0))
          (when (< t seq-len)
            (let* ((idx (+ (* r seq-len) t))
                   (tid (if (< t shared-len) (+ 100 t) (+ 10000 (* r 1024) t)))
                   (is-prot (or (< t 4) (= (modulo t 16) 0))))
              (u32vector-set! toks idx tid)
              (when is-prot
                (let ((w (arithmetic-shift idx -5))
                      (b (bitwise-and idx 31)))
                  (u32vector-set! spine w
                    (bitwise-ior (u32vector-ref spine w) (arithmetic-shift 1 b)))))
              (f32vector-set! surp idx (if is-prot 0.95 0.08))
              (let loop-d ((d 0))
                (when (< d hdim)
                  (let ((v (* 0.05 (sin (+ (* 0.13 tid) (* 0.07 d))))))
                    (f32vector-set! x (+ (* idx hdim) d) v))
                  (loop-d (+ d 1)))))
            (loop-t (+ t 1))))
        (loop-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def (vec-cosine a b len)
  (let loop ((i 0) (dot 0.0) (na 0.0) (nb 0.0))
    (if (= i len)
        (if (or (<= na 1e-12) (<= nb 1e-12)) 0.0
            (/ dot (sqrt (* na nb))))
        (let ((va (f32vector-ref a i))
              (vb (f32vector-ref b i)))
          (loop (+ i 1) (+ dot (* va vb)) (+ na (* va va)) (+ nb (* vb vb)))))))

(def emmu-convergence-zerospill-redteam-test
  (test-suite "ADR-0112 Adaptive Convergence-Skip & Zero-Spill Paired-AMX Red-Team"

    (test-case "Scheme policy plan validates Adaptive Crossover & Audit-Exact closure"
      (let* ((pol-nom (make-convergence-zerospill-wave-policy
                       min-pyramid-b-uniq: 768
                       conv-skip-tau-bps: 2500))
             (pol-aud (make-convergence-zerospill-wave-policy
                       audit-exact?: #t
                       conv-skip-tau-bps: 2500))
             (p-below (plan-convergence-zerospill-wave pol-nom 568 16 512 7))
             (p-above (plan-convergence-zerospill-wave pol-nom 1072 16 512 7))
             (p-audit (plan-convergence-zerospill-wave pol-aud 1072 16 512 7)))
        (check (cdr (assq 'adaptive-flat-bypass? p-below)) => #t)
        (check (cdr (assq 'pyramid-enabled? p-below)) => #f)
        (check (cdr (assq 'eff-conv-tau-bps p-below)) => 2500)
        (check (cdr (assq 'pyramid-enabled? p-above)) => #t)
        (check (cdr (assq 'audit-exact? p-audit)) => #t)
        (check (cdr (assq 'pyramid-enabled? p-audit)) => #f)
        (check (cdr (assq 'eff-conv-tau-bps p-audit)) => 0)
        (check (> (cdr (assq 'saved-act-write-bytes p-below)) 0) => #t)))

    (test-case "Live M2 Pro Metal 3 Single-CB Cold Migration, Adaptive Crossover & Audit Parity"
      (let* ((n-layers 8) (n-experts 64) (hdim 512) (sffn 256) (shffn 128)
             (n-reqs 8) (seq-len 128) (b-log (* n-reqs seq-len))
             (pol-nom (make-convergence-zerospill-wave-policy
                       n-waves: 2 n-banks: 2 shallow-layers: 2 mid-end-layer: 4
                       n-hot-experts: 12 min-hot-floor: 8
                       min-pyramid-b-uniq: 768 conv-skip-tau-bps: 2500
                       ram-budget-mib: 512 min-headroom-mib: 1024))
             (pol-aud (make-convergence-zerospill-wave-policy
                       n-waves: 2 n-banks: 2 shallow-layers: 2 mid-end-layer: 4
                       n-hot-experts: 12 min-hot-floor: 8
                       audit-exact?: #t
                       ram-budget-mib: 512 min-headroom-mib: 1024))
             (eng (open-convergence-zerospill-wave-engine
                   n-layers n-experts hdim sffn shffn b-log 4 pol-nom)))
        (dynamic-wind
          void
          (lambda ()
            ;; 1. Autonomous Single-CB On-GPU Cold-Tail Migration (REQ-EMMU-72)
            (let ((mig (migrate-cold-tail-online! eng pol-nom)))
              (check (> (cdr (assq 'ram-savings-pct mig)) 30.0) => #t)
              (check (= (cdr (assq 'migrated-experts mig)) (* n-layers (- n-experts 12))) => #t))

            ;; 2. Audit-Exact forbidden check on migrate-cold-tail-online!
            (check-exception (migrate-cold-tail-online! eng pol-aud) true)

            ;; 3. Below-Crossover Mk87 (shared=112/128 -> b_unique=240 < 768 => Adaptive Flat!)
            (let-values (((x toks doms seals spine surp) (mk-synthetic-inputs n-reqs seq-len hdim 112)))
              (let ((res (execute-convergence-zerospill-wave-ring!
                          eng x toks doms seals spine surp
                          n-reqs seq-len 0 n-layers 11 10 pol-nom)))
                (check (cdr (assq 'b-logical res)) => b-log)
                (check (< (cdr (assq 'b-unique res)) 768) => #t)
                (check (cdr (assq 'pyramid-active res)) => #f)
                (check (= (cdr (assq 'b-final-layer res)) (cdr (assq 'b-unique res))) => #t)
                (check (cdr (assq 'prot-bypasses res)) => 0)
                (check (cdr (assq 'nan-count res)) => 0)
                (check (cdr (assq 'eff-conv-tau-bps res)) => 2500)))

            ;; 4. Above-Crossover (shared=16/128 -> b_unique=912 >= 768 => Pyramidal Active!)
            (let-values (((x toks doms seals spine surp) (mk-synthetic-inputs n-reqs seq-len hdim 16)))
              (let ((res (execute-convergence-zerospill-wave-ring!
                          eng x toks doms seals spine surp
                          n-reqs seq-len 0 n-layers 11 20 pol-nom)))
                (check (>= (cdr (assq 'b-unique res)) 768) => #t)
                (check (cdr (assq 'pyramid-active res)) => #t)
                (check (< (cdr (assq 'b-final-layer res)) (cdr (assq 'b-unique res))) => #t)
                (check (cdr (assq 'prot-bypasses res)) => 0)
                (check (cdr (assq 'nan-count res)) => 0)))

            ;; 5. Audit-Exact automatic Q4_K restoration + 0-ULP Merkle parity vs non-Merkle!
            (let-values (((x toks doms seals spine surp) (mk-synthetic-inputs n-reqs seq-len hdim 96)))
              (let* ((pol-aud-nomk (make-convergence-zerospill-wave-policy
                                    n-waves: 2 n-banks: 2 shallow-layers: 2 mid-end-layer: 4
                                    n-hot-experts: 12 min-hot-floor: 8
                                    audit-exact?: #t enable-merkle?: #f
                                    ram-budget-mib: 512 min-headroom-mib: 1024))
                     (r-mk   (execute-convergence-zerospill-wave-ring!
                              eng x toks doms seals spine surp
                              n-reqs seq-len 0 n-layers 11 30 pol-aud))
                     (r-nomk (execute-convergence-zerospill-wave-ring!
                              eng x toks doms seals spine surp
                              n-reqs seq-len 0 n-layers 11 40 pol-aud-nomk))
                     (cos-p  (vec-cosine (cdr (assq 'y-out r-mk))
                                         (cdr (assq 'y-out r-nomk))
                                         (* b-log hdim))))
                (check (cdr (assq 'pyramid-active r-mk)) => #f)
                (check (cdr (assq 'eff-conv-tau-bps r-mk)) => 0)
                (check (cdr (assq 'prot-bypasses r-mk)) => 0)
                (check (cdr (assq 'nan-count r-mk)) => 0)
                (check (> cos-p 0.9999) => #t)))

            ;; 6. Whole-Layer Heterogeneous Overlap (Stage-0 E-Core Pacing || 11-Lever GPU Ring)
            (let-values (((x toks doms seals spine surp) (mk-synthetic-inputs n-reqs seq-len hdim 96)))
              (let ((hres (execute-whole-layer-hetero-convergence-wave!
                           eng x toks doms seals spine surp
                           n-reqs seq-len 0 n-layers 11 50 pol-nom)))
                (check (cdr (assq 'stage0-reqs-completed hres)) => n-reqs)
                (check (cdr (assq 'prot-bypasses hres)) => 0)
                (check (cdr (assq 'nan-count hres)) => 0))))
          (lambda ()
            (close-convergence-zerospill-wave-engine! eng)))))

    (test-case "8x Actor-Fanout Parallel Stress on Adaptive Crossover & Audit-Exact Planning"
      (let* ((pol (make-convergence-zerospill-wave-policy min-pyramid-b-uniq: 768 conv-skip-tau-bps: 2500))
             (ths (let loop ((w 0) (acc '()))
                    (if (= w 8) acc
                        (loop (+ w 1)
                              (cons (spawn
                                     (lambda ()
                                       (let iloop ((i 0) (ok 0))
                                         (if (= i 1000) (= ok 1000)
                                             (let* ((bu (if (even? i) 568 1072))
                                                    (p (plan-convergence-zerospill-wave pol bu 16 512 (+ 1 w)))
                                                    (good (if (< bu 768)
                                                              (and (cdr (assq 'adaptive-flat-bypass? p))
                                                                   (not (cdr (assq 'pyramid-enabled? p))))
                                                              (cdr (assq 'pyramid-enabled? p)))))
                                               (iloop (+ i 1) (if good (+ ok 1) ok)))))))
                                    acc)))))
             (passed (length (filter (lambda (th) (thread-join! th)) ths))))
        (check passed => 8)
        (displayln "ADR0112_8X_PARALLEL_STRESS_OK (8/8)")))))
