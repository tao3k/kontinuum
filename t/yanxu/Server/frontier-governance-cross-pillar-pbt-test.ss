;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/t/yanxu/Server/frontier-governance-cross-pillar-pbt-test
;;; Feature: Declarative `Std.Testing` PBT, complexity, benchmark, and adversarial
;;;          cross-pillar verification suite for the unified eight-engine Still-Slab
;;;          `Server.epistemic-plane` Frontier Governance Coordinator
;;;          (`server/epistemic-plane/frontier-governance.ss`) and its live
;;;          `PostBandwidthLiveServingPipeline.` stage (`LiveFrontierGovernanceStage.`).

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/pipelines/objects
        :tao3k/kontinuum/std/telemetry/objects
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/server/epistemic-plane/frontier-governance
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-bridge
        :tao3k/kontinuum/server/scheduler-plane/post-bandwidth-live-pipeline)

(export frontier-governance-cross-pillar-spec-test
        frontier-governance-cross-pillar-pbt-test)

(def (%make-fused-stage-vecs)
  (let ((sc (make-s64vector 2 0))
        (bi (make-s64vector 2 0)))
    (s64vector-set! sc 0 2)
    (s64vector-set! bi 0 3)
    (s64vector-set! sc 1 5)
    (s64vector-set! bi 1 7)
    ;; Fused affine composition: 5*(2*x + 3) + 7 = 10*x + 22
    (values sc bi 10 22)))

