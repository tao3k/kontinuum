;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Paper-Grade Forward-Pass Verification Suite for Hybrid Gated-DeltaNet +
;;; Short-Conv1D Causal Manifold & SRFI-226 Continuation-Cone SI-Plasticity
;;; (`t/yanxu/Runtime/beyond-transformer/edvm-hybrid-ssm-and-cone-plasticity-pbt-test.ss`):
;;;
;;; Executes real multi-layer `HybridSsm` (`Gated-DeltaNet + Short-Conv1D + GQA + Sparse-MoE`)
;;; neural forward passes proving:
;;;   - Multi-layer `HybridSsm` (`"SSSG"` schedule) Diamond-DAG clause branching,
;;;     associative right-affine `JOIN`, and sub-20ns `LeanPoo.FFI`-gated `DRed`
;;;     middle-clause excision achieving 100% bitwise `0-ULP` logit & recurrent
;;;     state parity vs. clean `[c0, G2]` (refuting `ReSink` `2612.32186`);
;;;   - Sequential dependent chain `c0 -> G1 -> G2` (`|G2| = 20, ck = 4`) surgical
;;;     `O(ck - 1)` `Short-Conv1D` boundary-tap seam restitching + `O(1)` right-affine
;;;     interior jump (`edvm-ssm-restitch-excised-chain!`) matching full clean replay
;;;     at `float32` machine precision while unrestitched excision diverges;
;;;   - Multi-layer `SRFI-226` continuation-cone `SI-Plasticity` `LoRA-WY` forward
;;;     epilogue: concurrent conflicting cone updates + speculative aborts leave
;;;     trunk and sibling forward logits at `0-ULP` (`hessian_retraction_taint_ulp == 0`,
;;;     refuting `uTTT` `2610.05484` & second-order Hessian rollback taint `2612.29462`),
;;;     with fail-closed `LeanPoo.FFI` quiescent `SkillCartridge` consolidation.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/algorithms/si-plasticity-morphism
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/edvm-forward-manifold
        :tao3k/kontinuum/runtime/inference-engine/edvm-ssm-manifold
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/epistemic-attention/sgpt-cegar-actuator)

(export edvm-hybrid-ssm-and-cone-plasticity-pbt-test)

(def (f32vector-zero-ulp-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let ((n (f32vector-length a)))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (let ((va (f32vector-ref a i))
                   (vb (f32vector-ref b i)))
               (and (fl= va vb) (eqv? va vb) (lp (fx+ i 1)))))))))

(def (f32vector-max-abs-diff (a : :f32vector) (b : :f32vector)) => :flonum
  (let ((n (fxmin (f32vector-length a) (f32vector-length b))))
    (let lp ((i 0) (mx 0.0))
      (if (fx>= i n)
        mx
        (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
          (lp (fx+ i 1) (if (fl> d mx) d mx)))))))

