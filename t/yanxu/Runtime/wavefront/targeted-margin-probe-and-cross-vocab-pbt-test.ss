;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Yuanxu PBT for Exact 1-Threadgroup Targeted LM-Head Shortlist Margin
;;; Probing & Cross-Vocabulary Fail-Fast Multi-Token Sequence Verification
;;; (`(wavefront +quaternary-state-manifold)`).

(import :std/test
        (prefix-in :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/interface qsm.))

(export targeted-margin-probe-and-cross-vocab-pbt-test)

(def targeted-margin-probe-and-cross-vocab-pbt-test
  (test-suite "Targeted LM-Head Shortlist Margin Probe & Cross-Vocab Multi-Token PBT"

    (test-case "XVF-1: targeted-lmhead-margin-probe-mode enforces bounds and exact case split"
      ;; Out-of-bounds or invalid vocab/blockWidth -> fail-closed 0
      (check (qsm.targeted-lmhead-margin-probe-mode 0 0 1 16) => 0)
      (check (qsm.targeted-lmhead-margin-probe-mode 0 0 248320 0) => 0)
      (check (qsm.targeted-lmhead-margin-probe-mode 248320 5 248320 16) => 0)
      (check (qsm.targeted-lmhead-margin-probe-mode 5 262144 262144 16) => 0)
      (check (qsm.targeted-lmhead-margin-probe-mode -1 5 248320 16) => 0)
      ;; Non-Top-1 -> mode 1 (single-row probe)
      (check (qsm.targeted-lmhead-margin-probe-mode 17 42 262144 16) => 1)
      ;; Top-1 -> mode 2 (intra-block sibling + inter-block blk_val probe)
      (check (qsm.targeted-lmhead-margin-probe-mode 42 42 262144 16) => 2))

    (test-case "XVF-1-SIB: gpu-prog-pack-sibling-shortlist! excludes self and never OOB across edges"
      (let ((sl (make-u32vector 16 0)))
        ;; Full 16-token block: 15 distinct siblings padded to 16
        (let-values (((n-sib pad-len) (qsm.gpu-prog-pack-sibling-shortlist! sl 37 262144 16)))
          (check n-sib => 15)
          (check pad-len => 16)
          (do ((j 0 (fx+ j 1))) ((fx>= j pad-len))
            (let ((tok (u32vector-ref sl j)))
              (check (fx>= tok 32) => #t)
              (check (fx< tok 48) => #t)
              (check (not (fx= tok 37)) => #t))))
        ;; Partial tail block (V = 35, block [32..34], target = 33 -> 2 siblings {32, 34})
        (let-values (((n-sib pad-len) (qsm.gpu-prog-pack-sibling-shortlist! sl 33 35 16)))
          (check n-sib => 2)
          (check pad-len => 16)
          (check (u32vector-ref sl 0) => 32)
          (check (u32vector-ref sl 1) => 34)
          (do ((j 0 (fx+ j 1))) ((fx>= j pad-len))
            (let ((tok (u32vector-ref sl j)))
              (check (fx< tok 35) => #t)
              (check (not (fx= tok 33)) => #t))))
        ;; 8-token block (`mg_lmhead_q6k_nr2`, e.g. `OpenJEV-4B` `nb = 31040`, `W = 8`): 7 siblings padded to 16
        (let-values (((n-sib pad-len) (qsm.gpu-prog-pack-sibling-shortlist! sl 198 248320 8)))
          (check n-sib => 7)
          (check pad-len => 16)
          (do ((j 0 (fx+ j 1))) ((fx>= j pad-len))
            (let ((tok (u32vector-ref sl j)))
              (check (fx>= tok 192) => #t)
              (check (fx< tok 200) => #t)
              (check (not (fx= tok 198)) => #t))))
        ;; Singleton tail block (V = 33, target = 32 -> 0 intra-block siblings; inter-block alone exact)
        (let-values (((n-sib pad-len) (qsm.gpu-prog-pack-sibling-shortlist! sl 32 33 16)))
          (check n-sib => 0)
          (check pad-len => 0))))

    (test-case "XVF-2: Fail-fast multi-token cross-vocab sequence verifier slashes spoofs and saves waves"
      ;; Empty tokenization -> reject-drop fail-closed
      (let ((r0 (qsm.gpu-prog-verify-cross-vocab-sequence!
                  '() (lambda (_i _t) (values #t 5000 1)))))
        (check (qsm.cross-vocab-seq-verify-result-verdict-sym r0) => 'reject-drop)
        (check (qsm.cross-vocab-seq-verify-result-tokens-checked r0) => 0))

      ;; Honest multi-token lemma (all 4 tokens > +2*eps = +30) -> mount-zero-gpu
      (let* ((ms  (vector 1450 2200 980 3100))
             (r1  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(101 202 303 404)
                    (lambda (i _t) (values #t (vector-ref ms i) 1))
                    eps-hw-milli: 15)))
        (check (qsm.cross-vocab-seq-verify-result-verdict-sym r1) => 'mount-zero-gpu)
        (check (qsm.cross-vocab-seq-verify-result-min-margin-milli r1) => 980)
        (check (qsm.cross-vocab-seq-verify-result-tokens-checked r1) => 4)
        (check (qsm.cross-vocab-seq-verify-result-waves-saved r1) => 0)
        (check (qsm.cross-vocab-seq-verify-result-short-circuited? r1) => #f))

      ;; Trailing hallucination masked by high prefix (+4000, +4000, +4000, -8000) -> 100% slashed!
      (let* ((ms  (vector 4000 4000 4000 -8000))
             (r2  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(10 20 30 40)
                    (lambda (i _t) (values #t (vector-ref ms i) 1))
                    eps-hw-milli: 15)))
        (check (qsm.cross-vocab-seq-verify-result-verdict-sym r2) => 'slash-byzantine)
        (check (qsm.cross-vocab-seq-verify-result-min-margin-milli r2) => -8000)
        (check (qsm.cross-vocab-seq-verify-result-short-circuited? r2) => #t))

      ;; Early spoof on token 0 (-3500) -> aborts immediately, saving 3 GPU waves!
      (let* ((called 0)
             (ms     (vector -3500 5000 5000 5000))
             (r3     (qsm.gpu-prog-verify-cross-vocab-sequence!
                       '(10 20 30 40)
                       (lambda (i _t) (set! called (fx+ called 1)) (values #t (vector-ref ms i) 1))
                       eps-hw-milli: 15)))
        (check (qsm.cross-vocab-seq-verify-result-verdict-sym r3) => 'slash-byzantine)
        (check called => 1)
        (check (qsm.cross-vocab-seq-verify-result-tokens-checked r3) => 1)
        (check (qsm.cross-vocab-seq-verify-result-waves-saved r3) => 3)
        (check (qsm.cross-vocab-seq-verify-result-short-circuited? r3) => #t))

      ;; Honest cross-arch tie-band token in [-30, +30] -> tie-reanchor-one-wave (0% false-kill)
      (let* ((ms  (vector 1800 -18 2400))
             (r4  (qsm.gpu-prog-verify-cross-vocab-sequence!
                    '(7 8 9)
                    (lambda (i _t) (values #t (vector-ref ms i) 1))
                    eps-hw-milli: 15)))
        (check (qsm.cross-vocab-seq-verify-result-verdict-sym r4) => 'tie-reanchor-one-wave)
        (check (qsm.cross-vocab-seq-verify-result-min-margin-milli r4) => -18)
        (check (qsm.cross-vocab-seq-verify-result-short-circuited? r4) => #f)))

    (test-case "XVF-3: federated-l0-promotion-admissible? enforces verdict, risk, and dual epochs"
      (check (qsm.federated-l0-promotion-admissible? 1 #t #t 10 105 3 3 2 2) => #t)
      ;; Non-mount verdicts rejected
      (check (qsm.federated-l0-promotion-admissible? 0 #t #t 10 105 3 3 2 2) => #f)
      (check (qsm.federated-l0-promotion-admissible? 2 #t #t 10 105 3 3 2 2) => #f)
      (check (qsm.federated-l0-promotion-admissible? 3 #t #t 10 105 3 3 2 2) => #f)
      ;; Stale DRed or Plasticity epochs rejected
      (check (qsm.federated-l0-promotion-admissible? 1 #t #t 10 105 2 3 2 2) => #f)
      (check (qsm.federated-l0-promotion-admissible? 1 #t #t 10 105 3 3 1 2) => #f)
      ;; Excessive risk or empty payload rejected
      (check (qsm.federated-l0-promotion-admissible? 1 #t #t 106 105 3 3 2 2) => #f)
      (check (qsm.federated-l0-promotion-admissible? 1 #f #t 10 105 3 3 2 2) => #f)
      (check (qsm.federated-l0-promotion-admissible? 1 #t #f 10 105 3 3 2 2) => #f))))
