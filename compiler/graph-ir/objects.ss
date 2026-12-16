;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later

;;; Semantic Compute Graph IR with Dependency-Tracked Local Incremental Repair,
;;; Declarative Frontier Fusion Lowering, and Layer-4 Offline MLIR/C-ABI
;;; Admission Gate (ADR-0005, ADR-0035, ADR-0036).

(import "types.ss"
        "dag-lowerer.ss")

(export (struct-out ir-node)
        (struct-out compute-graph)
        (struct-out graph-repair-report)
        (struct-out frontier-fusion-report)
        (struct-out external-compiler-artifact)
        (struct-out external-admission-result)
        (struct-out dag-node)
        (struct-out lowered-dag)
        compile-scheme-dag
        repair-scheme-dag
        validate-lowered-dag
        lowered-dag-equivalent?
        lowered-dag->alist
        scheme-dag-digest-fnv64
        make-transformer-decode-graph
        make-frontier-unfused-graph
        graph-node-count
        graph-generation
        graph-cold-compile!
        graph-incremental-repair!
        graph-fuse-frontier-ops
        admit-external-compiler-artifact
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

(def (backend->device-code (backend : :symbol))
  => :fixnum
  (case backend
    ((cpu-c11 apple-amx) 1)
    ((apple-metal) 2)
    ((cuda-sm90) 3)
    (else 0)))

;;; Compile a single IR node into its deterministic plan signature given current env.
(def (compile-ir-node (node : ir-node) (env : :list))
  => :list
  (using (n node :- ir-node)
    (let ((bindings (map (lambda ((d :- :symbol)) (cons d (env-ref env d))) n.sensitive-dims)))
      (list 'compiled-plan n.dialect n.op-name bindings))))

;;; Construct an N-layer Transformer Decode Compute Graph IR (7*N + 4 typed nodes).
(def (make-transformer-decode-graph (n-layers : :fixnum := 8))
  => compute-graph
  (unless (fx>= n-layers 0)
    (error "make-transformer-decode-graph: n-layers must be non-negative" n-layers))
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

;;; Construct an unfused frontier compute graph (GQA+Dense, MLA+MoE, or Hybrid-SSM+MoE)
;;; exposing multi-projection fan-outs and separate Gate/Up/SwiGLU nodes for declarative fusion.
(def (make-frontier-unfused-graph (arch-kind : :symbol := 'gqa-dense)
                                  (n-layers : :fixnum := 4))
  => compute-graph
  (unless (memq arch-kind '(gqa-dense mla-moe hybrid-ssm-moe looped-qwen35-ptq1))
    (error "make-frontier-unfused-graph: unknown arch-kind" arch-kind))
  (unless (fx>= n-layers 0)
    (error "make-frontier-unfused-graph: n-layers must be non-negative" n-layers))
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
    (let ((emb (add-node! 'kont.ir.embed 'tok-embed '(token-ids) '(x0) '(dtype vocab-size))))
      (let loop ((l 0 :- :fixnum) (prev emb :- :fixnum))
        => compute-graph
        (if (fx< l n-layers)
          (let* ((n1 (add-node! 'kont.ir.norm 'rms-att (list prev) '(xb1)
                                '(dtype deterministic-mode)))
                 (attn-out
                  (case arch-kind
                    ((mla-moe)
                     (let* ((pq   (add-node! 'kont.ir.linear 'mla-q-proj   (list n1) '(mla-q)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (pdkv (add-node! 'kont.ir.linear 'mla-dkv-proj (list n1) '(mla-dkv)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (pkr  (add-node! 'kont.ir.linear 'mla-kr-proj  (list n1) '(mla-kr)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (att  (add-node! 'kont.ir.attention 'flash-mla-dsa (list pq pdkv pkr) '(att-out)
                                             '(batch-size kv-tier dtype deterministic-mode device-cap))))
                       att))
                    ((hybrid-ssm-moe looped-qwen35-ptq1)
                     (let* ((pqkv (add-node! 'kont.ir.linear 'ssm-qkv-proj (list n1) '(ssm-qkv)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (pz   (add-node! 'kont.ir.linear 'ssm-z-proj   (list n1) '(ssm-z)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (pa   (add-node! 'kont.ir.linear 'ssm-a-proj   (list n1) '(ssm-a)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (pb   (add-node! 'kont.ir.linear 'ssm-b-proj   (list n1) '(ssm-b)
                                             '(batch-size dtype deterministic-mode device-cap)))
                            (ssm  (add-node! 'kont.ir.ssm 'gated-deltanet (list pqkv pz pa pb) '(ssm-out)
                                             '(batch-size kv-tier dtype deterministic-mode device-cap))))
                       ssm))
                    (else
                     (let* ((pq  (add-node! 'kont.ir.linear 'q-proj (list n1) '(q)
                                            '(batch-size dtype deterministic-mode device-cap)))
                            (pk  (add-node! 'kont.ir.linear 'k-proj (list n1) '(k)
                                            '(batch-size dtype deterministic-mode device-cap)))
                            (pv  (add-node! 'kont.ir.linear 'v-proj (list n1) '(v)
                                            '(batch-size dtype deterministic-mode device-cap)))
                            (att (add-node! 'kont.ir.attention 'flash-gqa (list pq pk pv) '(att-out)
                                            '(batch-size kv-tier dtype deterministic-mode device-cap))))
                       att))))
                 (wo (add-node! 'kont.ir.linear 'out-proj (list attn-out) '(x-mid)
                                '(batch-size dtype deterministic-mode device-cap)))
                 (n2 (add-node! 'kont.ir.norm 'rms-ffn (list wo) '(xb2)
                                '(dtype deterministic-mode)))
                 (ffn-out
                  (if (or (eq? arch-kind 'gqa-dense)
                          (eq? arch-kind 'looped-qwen35-ptq1))
                    (let* ((pg   (add-node! 'kont.ir.linear 'gate-proj (list n2) '(hb-gate)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (pu   (add-node! 'kont.ir.linear 'up-proj   (list n2) '(hb-up)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (sw   (add-node! 'kont.ir.ffn    'swiglu-act (list pg pu) '(hb)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (pd   (add-node! 'kont.ir.linear 'down-proj (list sw) '(x-next)
                                            '(batch-size dtype deterministic-mode device-cap))))
                      pd)
                    (let* ((rt   (add-node! 'kont.ir.moe    'moe-router (list n2) '(topk)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (mg   (add-node! 'kont.ir.moe    'moe-gate-proj (list n2 rt) '(moe-g)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (mu   (add-node! 'kont.ir.moe    'moe-up-proj   (list n2 rt) '(moe-u)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (msw  (add-node! 'kont.ir.moe    'moe-swiglu-act (list mg mu) '(moe-hb)
                                            '(batch-size dtype deterministic-mode device-cap)))
                           (md   (add-node! 'kont.ir.moe    'moe-down-reduce (list msw) '(x-next)
                                            '(batch-size dtype deterministic-mode device-cap))))
                      md))))
            (loop (fx+ l 1) ffn-out))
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

(def (list-dedup-symbols (xs : :list))
  => :list
  (let loop ((rest xs :- :list) (acc '() :- :list))
    => :list
    (cond
      ((null? rest) (reverse acc))
      ((memq (car rest) acc) (loop (cdr rest) acc))
      (else (loop (cdr rest) (cons (car rest) acc))))))

(def (remap-inputs (inputs : :list) (id-map : :list))
  => :list
  (map (lambda (inp)
         (let ((p (assoc inp id-map)))
           (if p (cdr p) inp)))
       inputs))

;;; Declarative Scheme Graph-IR Frontier Fusion Pass (ADR-0035 / ADR-0036):
;;; Lowers unfused multi-projection fan-outs, Gate+Up+SwiGLU, and MoE Gate+Up+SwiGLU
;;; into backend-specific zero-spill fused IR nodes while preserving Audit0ULP custody
;;; and incremental repair equivalence — with zero LLVM/MLIR C++ monolith.
(def (graph-fuse-frontier-ops (g : compute-graph)
                              (backend : :symbol := 'apple-metal)
                              (batch-size : :fixnum := 8)
                              (audit-0ulp? : :boolean := #t))
  => frontier-fusion-report
  (unless (fx> (backend->device-code backend) 0)
    (error "graph-fuse-frontier-ops: unsupported backend" backend))
  (unless (fx> batch-size 0)
    (error "graph-fuse-frontier-ops: batch-size must be positive" batch-size))
  (using (cg g :- compute-graph)
    (let* ((orig-nodes cg.nodes)
           (orig-count (:- (length orig-nodes) :fixnum))
           (multi-proj-allowed?
            (or (eq? backend 'cuda-sm90)
                (and (eq? backend 'apple-metal) (fx<= batch-size 48))))
           (dense-swiglu-allowed?
            (or (eq? backend 'cuda-sm90)
                (and (eq? backend 'apple-metal) (fx<= batch-size 16))))
           (moe-swiglu-allowed?
            (or (eq? backend 'cuda-sm90)
                (eq? backend 'apple-metal)))
           (id-map '())
           (mp-count 0)
           (sw-count 0)
           (moe-count 0)
           (out-nodes '())
           (fused-env
            (env-update
              (env-update
                (env-update cg.env 'batch-size batch-size)
                'deterministic-mode (if audit-0ulp? 1 0))
              'device-cap (backend->device-code backend))))
      (def (mk-fused-node (leader : ir-node) (op-sym : :symbol)
                          (inputs : :list) (outputs : :list) (sdims : :list))
        => ir-node
        (using (ln leader :- ir-node)
          (let ((dims (list-dedup-symbols
                        (if audit-0ulp? (cons 'deterministic-mode sdims) sdims))))
            (make-ir-node ln.id 'kont.ir.fused op-sym
                          (remap-inputs inputs id-map) outputs dims #f 0))))
      (let loop ((xs orig-nodes :- :list))
        (cond
          ((null? xs) #!void)
          ;; 4-way Hybrid-SSM Multi-Proj: ssm-qkv + ssm-z + ssm-a + ssm-b -> fused-multi-proj-4
          ((and multi-proj-allowed?
                (pair? (cdr xs)) (pair? (cddr xs)) (pair? (cdddr xs))
                (eq? (ir-node-op-name (car xs)) 'ssm-qkv-proj)
                (eq? (ir-node-op-name (cadr xs)) 'ssm-z-proj)
                (eq? (ir-node-op-name (caddr xs)) 'ssm-a-proj)
                (eq? (ir-node-op-name (cadddr xs)) 'ssm-b-proj))
           (let* ((n0 (car xs)) (n1 (cadr xs)) (n2 (caddr xs)) (n3 (cadddr xs))
                  (fid (ir-node-id n0))
                  (fn (mk-fused-node n0
                        (if (eq? backend 'cuda-sm90)
                          'cuda-multi-proj-9dt-4way
                          'metal-multi-proj-ext-4way)
                        (ir-node-inputs n0)
                        '(ssm-qkv ssm-z ssm-a ssm-b)
                        '(batch-size dtype deterministic-mode device-cap))))
             (set! id-map (cons (cons (ir-node-id n1) fid)
                                (cons (cons (ir-node-id n2) fid)
                                      (cons (cons (ir-node-id n3) fid) id-map))))
             (set! mp-count (fx+ mp-count 1))
             (set! out-nodes (cons fn out-nodes))
             (loop (cddddr xs))))
          ;; 3-way GQA (q+k+v) or MLA (q+dkv+kr) Multi-Proj -> fused-multi-proj-3
          ((and multi-proj-allowed?
                (pair? (cdr xs)) (pair? (cddr xs))
                (or (and (eq? (ir-node-op-name (car xs)) 'q-proj)
                         (eq? (ir-node-op-name (cadr xs)) 'k-proj)
                         (eq? (ir-node-op-name (caddr xs)) 'v-proj))
                    (and (eq? (ir-node-op-name (car xs)) 'mla-q-proj)
                         (eq? (ir-node-op-name (cadr xs)) 'mla-dkv-proj)
                         (eq? (ir-node-op-name (caddr xs)) 'mla-kr-proj))))
           (let* ((n0 (car xs)) (n1 (cadr xs)) (n2 (caddr xs))
                  (fid (ir-node-id n0))
                  (is-mla? (eq? (ir-node-op-name n0) 'mla-q-proj))
                  (fn (mk-fused-node n0
                        (if (eq? backend 'cuda-sm90)
                          'cuda-multi-proj-9dt-3way
                          'metal-multi-proj-ext-3way)
                        (ir-node-inputs n0)
                        (if is-mla? '(mla-q mla-dkv mla-kr) '(q k v))
                        '(batch-size dtype deterministic-mode device-cap))))
             (set! id-map (cons (cons (ir-node-id n1) fid)
                                (cons (cons (ir-node-id n2) fid) id-map)))
             (set! mp-count (fx+ mp-count 1))
             (set! out-nodes (cons fn out-nodes))
             (loop (cdddr xs))))
          ;; Dense Gate + Up + SwiGLU -> fused-gate-up-swiglu (zero-spill gated)
          ((and dense-swiglu-allowed?
                (pair? (cdr xs)) (pair? (cddr xs))
                (eq? (ir-node-op-name (car xs)) 'gate-proj)
                (eq? (ir-node-op-name (cadr xs)) 'up-proj)
                (eq? (ir-node-op-name (caddr xs)) 'swiglu-act))
           (let* ((n0 (car xs)) (n1 (cadr xs)) (n2 (caddr xs))
                  (fid (ir-node-id n0))
                  (fn (mk-fused-node n0
                        (if (eq? backend 'cuda-sm90)
                          'cuda-fused-gate-up-swiglu-9dt
                          (if (fx<= batch-size 8)
                            'metal-fused-gate-up-swiglu-8x32-bk64
                            'metal-fused-gate-up-swiglu-16x64))
                        (ir-node-inputs n0)
                        '(hb)
                        '(batch-size dtype deterministic-mode device-cap))))
             (set! id-map (cons (cons (ir-node-id n1) fid)
                                (cons (cons (ir-node-id n2) fid) id-map)))
             (set! sw-count (fx+ sw-count 1))
             (set! out-nodes (cons fn out-nodes))
             (loop (cdddr xs))))
          ;; Routed MoE Gate + Up + SwiGLU -> moe-fused-gate-up-swiglu
          ((and moe-swiglu-allowed?
                (pair? (cdr xs)) (pair? (cddr xs))
                (eq? (ir-node-op-name (car xs)) 'moe-gate-proj)
                (eq? (ir-node-op-name (cadr xs)) 'moe-up-proj)
                (eq? (ir-node-op-name (caddr xs)) 'moe-swiglu-act))
           (let* ((n0 (car xs)) (n1 (cadr xs)) (n2 (caddr xs))
                  (fid (ir-node-id n0))
                  (fn (mk-fused-node n0
                        (if (eq? backend 'cuda-sm90)
                          'cuda-moe-grouped-fused-swiglu-9dt
                          'metal-moe-parallel-load-1sg-8x8-swiglu)
                        (ir-node-inputs n0)
                        '(moe-hb)
                        '(batch-size dtype deterministic-mode device-cap))))
             (set! id-map (cons (cons (ir-node-id n1) fid)
                                (cons (cons (ir-node-id n2) fid) id-map)))
             (set! moe-count (fx+ moe-count 1))
             (set! out-nodes (cons fn out-nodes))
             (loop (cdddr xs))))
          (else
           (using (n (car xs) :- ir-node)
             (let ((cloned (make-ir-node n.id n.dialect n.op-name
                                         (remap-inputs n.inputs id-map)
                                         n.outputs n.sensitive-dims #f 0)))
               (set! out-nodes (cons cloned out-nodes))))
           (loop (cdr xs)))))
      (let* ((fused-list (reverse out-nodes))
             (fused-g (make-compute-graph fused-list fused-env 0 0))
             (fused-count (:- (length fused-list) :fixnum)))
        (graph-cold-compile! fused-g)
        (let ((custody-ok?
               (let chk ((ns fused-list :- :list))
                 => :boolean
                 (cond
                   ((null? ns) #t)
                   ((using (n (car ns) :- ir-node)
                      (or (not (eq? n.dialect 'kont.ir.fused))
                          (and (not (not (memq 'deterministic-mode n.sensitive-dims)))
                               (not (not n.compiled-plan)))))
                    (chk (cdr ns)))
                   (else #f)))))
          (make-frontier-fusion-report
            fused-g backend batch-size orig-count fused-count
            (fx- orig-count fused-count) mp-count sw-count moe-count
            (if audit-0ulp? custody-ok? #t)))))))

;;; Layer-4 External Compiler / Offline MLIR C-ABI Admission Gate (ADR-0036):
;;; Offline MLIR / SonicBoom / CuTe-DSL artifacts enter ONLY via pure C ABI
;;; (`kont_linear_ops_t`) and are fail-closed rejected if they violate backend match,
;;; Audit0ULP determinism, 0-ULP receipt proof, continuation linearity, or COW ownership.
(def (admit-external-compiler-artifact (art : external-compiler-artifact)
                                       (target-backend : :symbol)
                                       (audit-0ulp? : :boolean))
  => external-admission-result
  (using (a art :- external-compiler-artifact)
    (cond
      ((fx= (string-length (symbol->string a.artifact-id)) 0)
       (make-external-admission-result a.artifact-id #f 'empty-artifact-id))
      ((fx= (backend->device-code target-backend) 0)
       (make-external-admission-result a.artifact-id #f 'unsupported-backend))
      ((not (eq? a.target-backend target-backend))
       (make-external-admission-result a.artifact-id #f 'backend-mismatch))
      (a.crosses-continuation-boundary?
       (make-external-admission-result a.artifact-id #f 'continuation-boundary-violation))
      (a.touches-cow-refcount?
       (make-external-admission-result a.artifact-id #f 'cow-refcount-violation))
      ((and audit-0ulp? a.fast-math-enabled?)
       (make-external-admission-result a.artifact-id #f 'fast-math-prohibited))
      ((and audit-0ulp? (not a.has-0ulp-receipt?))
       (make-external-admission-result a.artifact-id #f 'missing-0ulp-receipt))
      (else
       (make-external-admission-result a.artifact-id #t 'admitted-c-abi-layer4)))))

;;; Benchmark local incremental repair on a 32-layer (228-node) Transformer graph.
(def (benchmark-incremental-vs-cold-repair (n-layers : :fixnum := 32))
  => graph-repair-report
  (let ((g (make-transformer-decode-graph n-layers)))
    (graph-incremental-repair! g 'kv-tier 1)))
