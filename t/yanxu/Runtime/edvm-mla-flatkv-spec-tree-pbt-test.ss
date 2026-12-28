;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-VP (`-:p4`) Adversarial PBT for Weight-Shared Batched `MLA` Latent
;;; Attention (`+state-mla-latent+`) + Persistent Zero-Alloc Flat-KV Scratch
;;; (`forward-row-scratch`) & Pre-Sized `reouts` inside `stree-session-arena`
;;; (`t/yanxu/Runtime/edvm-mla-flatkv-spec-tree-pbt-test.ss`).

(import :std/test
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export edvm-mla-flatkv-spec-tree-pbt-test)

(def (%serial-verify! m rseq pos root-tok toks fnvs)
  (let ((nl (model-n-layers m)))
    (let lp ((ts toks) (fs fnvs) (p pos) (tok root-tok))
      (cond
        ((null? ts) #t)
        ((null? fs) #f)
        (else
         (let-values (((nt _lg fnv) (forward-row-step! m rseq p tok #f #t 0 nl #f)))
           (and (fx= nt (car ts)) (= fnv (car fs))
                (lp (cdr ts) (cdr fs) (fx+ p 1) nt))))))))

(def (%draft-multi-node-tree m rseq pos root-tok vsz)
  (let* ((nl (model-n-layers m))
         (probe (emmu-seq-fork rseq)))
    (try
      (let-values (((t1 _l1 _f1) (forward-row-step! m probe pos root-tok #f #t 0 nl #f)))
        (let-values (((t2 _l2 _f2) (forward-row-step! m probe (fx+ pos 1) t1 #f #t 0 nl #f)))
          (list
            (make-speculative-tree-node 0 -1 root-tok 1 0 10 #f)
            (make-speculative-tree-node 1  0 t1       2 0 10 #f)
            (make-speculative-tree-node 2  0 (fxmodulo (fx+ t1 3) vsz) 3 0 12 #f)
            (make-speculative-tree-node 3  1 t2       4 0 10 #f)
            (make-speculative-tree-node 4  1 (fxmodulo (fx+ t2 7) vsz) 5 0 14 #f))))
      (finally
        (emmu-seq-release-all! probe)))))

(def edvm-mla-flatkv-spec-tree-pbt-test
  (test-suite "Runtime.Edvm Batched MLA & Zero-Alloc Flat-KV Speculative Tree Arena PBT"

    (test-case "MLA-MoE multi-turn batched speculative tree: 0-ULP exact parity, hoisted MLA waves, zero warm reallocs"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((nl 3) (hdim 32) (vsz 64)
             (m (model-create-mla-moe nl hdim 4 8 8 4 4 2 16 8 vsz 4 20261501))
             (akv (emmu-arena-create 160 (max 1024 (model-kv-block-bytes m))))
             (bseq (emmu-seq-create akv 32))
             (rseq (emmu-seq-create akv 32)))
        (try
          (call-with-stree-session-arena 4
            (lambda (sarena)
              (let lp ((turn 0) (pos 0) (root-tok 3))
                (when (fx< turn 4)
                  (let* ((nodes (%draft-multi-node-tree m rseq pos root-tok vsz))
                         (rcpt  (edvm-verify-speculative-epistemic-tree!
                                  m bseq pos nodes
                                  exact-0ulp?: #t smp-workers: 4 session-arena: sarena))
                         (toks  (speculative-epistemic-tree-receipt-accepted-tokens rcpt))
                         (fnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt)))
                    (check (fx>= (length toks) 2) => #t)
                    (check (%serial-verify! m rseq pos root-tok toks fnvs) => #t)
                    (check (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) => 0)
                    (check (> (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt) 5.0) => #t)
                    (lp (fx+ turn 1) (fx+ pos (length toks)) (car (reverse toks))))))
              (check (stree-session-arena-pool-spawns sarena) => 3)
              (check (stree-session-arena-warm-reuses sarena) => 3)
              (check (stree-session-arena-realloc-count sarena) => 0)
              (check (fx> (stree-session-arena-flat-kv-reuse-hits sarena) 0) => #t)
              (check (fx> (stree-session-arena-layer-allocs-avoided sarena) 0) => #t)))
          (let ((met (speculative-epistemic-tree-metrics)))
            (check (cdr (assq 'batched-mla-layer-waves met)) => (fx* 4 nl))
            (check (fx> (cdr (assq 'flat-kv-scratch-reuses met)) 0) => #t))
          (finally
            (emmu-seq-release-all! bseq)
            (emmu-seq-release-all! rseq)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))

    (test-case "GQA-MoE multi-turn flat-KV scratch & pre-sized reouts: 0-ULP parity and positive flat-KV reuse hits"
      (reset-speculative-epistemic-tree-metrics!)
      (let* ((nl 3) (hdim 64) (vsz 64)
             (m (model-create-gqa-moe nl hdim 4 2 1 4 2 32 32 vsz 4 20261502))
             (akv (emmu-arena-create 160 (max 1024 (model-kv-block-bytes m))))
             (bseq (emmu-seq-create akv 32))
             (rseq (emmu-seq-create akv 32)))
        (try
          (call-with-stree-session-arena 4
            (lambda (sarena)
              (let lp ((turn 0) (pos 0) (root-tok 7))
                (when (fx< turn 4)
                  (let* ((nodes (%draft-multi-node-tree m rseq pos root-tok vsz))
                         (rcpt  (edvm-verify-speculative-epistemic-tree!
                                  m bseq pos nodes
                                  exact-0ulp?: #t smp-workers: 4 session-arena: sarena))
                         (toks  (speculative-epistemic-tree-receipt-accepted-tokens rcpt))
                         (fnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt)))
                    (check (fx>= (length toks) 2) => #t)
                    (check (%serial-verify! m rseq pos root-tok toks fnvs) => #t)
                    (check (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) => 0)
                    (lp (fx+ turn 1) (fx+ pos (length toks)) (car (reverse toks))))))
              (check (stree-session-arena-pool-spawns sarena) => 3)
              (check (stree-session-arena-warm-reuses sarena) => 3)
              (check (stree-session-arena-realloc-count sarena) => 0)
              (check (fx> (stree-session-arena-flat-kv-reuse-hits sarena) 0) => #t)))
          (let ((met (speculative-epistemic-tree-metrics)))
            (check (cdr (assq 'batched-gqa-layer-waves met)) => (fx* 4 nl))
            (check (fx> (cdr (assq 'flat-kv-scratch-reuses met)) 0) => #t))
          (finally
            (emmu-seq-release-all! bseq)
            (emmu-seq-release-all! rseq)
            (check (emmu-arena-live-blocks akv) => 0)
            (emmu-arena-destroy! akv)))))))
