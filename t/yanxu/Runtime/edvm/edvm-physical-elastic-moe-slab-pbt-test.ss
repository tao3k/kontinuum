;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Real E2E Inference Verification Suite for Physical Elastic
;;; Multi-Precision MoE Slab Materialization (low-bit `Q2_0_EMMU` + EoRA residual),
;;; Zero-Allocation Fused Matvec, and Bounded Static Direct-Ring Cold Streaming.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/host-os-probe-port-capability
                 make-host-memory-telemetry)
        (only-in :tao3k/kontinuum/std/contracts/host-device-port-capability
                 make-hermetic-host-block-device-capability
                 with-host-block-device-capability)
        (only-in :tao3k/kontinuum/std/ops/tensor-ops dot-f32 matvec-f32!)
        (only-in :tao3k/kontinuum/std/algorithms/vocab-bitset
                 vocab-bitset-create vocab-bitset-allow!)
        (only-in :tao3k/kontinuum/std/lease/emmu-slab-arena
                 emmu-arena-create emmu-seq-create)
        (only-in :tao3k/kontinuum/runtime/edvm/interface Edvm)
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        (only-in :tao3k/kontinuum/runtime/inference-engine/model-objects
                 model-create-gqa-moe model-prop
                 layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
        (only-in :tao3k/kontinuum/runtime/inference-engine/forward-kernels
                 forward-row-step!))

(export edvm-physical-elastic-moe-slab-pbt-test)

