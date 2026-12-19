;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Hardware Red-Team & 8x Actor-Fanout Parallel Stress Test for ADR-0113:
;;;   Unified End-to-End Whole-Layer Pipeline Fusion:
;;;   ADR-0112 11-Lever Metal 3 MoE Ring x Causal Leaf-Tail Extraction x
;;;   ARM64 I8MM Active-Subspace Q6_K Sparse LM-Head x Surgical CEGAR Clean-Slot Freeze.

(import :std/test
        :tao3k/kontinuum/runtime/emmu-kv/convergence-zerospill-wave
        :tao3k/kontinuum/runtime/emmu-kv/unified-end-to-end-wave)

(export emmu-unified-e2e-redteam-test)

(def (mk-e2e-inputs n-reqs seq-len hdim shared-len dom)
  (let* ((b-log (* n-reqs seq-len))
         (x     (make-f32vector (* b-log hdim) 0.0))
         (toks  (make-u32vector b-log 0))
         (doms  (make-u32vector n-reqs dom))
         (seals (make-u64vector n-reqs #xBEEF0113))
         (words (quotient (+ b-log 31) 32))
         (spine (make-u32vector words 0))
         (surp  (make-f32vector b-log 0.08)))
    (let loop-r ((r 0))
      (when (< r n-reqs)
        (let loop-t ((t 0))
          (when (< t seq-len)
            (let* ((idx (+ (* r seq-len) t))
                   (tid (if (< t shared-len) (+ 50 t) (+ 15000 (* r 512) t)))
                   (is-prot (< t 4)))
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
                    (* 0.06 (sin (+ (* 0.17 tid) (* 0.09 d)))))
                  (loop-d (+ d 1)))))
            (loop-t (+ t 1))))
        (loop-r (+ r 1))))
    (values x toks doms seals spine surp)))

