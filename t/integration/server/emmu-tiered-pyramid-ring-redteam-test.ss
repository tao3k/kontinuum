;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Team Live Metal 3 Hardware Integration Test for ADR-0111:
;;;   Tiered Q4_K/Q2_EMMU On-GPU Requantized Pyramidal Mega-Wave x 0-ULP Merkle x
;;;   Open N-Bank Disjoint Async Ring (`Runtime.emmu +tiered-pyramid-ring`):
;;;     1. Explicit Yuanxu DI resolution & live caps.
;;;     2. Live On-GPU `Q4_K -> Q2_EMMU` cold-tail requantization (`> 35%` RAM cut,
;;;        atomic VPT bank flip, 0 offline tools).
;;;     3. Audit-Exact automatic full `Q4_K` precision lock + flat layers + `0-ULP`
;;;        shared-prefix scatter (`nan == 0`, `prot_byp == 0`).
;;;     4. Pyramidal Tiered `Q4_K/Q2_EMMU` Open `N=2`-Bank Ring with Merkle compaction
;;;        + Monotone Spine-Join (`b_final < b_unique`, `b_final >= sink + tail + P_uniq`,
;;;        `prot_byp == 0`, `unprot_byp > 0`, `nan == 0`).
;;;     5. Negative fail-closed checks: zero tenant, invalid bank count, excessive
;;;        pinned tokens > `b_unique`.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/emmu-kv/tiered-pyramid-ring)

(export emmu-tiered-pyramid-ring-redteam-test)

(def (%set-bit! (bs :~ u32vector?) (idx : :fixnum)) => :void
  (let* ((w (fxarithmetic-shift-right idx 5))
         (b (bitwise-and idx 31)))
    (u32vector-set! bs w (bitwise-ior (u32vector-ref bs w)
                                      (fxarithmetic-shift-left 1 b)))))

