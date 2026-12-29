;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural 4D Strict Pareto Crucible for Weight-Shared Batched `MLA`
;;; (`+state-mla-latent+`) + Persistent Zero-Alloc Flat-KV Speculative Tree
;;; Arena & Bounded Lock-Free Causal-Tombstone Cluster Session Eviction
;;; (`dev/paper/mla-flatkv-tombstone-cluster-crucible.ss`).

(import :std/sync/atomic
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/closed-loop-epoch-contracts
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree
        :tao3k/kontinuum/server/http-plane/jepa-cluster-session-registry)

(export run-live-mla-flatkv-tombstone-cluster-crucible!)

(declare (block) (standard-bindings) (extended-bindings))

(def (%mla-crucible-serial-check! m rseq pos root-tok toks fnvs)
  (let ((nl (model-n-layers m)))
    (let lp ((ts toks) (fs fnvs) (p pos) (tok root-tok))
      (cond
        ((null? ts) #t)
        ((null? fs) #f)
        (else
         (let-values (((nt _lg fnv) (forward-row-step! m rseq p tok #f #t 0 nl #f)))
           (and (fx= nt (car ts)) (= fnv (car fs))
                (lp (cdr ts) (cdr fs) (fx+ p 1) nt))))))))

(def (%mla-crucible-draft-nodes m rseq pos root-tok vsz)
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

(def (%verify-bounded-tombstone-eviction!)
  (let* ((t0   (jepa-cluster-now-ms))
         (reg  (create-http-jepa-cluster-session-registry
                 dim: 32 rank: 4 max-sessions: 2 idle-ttl-ms: 60000))
         (ar-a (create-stree-session-arena smp-workers: 2))
         (ar-b (create-stree-session-arena smp-workers: 2)))
    (try
      (let* ((st-a (mount-http-jepa-cluster-session-resources! reg "mft-a" session-arena: ar-a))
             (fnc  (atomic-box-ref (jepa-cluster-session-state-fence-box st-a) (memory-order acquire))))
        (jepa-epoch-fence-advance-retraction! fnc 77)
        (commit-http-jepa-cluster-session-epoch! st-a (jepa-causal-epoch-fence-dred-epoch fnc))
        (resolve-http-jepa-cluster-session! reg "mft-a" now-ms: (fx+ t0 10))
        (mount-http-jepa-cluster-session-resources! reg "mft-b" session-arena: ar-b)
        (resolve-http-jepa-cluster-session! reg "mft-b" now-ms: (fx+ t0 20))
        (resolve-http-jepa-cluster-session! reg "mft-c" now-ms: (fx+ t0 30))
        (let* ((ev-ok? (and (fx= (http-jepa-cluster-active-session-count reg) 2)
                            (stree-session-arena-destroyed? ar-a)
                            (not (stree-session-arena-destroyed? ar-b))))
               (st-a2  (resolve-http-jepa-cluster-session! reg "mft-a" now-ms: (fx+ t0 40)))
               (fnc2   (atomic-box-ref (jepa-cluster-session-state-fence-box st-a2) (memory-order acquire)))
               (stale  (make-jepa-worker-epistemic-state 'mft-stale 0 '(77) #f #t 40)))
          (and ev-ok?
               (stree-session-arena-destroyed? ar-b)
               (fx>= (jepa-causal-epoch-fence-dred-epoch fnc2) 1)
               (jepa-epoch-fence-clause-retracted? fnc2 77)
               (not (jepa-epoch-fence-worker-fresh? fnc2 stale)))))
      (finally
        (reset-http-jepa-cluster-session-registry! reg)
        (stree-session-arena-destroy! ar-a)
        (stree-session-arena-destroy! ar-b)))))

(def (run-live-mla-flatkv-tombstone-cluster-crucible!)
  (reset-speculative-epistemic-tree-metrics!)
  (let* ((nl 3) (hdim 32) (vsz 64)
         (m (model-create-mla-moe nl hdim 4 8 8 4 4 2 16 8 vsz 4 20261541))
         (akv (emmu-arena-create 160 (max 1024 (model-kv-block-bytes m))))
         (bseq (emmu-seq-create akv 32))
         (rseq (emmu-seq-create akv 32)))
    (try
      (call-with-stree-session-arena 4
        (lambda (sarena)
          (let lp ((turn 0) (pos 0) (root-tok 3) (parity-ok? #t) (leaks 0) (last-gain 1.0))
            (if (fx>= turn 4)
              (let* ((spawns  (stree-session-arena-pool-spawns sarena))
                     (reuses  (stree-session-arena-warm-reuses sarena))
                     (realloc (stree-session-arena-realloc-count sarena))
                     (fkhits  (stree-session-arena-flat-kv-reuse-hits sarena))
                     (met     (speculative-epistemic-tree-metrics))
                     (mlaw    (cdr (assq 'batched-mla-layer-waves met)))
                     (tomb-ok (%verify-bounded-tombstone-eviction!))
                     (obl5    (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000)))
                     (pm      (formal-proof-kernel-pending-mask obl5 #b00100))
                     (cm      (formal-proof-kernel-close-pending-mask #b11111 #b11111 pm pm))
                     (ok?     (and parity-ok? tomb-ok
                                   (fx= leaks 0)
                                   (fx= spawns 3)
                                   (fx= reuses 3)
                                   (fx= realloc 0)
                                   (fx= mlaw (fx* 4 nl))
                                   (fx> fkhits 0)
                                   (> last-gain 5.0)
                                   (fx= pm #b00100)
                                   (fx= cm #b11111))))
                (values ok? last-gain fkhits))
              (let* ((nodes (%mla-crucible-draft-nodes m rseq pos root-tok vsz))
                     (rcpt  (edvm-verify-speculative-epistemic-tree!
                              m bseq pos nodes
                              exact-0ulp?: #t smp-workers: 4 session-arena: sarena))
                     (toks  (speculative-epistemic-tree-receipt-accepted-tokens rcpt))
                     (fnvs  (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt))
                     (p-ok? (and parity-ok?
                                 (fx>= (length toks) 2)
                                 (%mla-crucible-serial-check! m rseq pos root-tok toks fnvs)))
                     (lk    (fx+ leaks (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt)))
                     (g     (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt)))
                (lp (fx+ turn 1) (fx+ pos (length toks)) (car (reverse toks)) p-ok? lk g))))))
      (finally
        (emmu-seq-release-all! bseq)
        (emmu-seq-release-all! rseq)
        (emmu-arena-destroy! akv)))))
