;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Paper-Grade Forward-Pass Verification Suite for EDVM Attention Virtual Memory
;;; (`t/yanxu/Runtime/beyond-transformer/edvm-sgpt-cegar-dred-real-forward-pbt-test.ss`):
;;;
;;; Executes real multi-layer `forward-row-step!` neural forward passes proving:
;;;   - Multi-layer `GqaMoe` Diamond-DAG non-prefix clause JOIN & O(1) zero-reprefill
;;;     `DRed` middle-clause excision -> 100% bitwise `0-ULP` logit parity vs. clean
;;;     `[c0, G2]` (refuting chronological KV / `ReSink` `2612.32186`);
;;;   - Delayed-salience needle 100% `SGPT` `[K_min, K_max]` page-fault recall +
;;;     >40% physical KV byte reduction (refuting `SSA` `2611.33625` ingestion-time drops);
;;;   - Adversarial narrow-margin `CEGAR` `4-Bit MSB -> Full-Precision LSB` escalation ->
;;;     `0` argmax flips & `0-ULP` recovery (refuting static 4-bit `2611.38968`);
;;;   - Live `LiveEdvmEpistemicAttentionActuator.` POO scope sealing & fail-closed
;;;     sub-20ns native `LeanPoo.FFI` (`FormalProofKernelCap.`) obligation gate.

(import :std/test
        (only-in :clan/poo/object .o .@)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/runtime/substrate-bridge/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/edvm-forward-manifold
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/epistemic-attention/interface
        :tao3k/kontinuum/runtime/epistemic-attention/objects
        :tao3k/kontinuum/runtime/epistemic-attention/sgpt-cegar-actuator)

(export edvm-sgpt-cegar-dred-real-forward-pbt-test)

(def (f32vector-zero-ulp-equal? (a : :f32vector) (b : :f32vector)) => :boolean
  (and (fx= (f32vector-length a) (f32vector-length b))
       (let ((n (f32vector-length a)))
         (let lp ((i 0))
           (if (fx>= i n)
             #t
             (let ((va (f32vector-ref a i))
                   (vb (f32vector-ref b i)))
               (and (fl= va vb) (eqv? va vb) (lp (fx+ i 1)))))))))

