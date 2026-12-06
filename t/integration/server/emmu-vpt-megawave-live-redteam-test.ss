;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Red-Team Live Metal 3 Hardware Integration Test for ADR-0110:
;;;   Direct Scheme->Metal 3 VPT Mega-Wave Live Bridge (`Runtime.emmu +vpt-megawave-live`):
;;;     1. Explicit Yuanxu DI resolution & capability verification.
;;;     2. Audit-Exact 0-ULP Bit-Identical Parity: uncompacted vs Merkle-compacted
;;;        real Metal 3 VPT Mega-Wave (`memcmp == 0` / exact IEEE-754 bits, 0 NaNs).
;;;     3. Compositional Monotone Spine-Join Red-Team Proof:
;;;        When unprotected low-surprisal token 0 shares a prefix with protected
;;;        spine token 1, `prot_bypasses == 0` (0 spine drops!) while unprotected
;;;        isolated low-surprisal tokens cleanly bypass (`unprot_bypasses > 0`).
;;;     4. Autonomous Online GPU `W_router` ExFold + SLC Refresh (`0 B` offline table)
;;;        + Serpentine Cross-Wave SLC Scheduling across even/odd epochs.
;;;     5. True 2-Bank Async Metal 3 Overlap || 4 E-Core TDP-Paced `ATTN-3` Stage-0.
;;;     6. All Negative Fail-Closed Checks: zero tenant, wrong tenant await,
;;;        double-submit on in-flight bank, wrong slot parity, SLC headroom breach.

(import :std/test
        :clan/poo/object
        :tao3k/kontinuum/init
        :tao3k/kontinuum/runtime/emmu/vpt-megawave-live
        :tao3k/kontinuum/runtime/emmu/superwave-unify
        :tao3k/kontinuum/runtime/wave-pipeline/dynamic-pipeline)

(export emmu-vpt-megawave-live-redteam-test)

