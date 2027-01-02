;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & E2E Test Suite for Zero-Stall Pre-Packed Elastic Foreground
;;; Yield, Two-Phase Lock-Free Gambit SMP Expert-Group Batching, Live Layer-Major
;;; 256B Tri-Backend Superwave Tape Capture, and Cross-Layer Bounded Exact-Window
;;; Lookahead Prefetch.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/ops/control-ops
        :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/ops/tensor-ops
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-zero-stall-prepack-and-smp-batched-moe-pbt-test)

(def (%temp-backing-path tag)
  (string-append "/tmp/kontinuum-zero-stall-smp-" tag "-"
                 (number->string (inexact->exact (floor (* (time->seconds (current-time)) 1000000))))
                 ".bin"))

(def (%unlink-if-exists path)
  (when (file-exists? path) (delete-file path)))

(def (%make-deepseek-skew-model nl hdim nexp topk moed shd vsz mseq seed)
  (let ((m (model-create-gqa-moe nl hdim 2 2 1 nexp topk moed shd vsz mseq seed)))
    (model-set-moe-routing-kind! m 1)
    (let ((lvec (model-prop m 'layers)))
      (let llp ((l 0))
        (when (fx< l nl)
          (let ((lw (vector-ref lvec l))
                (bv (make-f32vector nexp 0.0)))
            (f32vector-set! bv 0 0.8)
            (let elp ((e 1))
              (when (fx<= e (fxmin 3 (fx- nexp 1)))
                (f32vector-set! bv e 1.15)
                (elp (fx+ e 1))))
            (layer-weights-moe-router-bias-set! lw bv))
          (llp (fx+ l 1)))))
    m))

(def (%make-elastic-env m exact? wcap tag)
  (let* ((nl    (model-n-layers m))
         (nexp  (model-n-routed-experts m))
         (hdim  (model-hidden-dim m))
         (moed  (model-prop m 'moe-ffn-dim))
         (lvec  (model-prop m 'layers))
         (eb    (fx* (fx+ (fx* 2 moed hdim) (fx* hdim moed)) 4))
         (q2b   (fx+ (fx* 2 (elastic-slab-q2-bytes (fxquotient (fx* moed hdim) 32)))
                     (elastic-slab-q2-bytes (fxquotient (fx* hdim moed) 32))))
         (eorab (fx+ (fx* 2 (elastic-slab-eora-factor-bytes moed hdim 2))
                     (elastic-slab-eora-factor-bytes hdim moed 2)))
         (bank  (create-intent-moe-bank nl nexp base-core-cap: 1 cap-per-layer: nexp
                                        expert-bytes: eb q2-bytes: q2b eora-bytes: eorab
                                        exact-lossless?: exact?))
         (gov   (create-uma-coexistent-moe-governor fg-reserve-mib: 4096))
         (path  (%temp-backing-path tag))
         (store (create-physical-elastic-moe-store nl nexp hdim moed
                                                   eora-rank: 2 power-iters: 2
                                                   ring-cap-bytes: 4096 backing-path: path
                                                   async-eora-demote?: #t
                                                   exact-window-cap: wcap)))
    ;; Promote all non-base-core experts to 'hot-resident before binding weights.
    (let llp ((l 0))
      (when (fx< l nl)
        (let elp ((e 1))
          (when (fx< e nexp)
            (set! (intent-moe-slot-tier (intent-moe-slot-ref bank l e)) 'hot-resident)
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (physical-elastic-moe-bind-model-weights!
      store bank lvec layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
    (uma-coexist-attach-bank! gov bank auto-prewave-sync?: #f)
    (values bank gov store path)))

(def (%burst-demote-all-hot! gov bank)
  (let* ((burst  (make-host-memory-telemetry 32768 4500 4500 4096 4096 2048 8192 0 0 0 15 24576 0 0 350 400 12 8 4 #t))
         (nl     (intent-moe-bank-n-layers bank))
         (ne     (intent-moe-bank-n-experts bank))
         (bc     (intent-moe-bank-base-core-cap bank))
         (tgt-b  (+ (* nl bc (intent-moe-bank-expert-bytes bank))
                    (* nl (fx- ne bc) (fx+ (intent-moe-bank-q2-bytes bank)
                                           (intent-moe-bank-eora-bytes bank))))))
    (uma-coexist-sync-telemetry! gov bank telemetry: burst target-bytes-override: tgt-b)))

(def (%run-serial-b1-reference m bank-opt toks-by-row)
  (let* ((vsz   (model-vocab-size m))
         (nl    (model-n-layers m))
         (mseq  (model-prop m 'max-seq-len 32))
         (b     (length toks-by-row))
         (arena (emmu-arena-create (fx* b 8) (model-kv-block-bytes m)))
         (eng   (engine-create "cpu" m arena 4 mseq))
         (bc    (batch-ctx-create m 4 mseq))
         (outs  (make-vector b #f)))
    (with-cleanup
      (lambda () (batch-ctx-destroy! bc) (engine-destroy! eng) (emmu-arena-destroy! arena))
      (lambda ()
        (let rlp ((ri 0) (rem toks-by-row))
          (when (pair? rem)
            (let* ((seq (emmu-seq-create arena 4))
                   (mf  (create-edvm-seq-manifold mseq nl)))
              (when bank-opt (edvm-manifold-set-moe-residency-bank! mf bank-opt))
              (attach-edvm-manifold! seq mf)
              (let ((lg-out (make-f32vector vsz 0.0)) (win 0) (fnv 0))
                (let tlp ((pos 0) (ts (car rem)))
                  (when (pair? ts)
                    (batch-reset! bc)
                    (batch-push-unmasked! bc seq pos (car ts))
                    (let ((tk (engine-batch-submit-async! eng bc 1 1)))
                      (engine-batch-await! eng tk bc))
                    (set! win (batch-result-token bc 0))
                    (set! fnv (engine-batch-logits-fnv64 eng 0))
                    (engine-copy-batch-logits-f32! eng 0 lg-out)
                    (tlp (fx+ pos 1) (cdr ts))))
                (vector-set! outs ri (vector win fnv lg-out)))
              (emmu-seq-release-all! seq))
            (rlp (fx+ ri 1) (cdr rem))))
        outs))))

(def (%run-batched-waves m bank-opt toks-by-row smp-workers tape-cfg)
  (let* ((vsz   (model-vocab-size m))
         (nl    (model-n-layers m))
         (mseq  (model-prop m 'max-seq-len 32))
         (b     (length toks-by-row))
         (waves (length (car toks-by-row)))
         (arena (emmu-arena-create (fx* b 8) (model-kv-block-bytes m)))
         (eng   (engine-create "cpu" m arena (fxmax 4 b) mseq))
         (bc    (batch-ctx-create m (fxmax 4 b) mseq))
         (seqs  (make-vector b #f))
         (outs  (make-vector b #f)))
    (batch-set-smp-workers! bc smp-workers)
    (when (vector? tape-cfg)
      (batch-attach-layer-tape-sink!
        bc (vector-ref tape-cfg 0) (vector-ref tape-cfg 1) (vector-ref tape-cfg 2)
        100 101 (lambda (e) (fx+ 1000 e)) 2000 2001
        (lambda (e) (fx+ 3000 e)) (lambda (e) (fx+ 4000 e))))
    (with-cleanup
      (lambda ()
        (let lp ((i 0))
          (when (fx< i b)
            (when (vector-ref seqs i) (emmu-seq-release-all! (vector-ref seqs i)))
            (lp (fx+ i 1))))
        (batch-ctx-destroy! bc) (engine-destroy! eng) (emmu-arena-destroy! arena))
      (lambda ()
        (let ilp ((i 0))
          (when (fx< i b)
            (let ((seq (emmu-seq-create arena 4))
                  (mf  (create-edvm-seq-manifold mseq nl)))
              (when bank-opt (edvm-manifold-set-moe-residency-bank! mf bank-opt))
              (attach-edvm-manifold! seq mf)
              (vector-set! seqs i seq))
            (ilp (fx+ i 1))))
        (let wlp ((pos 0))
          (when (fx< pos waves)
            (batch-reset! bc)
            (let rlp ((ri 0) (rem toks-by-row))
              (when (pair? rem)
                (batch-push-unmasked! bc (vector-ref seqs ri) pos (list-ref (car rem) pos))
                (rlp (fx+ ri 1) (cdr rem))))
            (let ((tk (engine-batch-submit-async! eng bc 1 1)))
              (engine-batch-await! eng tk bc))
            (when (fx= pos (fx- waves 1))
              (let clp ((ri 0))
                (when (fx< ri b)
                  (let ((lg (make-f32vector vsz 0.0)))
                    (engine-copy-batch-logits-f32! eng ri lg)
                    (vector-set! outs ri
                      (vector (batch-result-token bc ri) (engine-batch-logits-fnv64 eng ri) lg)))
                  (clp (fx+ ri 1)))))
            (wlp (fx+ pos 1))))
        (values outs (batch-layer-major-waves bc) (batch-smp-parallel-waves bc)
                (batch-layer-tape-receipts bc))))))

(def (%compare-batch-outputs-0ulp? a b)
  (let ((n (vector-length a)))
    (and (fx= n (vector-length b))
         (let lp ((i 0))
           (if (fx>= i n) #t
             (let ((va (vector-ref a i)) (vb (vector-ref b i)))
               (and (fx= (vector-ref va 0) (vector-ref vb 0))
                    (= (vector-ref va 1) (vector-ref vb 1))
                    (f32-bit-equal? (vector-ref va 2) (vector-ref vb 2))
                    (lp (fx+ i 1)))))))))

(def edvm-zero-stall-prepack-and-smp-batched-moe-pbt-test
  (test-suite "edvm-zero-stall-prepack-and-smp-batched-moe-pbt"

    (test-case "prepack-budget-zero-stall-o1-yield-aba-and-seal-guards"
      ;; Nominal-only prepack budget law.
      (check (physical-elastic-moe-prewave-prepack-budget 'nominal) => 4)
      (check (physical-elastic-moe-prewave-prepack-budget 'coexist-trim) => 0)
      (check (physical-elastic-moe-prewave-prepack-budget 'pressure-contract) => 0)
      (check (physical-elastic-moe-prewave-prepack-budget 'critical-survival) => 0)
      (let ((m (%make-deepseek-skew-model 3 32 6 2 32 16 64 32 701)))
        (let-values (((bank gov store path) (%make-elastic-env m #f 4 "prepack")))
          (with-cleanup
            (lambda () (physical-elastic-moe-store-close! store) (%unlink-if-exists path))
            (lambda ()
              (let ((live-hot-only (physical-elastic-moe-store-live-bytes store)))
                ;; Incremental nominal prewave builds strictly up to budget (4).
                (let ((b1 (physical-elastic-moe-step-prewave-prepacks! store 'nominal)))
                  (check b1 => 4)
                  (check (physical-elastic-moe-step-prewave-prepacks! store 'coexist-trim) => 0)
                  (check (physical-elastic-moe-step-prewave-prepacks! store 'pressure-contract) => 0))
                ;; Prepack all remaining hot-resident slots (3 layers * 5 non-core = 15 total -> 11 remaining).
                (let ((b2 (physical-elastic-moe-prepack-all-hot! store)))
                  (check b2 => 11)
                  ;; Idempotent on second call.
                  (check (physical-elastic-moe-prepack-all-hot! store) => 0)
                  ;; Base-core (eid 0) must never carry prepack shadow.
                  (check (physical-expert-slab-prepack-q2-gate (physical-elastic-moe-slab-ref store 0 0)) => #f)
                  ;; Honest live-byte accounting includes prepack shadow.
                  (check (> (physical-elastic-moe-store-live-bytes store) live-hot-only) => #t))
                ;; Red-team ABA stale generation test on (layer=0, eid=1).
                (let ((sl1 (physical-elastic-moe-slab-ref store 0 1))
                      (q0  (physical-elastic-moe-store-q2-packs store)))
                  (set! (physical-expert-slab-prepack-gen sl1) 999999)
                  (physical-elastic-moe-transition-slot! store 0 1 'hot-resident 'q2-eora)
                  (check (fx= (physical-elastic-moe-store-q2-packs store) (fx+ q0 3)) => #t)
                  (check (fx>= (physical-elastic-moe-store-prepack-stale-drops store) 1) => #t))
                ;; Red-team corrupt prepack seal test on (layer=0, eid=2).
                (let* ((sl2 (physical-elastic-moe-slab-ref store 0 2))
                       (pg  (physical-expert-slab-prepack-q2-gate sl2))
                       (u8  (q2-eora-matrix-q2-u8 pg))
                       (q0  (physical-elastic-moe-store-q2-packs store)))
                  (u8vector-set! u8 0 (fxxor (u8vector-ref u8 0) #xFF))
                  (physical-elastic-moe-transition-slot! store 0 2 'hot-resident 'q2-eora)
                  (check (fx= (physical-elastic-moe-store-q2-packs store) (fx+ q0 3)) => #t)
                  (check (fx>= (physical-elastic-moe-store-prepack-stale-drops store) 2) => #t))
                ;; Zero leaked shadow bytes on direct hot -> cold drop (layer=0, eid=3).
                (let ((sl3 (physical-elastic-moe-slab-ref store 0 3)))
                  (physical-elastic-moe-transition-slot! store 0 3 'hot-resident 'cold-unloaded)
                  (check (physical-elastic-moe-slab-live-bytes sl3) => 0)
                  (check (physical-expert-slab-prepack-q2-gate sl3) => #f))
                ;; Fresh pre-packed burst demotion across remaining 12 hot slots -> ZERO burst q2-packs!
                (let ((q-before (physical-elastic-moe-store-q2-packs store))
                      (h-before (physical-elastic-moe-store-prepack-hits store)))
                  (let llp ((l 0))
                    (when (fx< l 3)
                      (let elp ((e 1))
                        (when (fx< e 6)
                          (let ((sl (physical-elastic-moe-slab-ref store l e)))
                            (when (eq? (physical-expert-slab-tier sl) 'hot-resident)
                              (physical-elastic-moe-transition-slot! store l e 'hot-resident 'q2-eora)))
                          (elp (fx+ e 1))))
                      (llp (fx+ l 1))))
                  (check (physical-elastic-moe-store-q2-packs store) => q-before)
                  (check (fx- (physical-elastic-moe-store-prepack-hits store) h-before) => 12)
                  ;; Resident physical bytes dropped drastically vs hot baseline.
                  (check (< (physical-elastic-moe-store-live-bytes store) (quotient live-hot-only 3)) => #t)
                  ;; Async EoRA jobs enqueued cleanly and drainable.
                  (check (fx>= (physical-elastic-moe-pending-refinements store) 12) => #t)
                  (check (fx>= (physical-elastic-moe-drain-refinements! store) 12) => #t))))))))

    (test-case "smp-fork-join-0ulp-parity-dense-elastic-and-strict-lossless"
      (let* ((m    (%make-deepseek-skew-model 3 32 8 2 32 16 64 32 709))
             (toks '((1 5 9) (2 6 10) (3 7 11) (4 8 12))))
        ;; 1. Dense MoE: workers=4 vs workers=1 vs serial B=1 -> 0-ULP bit-exact!
        (let ((ref-dense (%run-serial-b1-reference m #f toks)))
          (let-values (((o-ser lw1 pw1 _r1) (%run-batched-waves m #f toks 1 #f))
                       ((o-smp lw4 pw4 _r4) (%run-batched-waves m #f toks 4 #f)))
            (check lw1 => 3)
            (check lw4 => 3)
            (check pw1 => 0)
            (check (fx>= pw4 9) => #t)
            (check (%compare-batch-outputs-0ulp? o-ser ref-dense) => #t)
            (check (%compare-batch-outputs-0ulp? o-smp ref-dense) => #t)
            (check (%compare-batch-outputs-0ulp? o-smp o-ser) => #t)))
        ;; 2. Elastic Q2+EoRA (pre-packed + burst demoted + EoRA drained): workers=4 vs workers=1 vs B=1!
        (let-values (((bank gov store path) (%make-elastic-env m #f 4 "smp-elastic")))
          (with-cleanup
            (lambda () (physical-elastic-moe-store-close! store) (%unlink-if-exists path))
            (lambda ()
              (physical-elastic-moe-prepack-all-hot! store)
              (let ((q0 (physical-elastic-moe-store-q2-packs store)))
                (%burst-demote-all-hot! gov bank)
                (check (physical-elastic-moe-store-q2-packs store) => q0))
              (physical-elastic-moe-drain-refinements! store)
              (let ((ref-el (%run-serial-b1-reference m bank toks)))
                (let-values (((o-ser _lw1 pw1 _r1) (%run-batched-waves m bank toks 1 #f))
                             ((o-smp _lw4 pw4 _r4) (%run-batched-waves m bank toks 4 #f)))
                  (check pw1 => 0)
                  (check (fx>= pw4 9) => #t)
                  (check (%compare-batch-outputs-0ulp? o-ser ref-el) => #t)
                  (check (%compare-batch-outputs-0ulp? o-smp ref-el) => #t)
                  ;; Zero bytes allocated in exact-window under elastic mode!
                  (check (physical-elastic-moe-exact-window-live-bytes store) => 0))))))
        ;; 3. Strict 0-ULP Lossless (mixed hot Base-Core + cold exact-window reads): workers=4 vs AllHotFP32 B=1!
        (let-values (((bank gov store path) (%make-elastic-env m #t 4 "smp-strict")))
          (with-cleanup
            (lambda () (physical-elastic-moe-store-close! store) (%unlink-if-exists path))
            (lambda ()
              (let ((ref-hot (%run-serial-b1-reference m #f toks)))
                (physical-elastic-moe-prepack-all-hot! store)
                (%burst-demote-all-hot! gov bank)
                (let-values (((o-smp _lw4 _pw4 _r4) (%run-batched-waves m bank toks 4 #f)))
                  (check (%compare-batch-outputs-0ulp? o-smp ref-hot) => #t))))))))

    (test-case "live-layer-major-256b-tri-backend-tape-capture-and-overflow-guard"
      (let* ((m    (%make-deepseek-skew-model 3 32 8 2 32 16 64 32 719))
             (toks '((1 5) (2 6) (3 7) (4 8))))
        (let-values (((bank gov store path) (%make-elastic-env m #f 4 "live-tape")))
          (with-cleanup
            (lambda () (physical-elastic-moe-store-close! store) (%unlink-if-exists path))
            (lambda ()
              (physical-elastic-moe-prepack-all-hot! store)
              (%burst-demote-all-hot! gov bank)
              (physical-elastic-moe-drain-refinements! store)
              (for-each
                (lambda (backend)
                  (let* ((max-recs 128)
                         (tape     (make-u8vector (fx* max-recs 256) 0))
                         (cfg      (vector backend tape max-recs)))
                    (let-values (((_outs _lw _pw receipts) (%run-batched-waves m bank toks 4 cfg)))
                      (check (length receipts) => 3)
                      (let ((rec-cursor 0))
                        (for-each
                          (lambda (rc)
                            (check (elastic-layer-moe-tape-receipt-admitted? rc) => #t)
                            (check (elastic-layer-moe-tape-receipt-backend rc) => backend)
                            (check (fx> (elastic-layer-moe-tape-receipt-records-emitted rc) 0) => #t)
                            ;; Verify first record in this layer encodes grid_y >= 1 at byte offset 12 (u32 LE).
                            (let ((gy (u8-ref-u32-le tape (fx+ (fx* rec-cursor 256) 12))))
                              (check (fx>= gy 1) => #t)
                              (check (fx<= gy 4) => #t))
                            (set! rec-cursor (fx+ rec-cursor (elastic-layer-moe-tape-receipt-records-emitted rc))))
                          receipts)))))
                '(metal cuda ascend))
              ;; Fail-closed capacity guard: max-records = 1 cannot admit a multi-expert layer!
              (let* ((tiny-tape (make-u8vector 256 0))
                     (tiny-cfg  (vector 'metal tiny-tape 1)))
                (let-values (((_outs _lw _pw receipts) (%run-batched-waves m bank toks 1 tiny-cfg)))
                  (check (length receipts) => 3)
                  (check (elastic-layer-moe-tape-receipt-admitted? (car receipts)) => #f)
                  (check (elastic-layer-moe-tape-receipt-records-emitted (car receipts)) => 0))))))))

    (test-case "cross-layer-bounded-exact-window-lookahead-prefetch-and-edvm-contract"
      (let* ((m    (%make-deepseek-skew-model 3 32 8 2 32 16 64 32 727))
             (toks '((1 5 9) (2 6 10) (3 7 11) (4 8 12))))
        ;; 1. Elastic mode: zero prefetch I/O and zero exact-window bytes!
        (let-values (((bank gov store path) (%make-elastic-env m #f 4 "lookahead-elastic")))
          (with-cleanup
            (lambda () (physical-elastic-moe-store-close! store) (%unlink-if-exists path))
            (lambda ()
              (physical-elastic-moe-prepack-all-hot! store)
              (%burst-demote-all-hot! gov bank)
              (set! (intent-moe-bank-coexist-regime bank) 'nominal)
              (check (physical-elastic-moe-prefetch-exact-window! store bank 1 '(1 2 3) max-admit: 2) => 0)
              (check (physical-elastic-moe-exact-window-live-bytes store) => 0)
              (check (physical-elastic-moe-store-exact-window-prefetches store) => 0))))
        ;; 2. Strict 0-ULP mode: pressure blocks prefetch; nominal admits up to max-admit <= cap!
        (let-values (((bank gov store path) (%make-elastic-env m #t 8 "lookahead-strict")))
          (with-cleanup
            (lambda () (physical-elastic-moe-store-close! store) (%unlink-if-exists path))
            (lambda ()
              (let ((ref-hot (%run-serial-b1-reference m #f toks)))
                (physical-elastic-moe-prepack-all-hot! store)
                (%burst-demote-all-hot! gov bank)
                ;; Under non-nominal regime ('coexist-trim), prefetch strictly returns 0.
                (check (physical-elastic-moe-prefetch-exact-window! store bank 1 '(1 2 3) max-admit: 2) => 0)
                ;; Restore nominal regime and bind intent hints for layers 1..2.
                (set! (intent-moe-bank-coexist-regime bank) 'nominal)
                (vector-set! (intent-moe-bank-predicted-by-layer bank) 1 '(1 2 3))
                (vector-set! (intent-moe-bank-predicted-by-layer bank) 2 '(1 2 3))
                (let-values (((o-smp _lw _pw _rc) (%run-batched-waves m bank toks 4 #f)))
                  (check (%compare-batch-outputs-0ulp? o-smp ref-hot) => #t)
                  (check (fx>= (physical-elastic-moe-store-exact-window-prefetches store) 2) => #t)
                  (check (fx> (physical-elastic-moe-store-exact-window-hits store) 0) => #t)
                  ;; Exact-window live bytes strictly bounded by cap * single_expert_bytes.
                  (let ((one-exp-bytes (fx* (fx+ (fx* 2 32 32) (fx* 32 32)) 4)))
                    (check (<= (physical-elastic-moe-exact-window-live-bytes store)
                               (* 8 one-exp-bytes)) => #t)))))))
        ;; 3. Unified `(.def Edvm ...)` contract surface check.
        (let ((c (.@ (.@ Edvm core) exports)))
          (check (procedure? (.@ c physical-elastic-moe-prepack-all-hot!)) => #t)
          (check (procedure? (.@ c physical-elastic-moe-step-prewave-prepacks!)) => #t)
          (check (procedure? (.@ c physical-elastic-moe-prefetch-exact-window!)) => #t)
          (check (procedure? (.@ c physical-elastic-moe-classify-group-path)) => #t)
          (check (procedure? (.@ c physical-elastic-moe-exec-readonly-group!)) => #t))))))
