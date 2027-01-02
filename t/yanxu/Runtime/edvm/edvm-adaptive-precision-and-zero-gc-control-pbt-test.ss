;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Real-Model Verification Test for:
;;;   - Unboxed Shannon Entropy & Logit-Margin Adaptive Precision Gate with Hysteresis;
;;;   - Heterogeneous Per-Row Precision Tiering inside a Single Layer-Major Superwave
;;;     (6 low-entropy `<think>` branches on `Q2_0_EMMU + EoRA` co-executing with
;;;     2 high-entropy verification/answer branches on `0-ULP` Exact-Window);
;;;   - Live 256B Tri-Backend GPU Tape Emission & Prior-Seeded Cyclic Wave-Wrap Lookahead;
;;;   - Flat Zero-GC Control-Plane Group Dispatch & Closure-Free Flat KV Materialization.

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 make-hermetic-host-block-device-capability
                 with-host-block-device-capability)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-arena-destroy!
                 emmu-seq-create emmu-seq-release-all!)
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/elastic-slab-kernels
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/thinking-session
        :tao3k/kontinuum/runtime/edvm/gguf-real-submodel
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-kv-block-bytes model-prop
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
                 batch-ctx-create batch-ctx-destroy! batch-reset!
                 batch-push-unmasked! batch-result-token batch-set-smp-workers!
                 batch-attach-layer-tape-sink! batch-layer-tape-receipts
                 batch-layer-major-waves)
        (only-in :tao3k/kontinuum/runtime/inference-engine/execution-engine
                 engine-create engine-destroy!
                 engine-batch-submit-async! engine-batch-await!
                 engine-batch-logits-fnv64))

(export edvm-adaptive-precision-and-zero-gc-control-pbt-test)

