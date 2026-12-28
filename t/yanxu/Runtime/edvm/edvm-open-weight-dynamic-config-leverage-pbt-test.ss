;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; PBT Suite: Open-Weight Scientific Leverage via Pure Scheme & `:clan/poo`
;;; `DynamicConfig` (Shannon Reverse Water-Filling EoRA Rank Allocation,
;;; Conformal-Risk-Bounded `SGPT` Calibration, Selective Recertification Framing,
;;; and Heterogeneous Wave `any-row-force-exact?` Async Exact-Window Lookahead).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/inference-engine/batch-layer-major
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/open-weight-leverage)

(export edvm-open-weight-dynamic-config-leverage-pbt-test)

(def (%make-skewed-matrix (rows : :fixnum) (cols : :fixnum) (amp : :flonum) (rank1-amp : :flonum))
  (let ((w (make-f32vector (fx* rows cols) 0.0)))
    (let rlp ((r 0))
      (when (fx< r rows)
        (let ((u (flsin (fl* 0.17 (exact->inexact (fx+ r 1))))))
          (let clp ((c 0))
            (when (fx< c cols)
              (let* ((v (flcos (fl* 0.13 (exact->inexact (fx+ c 1)))))
                     (n (fl* amp (flsin (exact->inexact (fx+ (fx* r 31) (fx* c 17) 3))))))
                (f32vector-set! w (fx+ (fx* r cols) c) (fl+ n (fl* rank1-amp u v))))
              (clp (fx+ c 1)))))
        (rlp (fx+ r 1))))
    w))

(def (%matrix-eora-residual-sq (w : :f32vector) (rows : :fixnum) (cols : :fixnum) (rk : :fixnum))
  (let ((q2 (pack-matrix-q2-0-emmu w 0 rows cols)))
    (when (fx> rk 0)
      (fit-eora-residual! q2 w 0 rk iters: 4))
    (let* ((deq (dequant-q2-eora-matrix-f32 q2))
           (n   (f32vector-length w)))
      (let lp ((i 0) (acc 0.0))
        (if (fx>= i n) acc
          (let ((d (fl- (f32vector-ref w i) (f32vector-ref deq i))))
            (lp (fx+ i 1) (fl+ acc (fl* d d)))))))))