(define-algorithm-spec FrontierGovernanceCrossPillarSpec. [AlgorithmVerificationSpec.]
  (engine: FrontierGovernanceEngine.)
  (feature: 'epistemic-frontier-governance)

  (properties
    (property "causal-cone-rewind-preserves-disjoint-cones-and-fences-silicon-and-residual" (spec)
      (trials: 40)
      (seed: 20260401)
      ((c1 (gen-fixnum-range 0 15))
       (c2 (gen-fixnum-range 16 31))
       (v1 (gen-fixnum-range 1 50000))
       (v2 (gen-fixnum-range 1 50000)))
      (let ((coord (frontier-governance-create 48 256 #b0111 #b1111 #f)))
        (let-values (((sc bi fs fb) (%make-fused-stage-vecs)))
          (let-values (((v-wave ep2)
                        (frontier-commit-graph-diff-wave! coord (list (cons c1 v1) (cons c2 v2)) 0 1 #t)))
            (let-values (((cert-ok? _cv slot gep rep ggep)
                          (frontier-certify-silicon-kernel!
                            coord sc bi 2 fs fb 64 0 8 16 8 400 12 #f #t #f)))
              (let ((buf (make-s64vector 64 4)))
                (let-values (((ex-ok? _ev wrote)
                              (frontier-execute-silicon-tile! coord slot buf gep rep ggep)))
                  (frontier-set-residual-predictor! coord 0 100)
                  (let* ((res-ok (frontier-admit-semantic-residual! coord 0 103 3 gep rep 4 8 64))
                         (undone (frontier-rewind-causal-cone! coord c1)))
                    (let-values (((ex-stale? stale-v _w2)
                                  (frontier-execute-silicon-tile! coord slot buf gep rep ggep)))
                      (let ((res-stale (frontier-admit-semantic-residual! coord 0 103 3 gep rep 4 8 64)))
                        (and (eq? v-wave 'commit-atomic-wave)
                             (fx= ep2 2)
                             cert-ok?
                             ex-ok?
                             (fx= wrote 8)
                             (fx= (s64vector-ref buf 16) 62)
                             (eq? res-ok 'admitted-bijective-residual)
                             (fx= undone 1)
                             (fx= (frontier-cone-value coord c1) 0)
                             (fx= (frontier-cone-value coord c2) v2)
                             (not ex-stale?)
                             (eq? stale-v 'reject-stale-silicon-epoch)
                             (eq? res-stale 'reject-stale-residual-epoch)
                             (frontier-governance-all-engines-safe? coord))))))))))))

    (property "still-bitset-unsat-core-zero-censorship-and-exact-overflow-isolation" (spec)
      (trials: 40)
      (seed: 20260402)
      ((direct-k (gen-fixnum-range 1 2000))
       (ovf-k    (gen-fixnum-range 100000 900000)))
      (let* ((lp    (lineage-pool-create 16))
             (coord (frontier-governance-create 32 128 #b0111 #b1111 lp))
             (c-blk (frontier-refute-and-quarantine! coord direct-k #t #t #f #t))
             (c-empty (frontier-refute-and-quarantine! coord ovf-k #t #t #t #f)))
        (let* ((pre-dir (frontier-motif-refuted? coord direct-k))
               (pre-ovf (frontier-motif-refuted? coord ovf-k))
               (r1      (frontier-refute-and-quarantine! coord direct-k #t #t #t #t))
               (r2      (frontier-refute-and-quarantine! coord direct-k #t #t #t #t))
               (r3      (frontier-refute-and-quarantine! coord ovf-k #t #t #t #t))
               (r4      (frontier-refute-and-quarantine! coord ovf-k #t #t #t #t)))
          (and (eq? c-blk 'reject-unverified-censorship)
               (eq? c-empty 'reject-unverified-censorship)
               (not pre-dir)
               (not pre-ovf)
               (eq? r1 'refute-pre-execution)
               (eq? r2 'refute-cached-unsat-core)
               (eq? r3 'refute-pre-execution)
               (eq? r4 'refute-cached-unsat-core)
               (frontier-motif-refuted? coord direct-k)
               (frontier-motif-refuted? coord ovf-k)
               (not (frontier-motif-refuted? coord (fx+ ovf-k 1)))
               (frontier-governance-all-engines-safe? coord)))))

    (property "depth-exit-bounds-and-tcb-soundness-firewall" (spec)
      (trials: 40)
      (seed: 20260403)
      ((neg-slice (gen-fixnum-range -500 -1))
       (neg-pert  (gen-fixnum-range -500 -1))
       (tactic    (gen-fixnum-range 0 255)))
      (let ((coord (frontier-governance-create 32 128 #b0111 #b1111 #f)))
        (let-values (((acc? fast) (frontier-evolve-verifier-tactic! coord tactic #t)))
          (let ((d-neg-slice (frontier-certify-depth-exit coord 5000 100 200 #t neg-slice))
                (d-neg-pert  (frontier-certify-depth-exit coord 100 5000 neg-pert #t 500))
                (d-ok        (frontier-certify-depth-exit coord 2000 200 800 #t 745)))
            (and (eq? d-neg-slice 'continue-full-depth)
                 (eq? d-neg-pert 'continue-full-depth)
                 (eq? d-ok 'exit-early-certified)
                 (fx= (fxand fast #b1111) fast)
                 (eq? acc? (fx= (fxand tactic #b1111) tactic))
                 (frontier-governance-all-engines-safe? coord)))))))

  (complexity
    (law "wait-free-motif-and-cone-and-epoch-lookup-O1" (spec)
      (class: 'O-const)
      (sizes: (16 64 256 1024))
      (setup: (n)
        (let ((coord (frontier-governance-create 48 512 #b0111 #b1111 #f)))
          (let lp ((i 1))
            (when (fx<= i n)
              (frontier-refute-and-quarantine! coord i #t #t #t #t)
              (lp (fx+ i 1))))
          coord))
      (op: (coord _n)
        (let lp ((k 0) (acc 0))
          (if (fx>= k 200)
            acc
            (let-values (((gep rep _ggep _frep) (frontier-governance-epochs coord)))
              (let ((hit? (frontier-motif-refuted? coord (fx+ 1 (fxand k 15))))
                    (cv   (frontier-cone-value coord (fxand k 31))))
                (lp (fx+ k 1) (fx+ acc gep rep cv (if hit? 1 0))))))))))

  (benchmarks
    (benchmark "frontier-wait-free-unsat-and-residual-hot" (spec)
      (iters: 300)
      (warmup: 30)
      (samples: 5)
      (setup: ()
        (let ((coord (frontier-governance-create 48 512 #b0111 #b1111 #f)))
          (frontier-refute-and-quarantine! coord 77 #t #t #t #t)
          (frontier-set-residual-predictor! coord 0 42)
          coord))
      (op: (coord)
        (let-values (((gep rep _ggep _frep) (frontier-governance-epochs coord)))
          (frontier-motif-refuted? coord 77)
          (frontier-admit-semantic-residual! coord 0 42 0 gep rep 4 8 64))))))

(define-algorithm-test-suite frontier-governance-cross-pillar-spec-test
  "Declarative Std.Testing FrontierGovernanceCrossPillarSpec."
  FrontierGovernanceCrossPillarSpec.)

(def frontier-governance-cross-pillar-pbt-test
  (test-suite "Unified Eight-Engine Frontier Governance Cross-Pillar & Live Pipeline Suite"

    (test-case "Godelian sovereign amendment & graph-diff commit both fence active silicon kernels"
      (let ((coord (frontier-governance-create 32 128 #b0111 #b1111 #f))
            (buf   (make-s64vector 64 3)))
        (let-values (((sc bi fs fb) (%make-fused-stage-vecs)))
          (let-values (((ok1 _v1 slot1 gep1 rep1 ggep1)
                        (frontier-certify-silicon-kernel!
                          coord sc bi 2 fs fb 64 0 8 16 8 300 10 #f #t #f)))
            (check ok1 => #t)
            ;; Unauthenticated Godelian advance must be ignored and leave silicon fence intact
            (check (frontier-advance-godelian-epoch! coord #f) => 1)
            (let-values (((ex1 _ev1 _w1) (frontier-execute-silicon-tile! coord slot1 buf gep1 rep1 ggep1)))
              (check ex1 => #t))
            ;; Human-signed Godelian amendment bumps epoch and closes silicon fence
            (check (frontier-advance-godelian-epoch! coord #t) => 2)
            (let-values (((ex2 ev2 _w2) (frontier-execute-silicon-tile! coord slot1 buf gep1 rep1 ggep1)))
              (check ex2 => #f)
              (check ev2 => 'reject-stale-silicon-epoch))
            ;; Re-certify at godelian-epoch=2, then commit graph-diff wave -> fence closes again
            (let-values (((ok2 _v2 slot2 gep2 rep2 ggep2)
                          (frontier-certify-silicon-kernel!
                            coord sc bi 2 fs fb 64 0 8 16 8 300 10 #f #t #f)))
              (check ok2 => #t)
              (check ggep2 => 2)
              (let-values (((wv _nep) (frontier-commit-graph-diff-wave! coord '((2 . 99)) 0 gep2 #t)))
                (check wv => 'commit-atomic-wave))
              (let-values (((ex3 ev3 _w3) (frontier-execute-silicon-tile! coord slot2 buf gep2 rep2 ggep2)))
                (check ex3 => #f)
                (check ev3 => 'reject-stale-silicon-epoch)))))))

    (test-case "Exact-once atomic shutdown fence freezes all mutations and rejects closed dispatch"
      (let ((coord (frontier-governance-create 32 128 #b0111 #b1111 #f))
            (buf   (make-s64vector 64 2)))
        (check (frontier-governance-closed? coord) => #f)
        (check (frontier-governance-all-engines-safe? coord) => #t)
        (check (frontier-governance-close! coord) => #t)
        (check (frontier-governance-close! coord) => #f)
        (check (frontier-governance-closed? coord) => #t)
        (check (frontier-governance-all-engines-safe? coord) => #f)
        (let-values (((wv ep) (frontier-commit-graph-diff-wave! coord '((1 . 7)) 0 1 #t)))
          (check wv => 'reject-closed)
          (check ep => 1))
        (check (frontier-rewind-causal-cone! coord 1) => 0)
        (check (frontier-refute-and-quarantine! coord 5 #t #t #t #t) => 'reject-closed)
        (check (frontier-admit-portable-cartridge! coord #t #t #t #t #b0011 1 1 2) => 'reject-closed)
        (check (frontier-certify-depth-exit coord 2000 200 800 #t 500) => 'continue-full-depth)
        (let-values (((ex? ev _w) (frontier-execute-silicon-tile! coord 0 buf 1 1 1)))
          (check ex? => #f)
          (check ev => 'reject-closed))
        (check (frontier-admit-semantic-residual! coord 0 10 0 1 1 4 8 64) => 'reject-closed)))

    (test-case "LiveFrontierGovernanceStage. blocks refuted motifs & closed frontier in PostBandwidthLiveServingPipeline."
      (let* ((br (post-bandwidth-live-bridge-create 16))
             (fg (post-bandwidth-live-bridge-frontier br))
             (ph 777001)
             (ch 777002))
        (post-bandwidth-boot-serving-plane! br)
        (post-bandwidth-install-short-circuit!
          br ph ch #b0010 (lambda (_ctx) "FRONTIER_LIVE_PIPELINE_OK") 9001 9001)
        ;; Clean request passes LiveConfigCoherencyGuardStage -> LiveFrontierGovernanceStage -> L0 short-circuit
        (let ((out-ok (run-post-bandwidth-live-pipeline!
                        (list (cons 'bridge br)
                              (cons 'prompt-hash ph)
                              (cons 'ctx-hash ch)
                              (cons 'req-cone-mask #b0010)
                              (cons 'slot-cone-mask #b0010)
                              (cons 'dirty-mask 0)
                              (cons 'slot-policy-epoch 1)
                              (cons 'cur-policy-epoch 1)
                              (cons 'motif-key 404)
                              (cons 'spec-complete? #t)
                              (cons 'query "clean-frontier"))
                        PostBandwidthServingRegime.)))
          (check (pipeline-outcome-status out-ok) => 'short-circuited)
          (check (pipeline-outcome-terminal-stage out-ok) => 'live-graduated-short-circuit))
        ;; Refute motif 404 -> LiveFrontierGovernanceStage blocks BEFORE short-circuit!
        (check (frontier-refute-and-quarantine! fg 404 #t #t #t #t) => 'refute-pre-execution)
        (let ((out-blk (run-post-bandwidth-live-pipeline!
                         (list (cons 'bridge br)
                               (cons 'prompt-hash ph)
                               (cons 'ctx-hash ch)
                               (cons 'req-cone-mask #b0010)
                               (cons 'slot-cone-mask #b0010)
                               (cons 'dirty-mask 0)
                               (cons 'slot-policy-epoch 1)
                               (cons 'cur-policy-epoch 1)
                               (cons 'motif-key 404)
                               (cons 'spec-complete? #t)
                               (cons 'query "refuted-motif"))
                         PostBandwidthServingRegime.)))
          (check (pipeline-outcome-status out-blk) => 'rejected)
          (check (pipeline-outcome-terminal-stage out-blk) => 'live-frontier-governance-guard))
        ;; Tracked CLOS-MOP engine specialization and capabilities check
        (check (.@ FrontierGovernanceEngine. zero-ffi?) => #t)
        (check (.@ FrontierGovernanceEngine. backed-engines) => 8)
        (let ((caps (engine-capabilities FrontierGovernanceEngine.))
              (pb   (engine-specialize FrontierGovernanceEngine. PostBandwidthServingRegime.))
              (cn   (engine-specialize FrontierGovernanceEngine. ColdNoveltyServingRegime.)))
          (check (and (memq 'epistemic-silicon-joint-synthesis-fence caps) #t) => #t)
          (check (and (memq 'bijective-semantic-residual-transport caps) #t) => #t)
          (check (cdr (assq 'mode pb)) => 'full-eight-engine-still-slab-frontier)
          (check (cdr (assq 'mode cn)) => 'cold-novelty-fast-bypass-with-depth-exit))))))