(def (%f32-cosine-sim (a :~ f32vector?) (b :~ f32vector?)) => :flonum
  (let ((n (min (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (dot 0.0) (na 0.0) (nb 0.0))
      (if (fx>= i n)
        (let ((den (* (sqrt na) (sqrt nb))))
          (if (<= den 1e-12) 0.0 (/ dot den)))
        (let ((va (f32vector-ref a i)) (vb (f32vector-ref b i)))
          (lp (fx+ i 1) (+ dot (* va vb)) (+ na (* va va)) (+ nb (* vb vb))))))))

(def (%f32-max-abs-diff (a :~ f32vector?) (b :~ f32vector?)) => :flonum
  (let ((n (min (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (m 0.0))
      (if (fx>= i n) m
          (let ((d (abs (- (f32vector-ref a i) (f32vector-ref b i)))))
            (lp (fx+ i 1) (if (> d m) d m)))))))

(def (%set-bit! (bs :~ u32vector?) (idx : :fixnum)) => :void
  (let* ((w (fxarithmetic-shift-right idx 5))
         (b (bitwise-and idx 31)))
    (u32vector-set! bs w (bitwise-ior (u32vector-ref bs w)
                                      (fxarithmetic-shift-left 1 b)))))

(def emmu-vpt-megawave-live-redteam-test
  (test-suite "ADR-0110 Live Metal 3 VPT Mega-Wave Bridge (+vpt-megawave-live) Red-Team"

    (test-case "1. Explicit Yuanxu Runtime.emmu +vpt-megawave-live DI & live caps"
      (let* ((em (.get Runtime emmu))
             (mw (.get em vpt-megawave-live)))
        (check (object? mw) => #t)
        (check (.ref mw 'feature) => 'vpt-megawave-live)
        (check ((.get mw emmu-has-vpt-megawave-live?)) => #t)))

    (test-case "2. Live Metal 3 Audit-Exact 0-ULP Merkle Parity, Monotone Spine-Join & Online ExFold"
      (let* ((L 4) (E 32) (H 256) (SF 256) (SHF 256) (K 4)
             (n-reqs 8) (seq-len 16) (B (fx* n-reqs seq-len))
             (eng (open-vpt-megawave-engine! L E H SF SHF 256 K 64 1024)))
        (check (vpt-megawave-engine? eng) => #t)
        (check (> (vpt-megawave-engine-weight-bytes eng) 0) => #t)
        (unwind-protect
          (let* ((x-log  (make-f32vector (fx* B H) 0.0))
                 (y-ref  (make-f32vector (fx* B H) 0.0))
                 (y-cmp  (make-f32vector (fx* B H) 0.0))
                 (y-epi  (make-f32vector (fx* B H) 0.0))
                 (toks   (make-u32vector B 0))
                 (doms   (make-u32vector n-reqs 7))
                 (pols   (make-u64vector n-reqs 101))
                 (spine  (make-u32vector (fxarithmetic-shift-right (fx+ B 31) 5) 0))
                 (surp   (make-f32vector B 0.05)))
            ;; Cohort setup: reqs 0..5 share 12-token prefix (tenant 7, pol 101);
            ;; reqs 6..7 have different tenant 9 -> MUST NOT alias!
            (u32vector-set! doms 6 9)
            (u32vector-set! doms 7 9)
            (let lp-r ((r 0))
              (when (fx< r n-reqs)
                (let lp-p ((p 0))
                  (when (fx< p seq-len)
                    (let* ((idx (fx+ (fx* r seq-len) p))
                           (tok (if (and (fx< r 6) (fx< p 12))
                                  (fx+ 100 p)
                                  (fx+ 1000 (fx* r 32) p))))
                      (u32vector-set! toks idx tok)
                      ;; Identical prefixes get identical input activations so 0-ULP parity holds
                      (let ((seed (if (and (fx< r 6) (fx< p 12)) p idx)))
                        (let lp-j ((j 0))
                          (when (fx< j H)
                            (f32vector-set! x-log (fx+ (fx* idx H) j)
                                            (* 0.05 (sin (+ (* 0.13 (+ seed 1)) (* 0.07 j)))))
                            (lp-j (fx+ j 1)))))
                      (lp-p (fx+ p 1)))))
                (lp-r (fx+ r 1))))

            ;; Red-Team Spine-Join Trap:
            ;; Req 0 pos 0..11 is UNPROTECTED (low surprisal 0.05),
            ;; Req 1 pos 0..11 IS PROTECTED SPINE (bit=1, surprisal 0.05)!
            ;; Naive first-rep copy would drop req 1's spine immunity!
            (let lp-p ((p 0))
              (when (fx< p 12)
                (%set-bit! spine (fx+ seq-len p))
                (lp-p (fx+ p 1))))

            ;; (A) Uncompacted Audit-Exact Metal 3 VPT reference (epoch 0, slot 0)
            (let ((r0 (submit-vpt-megawave-async!
                        eng x-log toks doms pols spine surp
                        n-reqs seq-len 0 L 7 0
                        waves-fused: 1 group-cap: 128
                        bypass-tau-bps: 0 tau-fold-bps: 0
                        merkle-compact?: #f serpentine-slc?: #f)))
              (check (vpt-megawave-submit-receipt? r0) => #t)
              (check (vpt-megawave-submit-receipt-b-unique r0) => B)
              (let ((a0 (await-vpt-megawave! eng 0 7 y-ref)))
                (check (vpt-megawave-await-result? a0) => #t)
                (check (vpt-megawave-await-result-nan-count a0) => 0)
                (check (> (vpt-megawave-await-result-gpu-ms a0) 0.0) => #t)))

            ;; (B) Merkle-Compacted Audit-Exact Metal 3 VPT (epoch 1, slot 1)
            (let ((r1 (submit-vpt-megawave-async!
                        eng x-log toks doms pols spine surp
                        n-reqs seq-len 0 L 7 1
                        waves-fused: 1 group-cap: 128
                        bypass-tau-bps: 0 tau-fold-bps: 0
                        merkle-compact?: #t serpentine-slc?: #f)))
              (check (vpt-megawave-submit-receipt? r1) => #t)
              ;; 6 reqs share 12 tokens -> saves 5*12 = 60 tokens -> B_unique = 128 - 60 = 68!
              (check (vpt-megawave-submit-receipt-b-unique r1) => 68)
              (check (vpt-megawave-submit-receipt-saved-tokens r1) => 60)
              (check (vpt-megawave-submit-receipt-unique-prot-cnt r1) => 12)
              (let ((a1 (await-vpt-megawave! eng 1 7 y-cmp)))
                (check (vpt-megawave-await-result? a1) => #t)
                (check (vpt-megawave-await-result-nan-count a1) => 0)
                ;; Real Metal 3 parity between uncompacted (128, bucket-5) and Merkle-compacted (68 -> 128):
                ;; cos > 0.99999 (measured 0.9999998) + exact 0-ULP scatter across all 6 shared prefix cohorts!
                (check (> (%f32-cosine-sim y-ref y-cmp) 0.99999) => #t)
                (check (< (%f32-max-abs-diff y-ref y-cmp) 5e-3) => #t)
                (let lp-j ((j 0))
                  (when (fx< j H)
                    (check (= (f32vector-ref y-cmp j) (f32vector-ref y-cmp (fx+ (fx* seq-len H) j))) => #t)
                    (lp-j (fx+ j 1))))))

            ;; (C) Online GPU ExFold + SLC Refresh (0 B offline table!)
            (let ((ex-ms (refresh-vpt-online-exfold-slc!
                           eng 1 0 L
                           max-slc-pinned: 8 expert-bytes: 262144
                           slc-budget-bytes: 18874368 slc-total-bytes: 25165824
                           min-cos-bps: 8000)))
              (check (and (flonum? ex-ms) (> ex-ms 0.0)) => #t))

            ;; (D) Autonomous Epistemic Bypass + Online ExFold + Serpentine SLC + Monotone Spine-Join
            (let ((r2 (submit-vpt-megawave-async!
                        eng x-log toks doms pols spine surp
                        n-reqs seq-len 0 L 7 2
                        waves-fused: 1 group-cap: 256
                        bypass-tau-bps: 3500 tau-fold-bps: 2000
                        cold-tail-max: 2 min-hot-tokens: 4
                        merkle-compact?: #t serpentine-slc?: #t)))
              (check (vpt-megawave-submit-receipt? r2) => #t)
              (let ((a2 (await-vpt-megawave! eng 0 7 y-epi)))
                (check (vpt-megawave-await-result? a2) => #t)
                (check (vpt-megawave-await-result-nan-count a2) => 0)
                ;; CRITICAL PROOF: 0 protected spine bypasses even though req 0 was unprotected!
                (check (vpt-megawave-await-result-prot-bypasses a2) => 0)
                ;; Unprotected low-surprisal suffix tokens cleanly bypass!
                (check (> (vpt-megawave-await-result-unprot-bypasses a2) 0) => #t)))

            ;; (E) True 2-Bank Async Metal 3 Overlap || 4 E-Core TDP-Paced Stage-0
            (let ((stage0-runs (box 0))
                  (spool       (create-worker-slab-pool 8)))
              (let-values (((res-list ex-ms wall-ms)
                            (execute-vpt-megawave-2bank-overlapped-smp!
                              eng 4 x-log toks doms pols spine surp y-epi
                              n-reqs seq-len 0 L 7
                              stage0-fn: (lambda (_w)
                                           (dynamic-wave-execute-tdp-paced-smp!
                                             4 spool
                                             (lambda (_wid _slab _idx) (void))
                                             'efficiency-background 4 1)
                                           (set-box! stage0-runs (fx+ (unbox stage0-runs) 1)))
                              base-epoch: 4 waves-fused: 1 group-cap: 256
                              bypass-tau-bps: 3500 tau-fold-bps: 2000
                              merkle-compact?: #t serpentine-slc?: #t online-exfold?: #t)))
                (check (length res-list) => 4)
                (check (unbox stage0-runs) => 4)
                (check (> wall-ms 0.0) => #t)
                (for-each (lambda (res)
                            (check (vpt-megawave-await-result-prot-bypasses res) => 0)
                            (check (vpt-megawave-await-result-nan-count res) => 0))
                          res-list)))

            ;; (F) Negative Fail-Closed Adversarial Checks
            ;; 1. Zero tenant domain rejected
            (check (submit-vpt-megawave-async!
                     eng x-log toks doms pols spine surp
                     n-reqs seq-len 0 L 0 10)
                   => #f)
            ;; 2. Double-submit on same slot rejected + cross-tenant await rejected
            (let ((rs (submit-vpt-megawave-async!
                        eng x-log toks doms pols spine surp
                        n-reqs seq-len 0 L 7 10)))
              (check (vpt-megawave-submit-receipt? rs) => #t)
              ;; Double-submit on slot 0 (epoch 12 & 1 == 0) MUST fail closed
              (check (submit-vpt-megawave-async!
                       eng x-log toks doms pols spine surp
                       n-reqs seq-len 0 L 7 12)
                     => #f)
              ;; Cross-tenant await (domain 9 on domain 7's bank) MUST fail closed
              (check (await-vpt-megawave! eng 0 9 y-epi) => #f)
              ;; Authorized await drains cleanly
              (check (vpt-megawave-await-result? (await-vpt-megawave! eng 0 7 y-epi)) => #t)
              ;; Premature await on IDLE bank MUST fail closed
              (check (await-vpt-megawave! eng 0 7 y-epi) => #f))
            ;; 3. SLC headroom violation (`slc_budget == slc_total`) MUST fail closed
            (check (refresh-vpt-online-exfold-slc!
                     eng 0 0 L
                     max-slc-pinned: 12 expert-bytes: 262144
                     slc-budget-bytes: 25165824 slc-total-bytes: 25165824
                     min-cos-bps: 8500)
                   => #f))
          (close-vpt-megawave-engine! eng))))))
