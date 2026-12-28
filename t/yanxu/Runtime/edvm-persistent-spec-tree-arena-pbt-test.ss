;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP (`-:p4`) Adversarial PBT for Session-Persistent Zero-Allocation
;;; Speculative Epistemic Tree Arena (`stree-session-arena`):
;;;   1. `0` warm-turn helper actor spawns across `T = 5` sequential waves (`3` total vs `15` ephemeral).
;;;   2. `0` warm-turn FP32 scratch reallocations across turns `2..5` + positive avoided-allocs counter.
;;;   3. `0-ULP` bit-exact token & FNV-64 parity against fresh serial `forward-row-step!` on GQA-MoE & Dense-GQA.
;;;   4. `0` COW sequence leaks and `0` zombie helper actors on normal exit & exception unwind.

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export edvm-persistent-spec-tree-arena-pbt-test)

(def (%serial-verify-chain! m ref-seq base-pos root-tok acc-toks acc-fnvs)
  (let ((nl (model-n-layers m)))
    (let lp ((ts acc-toks) (fs acc-fnvs) (pos base-pos) (in-tok root-tok))
      (cond
        ((null? ts) #t)
        ((null? fs) #f)
        (else
         (let-values (((r-nt _lg r-fnv)
                       (forward-row-step! m ref-seq pos in-tok #f #t 0 nl #f)))
           (and (= r-nt (car ts))
                (= r-fnv (car fs))
                (lp (cdr ts) (cdr fs) (+ pos 1) r-nt))))))))

(def (%make-tree-nodes m ref-seq pos root-tok vsz)
  (let* ((nl (model-n-layers m))
         (probe (emmu-seq-fork ref-seq)))
    (try
      (let-values (((t1 _l1 _f1) (forward-row-step! m probe pos root-tok #f #t 0 nl #f)))
        (let-values (((t2 _l2 _f2) (forward-row-step! m probe (+ pos 1) t1 #f #t 0 nl #f)))
          (list
            (make-speculative-tree-node 0 -1 root-tok 1 0 10 #f)
            (make-speculative-tree-node 1  0 t1       2 0 10 #f)
            (make-speculative-tree-node 2  0 (fxmodulo (fx+ t1 3) vsz) 3 0 15 #f)
            (make-speculative-tree-node 3  1 t2       4 0 10 #f)
            (make-speculative-tree-node 4  1 (fxmodulo (fx+ t2 5) vsz) 5 0 20 #f))))
      (finally
        (emmu-seq-release-all! probe)))))

(def edvm-persistent-spec-tree-arena-pbt-test
  (test-suite "Runtime.Edvm persistent zero-alloc spec-tree arena (0-spawn, 0-realloc, 0-ULP)"
    (test-case "GQA-MoE 5-turn persistent arena achieves 0 warm spawns, 0 warm reallocs & 0-ULP parity"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((vsz 64)
             (m (model-create-gqa-moe 3 32 4 2 1 4 2 48 16 vsz 4 20260611))
             (arena-kv (emmu-arena-create 160 (max 1024 (model-kv-block-bytes m))))
             (bseq (emmu-seq-create arena-kv 32))
             (rseq (emmu-seq-create arena-kv 32))
             (live0 (emmu-arena-live-blocks arena-kv)))
        (try
          (attach-edvm-manifold! bseq (create-edvm-seq-manifold 32 3))
          (call-with-stree-session-arena 4
            (lambda (sarena)
              (check (stree-session-arena-pool-spawns sarena) => 3)
              (let lp ((turn 0) (pos 0) (root-tok 5))
                (when (< turn 5)
                  (let* ((nodes (%make-tree-nodes m rseq pos root-tok vsz))
                         (rcpt  (edvm-verify-speculative-epistemic-tree!
                                  m bseq pos nodes
                                  exact-0ulp?: #t smp-workers: 4 session-arena: sarena))
                         (toks  (speculative-epistemic-tree-receipt-accepted-tokens rcpt))
                         (fnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt)))
                    (check (>= (length toks) 2) => #t)
                    (check (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) => 0)
                    (check (%serial-verify-chain! m rseq pos root-tok toks fnvs) => #t)
                    (lp (+ turn 1) (+ pos (length toks)) (car (reverse toks))))))
              ;; Strictly O(1) spawns across 5 turns (3 total, 0 on turns 2..5)!
              (check (stree-session-arena-pool-spawns sarena) => 3)
              (check (stree-session-arena-waves-executed sarena) => 5)
              (check (stree-session-arena-warm-reuses sarena) => 4)
              (check (stree-session-arena-realloc-count sarena) => 0)
              (check (> (stree-session-arena-layer-allocs-avoided sarena) 0) => #t)
              (let ((met (speculative-epistemic-tree-metrics)))
                (check (cdr (assq 'persistent-pool-helper-spawns met)) => 3)
                (check (cdr (assq 'arena-warm-reuses met)) => 4)
                (check (> (cdr (assq 'arena-layer-allocs-avoided met)) 0) => #t))))
          (finally
            (emmu-seq-release-all! bseq)
            (emmu-seq-release-all! rseq)
            (check (emmu-arena-live-blocks arena-kv) => live0)
            (emmu-arena-destroy! arena-kv)))))

    (test-case "Dense-GQA 3-turn persistent arena achieves 0 warm reallocs & 0-ULP parity"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((vsz 64)
             (m (model-create-gqa-moe 2 32 4 2 1 0 0 0 48 vsz 4 20260612))
             (arena-kv (emmu-arena-create 128 (max 1024 (model-kv-block-bytes m))))
             (bseq (emmu-seq-create arena-kv 24))
             (rseq (emmu-seq-create arena-kv 24)))
        (try
          (call-with-stree-session-arena 4
            (lambda (sarena)
              (let lp ((turn 0) (pos 0) (root-tok 7))
                (when (< turn 3)
                  (let* ((nodes (%make-tree-nodes m rseq pos root-tok vsz))
                         (rcpt  (edvm-verify-speculative-epistemic-tree!
                                  m bseq pos nodes
                                  exact-0ulp?: #t smp-workers: 4 session-arena: sarena))
                         (toks  (speculative-epistemic-tree-receipt-accepted-tokens rcpt))
                         (fnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt)))
                    (check (>= (length toks) 2) => #t)
                    (check (%serial-verify-chain! m rseq pos root-tok toks fnvs) => #t)
                    (lp (+ turn 1) (+ pos (length toks)) (car (reverse toks))))))
              (check (stree-session-arena-warm-reuses sarena) => 2)
              (check (stree-session-arena-realloc-count sarena) => 0)))
          (finally
            (emmu-seq-release-all! bseq)
            (emmu-seq-release-all! rseq)
            (emmu-arena-destroy! arena-kv)))))

    (test-case "Exception unwind destroys persistent arena cleanly with 0 zombie helpers"
      (let ((captured #f)
            (caught?  #f))
        (try
          (call-with-stree-session-arena 4
            (lambda (a)
              (set! captured a)
              (error "forced-arena-unwind")))
          (catch (_e) (set! caught? #t)))
        (check caught? => #t)
        (check (stree-session-arena-destroyed? captured) => #t)
        (check (stree-session-arena-pool captured) => #f)))))