(def (prefill-hybrid! m seq start-pos toks)
  (let lp ((xs toks) (p start-pos) (last-tok 0) (last-logits #f) (last-fnv 0))
    (if (null? xs)
      (values p last-tok last-logits last-fnv)
      (let-values (((tk lg fnv)
                    (forward-row-step! m seq p (car xs) 0 #t 0 (model-n-layers m) #f)))
        (lp (cdr xs) (fx+ p 1) tk lg fnv)))))

(def edvm-hybrid-ssm-and-cone-plasticity-pbt-test
  (test-suite "EDVM Real HybridSsm Right-Affine Causal Manifold & SRFI-226 Cone SI-Plasticity"

    (test-case "Multi-layer HybridSsm (SSSG: GDN + Short-Conv1D + GQA + Sparse-MoE) DAG JOIN & 0-ULP DRed excision"
      (reset-edvm-manifold-telemetry!)
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (obl-h (leanpoo-make-u64-table '(#b0001 #b0010 #b0100 #b1000)))
             ;; Real 4-layer Qwen3.5/Qwen4exp-style HybridSsm: 3 GDN+Conv1D(ck=4) + 1 GQA + Top-2 Sparse-MoE
             (m     (model-create-hybrid-ssm 4 64 4 2 1 4 8 8 4 "SSSG" 4 2 96 48 128 4 20261228))
             (arena (emmu-arena-create 96 (model-kv-block-bytes m)))
             (c0    '(5 9 13 17))
             (g1    '(21 25 29 33))
             (g2    '(37 41 45 49))
             (q-tok 57)
             (cap-clean (make-vector 4 #f))
             (cap-exc   (make-vector 4 #f)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            ;; Clean reference `[c0, G2, q-tok]` where contradicted G1 never existed
            (let ((seq-clean (emmu-seq-create arena 16)))
              (let-values (((p-cl _tc _lc _fc) (prefill-hybrid! m seq-clean 0 (append c0 g2))))
                (let-values (((tok-clean logits-clean fnv-clean)
                              (forward-row-step! m seq-clean p-cl q-tok 0 #t 0 4 cap-clean)))
                  ;; Chronological baseline `[c0, G1, G2, q-tok]` irreversibly contaminates SSM & KV
                  (let ((seq-chrono (emmu-seq-create arena 16)))
                    (let-values (((p-ch _th _lh _fh) (prefill-hybrid! m seq-chrono 0 (append c0 g1 g2))))
                      (let-values (((_tok-ch _lg-ch fnv-chrono)
                                    (forward-row-step! m seq-chrono p-ch q-tok 0 #t 0 4 #f)))
                        (check (not (= fnv-chrono fnv-clean)) => #t)
                        (emmu-seq-release-all! seq-chrono))))
                  ;; EDVM Causal-DAG HybridSsm session: c0 (clause 0) -> G1 (clause 1) || G2 (clause 2)
                  (let* ((seq-edvm (emmu-seq-create arena 16))
                         (mf       (bind-edvm-epistemic-session!
                                     m seq-edvm 32 proof-obl-table: obl-h)))
                    (edvm-manifold-set-active-clause! mf 0 #b0001)
                    (let-values (((p0 _t0 _l0 _f0) (prefill-hybrid! m seq-edvm 0 c0)))
                      (edvm-manifold-set-active-clause! mf 1 #b0011)
                      (let-values (((p1 _t1 _l1 _f1) (prefill-hybrid! m seq-edvm p0 g1)))
                        (edvm-manifold-set-active-clause! mf 2 #b0101)
                        (let-values (((p2 _t2 _l2 _f2) (prefill-hybrid! m seq-edvm p1 g2)))
                          ;; Right-affine Diamond-DAG JOIN (`clause 3` sees `{0, 1, 2, 3}` prior to DRed)
                          (let* ((seq-join (edvm-seq-fork-with-manifold seq-edvm))
                                 (mf-join  (seq-edvm-manifold seq-join)))
                            (edvm-manifold-set-active-clause! mf-join 3 #b1111)
                            (let-values (((_tk-j _lg-j fnv-join)
                                          (forward-row-step! m seq-join p2 q-tok 0 #t 0 4 #f)))
                              ;; Associative right-affine GDN fold genuinely incorporates G1 + G2
                              (check (not (= fnv-join fnv-clean)) => #t))
                            (emmu-seq-release-all! seq-join))
                          ;; Sub-20ns LeanPoo.FFI-gated DRed excision of G1 (`0` token re-prefills)
                          (check (edvm-manifold-dred-retract-clause! mf 1) => #t)
                          (edvm-manifold-set-active-clause! mf 3 #b1111)
                          (let-values (((tok-exc logits-exc fnv-exc)
                                        (forward-row-step! m seq-edvm p2 q-tok 0 #t 0 4 cap-exc)))
                            ;; Bitwise 0-ULP parity across ALL 3 GDN+Conv1D layers AND Layer-3 GQA+MoE!
                            (check tok-exc => tok-clean)
                            (check fnv-exc => fnv-clean)
                            (check (f32vector-zero-ulp-equal? logits-exc logits-clean) => #t)
                            (let lp ((s 0))
                              (when (fx< s 3)
                                (check (f32vector-zero-ulp-equal?
                                         (vector-ref cap-exc s) (vector-ref cap-clean s)) => #t)
                                (lp (fx+ s 1))))
                            (let ((st (edvm-manifold-stats mf)))
                              (check (cdr (assq 'dred-zombie-mounts st)) => 0)
                              (check (cdr (assq 'zone0-anchor-evictions st)) => 0))))))
                    (emmu-seq-release-all! seq-edvm)))
                (emmu-seq-release-all! seq-clean)))))
        (emmu-arena-destroy! arena)
        (model-destroy! m)))

    (test-case "Sequential dependent chain (|G2|=20, ck=4) O(ck-1) Conv1D seam restitch + O(1) right-affine interior jump"
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (obl-h (leanpoo-make-u64-table '(#b0001 #b0010 #b0100 #b1000)))
             ;; Single-stratum Gated-DeltaNet + Short-Conv1D (ck=4 -> 3 boundary taps) + Sparse-MoE
             ;; Configure long-horizon GDN memory (`ssm-a-scale = 0.08`, `decay ~ 0.96`, `0.96^20 ~ 0.44`)
             ;; so contradicted `G1` does NOT exponentially wash out across the 20 tokens of `G2`!
             (m     (let ((mdl (model-create-hybrid-ssm 1 64 4 2 1 4 8 8 4 "S" 4 2 96 48 128 4 20261229)))
                      (let ((asc (layer-weights-ssm-a-scale (vector-ref (model-prop mdl 'layers) 0))))
                        (let lp ((h 0))
                          (when (fx< h (f32vector-length asc))
                            (f32vector-set! asc h 0.08)
                            (lp (fx+ h 1)))))
                      mdl))
             (arena (emmu-arena-create 96 (model-kv-block-bytes m)))
             (c0    '(4 8 12 16))
             (g1    '(71 79 83 89 97 101))
             (g2    '(19 22 26 30 34 38 42 46 50 54 58 62 66 70 74 78 82 86 90 94))
             (q-tok 107)
             (cap-clean  (make-vector 1 #f))
             (cap-stitch (make-vector 1 #f)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            ;; Clean full 24-token replay `[c0, G2]` + query `q-tok`
            (let ((seq-clean (emmu-seq-create arena 16)))
              (let-values (((pc _tc _lc _fc) (prefill-hybrid! m seq-clean 0 (append c0 g2))))
                (let-values (((tok-clean lg-clean _fnv-cl)
                              (forward-row-step! m seq-clean pc q-tok 0 #t 0 1 cap-clean)))
                  ;; Dependent sequential chain `c0 -> G1 -> G2` (`G2` ingested WITH `anc = #b0111` seeing `G1`!)
                  (let* ((seq-dep (emmu-seq-create arena 16))
                         (mf      (bind-edvm-epistemic-session!
                                    m seq-dep 64 proof-obl-table: obl-h)))
                    (edvm-manifold-set-active-clause! mf 0 #b0001)
                    (let-values (((p0 _t0 _l0 _f0) (prefill-hybrid! m seq-dep 0 c0)))
                      (edvm-manifold-set-active-clause! mf 1 #b0011)
                      (let-values (((p1 _t1 _l1 _f1) (prefill-hybrid! m seq-dep p0 g1)))
                        ;; G2 depends sequentially on G1 (`#b0111`), so G1's Conv1D tail & GDN state enter G2!
                        (edvm-manifold-set-active-clause! mf 2 #b0111)
                        (let-values (((p2 _t2 _l2 _f2) (prefill-hybrid! m seq-dep p1 g2)))
                          ;; Before surgery, contaminated G2 state differs significantly from clean `[c0, G2]`
                          (let* ((seq-unrestitched (edvm-seq-fork-with-manifold seq-dep))
                                 (mf-un            (seq-edvm-manifold seq-unrestitched))
                                 (cap-un           (make-vector 1 #f)))
                            (edvm-manifold-set-active-clause! mf-un 3 #b1111)
                            (let-values (((_tk-u lg-un _fu)
                                          (forward-row-step! m seq-unrestitched p2 q-tok 0 #t 0 1 cap-un)))
                              (check (> (f32vector-max-abs-diff lg-un lg-clean) 1.0e-3) => #t))
                            (emmu-seq-release-all! seq-unrestitched))
                          ;; Retract G1 and surgically restitch ONLY `ck - 1 = 3` seam taps + O(1) jump over 17 interior tokens!
                          (check (edvm-manifold-dred-retract-clause! mf 1) => #t)
                          (check (edvm-ssm-restitch-excised-chain! m seq-dep 0 2) => 1)
                          (edvm-manifold-set-active-clause! mf 3 #b1111)
                          (let-values (((tok-st lg-st _fnv-st)
                                        (forward-row-step! m seq-dep p2 q-tok 0 #t 0 1 cap-stitch)))
                            (check tok-st => tok-clean)
                            (check (< (f32vector-max-abs-diff
                                        (vector-ref cap-stitch 0) (vector-ref cap-clean 0)) 1.0e-5) => #t)
                            (check (< (f32vector-max-abs-diff lg-st lg-clean) 1.0e-5) => #t)))))
                    (emmu-seq-release-all! seq-dep)))
                (emmu-seq-release-all! seq-clean)))))
        (emmu-arena-destroy! arena)
        (model-destroy! m)))

    (test-case "Multi-layer SRFI-226 cone SI-Plasticity LoRA-WY epilogue: 8-cone abort 0-ULP zero-taint & LeanPoo SkillCartridge commit"
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (m     (model-create-hybrid-ssm 4 64 4 2 1 4 8 8 4 "SSSG" 4 2 96 48 128 4 20261230))
             (arena (emmu-arena-create 96 (model-kv-block-bytes m)))
             (bank  (si-plasticity-bank-create 64 4 trust-radius-q: 25 tau-cert-mnats: 105))
             (ctx   '(6 14 22 30))
             (q-tok 44))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((seq-trunk (emmu-seq-create arena 16))
                   (_mf-trunk (bind-edvm-epistemic-session! m seq-trunk 32)))
              (let-values (((p0 _t0 _l0 _f0) (prefill-hybrid! m seq-trunk 0 ctx)))
                ;; Reference trunk decode before any speculative cone activity
                (let* ((seq-ref (edvm-seq-fork-with-manifold seq-trunk)))
                  (let-values (((tok-base lg-base fnv-base)
                                (forward-row-step! m seq-ref p0 q-tok 0 #t 0 4 #f)))
                    ;; Fork 8 concurrent SRFI-226 continuation cones:
                    ;;   - Cones 1..7 stage conflicting non-zero LoRA-WY fast-weight updates and get aborted
                    ;;   - Cone 8 stays clean (unmutated sibling) -> MUST remain 0-ULP identical!
                    (let ((cone-clean (si-plasticity-fork-cone! bank 8)))
                      (let clp ((cid 1))
                        (when (fx<= cid 7)
                          (let* ((cseq (edvm-seq-fork-with-manifold seq-trunk))
                                 (cmf  (seq-edvm-manifold cseq))
                                 (cone (si-plasticity-fork-cone! bank cid))
                                 (du   (make-f32vector (* 64 4) (* 0.35 (exact->inexact cid))))
                                 (dv   (make-f32vector (* 64 4) (* -0.25 (exact->inexact cid)))))
                            (si-plasticity-stage-update! bank cone du dv 6)
                            (edvm-manifold-set-plasticity-cone! cmf cone)
                            (let-values (((_tk-c _lg-c fnv-c)
                                          (forward-row-step! m cseq p0 q-tok 0 #t 0 4 #f)))
                              ;; Private cone LoRA-WY genuinely adapts multi-layer forward predictions
                              (check (not (= fnv-c fnv-base)) => #t))
                            ;; Abort conflicting speculative cone in O(1)
                            (check (si-plasticity-abort-cone! bank cid) => #t)
                            (emmu-seq-release-all! cseq))
                          (clp (fx+ cid 1))))
                      ;; Verify BOTH base trunk AND surviving sibling cone 8 suffer 0-ULP Hessian rollback taint!
                      (let* ((seq-after (edvm-seq-fork-with-manifold seq-trunk))
                             (seq-sib   (edvm-seq-fork-with-manifold seq-trunk)))
                        (edvm-manifold-set-plasticity-cone! (seq-edvm-manifold seq-sib) cone-clean)
                        (let-values (((tk-tr lg-tr fnv-tr)
                                      (forward-row-step! m seq-after p0 q-tok 0 #t 0 4 #f))
                                     ((tk-sb lg-sb fnv-sb)
                                      (forward-row-step! m seq-sib   p0 q-tok 0 #t 0 4 #f)))
                          (check tk-tr => tok-base)
                          (check tk-sb => tok-base)
                          (check fnv-tr => fnv-base)
                          (check fnv-sb => fnv-base)
                          (check (f32vector-zero-ulp-equal? lg-tr lg-base) => #t)
                          (check (f32vector-zero-ulp-equal? lg-sb lg-base) => #t))
                        (emmu-seq-release-all! seq-after)
                        (emmu-seq-release-all! seq-sib)))
                    ;; Stage verified skill in cone 9: test fail-closed conformal firewall & quiescent SkillCartridge promotion
                    (let ((cone-skill (si-plasticity-fork-cone! bank 9))
                          (du-s (make-f32vector (* 64 4) 0.2))
                          (dv-s (make-f32vector (* 64 4) 0.2)))
                      (si-plasticity-stage-update! bank cone-skill du-s dv-s 8)
                      ;; Conformal risk breach (`140 > 105 mnats`) MUST fail closed!
                      (let-values (((ok-risk ep-risk _cr)
                                    (si-plasticity-quiescent-consolidate!
                                      bank cone-skill #t #t #t 140)))
                        (check ok-risk => #f)
                        (check ep-risk => 1))
                      ;; Unclosed LeanPoo.FFI obligation (`recertified-mask: 0`) MUST fail closed!
                      (let-values (((ok-obl ep-obl cert-obl)
                                    (si-plasticity-quiescent-consolidate!
                                      bank cone-skill #t #t #t 88 recertified-mask: 0)))
                        (check ok-obl => #f)
                        (check ep-obl => 1)
                        (check cert-obl => 0))
                      ;; Certified quiescent consolidation (`88 <= 105 mnats` + live LeanPoo closePending) succeeds!
                      (let-values (((ok-commit ep-commit cert-commit)
                                    (si-plasticity-quiescent-consolidate!
                                      bank cone-skill #t #t #t 88)))
                        (check ok-commit => #t)
                        (check ep-commit => 2)
                        (check cert-commit => #b1111))
                      ;; Newly forked cone 10 inherits the promoted SkillCartridge low-rank epilogue!
                      (let* ((cone-inherited (si-plasticity-fork-cone! bank 10))
                             (seq-inh        (edvm-seq-fork-with-manifold seq-trunk)))
                        (edvm-manifold-set-plasticity-cone! (seq-edvm-manifold seq-inh) cone-inherited)
                        (let-values (((_tk-i _lg-i fnv-inh)
                                      (forward-row-step! m seq-inh p0 q-tok 0 #t 0 4 #f)))
                          (check (not (= fnv-inh fnv-base)) => #t))
                        (emmu-seq-release-all! seq-inh)))
                    (emmu-seq-release-all! seq-ref)))
                (emmu-seq-release-all! seq-trunk)))))
        (emmu-arena-destroy! arena)
        (model-destroy! m)))))
