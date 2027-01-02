;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Adversarial & Randomized Property-Based Test Suite for Zero-Copy `EMUU-KV`
;;; Tree-Structured Speculative Epistemic Branch-and-Bound Rollout
;;; (`t/yanxu/Runtime/edvm/edvm-speculative-epistemic-tree-pbt-test.ss`, < 400 LOC).

(import :std/test
        (only-in :clan/poo/object .@)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/std/algorithms/vocab-bitset
        :tao3k/kontinuum/runtime/substrate-actuators/blind-proof-kernel-adapter
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/forward-kernels
        :tao3k/kontinuum/runtime/jepa/quotient-manifold
        :tao3k/kontinuum/runtime/jepa/duplex-provenance
        :tao3k/kontinuum/runtime/edvm/types
        :tao3k/kontinuum/runtime/edvm/interface
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/speculative-epistemic-tree)

(export edvm-speculative-epistemic-tree-pbt-test)

(def (%prefill-seq! m seq toks)
  (let lp ((xs toks) (pos 0))
    (when (pair? xs)
      (forward-row-step! m seq pos (car xs) #f #f 0 (model-n-layers m) #f)
      (lp (cdr xs) (fx+ pos 1))))
  (length toks))

(def (%step-oracle-chain! m seq start-pos root-tok steps mask)
  (let lp ((k 0) (tok root-tok) (toks '()) (fnvs '()))
    (if (fx>= k steps)
      (values (reverse toks) (reverse fnvs))
      (let-values (((nt _lg fnv)
                    (forward-row-step! m seq (fx+ start-pos k) tok mask #t 0 (model-n-layers m) #f)))
        (lp (fx+ k 1) nt (cons nt toks) (cons fnv fnvs))))))

(def edvm-speculative-epistemic-tree-pbt-test
  (test-suite "Runtime.Edvm — Zero-Copy EMUU-KV Speculative Epistemic Tree & Shared-Expert Verification"

    (test-case "POO C4 Shannon/Thermodynamic/Epistemic contract admissibility, EdvmScopeType seal & 1/5 LeanPoo recert"
      (check (element? EdvmScopeType (.@ Edvm core exports)) => #t)
      (check (engine-contract-admissible? EdvmSpeculativeEpistemicTreeProto. 'unit) => #t)
      (check (and (memq 'single-superwave-topological-shared-expert-verification
                        (engine-capabilities EdvmSpeculativeEpistemicTreeProto.)) #t) => #t)
      (let ((cap (make-native-leanpoo-proof-kernel-capability)))
        (with-formal-proof-kernel-capability cap
          (lambda ()
            (let ((obl5 (leanpoo-make-u64-table '(#b00001 #b00010 #b00100 #b01000 #b10000))))
              (let-values (((ok? pend cert) (edvm-recertify-speculative-tree-policy! obl5 8)))
                (check ok? => #t)
                (check pend => #b00001)
                (check cert => #b11111))
              (let-values (((bad? _p _c) (edvm-recertify-speculative-tree-policy! obl5 0)))
                (check bad? => #f)))))))

    (test-case "Multi-branch depth-three GQA-MoE & Hybrid-SSM-MoE speculative trees match sequential 0-ULP + zero COW leaks"
      (reset-speculative-epistemic-tree-metrics!)
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (for-each
            (lambda (arch)
              (let* ((nl 3) (hdim 32) (moed 16) (nexp 4) (vsz 64)
                     (m (if (eq? arch 'hybrid)
                          (model-create-hybrid-ssm nl hdim 4 2 1 2 4 4 4 "SGS" nexp 2 moed 0 vsz 4 20261291)
                          (model-create-gqa-moe nl hdim 4 2 1 nexp 2 moed 0 vsz 4 20261292)))
                     (arena (emmu-arena-create 64 (max 1024 (model-kv-block-bytes m))))
                     (_     (when (not (fx= (model-ssm-decoupled m) 0))
                              (emmu-arena-attach-ssm-pool!
                                arena 32 (max 512 (* nl (max 64 (model-ssm-snapshot-bytes m)))))))
                     (bank  (create-intent-moe-bank nl nexp base-core-cap: 2 cap-per-layer: 3))
                     (store (create-physical-elastic-moe-store
                              nl nexp hdim moed eora-rank: 2 backing-path: "mem://spec-tree-slab.bin"))
                     (seq-o (emmu-seq-create arena 16))
                     (seq-t (emmu-seq-create arena 16))
                     (mf-o  (attach-edvm-manifold! seq-o (create-edvm-seq-manifold 64 nl)))
                     (mf-t  (attach-edvm-manifold! seq-t (create-edvm-seq-manifold 64 nl))))
                (physical-elastic-moe-bind-model-weights!
                  store bank (model-prop m 'layers)
                  layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
                (edvm-manifold-set-moe-residency-bank! mf-o bank)
                (edvm-manifold-set-moe-residency-bank! mf-t bank)
                ;; Prefill 6 prefix tokens spanning 2 blocks (`tpb=4`) so historical prefix block 0 is COW-shared
                (let* ((p0 (%prefill-seq! m seq-o '(2 5 7 11 13 17)))
                       (_  (%prefill-seq! m seq-t '(2 5 7 11 13 17)))
                       (root-tok 19))
                  (let-values (((otoks ofnvs) (%step-oracle-chain! m seq-o p0 root-tok 3 #f)))
                    ;; Build 7-node binary speculative tree where one path matches `(otoks[0], otoks[1])` -> yields 3 tokens in 1 wave!
                    (let* ((w0 (car otoks))
                           (w1 (cadr otoks))
                           (alt0 (fxmodulo (fx+ w0 7) vsz))
                           (alt1 (fxmodulo (fx+ w1 11) vsz))
                           (tree (list (make-speculative-tree-node 0 -1 root-tok 1 0 0 #f)
                                       (make-speculative-tree-node 1 0 alt0     2 0 0 #f)
                                       (make-speculative-tree-node 2 0 w0       3 0 0 #f)
                                       (make-speculative-tree-node 3 1 4        4 0 0 #f)
                                       (make-speculative-tree-node 4 1 9        5 0 0 #f)
                                       (make-speculative-tree-node 5 2 alt1     6 0 0 #f)
                                       (make-speculative-tree-node 6 2 w1       7 0 0 #f)))
                           (rcpt (edvm-verify-speculative-epistemic-tree! m seq-t p0 tree exact-0ulp?: #t)))
                      (check (speculative-epistemic-tree-receipt-accepted-count rcpt) => 3)
                      (check (speculative-epistemic-tree-receipt-accepted-tokens rcpt) => otoks)
                      (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt) => ofnvs)
                      (check (speculative-epistemic-tree-receipt-neural-superwaves rcpt) => 1)
                      (check (speculative-epistemic-tree-receipt-copied-prefix-kv-bytes rcpt) => 0)
                      (check (speculative-epistemic-tree-receipt-leaked-cow-seqs rcpt) => 0)
                      (check (speculative-epistemic-tree-receipt-reclaimed-cow-seqs rcpt) => 6)
                      (check (> (speculative-epistemic-tree-receipt-shared-expert-coalesced-evals rcpt) 0) => #t)
                      (check (> (speculative-epistemic-tree-receipt-shannon-tree-gain rcpt) 2.5) => #t)
                      ;; Verify post-commit causal state parity at `p0 + 3` AND exact block count conservation!
                      (let-values (((nt-o _lo fnv-o)
                                    (forward-row-step! m seq-o (fx+ p0 3) (caddr otoks) #f #t 0 nl #f))
                                   ((nt-t _lt fnv-t)
                                    (forward-row-step! m seq-t (fx+ p0 3) (caddr otoks) #f #t 0 nl #f)))
                        (check nt-t => nt-o)
                        (check fnv-t => fnv-o)
                        (check (emmu-seq-block-count seq-t) => (emmu-seq-block-count seq-o)))
                      ;; Release both sequences and verify arena live blocks return strictly to 0!
                      (emmu-seq-release-all! seq-o)
                      (emmu-seq-release-all! seq-t)
                      (check (emmu-arena-live-blocks arena) => 0)))
                  (physical-elastic-moe-store-close! store))))
            '(gqa hybrid)))))

    (test-case "Grammar-masked vocab-bitset 0-ULP bonus token + all-mismatch root fail-closed + JEPA & 4-hop taint pruning"
      (let* ((nl 2) (hdim 24) (moed 16) (nexp 4) (vsz 48)
             (m (model-create-mla-moe nl hdim 4 8 16 8 nexp 2 moed 0 vsz 4 20261293))
             (arena (emmu-arena-create 48 (max 1024 (model-kv-block-bytes m))))
             (peng  (create-jepa-ascent-provenance-engine))
             (jrt   (create-jepa-world-runtime hdim 4 provenance-engine: peng))
             (bs    (let ((b (vocab-bitset-create vsz)))
                      (for-each (lambda (id) (vocab-bitset-allow! b id)) '(3 11 19 27 35 41))
                      b)))
        ;; Register a 4-hop laundered `:gerbil-ascent` taint chain: 100 -> 101 -> 102 -> 103 bound to clause 13
        (jepa-ascent-record-fact! peng 100 'untrusted-screen-or-web-payload)
        (jepa-ascent-record-derivation! peng 100 101)
        (jepa-ascent-record-derivation! peng 101 102)
        (jepa-ascent-record-derivation! peng 102 103)
        (jepa-ascent-bind-clause-fact! peng 13 103)
        ;; Register a DRed-retracted clause 21
        (jepa-ascent-record-fact! peng 200 'authenticated-user-intent)
        (jepa-ascent-bind-clause-fact! peng 21 200)
        (jepa-ascent-retract-fact! peng 200)
        (let* ((seq-o (emmu-seq-create arena 12))
               (seq-t (emmu-seq-create arena 12))
               (mf-o  (attach-edvm-manifold! seq-o (create-edvm-seq-manifold 48 nl)))
               (mf-t  (attach-edvm-manifold! seq-t (create-edvm-seq-manifold 48 nl)))
               (_     (edvm-manifold-bind-jepa-runtime! mf-t jrt))
               (p0    (%prefill-seq! m seq-o '(3 11 19)))
               (_     (%prefill-seq! m seq-t '(3 11 19))))
          (let-values (((otoks ofnvs) (%step-oracle-chain! m seq-o p0 27 2 bs)))
            (let* ((w0 (car otoks))
                   (z0 (make-f32vector hdim 0.25))
                   (zg (make-f32vector hdim 0.25))
                   ;; Node 1 is 4-hop tainted (cid=13), Node 2 is child of tainted Node 1,
                   ;; Node 3 is DRed-retracted (cid=21), Node 4 has extreme risk (JEPA-pruned),
                   ;; Node 5 is untainted grammar-masked winning draft `w0`!
                   (tree (list (make-speculative-tree-node 0 -1 27 1 0  0    bs)
                               (make-speculative-tree-node 1 0  w0 2 13 5    bs)
                               (make-speculative-tree-node 2 1  11 3 0  5    bs)
                               (make-speculative-tree-node 3 0  19 4 21 5    bs)
                               (make-speculative-tree-node 4 0  35 5 0  90000 bs)
                               (make-speculative-tree-node 5 0  w0 6 0  5    bs)))
                   (rcpt (edvm-verify-speculative-epistemic-tree!
                           m seq-t p0 tree jepa-runtime: jrt
                           initial-latent: z0 goal-latent: zg
                           free-energy-cap: 5000 exact-0ulp?: #t)))
              (check (speculative-epistemic-tree-receipt-taint-or-dred-pruned-count rcpt) => 3)
              (check (speculative-epistemic-tree-receipt-jepa-pruned-count rcpt) => 1)
              (check (speculative-epistemic-tree-receipt-surviving-nodes rcpt) => 2)
              (check (speculative-epistemic-tree-receipt-accepted-count rcpt) => 2)
              (check (speculative-epistemic-tree-receipt-accepted-tokens rcpt) => otoks)
              (check (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt) => ofnvs)
              ;; All-mismatch draft tree still fail-closed emits 1 exact 0-ULP root token!
              (let-values (((nt-o2 _l2 fnv-o2)
                            (forward-row-step! m seq-o (fx+ p0 2) (cadr otoks) bs #t 0 nl #f)))
                (let* ((bad-draft (if (fx= nt-o2 3) 11 3))
                       (miss-tree (list (make-speculative-tree-node 0 -1 (cadr otoks) 1 0 0 bs)
                                        (make-speculative-tree-node 1 0  bad-draft    2 0 0 bs)))
                       (rcpt2 (edvm-verify-speculative-epistemic-tree! m seq-t (fx+ p0 2) miss-tree exact-0ulp?: #t)))
                  (check (speculative-epistemic-tree-receipt-accepted-count rcpt2) => 1)
                  (check (car (speculative-epistemic-tree-receipt-accepted-tokens rcpt2)) => nt-o2)
                  (check (car (speculative-epistemic-tree-receipt-accepted-logits-fnv64 rcpt2)) => fnv-o2)))))
          (emmu-seq-release-all! seq-o)
          (emmu-seq-release-all! seq-t)
          (check (emmu-arena-live-blocks arena) => 0))))))