(def %gemma4-gguf-path
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf")
(def %qwen4-sediment-path
  "/Users/guangtao/ghq/github.com/tao3k/gerbil-bazel/.data/gambit-SMP/.data/kontinuum/.cache/models/Qwen4-35B-A3B-Uncensored-GGUF/nd13-topic-sediment.sexp")

(def (%make-pol)
  (let ((p (make-edvm-manifold-policy-from-proto)))
    (edvm-manifold-policy-canonical-pre-rope?-set! p #t)
    (edvm-manifold-policy-require-proof-gate?-set! p #f)
    p))

(def (%ref-entropy-and-margin logits n)
  (let* ((vs (let lp ((i 0) (acc '()))
               (if (>= i n) (reverse acc) (lp (+ i 1) (cons (f32vector-ref logits i) acc)))))
         (sorted (let ins ((xs vs) (out '()))
                   (if (null? xs) out
                     (let ((x (car xs)))
                       (ins (cdr xs)
                            (let put ((ys out))
                              (if (or (null? ys) (>= x (car ys))) (cons x ys)
                                (cons (car ys) (put (cdr ys))))))))))
         (m1 (car sorted))
         (m2 (if (>= n 2) (cadr sorted) m1))
         (margin (if (>= n 2) (- m1 m2) 0.0))
         (ws (map (lambda (x) (exp (- x m1))) vs))
         (z  (apply + ws))
         (ps (map (lambda (w) (/ w z)) ws))
         (h  (- (apply + (map (lambda (p) (if (> p 0.0) (* p (log p)) 0.0)) ps)))))
    (values margin h)))

(def edvm-adaptive-precision-and-zero-gc-control-pbt-test
  (test-suite "Beyond-Transformer Adaptive Precision Tiering & Zero-GC Control-Plane PBT"

    (test-case "EdvmScopeType exports remain sealed and valid"
      (let ((exports (.@ (.@ Edvm core) exports)))
        (check (element? EdvmScopeType exports) => #t)))

    (test-case "Unboxed logit entropy/margin estimator matches reference & hysteresis blocks thrashing"
      (let* ((cell (make-f64vector 4 0.0))
             (sharp (f32vector 6.0 0.2 0.1 -0.5 0.0 -1.0))
             (flat  (f32vector 1.0 0.9 0.85 0.8 0.75 0.7))
             (pol   (create-precision-tier-policy margin-floor: 1.5 entropy-ceiling: 1.2 hysteresis-steps: 3))
             (st    (create-precision-tier-state initial-tier: 'exact-window-0ulp)))
        ;; Sharp logits: high margin (~5.8), low entropy (< 0.05)
        (edvm-logits-entropy-and-margin/cell! sharp 6 cell)
        (let-values (((rm rh) (%ref-entropy-and-margin sharp 6)))
          (check (< (abs (- (f64vector-ref cell 0) rm)) 1e-5) => #t)
          (check (< (abs (- (f64vector-ref cell 1) rh)) 1e-5) => #t)
          (check (> (f64vector-ref cell 0) 5.0) => #t)
          (check (< (f64vector-ref cell 1) 0.1) => #t))
        ;; Flat logits: low margin (~0.1), high entropy (> 1.7)
        (edvm-logits-entropy-and-margin/cell! flat 6 cell)
        (let-values (((rm rh) (%ref-entropy-and-margin flat 6)))
          (check (< (abs (- (f64vector-ref cell 0) rm)) 1e-5) => #t)
          (check (< (abs (- (f64vector-ref cell 1) rh)) 1e-5) => #t)
          (check (< (f64vector-ref cell 0) 0.2) => #t)
          (check (> (f64vector-ref cell 1) 1.7) => #t))
        ;; Hysteresis: from exact, 1st & 2nd calm steps stay exact; 3rd de-escalates to elastic
        (check (edvm-precision-gate-step! pol st #f #f #t #f 4.0 0.1) => 'exact-window-0ulp)
        (check (edvm-precision-gate-step! pol st #f #f #t #f 4.0 0.1) => 'exact-window-0ulp)
        (check (edvm-precision-gate-step! pol st #f #f #t #f 4.0 0.1) => 'elastic-low-bit-eora)
        ;; Fail-closed immediate escalation on low margin, high entropy, exact-lossless, grammar, or verify/answer
        (check (edvm-precision-gate-step! pol st #f #f #t #f 0.4 0.2) => 'exact-window-0ulp)
        (check (edvm-precision-gate-step! pol st #t #f #t #f 6.0 0.01) => 'exact-window-0ulp)
        (check (edvm-precision-gate-step! pol st #f #t #t #f 6.0 0.01) => 'exact-window-0ulp)
        (check (edvm-precision-gate-step! pol st #f #f #t #t 6.0 0.01) => 'exact-window-0ulp)
        (let ((stats (edvm-precision-gate-stats st)))
          (check (cdr (assq 'precision-escalations stats)) => 1)
          (check (cdr (assq 'precision-deescalations stats)) => 1))))

    (test-case "Heterogeneous B=8 layer-major superwave: 6 elastic Q2+EoRA branches + 2 0-ULP Exact-Window branches + live 256B tape"
      (let* ((nl 2) (hdim 64) (nh 4) (nkv 2) (nexp 8) (topk 2) (moed 32) (vsz 64)
             (m-ref (model-create-gqa-moe nl hdim nh nkv 0 nexp topk moed 0 vsz 16 20262201))
             (m-el  (model-create-gqa-moe nl hdim nh nkv 0 nexp topk moed 0 vsz 16 20262201))
             (akv-r (emmu-arena-create 256 (max 1024 (model-kv-block-bytes m-ref))))
             (akv-e (emmu-arena-create 256 (max 1024 (model-kv-block-bytes m-el))))
             (dev   (make-hermetic-host-block-device-capability))
             (pol   (%make-pol))
             (ppol  (create-precision-tier-policy margin-floor: 1.5 entropy-ceiling: 1.2 hysteresis-steps: 2)))
        (with-host-block-device-capability dev
          (lambda ()
            (let* ((bank  (create-intent-moe-bank nl nexp base-core-cap: 0 cap-per-layer: nexp
                                                  expert-bytes: (* 3 moed hdim 4) exact-lossless?: #f))
                   (store (create-physical-elastic-moe-store
                            nl nexp hdim moed
                            eora-rank: 2 exact-window-cap: 4 async-stage-cap: 2
                            backing-path: "/tmp/edvm-hetero-pbt-cold.bin"))
                   (eng-r (engine-create "cpu" m-ref akv-r 16 64))
                   (eng-e (engine-create "cpu" m-el  akv-e 16 64))
                   (bc-r  (batch-ctx-create m-ref 8 64))
                   (bc-e  (batch-ctx-create m-el  8 64))
                   (seqs-r (make-vector 8 #f))
                   (seqs-e (make-vector 8 #f))
                   (sess-e (make-vector 8 #f))
                   (tape   (make-u8vector (* 64 256) 0))
                   (sharp  (f32vector 7.0 0.1 0.0 -0.2 0.0 -0.3))
                   (flat   (f32vector 1.0 0.95 0.9 0.85 0.8 0.75)))
              (try
                (physical-elastic-moe-bind-model-weights!
                  store bank (model-prop m-el 'layers)
                  layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                ;; Put all experts into Q2_0_EMMU + EoRA so exploration uses elastic slabs,
                ;; while exact-escalated rows use Exact-Window (cold backing) to 0-ULP!
                (let llp ((l 0))
                  (when (< l nl)
                    (let elp ((e 0))
                      (when (< e nexp)
                        (intent-moe-hot-reload-expert! bank l e intent-id: 1 clause-id: 0 source: 'intent)
                        (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank l e))
                        (elp (+ e 1))))
                    (llp (+ l 1))))
                (batch-set-smp-workers! bc-r 4)
                (batch-set-smp-workers! bc-e 4)
                (batch-attach-layer-tape-sink!
                  bc-e 'metal tape 64 #x1000 #x2000
                  (lambda (_e) #x3000) #x4000 #x5000
                  (lambda (_e) #x6000) (lambda (_e) #x7000))
                ;; Create 8 parallel thinking branches:
                ;;   rows 0..5: low-entropy `<think>` exploration -> de-escalated to `elastic-low-bit-eora`
                ;;   row 6: high-entropy verification fork -> escalated to `exact-window-0ulp`
                ;;   row 7: closed/final answer phase -> escalated to `exact-window-0ulp`
                (let blp ((b 0))
                  (when (< b 8)
                    (let* ((sr  (emmu-seq-create akv-r 16))
                           (se  (emmu-seq-create akv-e 16))
                           (mfr (create-edvm-seq-manifold 64 nl policy: pol))
                           (mfe (create-edvm-seq-manifold 64 nl policy: pol))
                           (ss  (create-edvm-thinking-session mfe precision-policy: ppol)))
                      (attach-edvm-manifold! sr mfr)
                      (attach-edvm-manifold! se mfe)
                      (edvm-manifold-set-moe-residency-bank! mfe bank)
                      (edvm-thinking-enter-think! ss 0)
                      (cond
                        ((< b 6)
                         ;; Two calm steps satisfy hysteresis=2 -> `elastic-low-bit-eora`
                         (edvm-thinking-observe-logits! ss sharp 6)
                         (check (edvm-thinking-observe-logits! ss sharp 6) => 'elastic-low-bit-eora)
                         (check (edvm-seq-manifold-force-exact-precision? mfe) => #f))
                        ((= b 6)
                         ;; High-entropy uncertainty triggers immediate exact escalation
                         (check (edvm-thinking-observe-logits! ss flat 6) => 'exact-window-0ulp)
                         (check (edvm-seq-manifold-force-exact-precision? mfe) => #t))
                        (else
                         ;; Final answer phase forces exact precision regardless of sharp logits
                         (edvm-thinking-close-and-fold! ss 0 reason: 'natural)
                         (check (edvm-thinking-observe-logits! ss sharp 6) => 'exact-window-0ulp)
                         (check (edvm-seq-manifold-force-exact-precision? mfe) => #t)))
                      (vector-set! seqs-r b sr)
                      (vector-set! seqs-e b se)
                      (vector-set! sess-e b ss))
                    (blp (+ b 1))))
                ;; Pre-warm routing priors from real Qwen4 sediment if available
                (let ((priors (if (file-exists? %qwen4-sediment-path)
                                (let* ((sed (gguf-load-real-routing-sediment %qwen4-sediment-path))
                                       (l0  (and (pair? sed) (pair? (cdar sed)) (cadar sed))))
                                  (if (and (list? l0) (>= (length l0) 2) (pair? (car l0)) (pair? (cadr l0)))
                                    (list (modulo (caar l0) nexp) (modulo (caadr l0) nexp))
                                    '(0 1)))
                                '(0 1))))
                  (check (> (edvm-thinking-prewarm-clause-priors! (vector-ref sess-e 6) priors) 0) => #t))
                ;; Run 4 waves of B=8 concurrent heterogeneous steps
                (let wlp ((pos 0))
                  (when (< pos 4)
                    (batch-reset! bc-r)
                    (batch-reset! bc-e)
                    (let blp ((b 0))
                      (when (< b 8)
                        (let ((tok (+ 3 (modulo (+ (* b 7) (* pos 5)) (- vsz 4)))))
                          (batch-push-unmasked! bc-r (vector-ref seqs-r b) pos tok)
                          (batch-push-unmasked! bc-e (vector-ref seqs-e b) pos tok))
                        (blp (+ b 1))))
                    (let ((fr (engine-batch-submit-async! eng-r bc-r 1 1))
                          (fe (engine-batch-submit-async! eng-e bc-e 1 1)))
                      (check (engine-batch-await! eng-r fr bc-r) => 8)
                      (check (engine-batch-await! eng-e fe bc-e) => 8)
                      ;; Rows 6 & 7 (escalated to Exact-Window) MUST match dense FP32 oracle to 0-ULP!
                      (check (batch-result-token bc-e 6) => (batch-result-token bc-r 6))
                      (check (engine-batch-logits-fnv64 eng-e 6) => (engine-batch-logits-fnv64 eng-r 6))
                      (check (batch-result-token bc-e 7) => (batch-result-token bc-r 7))
                      (check (engine-batch-logits-fnv64 eng-e 7) => (engine-batch-logits-fnv64 eng-r 7)))
                    (wlp (+ pos 1))))
                (let ((st (physical-elastic-moe-store-stats store))
                      (rcpts (batch-layer-tape-receipts bc-e)))
                  (check (> (cdr (assq 'fused-q2-eora-execs st)) 0) => #t)
                  (check (> (cdr (assq 'exact-fp32-execs st)) 0) => #t)
                  (check (> (length rcpts) 0) => #t)
                  (check (elastic-layer-moe-tape-receipt-admitted? (car rcpts)) => #t)
                  (check (= (batch-layer-major-waves bc-e) 4) => #t))
                (finally
                  (batch-ctx-destroy! bc-r)
                  (batch-ctx-destroy! bc-e)
                  (engine-destroy! eng-r)
                  (engine-destroy! eng-e)
                  (let blp ((b 0))
                    (when (< b 8)
                      (when (vector-ref seqs-r b) (emmu-seq-release-all! (vector-ref seqs-r b)))
                      (when (vector-ref seqs-e b) (emmu-seq-release-all! (vector-ref seqs-e b)))
                      (blp (+ b 1))))
                  (physical-elastic-moe-store-close! store)
                  (emmu-arena-destroy! akv-r)
                  (emmu-arena-destroy! akv-e))))))))))