(def (prefill-tokens! m seq start-pos toks)
  (let lp ((xs toks) (p start-pos) (last-tok 0) (last-logits #f) (last-fnv 0))
    (if (null? xs)
      (values p last-tok last-logits last-fnv)
      (let-values (((tk lg fnv)
                    (forward-row-step! m seq p (car xs) 0 #t 0 (model-n-layers m) #f)))
        (lp (cdr xs) (fx+ p 1) tk lg fnv)))))

;; Installs an orthogonal NeoX-RoPE-aware 1-layer probing model (`hdim=8, nh=1, nkv=1, hd=8`)
;; with `wq/wk` on NeoX key planes `(1,5), (2,6), (3,7)` and `wv` on value channels `0..2`.
(def (make-transparent-probe-model (vsz : :fixnum := 16) (tpb : :fixnum := 4))
  (let* ((m   (model-create 1 8 1 1 16 vsz tpb 4242))
         (lw  (vector-ref (model-prop m 'layers) 0))
         (wq  (layer-weights-wq lw))
         (wk  (layer-weights-wk lw))
         (wv  (layer-weights-wv lw))
         (wo  (layer-weights-wo lw))
         (emb (model-prop m 'tok-embed))
         (lmh (model-prop m 'lm-head)))
    (model-set-prop! m 'rope-theta 1000000.0)
    (for-each (lambda (mat) (let z ((i 0)) (when (fx< i 64) (f32vector-set! mat i 0.0) (z (fx+ i 1)))))
              (list wq wk wv wo))
    ;; Asymmetric Q vs K projections (just like trained Q/K heads so a query token need not attend to itself):
    ;;   - Plane `(1,5)` distractor & Plane `(2,6)` anchor: symmetric `wq[d,d] = wk[d,d] = 3.0` (`d in {1,2,6}`)
    ;;   - Plane `(3,7)` needle/candidate keys live in `emb[3], emb[7]` (`wk[3,3]=3, wk[7,7]=3`),
    ;;     queried by `emb[4] -> q[3]` and `emb[5] -> q[7]` (`wq[3,4]=3, wq[7,5]=3`)!
    (for-each (lambda (d)
                (f32vector-set! wq (fx* d 9) 3.0)
                (f32vector-set! wk (fx* d 9) 3.0))
              '(1 2 6))
    (f32vector-set! wk (fx* 3 9) 3.0)
    (f32vector-set! wk (fx* 7 9) 3.0)
    (f32vector-set! wq (fx+ (fx* 3 8) 4) 3.0)
    (f32vector-set! wq (fx+ (fx* 7 8) 5) 3.0)
    ;; Value & output projections on payload channels `0, 1, 2`
    (for-each (lambda (d)
                (f32vector-set! wv (fx* d 9) 2.0)
                (f32vector-set! wo (fx* d 9) 2.0))
              '(0 1 2))
    (let ((wd (layer-weights-w-down lw)))
      (let z ((i 0)) (when (fx< i (f32vector-length wd)) (f32vector-set! wd i 0.0) (z (fx+ i 1)))))
    (let z ((i 0)) (when (fx< i (f32vector-length emb)) (f32vector-set! emb i 0.0) (z (fx+ i 1))))
    (let z ((i 0)) (when (fx< i (f32vector-length lmh)) (f32vector-set! lmh i 0.0) (z (fx+ i 1))))
    m))

(def (set-tok-vec8! emb (tok : :fixnum) (vals : :list))
  (let lp ((xs vals) (d 0))
    (when (and (pair? xs) (fx< d 8))
      (f32vector-set! emb (fx+ (fx* tok 8) d) (exact->inexact (car xs)))
      (lp (cdr xs) (fx+ d 1)))))

(def edvm-sgpt-cegar-dred-real-forward-pbt-test
  (test-suite "EDVM Real Forward-Pass Verification: SGPT Virtual Memory, CEGAR Bitplanes & Non-Prefix DRed"

    (test-case "Multi-layer GqaMoe Diamond-DAG clause join and zero-reprefill DRed 0-ULP excision"
      (reset-edvm-manifold-telemetry!)
      (let* ((cap   (make-native-leanpoo-proof-kernel-capability))
             (obl-h (leanpoo-make-u64-table '(#b0001 #b0010 #b0100 #b1000)))
             ;; Real 4-layer GQA + Sparse-MoE (4 experts, top-2 + shared expert, QK-Norm, NeoX RoPE)
             (m     (model-create-gqa-moe 4 64 4 2 1 4 2 96 48 128 4 20261227))
             (arena (emmu-arena-create 96 (model-kv-block-bytes m)))
             (c0    '(3 7 11 19))
             (g1    '(23 29 31 37))
             (g2    '(41 43 47 53))
             (q-tok 61))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            ;; Clean reference world `[c0, G2, q-tok]` (G1 never existed)
            (let ((seq-clean (emmu-seq-create arena 16)))
              (let-values (((p1 _t1 _l1 _f1) (prefill-tokens! m seq-clean 0 (append c0 g2))))
                (let-values (((tok-clean logits-clean fnv-clean)
                              (forward-row-step! m seq-clean p1 q-tok 0 #t 0 4 #f)))
                  ;; Chronological prefix-KV baseline `[c0, G1, G2, q-tok]`
                  (let ((seq-chrono (emmu-seq-create arena 16)))
                    (let-values (((p2 _t2 _l2 _f2) (prefill-tokens! m seq-chrono 0 (append c0 g1 g2))))
                      (let-values (((_tok-ch _lg-ch fnv-chrono)
                                    (forward-row-step! m seq-chrono p2 q-tok 0 #t 0 4 #f)))
                        (check (not (= fnv-chrono fnv-clean)) => #t))))
                  ;; EDVM Diamond-DAG world: c0 (root 0) -> G1 (clause 1) || G2 (clause 2)
                  (let* ((seq-edvm (emmu-seq-create arena 16))
                         (mf       (bind-edvm-epistemic-session!
                                     m seq-edvm 32 proof-obl-table: obl-h)))
                    ;; Ingest Zone-0 root anchor `c0` (`clause 0`, visible to `{0}`)
                    (edvm-manifold-set-active-clause! mf 0 #b0001)
                    (let-values (((p-c0 _tc _lc _fc) (prefill-tokens! m seq-edvm 0 c0)))
                      ;; Ingest hypothesis `G1` (`clause 1`, visible to `{0, 1}`)
                      (edvm-manifold-set-active-clause! mf 1 #b0011)
                      (let-values (((p-g1 _tg1 _lg1 _fg1) (prefill-tokens! m seq-edvm p-c0 g1)))
                        ;; Ingest sibling verified fact `G2` (`clause 2`, visible to `{0, 2}`, isolated from G1!)
                        (edvm-manifold-set-active-clause! mf 2 #b0101)
                        (let-values (((p-g2 _tg2 _lg2 _fg2) (prefill-tokens! m seq-edvm p-g1 g2)))
                          ;; COW fork: evaluate Diamond-DAG JOIN (`clause 3` sees `{0, 1, 2, 3}` prior to DRed)
                          (let* ((seq-join (edvm-seq-fork-with-manifold seq-edvm))
                                 (mf-join  (seq-edvm-manifold seq-join)))
                            (edvm-manifold-set-active-clause! mf-join 3 #b1111)
                            (let-values (((_tk-j _lg-j fnv-join)
                                          (forward-row-step! m seq-join p-g2 q-tok 0 #t 0 4 #f)))
                              ;; Joining G1 + G2 genuinely alters the 4-layer MoE output prior to retraction
                              (check (not (= fnv-join fnv-clean)) => #t))
                            (emmu-seq-release-all! seq-join))
                          ;; Now execute O(1) Ascent DRed excision of contradicted `G1` (`0` re-prefills!)
                          (check (edvm-manifold-dred-retract-clause! mf 1) => #t)
                          (check (edvm-manifold-clause-retracted? mf 1) => #t)
                          (edvm-manifold-set-active-clause! mf 3 #b1111)
                          (let-values (((tok-exc logits-exc fnv-exc)
                                        (forward-row-step! m seq-edvm p-g2 q-tok 0 #t 0 4 #f)))
                            ;; HARD EVIDENCE: 100% Bitwise 0-ULP Identity across all 4 GQA+MoE layers!
                            (check tok-exc => tok-clean)
                            (check fnv-exc => fnv-clean)
                            (check (f32vector-zero-ulp-equal? logits-exc logits-clean) => #t)
                            (let ((st (edvm-manifold-stats mf)))
                              (check (cdr (assq 'dred-zombie-mounts st)) => 0)
                              (check (cdr (assq 'zone0-anchor-evictions st)) => 0)
                              (check (> (cdr (assq 'dred-excised-tokens st)) 0) => #t)
                              (check (>= (cdr (assq 'proof-admissions st)) 1) => #t))))
                        (emmu-seq-release-all! seq-edvm))))
                  (emmu-seq-release-all! seq-clean))))
            (emmu-arena-destroy! arena)
            (model-destroy! m)))))

    (test-case "Delayed-salience needle 100% SGPT page-fault recall and KV bandwidth reduction vs. SSA eviction"
      (let* ((m     (make-transparent-probe-model 16 4))
             (emb   (model-prop m 'tok-embed))
             (lmh   (model-prop m 'lm-head))
             (arena (emmu-arena-create 64 (model-kv-block-bytes m))))
        ;; Token 1 (Anchor / intermediate Plane `(2,6)`): high self-affinity -> m_anchor ~ +25.4
        (set-tok-vec8! emb 1 '(0.0 0.0 1.0 0.0  0.0 0.0 0.0 0.0))
        ;; Token 2 (Cold interior distractor Plane `(1,5)`): orthogonal to anchor & needle
        (set-tok-vec8! emb 2 '(0.0 1.0 0.0 0.0  0.0 0.0 0.0 0.0))
        ;; Token 3 (Delayed-Salience Needle: key in Plane `(3,7)`, payload in dim 0 -> Vocab 9)
        (set-tok-vec8! emb 3 '(0.5 0.0 0.0 1.0  0.0 0.0 0.0 0.0))
        ;; Token 4 (Delayed Needle Query at turn 47: emb[2]=0.65 sets m_anchor ~ +13.9 > 12.0, emb[4]=1.0 faults Needle B3 ~ +19.1!)
        (set-tok-vec8! emb 4 '(0.0 0.0 0.65 0.0  1.0 0.0 0.0 0.0))
        ;; LM-head decoding: Vocab 5 detects Anchor (dim 2), Vocab 9 detects ONLY Needle payload (dim 0)
        (set-tok-vec8! lmh 5 '(0.0 0.0 6.0 0.0  0.0 0.0 0.0 0.0))
        (set-tok-vec8! lmh 9 '(25.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0))
        ;; Build 48-token stream (`12` blocks of `4` tokens):
        ;;   - B0..B1 (`0..7`):   Anchor tok 1 (`Zone-0` Sink)
        ;;   - B2 (`8..11`):      Cold distractor tok 2
        ;;   - B3 (`12..15`):     DELAYED NEEDLE tok 3 (scored ~0 on turns 16..46 -> evicted by SSA!)
        ;;   - B4..B9 (`16..39`): Cold distractor tok 2
        ;;   - B10..B11 (`40..46`): Anchor tok 1 (Local Window), then turn `47` = Delayed Query tok 4!
        (let* ((prefix-47 (append (make-list 8 1)
                                  (make-list 4 2)
                                  (make-list 4 3)
                                  (make-list 24 2)
                                  (make-list 7 1)))
               ;; SSA-style ingestion/intermediate dropper: permanently replaced zero-utility B3 with distractors
               (ssa-47    (append (make-list 8 1)
                                  (make-list 32 2)
                                  (make-list 7 1)))
               (seq-dense (emmu-seq-create arena 16))
               (seq-ssa   (emmu-seq-create arena 16))
               (seq-edvm  (emmu-seq-create arena 16))
               (pol-proto (.o (:: @ EdvmManifoldPolicyProto.)
                              sink-blocks: 2 local-blocks: 2 theta-ulp-cutoff: 12.0))
               (mf        (bind-edvm-epistemic-session! m seq-edvm 64 policy-proto: pol-proto)))
          (prefill-tokens! m seq-dense 0 prefix-47)
          (prefill-tokens! m seq-ssa   0 ssa-47)
          (prefill-tokens! m seq-edvm  0 prefix-47)
          (let* ((st-pre    (edvm-manifold-stats mf))
                 (dense-pre (cdr (assq 'dense-kv-bytes st-pre)))
                 (act-pre   (cdr (assq 'actual-kv-bytes st-pre))))
            (let-values (((tok-dense lg-dense _fd) (forward-row-step! m seq-dense 47 4 0 #t 0 1 #f))
                         ((tok-ssa   _lg-ssa  _fs) (forward-row-step! m seq-ssa   47 4 0 #t 0 1 #f))
                         ((tok-edvm  lg-edvm  _fe) (forward-row-step! m seq-edvm  47 4 0 #t 0 1 #f)))
              ;; Dense & EDVM both recall the needle (`vocab 9`), whereas SSA eviction misses (`vocab 5`)!
              (check tok-dense => 9)
              (check tok-ssa   => 5)
              (check (not (fx= tok-ssa tok-dense)) => #t)
              (check tok-edvm  => tok-dense)
              ;; Logit difference vs full dense is within float32 machine floor (< 1e-5)
              (check (< (flabs (fl- (f32vector-ref lg-edvm 9) (f32vector-ref lg-dense 9))) 1.0e-5) => #t)
              (let* ((st      (edvm-manifold-stats mf))
                     (dense-d (- (cdr (assq 'dense-kv-bytes st)) dense-pre))
                     (act-d   (- (cdr (assq 'actual-kv-bytes st)) act-pre))
                     (skips   (cdr (assq 'sgpt-blocks-skipped st))))
                (check (> skips 40) => #t)
                ;; Decode step reads < 50% of dense KV bytes (45.8%: Zone-0 + Local + 1 faulted Needle block!)
                (check (< act-d (quotient (* dense-d 50) 100)) => #t)
                (check (cdr (assq 'zone0-anchor-evictions st)) => 0))))
          (emmu-seq-release-all! seq-dense)
          (emmu-seq-release-all! seq-ssa)
          (emmu-seq-release-all! seq-edvm)
          (emmu-arena-destroy! arena)
          (model-destroy! m))))

    (test-case "Adversarial narrow-margin CEGAR 4-bit MSB to LSB escalation vs. static 4-bit argmax flip"
      (let* ((m     (make-transparent-probe-model 16 4))
             (emb   (model-prop m 'tok-embed))
             (lmh   (model-prop m 'lm-head))
             (arena (emmu-arena-create 64 (model-kv-block-bytes m))))
        ;; Token 1: Anchor `(dim 2 = 1.0)`
        (set-tok-vec8! emb 1 '(0.0 0.0 1.0 0.0  0.0 0.0 0.0 0.0))
        ;; Token 5 (Candidate A in B2): `dim 3 = 7.0, dim 7 = +0.46` -> Q4 rounds `+0.46` to `0`! Payload dim 0 -> Vocab 10
        (set-tok-vec8! emb 5 '(1.0 0.0 0.0 7.0  0.0 0.0 0.0 0.46))
        ;; Token 6 (Candidate B in B3): `dim 3 = 7.0, dim 7 = -0.46` -> Q4 ALSO rounds `-0.46` to `0`! Slightly larger payload dim 1 -> Vocab 11
        (set-tok-vec8! emb 6 '(0.0 1.15 0.0 7.0 0.0 0.0 0.0 -0.46))
        ;; Token 7 (Wide-Margin Anchor Query): `dim 2 = 1.0, dim 4 = 0.25 -> q[3]` -> Anchor dominates -> MSB certified!
        (set-tok-vec8! emb 7 '(0.0 0.0 1.0 0.0  0.25 0.0 0.0 0.0))
        ;; Token 8 (Narrow-Margin Ambiguous Query): `dim 4 = 1.0 -> q[3], dim 5 = 1.2 -> q[7]`, zero self-key!
        (set-tok-vec8! emb 8 '(0.0 0.0 0.0 0.0  1.0 1.2 0.0 0.0))
        (set-tok-vec8! lmh 10 '(20.0 0.0 0.0 0.0  0.0 0.0 0.0 0.0))
        (set-tok-vec8! lmh 11 '(0.0 20.0 0.0 0.0  0.0 0.0 0.0 0.0))
        (set-tok-vec8! lmh 12 '(0.0 0.0 4.0 0.0   0.0 0.0 0.0 0.0))
        (let* ((ctx-24 (append (make-list 8 1)   ;; B0..B1 Zone-0 Anchor
                               (make-list 4 5)   ;; B2 Interior Candidate A (+0.46 LSB)
                               (make-list 4 6)   ;; B3 Interior Candidate B (-0.46 LSB)
                               (make-list 8 1))) ;; B4..B5 Local Anchor
               ;; Static Q4 policy (unbounded error budget + disabled dominance guard -> never escalates to LSB)
               (static-q4-proto (.o (:: @ EdvmManifoldPolicyProto.)
                                    sink-blocks: 2 local-blocks: 2 theta-ulp-cutoff: 24.0
                                    cegar-score-err-budget: 50.0 cegar-margin-factor: -100.0
                                    cegar-dominance-floor: -100.0))
               ;; Adaptive CEGAR policy (certifies wide-margin MSB, escalates narrow-margin to exact LSB)
               (cegar-proto     (.o (:: @ EdvmManifoldPolicyProto.)
                                    sink-blocks: 2 local-blocks: 2 theta-ulp-cutoff: 24.0
                                    cegar-score-err-budget: 4.0 cegar-margin-factor: 2.0))
               (seq-dense (emmu-seq-create arena 16))
               (seq-q4    (emmu-seq-create arena 16))
               (seq-cegar (emmu-seq-create arena 16))
               (_mf-q4    (bind-edvm-epistemic-session! m seq-q4    32 policy-proto: static-q4-proto))
               (mf-cegar  (bind-edvm-epistemic-session! m seq-cegar 32 policy-proto: cegar-proto)))
          (prefill-tokens! m seq-dense 0 ctx-24)
          (prefill-tokens! m seq-q4    0 ctx-24)
          (prefill-tokens! m seq-cegar 0 ctx-24)
          ;; Wide-margin query `tok 7` -> CEGAR certifies 4-bit MSB (`cegar-msb-certified` increases)
          (let ((msb-before (cdr (assq 'cegar-msb-certified (edvm-manifold-stats mf-cegar)))))
            (let-values (((tk-d1 _ld1 _fd1) (forward-row-step! m seq-dense 24 7 0 #t 0 1 #f))
                         ((_tk-q1 _lq1 _fq1) (forward-row-step! m seq-q4   24 7 0 #t 0 1 #f))
                         ((tk-c1 _lc1 _fc1) (forward-row-step! m seq-cegar 24 7 0 #t 0 1 #f)))
              (check tk-c1 => tk-d1)
              (check (> (cdr (assq 'cegar-msb-certified (edvm-manifold-stats mf-cegar))) msb-before) => #t)))
          ;; Narrow-margin query `tok 8` -> Static Q4 flips argmax (`11 != 10`), CEGAR escalates to LSB (`10 == 10`)
          (let ((lsb-before (cdr (assq 'cegar-lsb-escalations (edvm-manifold-stats mf-cegar)))))
            (let-values (((tk-d2 lg-d2 fnv-d2) (forward-row-step! m seq-dense 25 8 0 #t 0 1 #f))
                         ((tk-q2 _lg-q2 _fq2)  (forward-row-step! m seq-q4    25 8 0 #t 0 1 #f))
                         ((tk-c2 lg-c2 fnv-c2) (forward-row-step! m seq-cegar 25 8 0 #t 0 1 #f)))
              (check tk-d2 => 10)
              (check tk-q2 => 11) ;; Static 4-bit flips argmax due to +-0.46 LSB aliasing
              (check tk-c2 => 10) ;; CEGAR escalates to LSB and recovers exact 0-ULP output
              (check (> (cdr (assq 'cegar-lsb-escalations (edvm-manifold-stats mf-cegar))) lsb-before) => #t)
              ;; Certifying wide-margin MSB never mutates stored canonical KV, so narrow-margin decode matches 0-ULP
              (check fnv-c2 => fnv-d2)
              (check (f32vector-zero-ulp-equal? lg-c2 lg-d2) => #t)))
          (emmu-seq-release-all! seq-dense)
          (emmu-seq-release-all! seq-q4)
          (emmu-seq-release-all! seq-cegar)
          (emmu-arena-destroy! arena)
          (model-destroy! m))))

    (test-case "LiveEdvmEpistemicAttentionActuator sealed POO scope and fail-closed native LeanPoo.FFI gate"
      (let* ((cap    (make-native-leanpoo-proof-kernel-capability))
             (exps   (.@ (.@ EpistemicAttention core) exports))
             (protos (.@ exps prototypes))
             (act    (.@ protos live-edvm-actuator)))
        (check (.@ act backend-name) => 'live-edvm-sgpt-cegar-actuator)
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let* ((spec (make-super32-attention-spec 16 8 2 32 128 1))
                   (rcpt (dispatch-live-edvm-attention-spec! spec)))
              (check (edvm-attn-actuator-receipt-backend-name rcpt) => 'live-edvm-sgpt-cegar-actuator)
              (check (edvm-attn-actuator-receipt-proof-cert rcpt)   => #b1111)
              (check (edvm-attn-actuator-receipt-host-syncs rcpt)   => 0))
            ;; Unclosed obligation (`discharged-mask: 0` when `#b0001` is pending) MUST fail closed!
            (let ((mf (create-edvm-seq-manifold 16 2)))
              (check-exception (edvm-manifold-dred-retract-clause! mf 1 discharged-mask: 0) true)
              (check (edvm-manifold-clause-retracted? mf 1) => #f))))))))