(def emmu-tiered-pyramid-ring-redteam-test
  (test-suite "ADR-0111 Live Tiered Q4_K/Q2_EMMU Pyramidal Mega-Wave Ring (+tiered-pyramid-ring)"

    (test-case "1. Explicit Yuanxu Runtime.emmu +tiered-pyramid-ring DI & live caps"
      (let* ((em (.get Runtime emmu-kv))
             (tr (.get em tiered-pyramid-ring)))
        (check (object? tr) => #t)
        (check (.ref tr 'feature) => 'tiered-pyramid-ring)
        (check ((.get tr emmu-has-tiered-pyramid-ring?)) => #t)))

    (test-case "2. On-GPU Q4_K->Q2_EMMU Requantizer, Audit-Exact Lock & Pyramidal 2-Bank Ring"
      (let* ((L 8) (E 32) (H 256) (SF 256) (SHF 256) (K 4)
             (n-reqs 16) (seq-len 16) (B (fx* n-reqs seq-len))
             (eng (open-tiered-pyramid-ring-engine! L E H SF SHF 256 K 2 128 1024)))
        (check (tiered-pyramid-ring-engine? eng) => #t)
        (unwind-protect
          (let* ((x-log (make-f32vector (fx* B H) 0.0))
                 (y-aud (make-f32vector (fx* B H) 0.0))
                 (y-pyr (make-f32vector (fx* B H) 0.0))
                 (toks  (make-u32vector B 0))
                 (doms  (make-u32vector n-reqs 7))
                 (pols  (make-u64vector n-reqs 101))
                 (spine (make-u32vector (fxarithmetic-shift-right (fx+ B 31) 5) 0))
                 (surp  (make-f32vector B 0.05)))
            ;; 12 of 16 reqs share 12-token prefix -> B_unique = 256 - 11*12 = 124
            (let lp-r ((r 0))
              (when (fx< r n-reqs)
                (let lp-p ((p 0))
                  (when (fx< p seq-len)
                    (let* ((idx  (fx+ (fx* r seq-len) p))
                           (sh?  (and (fx< r 12) (fx< p 12)))
                           (tok  (if sh? (fx+ 100 p) (fx+ 2000 (fx* r 32) p)))
                           (seed (if sh? p idx)))
                      (u32vector-set! toks idx tok)
                      (let lp-j ((j 0))
                        (when (fx< j H)
                          (f32vector-set! x-log (fx+ (fx* idx H) j)
                                          (* 0.04 (sin (+ (* 0.13 (+ seed 1)) (* 0.05 j)))))
                          (lp-j (fx+ j 1)))))
                    (lp-p (fx+ p 1))))
                (lp-r (fx+ r 1))))
            ;; Pin req 1's 12 shared tokens as Protected Spine (req 0 is unprotected -> Monotone Join!)
            (let lp-p ((p 0))
              (when (fx< p 12)
                (%set-bit! spine (fx+ seq-len p))
                (lp-p (fx+ p 1))))

            ;; (A) Live On-GPU Q4_K -> Q2_EMMU Cold-Tail Requantization (n_hot = 4 of 32)
            (let ((rq (requant-tiered-vpt-cold-to-q2! eng 4)))
              (check (tpr-requant-report? rq) => #t)
              (check (> (tpr-requant-report-gpu-ms rq) 0.0) => #t)
              (check (> (tpr-requant-report-ram-savings-pct rq) 35.0) => #t)
              (check (< (tpr-requant-report-tiered-bytes rq)
                        (tpr-requant-report-full-q4k-bytes rq)) => #t))

            ;; (B) Tiered Q4_K/Q2_EMMU + Pyramidal Compaction + Merkle + Online ExFold on 2-Bank Ring
            (let ((rp (execute-tiered-pyramid-megawave-ring!
                        eng 4 2 x-log toks doms pols spine surp y-pyr
                        n-reqs seq-len 0 L 7
                        base-epoch: 0 shallow-layers: 2 mid-end-layer: 5
                        min-survival-bps: 2500 sink-tokens: 8 local-tail-tokens: 8
                        waves-fused: 1 group-cap: 256
                        bypass-tau-bps: 3500 tau-fold-bps: 2000
                        merkle-compact?: #t serpentine-slc?: #t ws-shuf?: #t
                        audit-exact?: #f online-exfold?: #t n-hot-experts: 4)))
              (check (tpr-ring-exec-result? rp) => #t)
              (check (tpr-ring-exec-result-b-logical rp) => B)
              (check (tpr-ring-exec-result-b-unique rp) => 124)
              ;; Pyramidal deep layer shrinks strictly below b_unique (124 -> 31),
              ;; while remaining >= sink(8) + tail(8) + unique_prot(12) = 28!
              (check (< (tpr-ring-exec-result-b-final-layer rp) 124) => #t)
              (check (>= (tpr-ring-exec-result-b-final-layer rp) 28) => #t)
              (check (tpr-ring-exec-result-prot-bypasses rp) => 0)
              (check (> (tpr-ring-exec-result-unprot-bypasses rp) 0) => #t)
              (check (tpr-ring-exec-result-nan-count rp) => 0)
              (check (> (tpr-ring-exec-result-total-gpu-ms rp) 0.0) => #t))

            ;; (C) Audit-Exact Mode: automatically locks full Q4_K + flat layers + 0-ULP shared scatter
            (let ((ra (execute-tiered-pyramid-megawave-ring!
                        eng 2 2 x-log toks doms pols spine surp y-aud
                        n-reqs seq-len 0 L 7
                        base-epoch: 4 shallow-layers: 2 mid-end-layer: 5
                        min-survival-bps: 2500 sink-tokens: 8 local-tail-tokens: 8
                        waves-fused: 1 group-cap: 128
                        bypass-tau-bps: 3500 tau-fold-bps: 2000
                        merkle-compact?: #t serpentine-slc?: #t ws-shuf?: #t
                        audit-exact?: #t online-exfold?: #f n-hot-experts: 4)))
              (check (tpr-ring-exec-result? ra) => #t)
              (check (tpr-ring-exec-result-b-final-layer ra) => 124)
              (check (tpr-ring-exec-result-prot-bypasses ra) => 0)
              (check (tpr-ring-exec-result-unprot-bypasses ra) => 0)
              (check (tpr-ring-exec-result-nan-count ra) => 0)
              ;; Exact 0-ULP bit-identical scatter between req 0 and req 1 on shared token 0
              (let lp-j ((j 0))
                (when (fx< j H)
                  (check (= (f32vector-ref y-aud j)
                            (f32vector-ref y-aud (fx+ (fx* seq-len H) j))) => #t)
                  (lp-j (fx+ j 1)))))

            ;; (D) Negative Fail-Closed Checks
            ;; Zero tenant rejected
            (check (execute-tiered-pyramid-megawave-ring!
                     eng 2 2 x-log toks doms pols spine surp y-pyr
                     n-reqs seq-len 0 L 0)
                   => #f)
            ;; Bank count exceeding opened engine (3 > 2) rejected
            (check (execute-tiered-pyramid-megawave-ring!
                     eng 2 3 x-log toks doms pols spine surp y-pyr
                     n-reqs seq-len 0 L 7)
                   => #f)
            ;; Pinned tokens exceeding b_unique (sink=100 + tail=100 > 124) rejected
            (check (execute-tiered-pyramid-megawave-ring!
                     eng 2 2 x-log toks doms pols spine surp y-pyr
                     n-reqs seq-len 0 L 7
                     sink-tokens: 100 local-tail-tokens: 100 audit-exact?: #f)
                   => #f))
          (close-tiered-pyramid-ring-engine! eng))))))