(def edvm-open-weight-dynamic-config-leverage-pbt-test
  (test-suite "Runtime.Edvm Open-Weight DynamicConfig Leverage & Heterogeneous Lookahead PBT"

    (test-case "EdvmScopeType seals all Open-Weight DynamicConfig exports under unified Edvm"
      (let ((exps (.@ (.@ Edvm core) exports)))
        (check (element? EdvmScopeType exps) => #t)
        (check (procedure? (.@ exps physical-elastic-moe-set-rank-schedule!)) => #t)
        (check (procedure? (.@ exps physical-elastic-moe-slot-eora-rank)) => #t)
        (check (procedure? (.@ exps edvm-waterfill-eora-ranks)) => #t)
        (check (procedure? (.@ exps edvm-calibrate-open-weight-sgpt-cutoff)) => #t)
        (check (procedure? (.@ exps edvm-profile-open-weight-model)) => #t)
        (check (procedure? (.@ exps edvm-synthesize-open-weight-dynamic-config)) => #t)
        (check (procedure? (.@ exps edvm-apply-open-weight-dynamic-config!)) => #t)
        (check (procedure? (.@ exps edvm-recertify-open-weight-dynamic-config!)) => #t)))

    (test-case "Shannon reverse water-filling conserves rank budget and strictly beats uniform rank on skewed weights"
      (let* ((ens   (f64vector 120.0 95.0 12.0 8.0 3.0 2.0 0.8 0.2))
             (ranks (edvm-waterfill-eora-ranks ens 16 max-rank: 8 step-rank: 2))
             (tot   (let lp ((i 0) (s 0))
                      (if (fx>= i 8) s (lp (fx+ i 1) (fx+ s (s32vector-ref ranks i)))))))
        (check tot => 16)
        (check (fx> (s32vector-ref ranks 0) (s32vector-ref ranks 7)) => #t)
        (check (fx<= (s32vector-ref ranks 0) 8) => #t)
        (check (fx= (s32vector-ref ranks 7) 0) => #t))
      ;; Direct empirical check on 4 skewed weight matrices at equal total rank budget = 8
      (let* ((w0 (%make-skewed-matrix 64 64 0.05 2.5))
             (w1 (%make-skewed-matrix 64 64 0.05 2.0))
             (w2 (%make-skewed-matrix 64 64 0.02 0.1))
             (w3 (%make-skewed-matrix 64 64 0.02 0.05))
             (ws (vector w0 w1 w2 w3))
             (ev (f64vector (edvm-measure-matrix-q2-residual-sq w0 64 64)
                            (edvm-measure-matrix-q2-residual-sq w1 64 64)
                            (edvm-measure-matrix-q2-residual-sq w2 64 64)
                            (edvm-measure-matrix-q2-residual-sq w3 64 64)))
             (wf (edvm-waterfill-eora-ranks ev 8 max-rank: 4 step-rank: 2))
             (err-unif (let lp ((i 0) (s 0.0))
                         (if (fx>= i 4) s
                           (lp (fx+ i 1) (fl+ s (%matrix-eora-residual-sq (vector-ref ws i) 64 64 2))))))
             (err-wf   (let lp ((i 0) (s 0.0))
                         (if (fx>= i 4) s
                           (lp (fx+ i 1) (fl+ s (%matrix-eora-residual-sq (vector-ref ws i) 64 64 (s32vector-ref wf i))))))))
        (check (fl< err-wf err-unif) => #t)))

    (test-case "Conformal SGPT calibration respects exact-lossless, 105-mnat risk ceiling, safety floor, and selective framing"
      (let ((c-compact (edvm-calibrate-open-weight-sgpt-cutoff 2.8 exact-lossless?: #f risk-lcb-mnats: 45))
            (c-exact   (edvm-calibrate-open-weight-sgpt-cutoff 2.8 exact-lossless?: #t risk-lcb-mnats: 45))
            (c-over    (edvm-calibrate-open-weight-sgpt-cutoff 2.8 exact-lossless?: #f risk-lcb-mnats: 140))
            (c-tiny    (edvm-calibrate-open-weight-sgpt-cutoff 0.0 exact-lossless?: #f risk-lcb-mnats: 20)))
        (check (and (fl>= c-compact 2.5) (fl< c-compact 18.0)) => #t)
        (check (fl= c-exact 18.0) => #t)
        (check (fl= c-over 18.0) => #t)
        (check (fl= c-tiny 2.5) => #t))
      ;; Selective LeanPoo recertification framing preserves untouched bits
      (let* ((obls '(#b0001 #b0010 #b0100 #b1000))
             (ok-m (edvm-recertify-open-weight-dynamic-config! #b1111 #b0010 obls conformal-admissible?: #t))
             (rj-m (edvm-recertify-open-weight-dynamic-config! #b1111 #b0010 obls conformal-admissible?: #f)))
        (check ok-m => #b1111)
        (check rj-m => #b1101)))

    (test-case "Open-Weight DynamicConfig + heterogeneous wave any-row-force-exact? async lookahead yields la_commits > 0 and 100% 0-ULP parity"
      (let* ((nl 2) (hdim 64) (nh 4) (nkv 2) (nexp 8) (topk 2) (moed 64) (vsz 64) (tpb 16)
             (m     (model-create-gqa-moe nl hdim nh nkv 0 nexp topk moed 0 vsz tpb 20260701))
             (sed   (cons 'topic-demo (list '((1 . 40) (2 . 30) (3 . 20) (4 . 10))
                                            '((2 . 45) (3 . 35) (1 . 15) (5 . 10)))))
             (prof  (edvm-profile-open-weight-model m budget-avg-rank: 2 max-rank: 4
                                                    sediment-entry: sed sediment-top-k: 4))
             (dyn   (edvm-synthesize-open-weight-dynamic-config prof))
             (bpath (string-append "/tmp/edvm-open-weight-lev-pbt-" (number->string (random-integer 1000000)) ".slab"))
             (dev   (make-hermetic-host-block-device-capability))
             (bank  (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: 8
                                            expert-bytes: (* 3 moed hdim 4)
                                            exact-lossless?: #f auto-coact-lookahead?: #t))
             (store #f))
        (with-host-block-device-capability dev
          (lambda ()
            (set! store (create-physical-elastic-moe-store nl nexp hdim moed eora-rank: 2
                                                           backing-path: bpath exact-window-cap: 8
                                                           async-stage-cap: 4 min-async-bytes: 0))
            (try
              (physical-elastic-moe-bind-model-weights!
                store bank (model-prop m 'layers)
                layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
              (let-values (((pol dig) (edvm-apply-open-weight-dynamic-config! dyn store: store bank: bank)))
                (check (> dig 0) => #t)
                (check (fl<= (edvm-manifold-policy-theta-ulp-cutoff pol) 18.0) => #t)
                ;; Hot-reload & demote all non-base-core experts to 'q2-eora under water-filled per-slot rank schedule
                (let llp ((l 0))
                  (when (fx< l nl)
                    (let elp ((e 1))
                      (when (fx< e nexp)
                        (intent-moe-hot-reload-expert! bank l e intent-id: 1 clause-id: 0 source: 'intent)
                        (intent-moe-slot-demote-step! bank (intent-moe-slot-ref bank l e))
                        (elp (fx+ e 1))))
                    (llp (fx+ l 1))))
                ;; Verify heterogeneous per-slot EoRA ranks were applied without error
                (let ((r0 (physical-elastic-moe-slot-eora-rank store 0 1)))
                  (check (and (fx>= r0 0) (fx<= r0 4)) => #t))
                ;; Run B=8 heterogeneous wave (6 Elastic + 2 Escalated 0-ULP Exact) vs Dense FP32 reference
                (let* ((B 8)
                       (a-ref (emmu-arena-create 128 (max 4096 (model-kv-block-bytes m))))
                       (a-edv (emmu-arena-create 128 (max 4096 (model-kv-block-bytes m))))
                       (e-ref (engine-create "cpu" m a-ref tpb 64))
                       (e-edv (engine-create "cpu" m a-edv tpb 64))
                       (bc-r  (batch-ctx-create m B 64))
                       (bc-e  (batch-ctx-create m B 64))
                       (sr    (make-vector B #f))
                       (se    (make-vector B #f)))
                  (set! (batch-context-smp-workers bc-r) 4)
                  (set! (batch-context-smp-workers bc-e) 4)
                  (let ilp ((i 0))
                    (when (fx< i B)
                      (vector-set! sr i (emmu-seq-create a-ref 4))
                      (let ((s (emmu-seq-create a-edv 4))
                            (mf (create-edvm-seq-manifold 64 nl policy: pol)))
                        (edvm-manifold-set-moe-residency-bank! mf bank)
                        ;; Rows 6 & 7 escalated to 0-ULP Exact-Window inside the same heterogeneous wave!
                        (when (fx>= i 6)
                          (edvm-manifold-set-force-exact-precision! mf #t))
                        (attach-edvm-manifold! s mf)
                        (vector-set! se i s))
                      (ilp (fx+ i 1))))
                  (let ((parity-ok 0))
                    (let wlp ((step 0))
                      (when (fx< step 8)
                        (batch-reset! bc-r) (batch-reset! bc-e)
                        (let blp ((i 0))
                          (when (fx< i B)
                            (let ((tok (fxmodulo (fx+ 1 (fx* step 5) (fx* i 3)) vsz)))
                              (batch-push-unmasked! bc-r (vector-ref sr i) step tok)
                              (batch-push-unmasked! bc-e (vector-ref se i) step tok))
                            (blp (fx+ i 1))))
                        (let ((hr (engine-batch-submit-async! e-ref bc-r 1 1))
                              (he (engine-batch-submit-async! e-edv bc-e 1 1)))
                          (engine-batch-await! e-ref hr bc-r)
                          (engine-batch-await! e-edv he bc-e)
                          (when (and (= (engine-batch-logits-fnv64 e-ref 6)
                                        (engine-batch-logits-fnv64 e-edv 6))
                                     (= (engine-batch-logits-fnv64 e-ref 7)
                                        (engine-batch-logits-fnv64 e-edv 7)))
                            (set! parity-ok (fx+ parity-ok 1))))
                        (wlp (fx+ step 1))))
                    (batch-smp-pool-destroy! bc-r)
                    (batch-smp-pool-destroy! bc-e)
                    (let* ((st      (physical-elastic-moe-store-stats store))
                           (la-lau  (cdr (assq 'async-lookahead-launches st)))
                           (la-com  (cdr (assq 'async-lookahead-commits st)))
                           (whits   (cdr (assq 'exact-window-hits st)))
                           (q2-ex   (cdr (assq 'fused-q2-eora-execs st)))
                           (ex-ex   (cdr (assq 'exact-fp32-execs st))))
                      (check parity-ok => 8)
                      (check (fx> la-lau 0) => #t)
                      (check (fx> la-com 0) => #t)
                      (check (fx> whits 0) => #t)
                      (check (fx> q2-ex 0) => #t)
                      (check (fx> ex-ex 0) => #t)))))
              (finally
                (when store (physical-elastic-moe-store-close! store))
                (when (file-exists? bpath) (delete-file bpath))))))))))
