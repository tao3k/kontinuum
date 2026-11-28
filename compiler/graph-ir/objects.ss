;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Semantic Compute Graph IR with Dependency-Tracked Local Incremental Repair
;;; (Gerbil v0.19 typed final structs & checked contracts, ADR-0005).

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
  => :list
  '((batch-size . 1)
    (dtype . 32)
    (kv-tier . 0)
    (deterministic-mode . 0)
    (vocab-size . 4096)
    (device-cap . 1)))

(def (env-ref (env : :list) (dim : :symbol))
  => :integer
  (let ((p (assq dim env)))
    (if p (:- (cdr p) :integer) 0)))

(def (env-update (env : :list) (dim : :symbol) (val : :integer))
  => :list
  (let loop ((xs env :- :list) (acc '() :- :list) (found? #f :- :boolean))
    => :list
    (cond
      ((null? xs)
       (:- (reverse (if found? acc (cons (cons dim val) acc))) :list))
      ((eq? (caar xs) dim)
       (loop (cdr xs) (cons (cons dim val) acc) #t))
      (else
       (loop (cdr xs) (cons (car xs) acc) found?)))))

;;; Compile a single IR node into its deterministic plan signature given current env.
(def (compile-ir-node (node : ir-node) (env : :list))
  => :list
  (using (n node :- ir-node)
    (let ((bindings (map (lambda ((d :- :symbol)) (cons d (env-ref env d))) n.sensitive-dims)))
      (list 'compiled-plan n.dialect n.op-name bindings))))

;;; Construct an N-layer Transformer Decode Compute Graph IR (7*N + 4 typed nodes).
(def (make-transformer-decode-graph (n-layers : :fixnum := 8))
  => compute-graph
  (let ((nodes '())
        (next-id 1))
    (def (add-node! (dialect : :symbol)
                    (op-name : :symbol)
                    (inputs : :list)
                    (outputs : :list)
                    (sensitive-dims :~ (list-of? symbol?) :- :list))
      => :fixnum
      (let ((id next-id))
        (set! next-id (fx+ next-id 1))
        (set! nodes
              (cons (make-ir-node id dialect op-name inputs outputs sensitive-dims #f 0)
                    nodes))
        id))
    (let ((emb (add-node! 'kont.ir.embed 'tok-embed '(token-ids) '(x0)
                          '(dtype vocab-size))))
      (let loop ((l 0 :- :fixnum) (prev emb :- :fixnum))
        => compute-graph
        (if (fx< l n-layers)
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
            (loop (fx+ l 1) ffn))
          (let* ((nf (add-node! 'kont.ir.norm 'rms-final (list prev) '(x-final)
                                '(dtype deterministic-mode)))
                 (lm (add-node! 'kont.ir.linear 'lm-head (list nf) '(logits)
                                '(batch-size dtype deterministic-mode device-cap vocab-size)))
                 (_m (add-node! 'kont.ir.mask 'vocab-bitset-mask (list lm) '(next-token)
                                '(vocab-size))))
            (let ((g (make-compute-graph (reverse nodes) (default-regime-env) 0 0)))
              (graph-cold-compile! g)
              g)))))))

(def (graph-node-count (g : compute-graph))
  => :fixnum
  (using (cg g :- compute-graph)
    (:- (length cg.nodes) :fixnum)))

(def (graph-generation (g : compute-graph))
  => :fixnum
  (using (cg g :- compute-graph)
    cg.generation))

;;; Cold full-graph compilation: compiles every node unconditionally.
(def (graph-cold-compile! (g : compute-graph))
  => :fixnum
  (using (cg g :- compute-graph)
    (let ((env cg.env)
          (count 0))
      (for-each
        (lambda ((node :- ir-node))
          (set! node.compiled-plan (compile-ir-node node env))
          (set! node.version (fx+ node.version 1))
          (set! count (fx+ count 1)))
        cg.nodes)
      (set! cg.generation (fx+ cg.generation 1))
      (set! cg.rebuild-count (fx+ cg.rebuild-count count))
      count)))

;;; Dependency-tracked local incremental repair.
(def (graph-incremental-repair! (g : compute-graph) (dim : :symbol) (new-val : :integer))
  => graph-repair-report
  (using (cg g :- compute-graph)
    (let* ((new-env (env-update cg.env dim new-val))
           (nodes cg.nodes)
           (total (length nodes))
           (dirty 0)
           (preserved 0))
      (set! cg.env new-env)
      (for-each
        (lambda ((node :- ir-node))
          (if (memq dim node.sensitive-dims)
            (begin
              (set! node.compiled-plan (compile-ir-node node new-env))
              (set! node.version (fx+ node.version 1))
              (set! dirty (fx+ dirty 1)))
            (set! preserved (fx+ preserved 1))))
        nodes)
      (set! cg.generation (fx+ cg.generation 1))
      (set! cg.rebuild-count (fx+ cg.rebuild-count dirty))
      (let ((equiv?
             (let check ((xs nodes :- :list))
               => :boolean
               (cond
                 ((null? xs) #t)
                 ((using (n (car xs) :- ir-node)
                    (equal? n.compiled-plan (compile-ir-node n new-env)))
                  (check (cdr xs)))
                 (else #f))))
            (reused-pct (if (fx> total 0)
                          (fxquotient (fx* preserved 100) total)
                          0)))
        (make-graph-repair-report total dirty preserved reused-pct equiv?)))))

;;; Benchmark local incremental repair on a 32-layer (228-node) Transformer graph.
(def (benchmark-incremental-vs-cold-repair (n-layers : :fixnum := 32))
  => graph-repair-report
  (let ((g (make-transformer-decode-graph n-layers)))
    (graph-incremental-repair! g 'kv-tier 1)))
