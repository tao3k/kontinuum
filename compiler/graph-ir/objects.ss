;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Semantic Compute Graph IR with Dependency-Tracked Local Incremental Repair.
;;; Models an N-layer Transformer decode computation graph where each IR node
;;; declares its exact sensitivity dimensions (batch-size, kv-tier, dtype,
;;; deterministic-mode, vocab-size, device-cap). When a runtime regime changes,
;;; only affected subgraph nodes are recompiled; unaffected nodes retain their
;;; compiled execution plans and are verified semantically equivalent to a full
;;; cold graph rebuild.

(import "types.ss")

(export (struct-out ir-node)
        (struct-out compute-graph)
        (struct-out graph-repair-report)
        make-transformer-decode-graph
        graph-node-count
        graph-generation
        graph-cold-compile!
        graph-incremental-repair!
        benchmark-incremental-vs-cold-repair)

(def (default-regime-env)
  '((batch-size . 1)
    (dtype . 32)
    (kv-tier . 0)
    (deterministic-mode . 0)
    (vocab-size . 4096)
    (device-cap . 1)))

(def (env-ref env dim)
  (let ((p (assq dim env)))
    (if p (cdr p) 0)))

(def (env-update env dim val)
  (let loop ((xs env) (acc '()) (found? #f))
    (cond
      ((null? xs)
       (reverse (if found? acc (cons (cons dim val) acc))))
      ((eq? (caar xs) dim)
       (loop (cdr xs) (cons (cons dim val) acc) #t))
      (else
       (loop (cdr xs) (cons (car xs) acc) found?)))))

;;; Compile a single IR node into its deterministic plan signature given current env.
;;; Plan depends solely on the node's dialect + its declared sensitive-dims!
(def (compile-ir-node node env)
  (let* ((dialect (ir-node-dialect node))
         (dims (ir-node-sensitive-dims node))
         (bindings (map (lambda (d) (cons d (env-ref env d))) dims)))
    (list 'compiled-plan dialect (ir-node-op-name node) bindings)))

;;; Construct an N-layer Transformer Decode Compute Graph IR (7*N + 4 typed nodes).
(def (make-transformer-decode-graph (n-layers 8))
  (let ((nodes '())
        (next-id 1))
    (def (add-node! dialect op-name inputs outputs sensitive-dims)
      (let ((id next-id))
        (set! next-id (+ next-id 1))
        (set! nodes
              (cons (make-ir-node id dialect op-name inputs outputs sensitive-dims #f 0)
                    nodes))
        id))
    (let ((emb (add-node! 'kont.ir.embed 'tok-embed '(token-ids) '(x0)
                          '(dtype vocab-size))))
      (let loop ((l 0) (prev emb))
        (if (< l n-layers)
          (let* ((n1 (add-node! 'kont.ir.norm 'rms-att (list prev) (list 'xb1)
                                '(dtype deterministic-mode)))
                 (qkv (add-node! 'kont.ir.linear 'qkv-proj (list n1) '(q k v)
                                 '(batch-size dtype deterministic-mode device-cap)))
                 (rp (add-node! 'kont.ir.rope 'apply-rope (list qkv) '(q-rot k-rot)
                                '(dtype)))
                 (att (add-node! 'kont.ir.attention 'cow-tree-gqa (list rp) '(att-out)
                                 '(batch-size kv-tier dtype deterministic-mode device-cap)))
                 (wo (add-node! 'kont.ir.linear 'out-proj (list att) '(x-mid)
                                '(batch-size dtype deterministic-mode device-cap)))
                 (n2 (add-node! 'kont.ir.norm 'rms-ffn (list wo) '(xb2)
                                '(dtype deterministic-mode)))
                 (ffn (add-node! 'kont.ir.ffn 'swiglu-ffn (list n2) '(x-next)
                                 '(batch-size dtype deterministic-mode device-cap))))
            (loop (+ l 1) ffn))
          (let* ((nf (add-node! 'kont.ir.norm 'rms-final (list prev) '(x-final)
                                '(dtype deterministic-mode)))
                 (lm (add-node! 'kont.ir.linear 'lm-head (list nf) '(logits)
                                '(batch-size dtype deterministic-mode device-cap vocab-size)))
                 (_m (add-node! 'kont.ir.mask 'vocab-bitset-mask (list lm) '(next-token)
                                '(vocab-size))))
            (let ((g (make-compute-graph (reverse nodes) (default-regime-env) 0 0)))
              (graph-cold-compile! g)
              g)))))))

(def (graph-node-count g)
  (length (compute-graph-nodes g)))

(def (graph-generation g)
  (compute-graph-generation g))

;;; Cold full-graph compilation: compiles every node unconditionally.
(def (graph-cold-compile! g)
  (let ((env (compute-graph-env g))
        (count 0))
    (for-each
      (lambda (node)
        (ir-node-compiled-plan-set! node (compile-ir-node node env))
        (ir-node-version-set! node (+ (ir-node-version node) 1))
        (set! count (+ count 1)))
      (compute-graph-nodes g))
    (compute-graph-generation-set! g (+ (compute-graph-generation g) 1))
    (compute-graph-rebuild-count-set! g (+ (compute-graph-rebuild-count g) count))
    count))

;;; Dependency-tracked local incremental repair:
;;; Updates `dim` to `new-val`, recompiles ONLY nodes sensitive to `dim`,
;;; preserves all unaffected nodes' compiled plans untouched, and certifies
;;; 100% plan equivalence against a fresh cold compilation.
(def (graph-incremental-repair! g dim new-val)
  (let* ((new-env (env-update (compute-graph-env g) dim new-val))
         (nodes (compute-graph-nodes g))
         (total (length nodes))
         (dirty 0)
         (preserved 0))
    (compute-graph-env-set! g new-env)
    (for-each
      (lambda (node)
        (if (memq dim (ir-node-sensitive-dims node))
          (begin
            (ir-node-compiled-plan-set! node (compile-ir-node node new-env))
            (ir-node-version-set! node (+ (ir-node-version node) 1))
            (set! dirty (+ dirty 1)))
          (set! preserved (+ preserved 1))))
      nodes)
    (compute-graph-generation-set! g (+ (compute-graph-generation g) 1))
    (compute-graph-rebuild-count-set! g (+ (compute-graph-rebuild-count g) dirty))
    ;; Certify exact equivalence against a cold compilation of every node under new-env
    (let ((equiv?
           (let check ((xs nodes))
             (cond
               ((null? xs) #t)
               ((equal? (ir-node-compiled-plan (car xs))
                        (compile-ir-node (car xs) new-env))
                (check (cdr xs)))
               (else #f))))
          (reused-pct (if (> total 0)
                        (quotient (* preserved 100) total)
                        0)))
      (make-graph-repair-report total dirty preserved reused-pct equiv?))))

;;; Benchmark local incremental repair on a 32-layer (228-node) Transformer graph
;;; when KV cache tier transitions (HBM -> DRAM), affecting ONLY Attention nodes
;;; while preserving 85%+ of the compiled graph untouched.
(def (benchmark-incremental-vs-cold-repair (n-layers 32))
  (let ((g (make-transformer-decode-graph n-layers)))
    (graph-incremental-repair! g 'kv-tier 1)))