(def emmu-unified-e2e-redteam-test
  (test-suite "ADR-0113 Unified End-to-End Whole-Layer Pipeline Red-Team"

    (test-case "Subspace union coalescing, empty fail-closed, and compound cut planning"
      (let* ((u (coalesce-active-subspace-union '((17 3 9 3) (9 25 1 17)) 16384))
             (pol (make-unified-e2e-wave-policy vocab-size: 16384 hidden-dim: 512 max-reqs: 32 max-cands: 512))
             (plan (plan-unified-e2e-wave pol 32 128 256 7)))
        (check (u32vector->list u) => '(1 3 9 17 25))
        (check-exception (coalesce-active-subspace-union '(() ()) 16384) true)
        (check-exception (coalesce-active-subspace-union '((99999)) 16384) true)
        (check (cdr (assq 'leaf-tail-cut-x plan)) => 128)
        (check (> (cdr (assq 'compound-lmhead-cut-x plan)) 8000.0) => #t)))

    (test-case "Live M2 Pro Metal 3 MoE + ARM64 I8MM Sparse Q6_K LM-Head + CEGAR Clean-Slot Freeze"
      (let* ((n-layers 4) (n-experts 32) (hdim 512) (sffn 256) (shffn 128)
             (n-reqs 8) (seq-len 64) (b-log (* n-reqs seq-len))
             (vocab 4096)
             (pol-bb (make-convergence-zerospill-wave-policy
                      n-waves: 2 n-banks: 2 shallow-layers: 1 mid-end-layer: 2
                      n-hot-experts: 8 min-hot-floor: 4
                      min-pyramid-b-uniq: 512 conv-skip-tau-bps: 2500
                      ram-budget-mib: 256 min-headroom-mib: 256))
             (pol-hd (make-unified-e2e-wave-policy
                      vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 256
                      k-top: 4 margin-tau-milli: 250 audit-exact?: #f))
             (pol-hd-aud (make-unified-e2e-wave-policy
                          vocab-size: vocab hidden-dim: hdim max-reqs: n-reqs max-cands: 256
                          k-top: 4 margin-tau-milli: 250 audit-exact?: #t))
             (eng (open-convergence-zerospill-wave-engine
                   n-layers n-experts hdim sffn shffn b-log 4 pol-bb))
             (hctx (open-e2e-lmhead-ctx pol-hd))
             (cands (coalesce-active-subspace-union
                     (list (let loop ((i 0) (acc '()))
                             (if (= i 128) acc (loop (+ i 1) (cons (* i 17) acc)))))
                     vocab)))
        (dynamic-wind
          void
          (lambda ()
            (migrate-cold-tail-online! eng pol-bb)
            (let-values (((x toks doms seals spine surp) (mk-e2e-inputs n-reqs seq-len hdim 48 7)))
              ;; 1. Live overlapped Metal 3 MoE + ARM64 I8MM Sparse Q6_K LM-Head
              (let* ((bb-fn (lambda ()
                              (execute-convergence-zerospill-wave-ring!
                               eng x toks doms seals spine surp
                               n-reqs seq-len 0 n-layers 7 10 pol-bb)))
                     (r0 (execute-unified-e2e-overlapped! hctx bb-fn #f doms cands n-reqs seq-len 7 pol-hd))
                     (y0 (cdr (assq 'y-out (cdr (assq 'backbone r0)))))
                     (r1 (execute-unified-e2e-overlapped! hctx bb-fn y0 doms cands n-reqs seq-len 7 pol-hd))
                     (h1 (cdr (assq 'head r1))))
                (check (cdr (assq 'nan-count h1)) => 0)
                (check (= (+ (cdr (assq 'dirty-count h1)) (cdr (assq 'clean-count h1))) n-reqs) => #t)
                (check (> (cdr (assq 'bw-cut-x h1)) 30.0) => #t)

                ;; 2. Cross-tenant isolation fail-closed check
                (let ((bad-doms (make-u32vector n-reqs 7)))
                  (u32vector-set! bad-doms 3 99)
                  (check-exception
                   (project-e2e-leaf-tails-sparse! hctx y0 bad-doms cands n-reqs seq-len 7 pol-hd)
                   true))

                ;; 3. Audit-Exact forces 100% dirty escalation
                (let ((ha (project-e2e-leaf-tails-sparse! hctx y0 doms cands n-reqs seq-len 7 pol-hd-aud)))
                  (check (cdr (assq 'dirty-count ha)) => n-reqs)
                  (check (cdr (assq 'clean-count ha)) => 0))

                ;; 4. Surgical CEGAR Clean-Slot Freeze (0-ULP on clean slots, exact upgrade on dirty!)
                (let* ((f-ids (u32vector 10 20 30 40 50 60 70 80))
                       (f-sc  (f32vector 1.0 2.0 3.0 4.0 5.0 6.0 7.0 8.0))
                       (v-ids (u32vector 11 21 31 41 51 61 71 81))
                       (v-sc  (f32vector 9.0 9.0 9.0 9.0 9.0 9.0 9.0 9.0))
                       (dmask (u32vector #b00100101 0 0 0 0 0 0 0)) ;; bits 0, 2, 5 dirty
                       (mres  (merge-e2e-cegar-clean-freeze! f-ids f-sc v-ids v-sc dmask 8))
                       (oids  (cdr (assq 'final-ids mres))))
                  (check (cdr (assq 'upgraded-count mres)) => 3)
                  (check (u32vector-ref oids 0) => 11)
                  (check (u32vector-ref oids 1) => 20) ;; clean frozen!
                  (check (u32vector-ref oids 2) => 31)
                  (check (u32vector-ref oids 3) => 40) ;; clean frozen!
                  (check (u32vector-ref oids 5) => 61)
                  (check (u32vector-ref oids 7) => 80))))) ;; clean frozen!
          (lambda ()
            (close-e2e-lmhead-ctx! hctx)
            (close-convergence-zerospill-wave-engine! eng)))))

    (test-case "8x Actor-Fanout Parallel Stress on Subspace Union Coalescing & CEGAR Merge"
      (let* ((ths (let loop ((w 0) (acc '()))
                    (if (= w 8) acc
                        (loop (+ w 1)
                              (cons (spawn
                                     (lambda ()
                                       (let iloop ((i 0) (ok 0))
                                         (if (= i 250) (= ok 250)
                                             (let* ((u (coalesce-active-subspace-union
                                                        (list (list (+ w 1) (+ w 5) (+ w 10))
                                                              (list (+ w 5) (+ w 20)))
                                                        4096))
                                                    (f-ids (u32vector 1 2 3 4))
                                                    (f-sc  (f32vector 1.0 2.0 3.0 4.0))
                                                    (v-ids (u32vector 9 8 7 6))
                                                    (v-sc  (f32vector 9.0 8.0 7.0 6.0))
                                                    (dm    (u32vector #b0101 0 0 0 0 0 0 0))
                                                    (mr    (merge-e2e-cegar-clean-freeze! f-ids f-sc v-ids v-sc dm 4))
                                                    (oids  (cdr (assq 'final-ids mr)))
                                                    (good  (and (= (u32vector-length u) 4)
                                                                (= (cdr (assq 'upgraded-count mr)) 2)
                                                                (= (u32vector-ref oids 0) 9)
                                                                (= (u32vector-ref oids 1) 2))))
                                               (iloop (+ i 1) (if good (+ ok 1) ok)))))))
                                    acc)))))
             (passed (length (filter (lambda (th) (thread-join! th)) ths))))
        (check passed => 8)
        (displayln "ADR0113_8X_PARALLEL_STRESS_OK (8/8)")))))