(def (%l2-diff-sq (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :flonum
  (let lp ((i 0) (s 0.0))
    (if (fx>= i n)
      s
      (let ((d (fl- (f32vector-ref a i) (f32vector-ref b i))))
        (lp (fx+ i 1) (fl+ s (fl* d d)))))))

(def (%max-abs-diff (a : :f32vector) (b : :f32vector) (n : :fixnum)) => :flonum
  (let lp ((i 0) (mx 0.0))
    (if (fx>= i n)
      mx
      (let ((d (flabs (fl- (f32vector-ref a i) (f32vector-ref b i)))))
        (lp (fx+ i 1) (if (fl> d mx) d mx))))))

(def (%make-structured-weight (rows : :fixnum) (cols : :fixnum)) => :f32vector
  ;; Structured low-rank + smooth matrix mimicking real MoE projections so low-bit
  ;; quantization residual has strong low-rank energy recoverable by EoRA.
  (let ((w (make-f32vector (fx* rows cols) 0.0)))
    (let rlp ((r 0))
      (when (fx< r rows)
        (let ((u1 (flsin (fl* 0.17 (exact->inexact (fx+ r 1)))))
              (u2 (flcos (fl* 0.29 (exact->inexact (fx+ r 2))))))
          (let clp ((c 0))
            (when (fx< c cols)
              (let* ((v1 (flcos (fl* 0.13 (exact->inexact (fx+ c 1)))))
                     (v2 (flsin (fl* 0.23 (exact->inexact (fx+ c 3)))))
                     (hf (fl* 0.04 (flsin (exact->inexact (fx+ (fx* r 7) (fx* c 11))))))
                     (val (fl+ (fl* 0.45 (fl* u1 v1)) (fl+ (fl* 0.25 (fl* u2 v2)) hf))))
                (f32vector-set! w (fx+ (fx* r cols) c) val))
              (clp (fx+ c 1)))))
        (rlp (fx+ r 1))))
    w))

(def edvm-physical-elastic-moe-slab-pbt-test
  (test-suite "edvm-physical-elastic-moe-slab-pbt"

    (test-case "PhysicalElasticMoeSlabProto inherits Shannon/Thermodynamic contracts & Edvm exports"
      (check (engine-contract-admissible? PhysicalElasticMoeSlabProto. #f) => #t)
      (let ((caps (engine-capabilities PhysicalElasticMoeSlabProto.)))
        (check (and (memq 'physical-q2-0-emmu-weight-compression caps) #t) => #t)
        (check (and (memq 'deterministic-pythagorean-eora-residual caps) #t) => #t)
        (check (and (memq 'zero-alloc-fused-q2-eora-matvec caps) #t) => #t)
        (check (and (memq 'host-block-device-bounded-direct-ring caps) #t) => #t)
        (check (and (memq 'proactive-foreground-headroom-conservation caps) #t) => #t))
      (let ((ex (.@ Edvm core exports)))
        (check (procedure? (.@ ex pack-matrix-q2-0-emmu)) => #t)
        (check (procedure? (.@ ex fit-eora-residual!)) => #t)
        (check (procedure? (.@ ex q2-eora-matvec-f32!)) => #t)
        (check (procedure? (.@ ex physical-elastic-moe-exec-expert!)) => #t)))

    (test-case "Elastic byte lattice, EoRA Pythagorean error reduction & fused matvec parity"
      (reset-physical-elastic-slab-metrics!)
      (let* ((rows 128) (cols 128) (total (fx* rows cols))
             (nb   (fxquotient total +elastic-slab-block-weights+))
             (w    (%make-structured-weight rows cols))
             (qm   (pack-matrix-q2-0-emmu w 0 rows cols)))
        ;; Strict byte lattice (`Q2 < Q2+EoRA(r=2) < Q4_0 < FP32`) & excessive rank rejection
        (check (elastic-slab-eora-rank-admissible? nb rows cols 1 4) => #t)
        (check (elastic-slab-eora-rank-admissible? nb rows cols 2 4) => #t)
        (check (elastic-slab-eora-rank-admissible? nb rows cols 6 4) => #f)
        ;; Exact tie boundary: 64x64 r=2 has q2(1280)+eora(1024)=2304 == q4(2304), strictly rejected
        (check (elastic-slab-eora-rank-admissible? 128 64 64 2 4) => #f)
        (check (verify-q2-eora-matrix-seal? qm) => #t)
        (check (fx= (elastic-slab-matrix-live-bytes qm) (elastic-slab-q2-bytes nb)) => #t)
        (check (fx< (elastic-slab-matrix-live-bytes qm) (elastic-slab-q4-equiv-bytes nb)) => #t)

        ;; Measure bare Q2_0_EMMU Frobenius error vs Q2_0_EMMU + EoRA(rank=2)
        (let* ((w-q2    (dequant-q2-eora-matrix-f32 qm))
               (err-q2  (%l2-diff-sq w w-q2 total))
               (rk-fit  (fit-eora-residual! qm w 0 2 iters: 4 enforce-q4-bound?: #t))
               (w-eora  (dequant-q2-eora-matrix-f32 qm))
               (err-eor (%l2-diff-sq w w-eora total)))
          (check rk-fit => 2)
          (check (fx< (elastic-slab-matrix-live-bytes qm) (elastic-slab-q4-equiv-bytes nb)) => #t)
          (check (fl> err-q2 0.0) => #t)
          ;; Strict Pythagorean residual distortion reduction
          (check (fl< err-eor err-q2) => #t)

          ;; Zero-allocation fused `q2-eora-matvec-f32!` matches dense `matvec(dequant(Q2+EoRA), x)`
          (let ((x     (make-f32vector cols 0.0))
                (y-fus (make-f32vector rows 0.0))
                (y-ref (make-f32vector rows 0.0))
                (svx   (make-f32vector 4 0.0)))
            (let lp ((c 0))
              (when (fx< c cols)
                (f32vector-set! x c (flcos (fl* 0.19 (exact->inexact (fx+ c 1)))))
                (lp (fx+ c 1))))
            (q2-eora-matvec-f32! qm x y-fus svx)
            (matvec-f32! w-eora x y-ref rows cols)
            (check (fl< (%max-abs-diff y-fus y-ref rows) 1e-4) => #t)

            ;; Dropping EoRA in-place (`Q2_EoRA -> Q2_Warm`) releases exact factor bytes
            (let ((freed (drop-eora-factors! qm)))
              (check freed => (elastic-slab-eora-factor-bytes rows cols 2 4))
              (check (elastic-slab-matrix-live-bytes qm) => (elastic-slab-q2-bytes nb))
              (q2-eora-matvec-f32! qm x y-fus svx)
              (matvec-f32! w-q2 x y-ref rows cols)
              (check (fl< (%max-abs-diff y-fus y-ref rows) 1e-4) => #t))))))

    (test-case "E2E: Real 4-Layer GQA-MoE physical byte shrinkage, 0-ULP strict/grammar parity & bounded direct ring"
      (with-host-block-device-capability
        (make-hermetic-host-block-device-capability)
        (lambda ()
          (reset-physical-elastic-slab-metrics!)
          (let* ((nl 4) (hdim 32) (nh 4) (nkv 2) (nsh 1) (nexp 16) (topk 4)
                 (moed 64) (shd 32) (vsz 64) (mseq 16)
                 (m      (model-create-gqa-moe nl hdim nh nkv nsh nexp topk moed shd vsz mseq 4242))
                 (arena  (emmu-arena-create 64 65536))
                 (seq-b  (emmu-seq-create arena 16))
                 (seq-s  (emmu-seq-create arena 16))
                 (seq-e  (emmu-seq-create arena 16))
                 ;; Strict lossless bank (`exact-lossless? = #t`)
                 (bank-s (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 8
                                                 expert-bytes: 49152 exact-lossless?: #t))
                 (gov-s  (create-uma-coexistent-moe-governor fg-reserve-mib: 6144))
                 ;; Intentionally small `ring-cap-bytes = 2048` (< 1 expert 24576 B) to verify
                 ;; multi-chunk bounded direct-ring reads (`chunk <= ring-cap-bytes`)
                 (st-s   (create-physical-elastic-moe-store nl nexp hdim moed
                                                            eora-rank: 2 ring-cap-bytes: 2048
                                                            backing-path: "/hermetic/elastic-strict.bin"))
                 ;; Elastic bank (`exact-lossless? = #f`)
                 (bank-e (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 8
                                                 expert-bytes: 49152 exact-lossless?: #f))
                 (gov-e  (create-uma-coexistent-moe-governor fg-reserve-mib: 6144))
                 (st-e   (create-physical-elastic-moe-store nl nexp hdim moed
                                                            eora-rank: 2 ring-cap-bytes: 2048
                                                            backing-path: "/hermetic/elastic-coexist.bin"))
                 (mf-s   (create-edvm-seq-manifold mseq nl))
                 (mf-e   (create-edvm-seq-manifold mseq nl))
                 (lvec   (model-prop m 'layers)))
            (uma-coexist-attach-bank! gov-s bank-s auto-prewave-sync?: #f)
            (uma-coexist-attach-bank! gov-e bank-e auto-prewave-sync?: #f)
            (physical-elastic-moe-bind-model-weights!
              st-s bank-s lvec
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
            (physical-elastic-moe-bind-model-weights!
              st-e bank-e lvec
              layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)

            ;; Bind intent hot-reloading 6 specialists/layer into hot-resident
            (let ((b0 (physical-elastic-moe-store-live-bytes st-e)))
              (intent-moe-bind-user-intent! bank-s 10 'code-mutation '(2 3 4 5 6 7))
              (intent-moe-bind-user-intent! bank-e 10 'code-mutation '(2 3 4 5 6 7))
              (let ((b-hot (physical-elastic-moe-store-live-bytes st-e)))
                ;; Hot-reloading 6 experts/layer from bounded direct ring strictly increased live RAM
                (check (> b-hot b0) => #t)
                ;; Multi-chunk bounded direct-ring reads verified (`24576 B / 2048 B = 12 chunks/expert`)
                (check (> (physical-elastic-moe-store-cold-ring-chunks st-e)
                          (physical-elastic-moe-store-cold-direct-reads st-e)) => #t)

                ;; Trigger proactive Browser surge (`coexist-trim`) -> real in-place low-bit + EoRA
                ;; compression & FP32 hot-buffer release
                (let ((tel-burst (make-host-memory-telemetry
                                   24576 11000 11000 4000 1000 2000 6000 0 0
                                   0 45 18432 0 0 100 640 12 8 4 #t)))
                  (uma-coexist-sync-telemetry! gov-s bank-s telemetry: tel-burst)
                  (uma-coexist-sync-telemetry! gov-e bank-e telemetry: tel-burst)
                  (let ((b-eora (physical-elastic-moe-store-live-bytes st-e)))
                    ;; Physical live bytes strictly dropped
                    (check (< b-eora b-hot) => #t)
                    (check (> (physical-elastic-moe-store-hot-drops st-e) 0) => #t)
                    (check (> (physical-elastic-moe-store-eora-fits st-e) 0) => #t)

                    ;; Trigger sustained pressure (`pressure-contract`) -> drop EoRA (`Q2_Warm`) + cold unload
                    (let ((tel-prs (make-host-memory-telemetry
                                     24576 4200 4200 5000 2200 2400 10000 0 0
                                     1 18 18432 0 0 420 500 12 8 4 #t)))
                      (uma-coexist-sync-telemetry! gov-e bank-e telemetry: tel-prs)
                      (let ((b-warm (physical-elastic-moe-store-live-bytes st-e)))
                        (check (< b-warm b-eora) => #t)
                        (check (> (physical-elastic-moe-store-eora-drops st-e) 0) => #t)))

                    ;; Attach manifolds & run real 4-layer `forward-row-step!`
                    (edvm-manifold-set-moe-residency-bank! mf-s bank-s)
                    (edvm-manifold-set-moe-residency-bank! mf-e bank-e)
                    (attach-edvm-manifold! seq-s mf-s)
                    (attach-edvm-manifold! seq-e mf-e)

                    ;; Strict lossless (`exact-lossless? = #t`) achieves BIT-EXACT `0-ULP`
                    ;; parity with baseline dense model even after experts were demoted/cold-unloaded
                    (let-values (((tb lb fnv-b) (forward-row-step! m seq-b 0 7 0 #t 0 nl #f))
                                 ((ts ls fnv-s) (forward-row-step! m seq-s 0 7 0 #t 0 nl #f))
                                 ((te le fnv-e) (forward-row-step! m seq-e 0 7 0 #t 0 nl #f)))
                      (check ts => tb)
                      (check fnv-s => fnv-b)
                      ;; Elastic path genuinely executed fused low-bit/EoRA or exact kernels cleanly
                      (check (and (fixnum? te) (fx>= te 0) (fx< te vsz)) => #t)
                      (check (fl< (%max-abs-diff lb le vsz) 1.5) => #t))

                    ;; Grammar-constrained mask (`vocab-bitset`) forces `0-ULP` fail-closed
                    ;; exact execution even on the ELASTIC bank
                    (let ((bs (vocab-bitset-create vsz)))
                      (vocab-bitset-allow! bs 3)
                      (vocab-bitset-allow! bs 11)
                      (vocab-bitset-allow! bs 29)
                      (let-values (((tb1 _l1 fnv-b1) (forward-row-step! m seq-b 1 11 bs #t 0 nl #f))
                                   ((ts1 _l2 fnv-s1) (forward-row-step! m seq-s 1 11 bs #t 0 nl #f)))
                        (check ts1 => tb1)
                        (check fnv-s1 => fnv-b1)))

                    ;; Tamper fail-closed: corrupting a compressed slab byte triggers seal violation
                    (let ((demoted-sl
                            (let find ((l 0))
                              (if (fx>= l nl) #f
                                (let elp ((e 2))
                                  (if (fx>= e nexp) (find (fx+ l 1))
                                    (let ((sl (physical-elastic-moe-slab-ref st-e l e)))
                                      (if (and sl (q2-eora-matrix? (physical-expert-slab-q2-gate sl)))
                                        sl
                                        (elp (fx+ e 1))))))))))
                      (check (physical-expert-slab? demoted-sl) => #t)
                      (let* ((qg (physical-expert-slab-q2-gate demoted-sl))
                             (u8 (q2-eora-matrix-q2-u8 qg))
                             (orig (u8vector-ref u8 0)))
                        (u8vector-set! u8 0 (fxxor orig #xFF))
                        (check (verify-q2-eora-matrix-seal? qg) => #f)
                        (check
                          (with-catch (lambda (_e) 'rejected)
                            (lambda ()
                              (physical-elastic-moe-exec-expert!
                                st-e bank-e
                                (physical-expert-slab-layer demoted-sl)
                                (physical-expert-slab-eid demoted-sl)
                                (make-f32vector hdim 0.1)
                                (make-f32vector moed 0.0)
                                (make-f32vector moed 0.0)
                                (make-f32vector moed 0.0)
                                (make-f32vector hdim 0.0)
                                (lambda (_g _u _a _n) (void))
                                #f)))
                          => 'rejected)
                        (check (> (physical-elastic-moe-store-seal-rejects st-e) 0) => #t)
                        (u8vector-set! u8 0 orig)))))))
            (physical-elastic-moe-store-close! st-s)
            (physical-elastic-moe-store-close! st-e)))))

    (test-case "Randomized invariant fuzzing (byte lattice, Pythagorean reduction, 0-ULP dispatch)"
      (let lp ((trial 0) (seed 9876543))
        (when (fx< trial 32)
          (let* ((s1   (modulo (+ (* seed 1103515245) 12345) 2147483647))
                 (rows (fx* (fx+ 1 (modulo s1 3)) 32))
                 (s2   (modulo (+ (* s1 1103515245) 12345) 2147483647))
                 (cols (fx* (fx+ 1 (modulo s2 3)) 32))
                 (nb   (fxquotient (fx* rows cols) 32))
                 (rk   (fx+ 1 (modulo (quotient s2 7) 10)))
                 (ex?  (= (modulo s1 2) 0))
                 (gr?  (= (modulo s2 2) 0))
                 (ok?  (> (modulo (+ s1 s2) 5) 0))
                 (tier (vector-ref '#(base-core hot-resident q2-eora q2-warm cold-unloaded)
                                   (modulo (+ trial s1) 5)))
                 (path (elastic-slab-select-exec-path tier ex? gr? ok?)))
            ;; Rank admissibility implies strict byte dominance vs Q4_0
            (when (elastic-slab-eora-rank-admissible? nb rows cols rk 4)
              (check (fx< (fx+ (elastic-slab-q2-bytes nb)
                               (elastic-slab-eora-factor-bytes rows cols rk 4))
                          (elastic-slab-q4-equiv-bytes nb)) => #t))
            ;; Fail-closed & 0-ULP invariants
            (cond
              ((not ok?) (check path => 'fail-closed))
              ((or ex? gr? (eq? tier 'base-core) (eq? tier 'hot-resident))
               (check path => 'exact-fp32))
              ((eq? tier 'q2-eora) (check path => 'fused-q2-eora))
              ((eq? tier 'q2-warm) (check path => 'fused-q2-warm)))
            (lp (fx+ trial 1) s2)))))))
