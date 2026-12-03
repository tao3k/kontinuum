;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Compiled Gerbil Scheme Compute DAG Builder, Fuser & Lowerer
;;; (`compiler/graph-ir/dag-lowerer.ss`):
;;;   Constructs and fuses typed model execution DAGs (`gqa-dense`, `gqa-moe`,
;;;   `mla-moe`, `hybrid-ssm-moe`) in compiled Gerbil Scheme and lowers them into
;;;   the 64-byte cacheline-aligned C11 `kont_dag_desc_t` descriptor installed
;;;   onto the active engine graph via direct Gambit `c-lambda`.
;;;
;;;   Strictly zero `:clan/poo/*` imports so this module compiles both under
;;;   Yuanxu typed-module mounts and directly into AOT True-SMP `kontinuum-serve`.

(export (struct-out dag-node)
        (struct-out lowered-dag)
        +dag-cpu-gqa-parallel+
        +dag-cpu-mla-parallel+
        +dag-cpu-ssm-parallel+
        +dag-metal-mla-amx+
        +dag-metal-moe-fused-gu+
        +dag-metal-moe-4sg+
        +dag-metal-moe-fused-rms+
        +dag-metal-hybrid-lineage+
        +dag-cuda-graph-capture+
        +dag-cuda-cross-layer-rms+
        +dag-require-0ulp+
        +dag-metal-fast-b1-decode+
        +dag-metal-fused-qkv+
        +dag-cuda-splitk-gqa+
        +dag-cuda-ptq1-alg-collapse+
        +dag-metal-ptq1-q2t+
        +dag-metal-gdn-state-f16+
        +dag-metal-ptq1-amx-prefill+
        +dag-cuda-selective-logits+
        +dag-cuda-looped-depth+
        +dag-cuda-ptq1-q2t+
        +dag-cuda-gdn-state-f16+
        +dag-metal-mmap-weights+
        +dag-metal-gdn-state-q8+
        +dag-cuda-lineage-gqa+
        +dag-cuda-splitk-mla+
        +dag-cuda-gdn-state-q8+
        +dag-cuda-lineage-mla+
        +dag-fast-only-flags-mask+
        +dag-scheme-owned+
        +dag-known-flags-mask+
        +dag-default-flags+
        +dag-max-cpu-min-ops+
        +dag-max-metal-swiglu-batch+
        +dag-max-metal-multi-batch+
        +dag-max-cuda-graph-batch+
        +dag-max-metal-moe-batch+
        +dag-max-metal-moe-dim+
        +dag-default-cpu-min-ops+
        +dag-default-moe-4sg-min-b+
        +dag-default-moe-4sg-min-dim+
        +dag-default-moe-rms-min-b+
        +dag-default-swiglu-max-b+
        +dag-default-multi-proj-max-b+
        +dag-default-cuda-graph-max-b+
        normalize-dag-backend
        dag-regime->code
        scheme-dag-digest-fnv64
        build-arch-compute-dag
        fuse-compute-dag
        validate-lowered-dag
        compile-scheme-dag
        repair-scheme-dag
        lowered-dag-equivalent?
        lowered-dag->alist)

;;; Bit-exact flag constants matching `csrc/include/kont_dag_desc.h`.
(def +dag-cpu-gqa-parallel+     1)          ;; (1 << 0)
(def +dag-cpu-mla-parallel+     2)          ;; (1 << 1)
(def +dag-cpu-ssm-parallel+     4)          ;; (1 << 2)
(def +dag-metal-mla-amx+        8)          ;; (1 << 3)
(def +dag-metal-moe-fused-gu+   16)         ;; (1 << 4)
(def +dag-metal-moe-4sg+        32)         ;; (1 << 5)
(def +dag-metal-moe-fused-rms+  64)         ;; (1 << 6)
(def +dag-metal-hybrid-lineage+ 128)        ;; (1 << 7)
(def +dag-cuda-graph-capture+   256)        ;; (1 << 8)
(def +dag-cuda-cross-layer-rms+ 512)        ;; (1 << 9)
(def +dag-require-0ulp+            1024)       ;; (1 << 10)
(def +dag-metal-fast-b1-decode+    2048)       ;; (1 << 11) FastCommodity only
(def +dag-metal-fused-qkv+         4096)       ;; (1 << 12)
(def +dag-cuda-splitk-gqa+         8192)       ;; (1 << 13) Split-8 Flash-Decoding GQA
(def +dag-cuda-ptq1-alg-collapse+  16384)      ;; (1 << 14) Algebraic-Collapse PTQ1_0 GEMM/Matvec
(def +dag-metal-ptq1-q2t+          32768)      ;; (1 << 15) Lossless bijective Split-SoA Q2T (0-ULP safe)
(def +dag-metal-gdn-state-f16+     65536)      ;; (1 << 16) FastCommodity only: FP16 GDN state DRAM
(def +dag-metal-ptq1-amx-prefill+  131072)     ;; (1 << 17) FastCommodity only: 16KB Direct-A AMX prefill
(def +dag-cuda-selective-logits+   262144)     ;; (1 << 18) Selective Final-Token LM-Head Gather
(def +dag-cuda-looped-depth+       524288)     ;; (1 << 19) 0-ULP Looped Recurrent Depth & Signed FWHT
(def +dag-cuda-ptq1-q2t+           1048576)    ;; (1 << 20) Lossless bijective CUDA Split-SoA Q2T (0-ULP safe)
(def +dag-cuda-gdn-state-f16+      2097152)    ;; (1 << 21) FastCommodity only: CUDA FP16 GDN state DRAM
(def +dag-metal-mmap-weights+      4194304)    ;; (1 << 22) Zero-copy single-buffer mmap Metal weights (0-ULP safe)
(def +dag-metal-gdn-state-q8+      8388608)    ;; (1 << 23) FastCommodity only: Split-SoA Q8_0 GDN state DRAM
(def +dag-cuda-lineage-gqa+        16777216)   ;; (1 << 24) 0-ULP CUDA Lineage-Batched Shared-Prefix Flash-GQA
(def +dag-cuda-splitk-mla+         33554432)   ;; (1 << 25) 0-ULP CUDA 2-Pass Split-8 Bounded-SMEM Flash-MLA
(def +dag-cuda-gdn-state-q8+       67108864)   ;; (1 << 26) FastCommodity only: CUDA Split-SoA Q8_0 GDN state DRAM
(def +dag-cuda-lineage-mla+        134217728)  ;; (1 << 27) 0-ULP CUDA Lineage-Batched Shared-Prefix Flash-MLA
(def +dag-scheme-owned+            #x80000000) ;; (1 << 31)

(def +dag-fast-only-flags-mask+
  (bitwise-ior +dag-metal-fast-b1-decode+
               +dag-metal-gdn-state-f16+
               +dag-metal-ptq1-amx-prefill+
               +dag-cuda-gdn-state-f16+
               +dag-metal-gdn-state-q8+
               +dag-cuda-gdn-state-q8+))

(def +dag-default-flags+
  (bitwise-ior +dag-cpu-gqa-parallel+
               +dag-cpu-mla-parallel+
               +dag-cpu-ssm-parallel+
               +dag-metal-mla-amx+
               +dag-metal-moe-fused-gu+
               +dag-metal-moe-4sg+
               +dag-metal-moe-fused-rms+
               +dag-metal-hybrid-lineage+
               +dag-cuda-graph-capture+
               +dag-cuda-cross-layer-rms+
               +dag-metal-fused-qkv+
               +dag-cuda-splitk-gqa+
               +dag-cuda-ptq1-alg-collapse+
               +dag-metal-ptq1-q2t+
               +dag-cuda-selective-logits+
               +dag-cuda-looped-depth+
               +dag-cuda-ptq1-q2t+
               +dag-metal-mmap-weights+
               +dag-cuda-lineage-gqa+
               +dag-cuda-splitk-mla+
               +dag-cuda-lineage-mla+))

(def +dag-known-flags-mask+
  (bitwise-ior +dag-default-flags+
               +dag-require-0ulp+
               +dag-fast-only-flags-mask+
               +dag-scheme-owned+))

;;; Hardware ceiling bounds enforced fail-closed by both Scheme and C11 validator.
(def +dag-max-cpu-min-ops+          67108864)
(def +dag-max-metal-swiglu-batch+   64)
(def +dag-max-metal-multi-batch+    64)
(def +dag-max-cuda-graph-batch+     32)
(def +dag-max-metal-moe-batch+      256)
(def +dag-max-metal-moe-dim+        16384)

;;; Silicon-calibrated defaults matching `csrc/include/kont_dag_desc.h`.
(def +dag-default-cpu-min-ops+      786432)
(def +dag-default-moe-4sg-min-b+    16)
(def +dag-default-moe-4sg-min-dim+  512)
(def +dag-default-moe-rms-min-b+    8)
(def +dag-default-swiglu-max-b+     16)
(def +dag-default-multi-proj-max-b+ 48)
(def +dag-default-cuda-graph-max-b+ 32)

(def +fnv64-offset-basis+ 14695981039346656037)
(def +fnv64-prime+        1099511628211)
(def +u64-mask+           #xffffffffffffffff)
(def +u32-mask+           #xffffffff)

;;; Topological node in a model Compute DAG.
(defstruct dag-node
  ((id     : :fixnum)
   (op     : :symbol)
   (deps   : :list)
   (fused? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#dag-node)

;;; Lowered Compute DAG ready for atomic installation onto the C11 engine ABI.
(defstruct lowered-dag
  ((digest                   : :integer)
   (flags                    : :integer)
   (cpu-gqa-min-ops          : :fixnum)
   (cpu-mla-min-ops          : :fixnum)
   (cpu-ssm-min-ops          : :fixnum)
   (metal-moe-4sg-min-batch  : :fixnum)
   (metal-moe-4sg-min-dim    : :fixnum)
   (metal-moe-rms-min-batch  : :fixnum)
   (metal-fused-swiglu-max-b : :fixnum)
   (metal-multi-proj-max-b   : :fixnum)
   (cuda-graph-max-batch     : :fixnum)
   (generation               : :fixnum)
   (backend                  : :symbol)
   (arch-kind                : :symbol)
   (regime                   : :symbol)
   (audit-0ulp?              : :boolean)
   (unfused-nodes            : :fixnum)
   (fused-nodes              : :fixnum)
   (saved-dispatches         : :fixnum)
   (nodes                    : :list))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#lowered-dag)

(def (normalize-dag-backend backend)
  => :symbol
  (let ((s (cond ((symbol? backend) (symbol->string backend))
                 ((string? backend) backend)
                 (else "cpu"))))
    (cond
      ((or (string=? s "metal") (string=? s "apple-metal")) 'apple-metal)
      ((or (string=? s "cuda")  (string=? s "cuda-sm90"))   'cuda-sm90)
      ((or (string=? s "apple-amx") (string=? s "amx"))     'apple-amx)
      (else 'cpu-c11))))

(def (dag-regime->code (regime : :symbol))
  => :fixnum
  (case regime
    ((decode)  0)
    ((prefill) 1)
    (else      2)))

(def (fnv64-mix-u32 (h : :integer) (v : :integer))
  => :integer
  (bitwise-and (* (bitwise-xor h (bitwise-and v +u32-mask+)) +fnv64-prime+)
               +u64-mask+))

;;; Exact 64-bit FNV-64 canonical digest matching `kont_dag_desc_digest_fnv64`
;;; in `csrc/core/dag_desc.c` bit-for-bit across all 10 uint32 DAG fields.
(def (scheme-dag-digest-fnv64 (flags : :integer)
                              (cpu-gqa-min-ops : :integer)
                              (cpu-mla-min-ops : :integer)
                              (cpu-ssm-min-ops : :integer)
                              (metal-moe-4sg-min-batch : :integer)
                              (metal-moe-4sg-min-dim : :integer)
                              (metal-moe-rms-min-batch : :integer)
                              (metal-fused-swiglu-max-b : :integer)
                              (metal-multi-proj-max-b : :integer)
                              (cuda-graph-max-batch : :integer))
  => :integer
  (let* ((h0 +fnv64-offset-basis+)
         (h1 (fnv64-mix-u32 h0 flags))
         (h2 (fnv64-mix-u32 h1 cpu-gqa-min-ops))
         (h3 (fnv64-mix-u32 h2 cpu-mla-min-ops))
         (h4 (fnv64-mix-u32 h3 cpu-ssm-min-ops))
         (h5 (fnv64-mix-u32 h4 (bitwise-and metal-moe-4sg-min-batch #xffff)))
         (h6 (fnv64-mix-u32 h5 (bitwise-and metal-moe-4sg-min-dim #xffff)))
         (h7 (fnv64-mix-u32 h6 (bitwise-and metal-moe-rms-min-batch #xffff)))
         (h8 (fnv64-mix-u32 h7 (bitwise-and metal-fused-swiglu-max-b #xffff)))
         (h9 (fnv64-mix-u32 h8 (bitwise-and metal-multi-proj-max-b #xffff)))
         (h10 (fnv64-mix-u32 h9 (bitwise-and cuda-graph-max-batch #xffff))))
    (if (= h10 0) 1 h10)))

(def (flag-clear (flags : :integer) (bit : :integer))
  => :integer
  (bitwise-and flags (bitwise-not bit)))

(def (flag-set (flags : :integer) (bit : :integer))
  => :integer
  (bitwise-ior flags bit))

(def (flag-on? (flags : :integer) (bit : :integer))
  => :boolean
  (not (= (bitwise-and flags bit) 0)))

(def (env-str-eq? (name : :string) (val : :string))
  => :boolean
  (let ((v (getenv name #f)))
    (and (string? v) (string=? v val))))

(def (alist-opt-int (alist : :list) (key : :symbol) (default : :fixnum))
  => :fixnum
  (let ((p (assq key alist)))
    (if (and p (fixnum? (cdr p)))
      (:- (cdr p) :fixnum)
      default)))

(def (alist-opt-bool (alist : :list) (key : :symbol) (default : :boolean))
  => :boolean
  (let ((p (assq key alist)))
    (if (and p (boolean? (cdr p)))
      (:- (cdr p) :boolean)
      default)))

(def (clamp-fixnum (v : :fixnum) (lo : :fixnum) (hi : :fixnum))
  => :fixnum
  (cond ((fx< v lo) lo)
        ((fx> v hi) hi)
        (else v)))

;;; Build a topological Compute DAG of typed `dag-node`s for one model architecture.
(def (build-arch-compute-dag (arch-kind : :symbol := 'gqa-dense)
                             (n-layers : :fixnum := 4))
  => :list
  (let ((nodes '())
        (next-id 1)
        (layers (if (fx> n-layers 0) n-layers 1)))
    (def (emit! (op : :symbol) (deps : :list))
      => :fixnum
      (let ((id next-id))
        (set! next-id (fx+ next-id 1))
        (set! nodes (cons (make-dag-node id op deps #f) nodes))
        id))
    (let ((emb (emit! 'tok-embed '())))
      (let loop ((l 0 :- :fixnum) (prev emb :- :fixnum))
        => :list
        (if (fx< l layers)
          (let* ((n1 (emit! 'rms-att (list prev)))
                 (att-out
                  (case arch-kind
                    ((mla-moe)
                     (let* ((pq   (emit! 'mla-q-proj   (list n1)))
                            (pdkv (emit! 'mla-dkv-proj (list n1)))
                            (pkr  (emit! 'mla-kr-proj  (list n1)))
                            (wuk  (emit! 'mla-wuk-proj (list pq)))
                            (att  (emit! 'mla-attn     (list wuk pdkv pkr)))
                            (wuv  (emit! 'mla-wuv-proj (list att))))
                       wuv))
                    ((hybrid-ssm-moe looped-qwen35-ptq1)
                     (let* ((pqkv (emit! 'ssm-qkv-proj (list n1)))
                            (pz   (emit! 'ssm-z-proj   (list n1)))
                            (pa   (emit! 'ssm-a-proj   (list n1)))
                            (pb   (emit! 'ssm-b-proj   (list n1))))
                       (emit! 'gated-deltanet (list pqkv pz pa pb))))
                    (else
                     (let* ((pq (emit! 'q-proj (list n1)))
                            (pk (emit! 'k-proj (list n1)))
                            (pv (emit! 'v-proj (list n1))))
                       (emit! 'gqa-attn (list pq pk pv))))))
                 (wo (emit! 'o-proj (list att-out)))
                 (n2 (emit! 'residual-rms-ffn (list prev wo)))
                 (ffn-out
                  (if (or (eq? arch-kind 'gqa-dense)
                          (eq? arch-kind 'looped-qwen35-ptq1))
                    (let* ((pg (emit! 'gate-proj  (list n2)))
                           (pu (emit! 'up-proj    (list n2)))
                           (sw (emit! 'swiglu-act (list pg pu)))
                           (pd (emit! 'down-proj  (list sw))))
                      (emit! 'residual-add (list n2 pd)))
                    (let* ((rt (emit! 'moe-router      (list n2)))
                           (mg (emit! 'moe-gate-proj   (list n2 rt)))
                           (mu (emit! 'moe-up-proj     (list n2 rt)))
                           (sw (emit! 'moe-swiglu-act  (list mg mu)))
                           (md (emit! 'moe-down-proj   (list sw))))
                      (emit! 'moe-reduce (list n2 md))))))
            (loop (fx+ l 1) ffn-out))
          (let* ((nf (emit! 'rms-final (list prev)))
                 (lm (emit! 'lm-head   (list nf))))
            (emit! 'vocab-mask (list lm))
            (reverse nodes)))))))

;;; Declarative Scheme DAG Fusion Pass:
;;; Rewrites unfused multi-proj fan-outs, Gate+Up+SwiGLU, MoE Gate+Up+SwiGLU,
;;; and cross-layer MoE Reduce+RMSNorm into fused DAG nodes according to `backend`
;;; and `flags`. Returns the fused `dag-node` list in topological order.
(def (fuse-compute-dag (nodes : :list) (backend : :symbol) (flags : :integer))
  => :list
  (let* ((gpu? (or (eq? backend 'apple-metal) (eq? backend 'cuda-sm90)))
         (fuse-moe-gu? (and gpu? (flag-on? flags +dag-metal-moe-fused-gu+)))
         (fuse-cross-rms?
          (or (and (eq? backend 'apple-metal) (flag-on? flags +dag-metal-moe-fused-rms+))
              (and (eq? backend 'cuda-sm90)   (flag-on? flags +dag-cuda-cross-layer-rms+))))
         (out '()))
    (let loop ((xs nodes :- :list))
      (cond
        ((null? xs) (reverse out))
        ;; 4-way Hybrid-SSM Multi-Proj fusion
        ((and gpu?
              (pair? (cdr xs)) (pair? (cddr xs)) (pair? (cdddr xs))
              (eq? (dag-node-op (car xs)) 'ssm-qkv-proj)
              (eq? (dag-node-op (cadr xs)) 'ssm-z-proj)
              (eq? (dag-node-op (caddr xs)) 'ssm-a-proj)
              (eq? (dag-node-op (cadddr xs)) 'ssm-b-proj))
         (let ((n0 (car xs)))
           (set! out (cons (make-dag-node (dag-node-id n0) 'fused-multi-proj-4 (dag-node-deps n0) #t) out))
           (loop (cddddr xs))))
        ;; 3-way GQA (q+k+v) or MLA (q+dkv+kr) Multi-Proj fusion
        ((and gpu?
              (pair? (cdr xs)) (pair? (cddr xs))
              (or (and (eq? (dag-node-op (car xs)) 'q-proj)
                       (eq? (dag-node-op (cadr xs)) 'k-proj)
                       (eq? (dag-node-op (caddr xs)) 'v-proj))
                  (and (eq? (dag-node-op (car xs)) 'mla-q-proj)
                       (eq? (dag-node-op (cadr xs)) 'mla-dkv-proj)
                       (eq? (dag-node-op (caddr xs)) 'mla-kr-proj))))
         (let ((n0 (car xs)))
           (set! out (cons (make-dag-node (dag-node-id n0) 'fused-multi-proj-3 (dag-node-deps n0) #t) out))
           (loop (cdddr xs))))
        ;; Dense Gate+Up+SwiGLU fusion
        ((and gpu?
              (pair? (cdr xs)) (pair? (cddr xs))
              (eq? (dag-node-op (car xs)) 'gate-proj)
              (eq? (dag-node-op (cadr xs)) 'up-proj)
              (eq? (dag-node-op (caddr xs)) 'swiglu-act))
         (let ((n0 (car xs)))
           (set! out (cons (make-dag-node (dag-node-id n0) 'fused-gate-up-swiglu (dag-node-deps n0) #t) out))
           (loop (cdddr xs))))
        ;; Sparse MoE Gate+Up+SwiGLU fusion
        ((and fuse-moe-gu?
              (pair? (cdr xs)) (pair? (cddr xs))
              (eq? (dag-node-op (car xs)) 'moe-gate-proj)
              (eq? (dag-node-op (cadr xs)) 'moe-up-proj)
              (eq? (dag-node-op (caddr xs)) 'moe-swiglu-act))
         (let ((n0 (car xs)))
           (set! out (cons (make-dag-node (dag-node-id n0) 'fused-moe-gate-up-swiglu (dag-node-deps n0) #t) out))
           (loop (cdddr xs))))
        ;; Cross-layer MoE Reduce + next RMSNorm fusion
        ((and fuse-cross-rms?
              (pair? (cdr xs))
              (eq? (dag-node-op (car xs)) 'moe-reduce)
              (or (eq? (dag-node-op (cadr xs)) 'rms-att)
                  (eq? (dag-node-op (cadr xs)) 'rms-final)))
         (let ((n0 (car xs)))
           (set! out (cons (make-dag-node (dag-node-id n0) 'fused-moe-reduce-rmsnorm (dag-node-deps n0) #t) out))
           (loop (cddr xs))))
        ;; Cross-layer Dense Residual + next RMSNorm fusion
        ((and gpu?
              (pair? (cdr xs))
              (eq? (dag-node-op (car xs)) 'residual-add)
              (or (eq? (dag-node-op (cadr xs)) 'rms-att)
                  (eq? (dag-node-op (cadr xs)) 'rms-final)))
         (let ((n0 (car xs)))
           (set! out (cons (make-dag-node (dag-node-id n0) 'fused-residual-rmsnorm (dag-node-deps n0) #t) out))
           (loop (cddr xs))))
        (else
         (set! out (cons (car xs) out))
         (loop (cdr xs)))))))

;;; Fail-closed Scheme-side validator mirroring `kont_dag_desc_validate` in C11.
;;; Returns `'ok` on success or a concrete rejection reason symbol.
(def (validate-lowered-dag (dag : lowered-dag) (require-0ulp? : :boolean))
  => :symbol
  (using (d dag :- lowered-dag)
    (let ((expected (scheme-dag-digest-fnv64
                      d.flags d.cpu-gqa-min-ops d.cpu-mla-min-ops d.cpu-ssm-min-ops
                      d.metal-moe-4sg-min-batch d.metal-moe-4sg-min-dim
                      d.metal-moe-rms-min-batch d.metal-fused-swiglu-max-b
                      d.metal-multi-proj-max-b d.cuda-graph-max-batch)))
      (cond
        ((not (= (bitwise-and d.flags (bitwise-not +dag-known-flags-mask+)) 0))
         'unknown-flag-bit)
        ((and require-0ulp?
              (= (bitwise-and d.flags +dag-require-0ulp+) 0))
         'audit-custody-downgrade)
        ((and (or require-0ulp?
                  (not (= (bitwise-and d.flags +dag-require-0ulp+) 0)))
              (not (= (bitwise-and d.flags +dag-metal-fast-b1-decode+) 0)))
         'audit-forbids-fast-b1-decode)
        ((and (or require-0ulp?
                  (not (= (bitwise-and d.flags +dag-require-0ulp+) 0)))
              (not (= (bitwise-and d.flags +dag-fast-only-flags-mask+) 0)))
         'audit-forbids-fast-only-flag)
        ((or (fx< d.cpu-gqa-min-ops 0) (fx> d.cpu-gqa-min-ops +dag-max-cpu-min-ops+)
             (fx< d.cpu-mla-min-ops 0) (fx> d.cpu-mla-min-ops +dag-max-cpu-min-ops+)
             (fx< d.cpu-ssm-min-ops 0) (fx> d.cpu-ssm-min-ops +dag-max-cpu-min-ops+))
         'cpu-min-ops-out-of-bounds)
        ((or (fx<= d.metal-moe-4sg-min-batch 0)
             (fx> d.metal-moe-4sg-min-batch +dag-max-metal-moe-batch+)
             (fx< d.metal-moe-4sg-min-dim 0)
             (fx> d.metal-moe-4sg-min-dim +dag-max-metal-moe-dim+)
             (fx<= d.metal-moe-rms-min-batch 0)
             (fx> d.metal-moe-rms-min-batch +dag-max-metal-moe-batch+)
             (fx< d.metal-fused-swiglu-max-b 0)
             (fx> d.metal-fused-swiglu-max-b +dag-max-metal-swiglu-batch+)
             (fx< d.metal-multi-proj-max-b 0)
             (fx> d.metal-multi-proj-max-b +dag-max-metal-multi-batch+)
             (fx< d.cuda-graph-max-batch 0)
             (fx> d.cuda-graph-max-batch +dag-max-cuda-graph-batch+))
         'threshold-out-of-bounds)
        ((or (= d.digest 0) (not (= d.digest expected)))
         'digest-mismatch)
        (else 'ok)))))

;;; Exact unfused node count for `(arch-kind n-layers)`, used by `repair-scheme-dag`
;;; to detect layer-count changes in O(1) without rebuilding the Compute DAG.
(def (arch-unfused-node-count (arch-kind : :symbol) (n-layers : :fixnum))
  => :fixnum
    (let ((layers (if (fx> n-layers 0) n-layers 1))
          (per-layer (case arch-kind
                       ((mla-moe)            15)
                       ((hybrid-ssm-moe)     14)
                       ((gqa-moe looped-qwen35-ptq1) 13)
                       (else                 12))))
      (fx+ 4 (fx* per-layer layers))))

(def +dag-topology-flags-mask+
  (bitwise-ior +dag-metal-moe-fused-gu+
               +dag-metal-moe-fused-rms+
               +dag-cuda-cross-layer-rms+))

;;; Resolve calibrated 10-field descriptor parameters (single source of truth
;;; shared by cold `compile-scheme-dag` and incremental `repair-scheme-dag`).
;;; Regime-aware calibration (`decode` vs `mixed` vs `prefill`) preserves O(1)
;;; topology reuse across live closed-loop regime transitions while never
;;; downgrading `Audit0ULP` custody.
(def (resolve-dag-desc-params backend
                              (audit-0ulp? : :boolean)
                              (b-ridge : :fixnum)
                              (regime : :symbol)
                              (read-env? : :boolean)
                              (overrides : :list))
  (let* ((bk (normalize-dag-backend backend))
         (is-prefill? (eq? regime 'prefill))
         (is-decode?  (eq? regime 'decode))
         (allow-fast-b1? (and (not audit-0ulp?) (not is-prefill?)))
         (base-flags0 (bitwise-ior +dag-default-flags+
                                   +dag-scheme-owned+
                                   (if audit-0ulp?
                                     +dag-require-0ulp+
                                     (bitwise-ior
                                       (if allow-fast-b1? +dag-metal-fast-b1-decode+ 0)
                                       +dag-metal-gdn-state-f16+
                                       +dag-metal-ptq1-amx-prefill+
                                       +dag-cuda-gdn-state-f16+))))
         ;; Prefill waves already saturate SMs via high `B * n_heads`; reserve Split-8 GQA/MLA
         ;; for decode and mixed long-context waves unless explicitly overridden.
         (base-flags (if is-prefill?
                       (flag-clear (flag-clear base-flags0 +dag-cuda-splitk-gqa+)
                                   +dag-cuda-splitk-mla+)
                       base-flags0))
         ;; Calibrate Metal 4sg threshold from measured silicon ridge batch size
         ;; while remaining bounded in [8, 32] (16 on Apple M2 Pro ridge=16).
         (cal-4sg-b (if (fx> b-ridge 0) (clamp-fixnum b-ridge 8 32) +dag-default-moe-4sg-min-b+))
         (flags base-flags)
         (cpu-gqa-min +dag-default-cpu-min-ops+)
         (cpu-mla-min +dag-default-cpu-min-ops+)
         (cpu-ssm-min +dag-default-cpu-min-ops+)
         (moe-4sg-b   cal-4sg-b)
         (moe-4sg-dim +dag-default-moe-4sg-min-dim+)
         (moe-rms-b   +dag-default-moe-rms-min-b+)
         (swiglu-max  (if is-prefill? 32 +dag-default-swiglu-max-b+))
         (mproj-max   (cond
                        (is-prefill? +dag-max-metal-multi-batch+)
                        (is-decode?  32)
                        (else        +dag-default-multi-proj-max-b+)))
         (cgraph-max  +dag-default-cuda-graph-max-b+))
    ;; One-time startup operator overrides (Scheme-side only; zero C hot-loop getenv).
    (when read-env?
      (when (env-str-eq? "KONTINUUM_CPU_GQA_OPT" "0")
        (set! flags (flag-clear flags +dag-cpu-gqa-parallel+)))
      (when (env-str-eq? "KONTINUUM_CPU_GQA_FORCE_PARALLEL" "1")
        (set! cpu-gqa-min 0))
      (when (env-str-eq? "KONTINUUM_CPU_MLA_MOE_OPT" "0")
        (set! flags (flag-clear flags +dag-cpu-mla-parallel+)))
      (when (env-str-eq? "KONTINUUM_CPU_MLA_FORCE_PARALLEL" "1")
        (set! cpu-mla-min 0))
      (when (env-str-eq? "KONTINUUM_METAL_MOE_4SG" "0")
        (set! flags (flag-clear flags +dag-metal-moe-4sg+)))
      (when (env-str-eq? "KONTINUUM_METAL_MOE_4SG" "1")
        (set! flags (flag-set flags +dag-metal-moe-4sg+))
        (set! moe-4sg-b 1)
        (set! moe-4sg-dim 0))
      (when (env-str-eq? "KONTINUUM_METAL_FUSED_MOE_FFN" "0")
        (set! flags (flag-clear flags +dag-metal-moe-fused-gu+)))
      (when (env-str-eq? "KONTINUUM_METAL_FUSED_MOE_RMSNORM" "0")
        (set! flags (flag-clear flags +dag-metal-moe-fused-rms+)))
      (when (env-str-eq? "KONTINUUM_METAL_FUSED_MOE_RMSNORM" "1")
        (set! flags (flag-set flags +dag-metal-moe-fused-rms+))
        (set! moe-rms-b 1))
      (when (env-str-eq? "KONTINUUM_METAL_MLA_AMX_PROJ" "0")
        (set! flags (flag-clear flags +dag-metal-mla-amx+)))
      (when (env-str-eq? "KONTINUUM_HYBRID_LINEAGE_GQA" "0")
        (set! flags (flag-clear flags +dag-metal-hybrid-lineage+)))
      (when (env-str-eq? "KONTINUUM_CUDA_GRAPH_CAPTURE" "0")
        (set! flags (flag-clear flags +dag-cuda-graph-capture+)))
      (when (env-str-eq? "KONTINUUM_CUDA_CROSS_LAYER_RMS" "0")
        (set! flags (flag-clear flags +dag-cuda-cross-layer-rms+)))
      (when (env-str-eq? "KONTINUUM_CUDA_SPLITK_GQA" "0")
        (set! flags (flag-clear flags +dag-cuda-splitk-gqa+)))
      (when (env-str-eq? "KONTINUUM_CUDA_PTQ1_ALG_COLLAPSE" "0")
        (set! flags (flag-clear flags +dag-cuda-ptq1-alg-collapse+)))
      (when (env-str-eq? "KONTINUUM_PTQ1_Q2T" "0")
        (set! flags (flag-clear flags +dag-metal-ptq1-q2t+)))
      (when (env-str-eq? "KONTINUUM_WEIGHT_MEM" "q2t")
        (set! flags (flag-clear flags +dag-metal-mmap-weights+)))
      (when (env-str-eq? "KONTINUUM_WEIGHT_MEM" "mmap")
        (set! flags (flag-set flags +dag-metal-mmap-weights+))
        (set! flags (flag-clear flags +dag-metal-ptq1-q2t+)))
      (when (or (env-str-eq? "KONTINUUM_WEIGHT_MEM" "q2t-mmap")
                (env-str-eq? "KONTINUUM_WEIGHT_MEM" "q2t_mmap"))
        (set! flags (flag-set flags +dag-metal-mmap-weights+))
        (set! flags (flag-set flags +dag-metal-ptq1-q2t+)))
      (when (env-str-eq? "KONTINUUM_GDN_STATE_F16" "0")
        (set! flags (flag-clear flags +dag-metal-gdn-state-f16+)))
      (when (and (not audit-0ulp?)
                 (or (env-str-eq? "KONTINUUM_GDN_STATE_Q8" "1")
                     (env-str-eq? "KONTINUUM_SSM_STATE" "q8")))
        (set! flags (flag-set flags +dag-metal-gdn-state-q8+)))
      (when (env-str-eq? "KONTINUUM_GDN_STATE_Q8" "0")
        (set! flags (flag-clear flags +dag-metal-gdn-state-q8+)))
      (when (env-str-eq? "KONTINUUM_PTQ1_AMX_PREFILL" "0")
        (set! flags (flag-clear flags +dag-metal-ptq1-amx-prefill+)))
      (when (env-str-eq? "KONTINUUM_CUDA_SELECTIVE_LOGITS" "0")
        (set! flags (flag-clear flags +dag-cuda-selective-logits+)))
      (when (env-str-eq? "KONTINUUM_CUDA_LOOPED_DEPTH" "0")
        (set! flags (flag-clear flags +dag-cuda-looped-depth+)))
      (when (env-str-eq? "KONTINUUM_CUDA_PTQ1_Q2T" "0")
        (set! flags (flag-clear flags +dag-cuda-ptq1-q2t+)))
      (when (env-str-eq? "KONTINUUM_CUDA_GDN_STATE_F16" "0")
        (set! flags (flag-clear flags +dag-cuda-gdn-state-f16+)))
      (when (env-str-eq? "KONTINUUM_CUDA_LINEAGE_GQA" "0")
        (set! flags (flag-clear flags +dag-cuda-lineage-gqa+)))
      (when (env-str-eq? "KONTINUUM_CUDA_SPLITK_MLA" "0")
        (set! flags (flag-clear flags +dag-cuda-splitk-mla+)))
      (when (and (not audit-0ulp?)
                 (or (env-str-eq? "KONTINUUM_CUDA_GDN_STATE_Q8" "1")
                     (env-str-eq? "KONTINUUM_SSM_STATE" "q8")))
        (set! flags (flag-set flags +dag-cuda-gdn-state-q8+)))
      (when (env-str-eq? "KONTINUUM_CUDA_GDN_STATE_Q8" "0")
        (set! flags (flag-clear flags +dag-cuda-gdn-state-q8+)))
      (when (env-str-eq? "KONTINUUM_CUDA_LINEAGE_MLA" "0")
        (set! flags (flag-clear flags +dag-cuda-lineage-mla+))))
    ;; Explicit declarative alist overrides (Scheme caller control plane).
    (when (pair? overrides)
      (unless (alist-opt-bool overrides 'cpu-gqa-parallel? #t)
        (set! flags (flag-clear flags +dag-cpu-gqa-parallel+)))
      (unless (alist-opt-bool overrides 'cpu-mla-parallel? #t)
        (set! flags (flag-clear flags +dag-cpu-mla-parallel+)))
      (unless (alist-opt-bool overrides 'cpu-ssm-parallel? #t)
        (set! flags (flag-clear flags +dag-cpu-ssm-parallel+)))
      (unless (alist-opt-bool overrides 'metal-mla-amx? #t)
        (set! flags (flag-clear flags +dag-metal-mla-amx+)))
      (unless (alist-opt-bool overrides 'metal-moe-fused-gu? #t)
        (set! flags (flag-clear flags +dag-metal-moe-fused-gu+)))
      (unless (alist-opt-bool overrides 'metal-moe-4sg? #t)
        (set! flags (flag-clear flags +dag-metal-moe-4sg+)))
      (unless (alist-opt-bool overrides 'metal-moe-fused-rms? #t)
        (set! flags (flag-clear flags +dag-metal-moe-fused-rms+)))
      (unless (alist-opt-bool overrides 'metal-hybrid-lineage? #t)
        (set! flags (flag-clear flags +dag-metal-hybrid-lineage+)))
      (unless (alist-opt-bool overrides 'cuda-graph-capture? #t)
        (set! flags (flag-clear flags +dag-cuda-graph-capture+)))
      (unless (alist-opt-bool overrides 'cuda-cross-layer-rms? #t)
        (set! flags (flag-clear flags +dag-cuda-cross-layer-rms+)))
      (unless (alist-opt-bool overrides 'metal-fused-qkv? #t)
        (set! flags (flag-clear flags +dag-metal-fused-qkv+)))
      (unless (alist-opt-bool overrides 'cuda-splitk-gqa? (not is-prefill?))
        (set! flags (flag-clear flags +dag-cuda-splitk-gqa+)))
      (unless (alist-opt-bool overrides 'cuda-ptq1-alg-collapse? #t)
        (set! flags (flag-clear flags +dag-cuda-ptq1-alg-collapse+)))
      (unless (alist-opt-bool overrides 'cuda-selective-logits? #t)
        (set! flags (flag-clear flags +dag-cuda-selective-logits+)))
      (unless (alist-opt-bool overrides 'cuda-looped-depth? #t)
        (set! flags (flag-clear flags +dag-cuda-looped-depth+)))
      (unless (alist-opt-bool overrides 'cuda-ptq1-q2t? #t)
        (set! flags (flag-clear flags +dag-cuda-ptq1-q2t+)))
      (unless (alist-opt-bool overrides 'cuda-lineage-gqa? #t)
        (set! flags (flag-clear flags +dag-cuda-lineage-gqa+)))
      (unless (alist-opt-bool overrides 'cuda-splitk-mla? (not is-prefill?))
        (set! flags (flag-clear flags +dag-cuda-splitk-mla+)))
      (unless (alist-opt-bool overrides 'cuda-lineage-mla? #t)
        (set! flags (flag-clear flags +dag-cuda-lineage-mla+)))
      (when (alist-opt-bool overrides 'cuda-gdn-state-q8? #f)
        (set! flags (flag-set flags +dag-cuda-gdn-state-q8+)))
      (unless (alist-opt-bool overrides 'cuda-gdn-state-f16? (not audit-0ulp?))
        (set! flags (flag-clear flags +dag-cuda-gdn-state-f16+)))
      (unless (alist-opt-bool overrides 'metal-fast-b1-decode? allow-fast-b1?)
        (set! flags (flag-clear flags +dag-metal-fast-b1-decode+)))
      (unless (alist-opt-bool overrides 'metal-ptq1-q2t? #t)
        (set! flags (flag-clear flags +dag-metal-ptq1-q2t+)))
      (unless (alist-opt-bool overrides 'metal-mmap-weights? #t)
        (set! flags (flag-clear flags +dag-metal-mmap-weights+)))
      (unless (alist-opt-bool overrides 'metal-gdn-state-f16? (not audit-0ulp?))
        (set! flags (flag-clear flags +dag-metal-gdn-state-f16+)))
      (when (alist-opt-bool overrides 'metal-gdn-state-q8? #f)
        (set! flags (flag-set flags +dag-metal-gdn-state-q8+)))
      (unless (alist-opt-bool overrides 'metal-ptq1-amx-prefill? (not audit-0ulp?))
        (set! flags (flag-clear flags +dag-metal-ptq1-amx-prefill+)))
      (set! cpu-gqa-min (clamp-fixnum (alist-opt-int overrides 'cpu-gqa-min-ops cpu-gqa-min) 0 +dag-max-cpu-min-ops+))
      (set! cpu-mla-min (clamp-fixnum (alist-opt-int overrides 'cpu-mla-min-ops cpu-mla-min) 0 +dag-max-cpu-min-ops+))
      (set! cpu-ssm-min (clamp-fixnum (alist-opt-int overrides 'cpu-ssm-min-ops cpu-ssm-min) 0 +dag-max-cpu-min-ops+))
      (set! moe-4sg-b   (clamp-fixnum (alist-opt-int overrides 'metal-moe-4sg-min-batch moe-4sg-b) 1 +dag-max-metal-moe-batch+))
      (set! moe-4sg-dim (clamp-fixnum (alist-opt-int overrides 'metal-moe-4sg-min-dim moe-4sg-dim) 0 +dag-max-metal-moe-dim+))
      (set! moe-rms-b   (clamp-fixnum (alist-opt-int overrides 'metal-moe-rms-min-batch moe-rms-b) 1 +dag-max-metal-moe-batch+))
      (set! swiglu-max  (clamp-fixnum (alist-opt-int overrides 'metal-fused-swiglu-max-b swiglu-max) 0 +dag-max-metal-swiglu-batch+))
      (set! mproj-max   (clamp-fixnum (alist-opt-int overrides 'metal-multi-proj-max-b mproj-max) 0 +dag-max-metal-multi-batch+))
      (set! cgraph-max  (clamp-fixnum (alist-opt-int overrides 'cuda-graph-max-batch cgraph-max) 0 +dag-max-cuda-graph-batch+)))
    (values bk flags cpu-gqa-min cpu-mla-min cpu-ssm-min
            moe-4sg-b moe-4sg-dim moe-rms-b swiglu-max mproj-max cgraph-max)))

;;; Cold-compile and fuse a calibrated Compute DAG for `(backend audit-0ulp? b-ridge ...)`.
;;; Operator env variables (if `read-env?` is `#t`) are sampled ONCE here inside
;;; Scheme so C/Metal/CUDA hot loops perform strictly ZERO `getenv()` calls.
(def (compile-scheme-dag backend
                         (audit-0ulp? : :boolean := #t)
                         (b-ridge : :fixnum := 16)
                         (generation : :fixnum := 1)
                         (regime : :symbol := 'mixed)
                         (arch-kind : :symbol := 'gqa-dense)
                         (n-layers : :fixnum := 4)
                         (read-env? : :boolean := #f)
                         (overrides : :list := '()))
  => lowered-dag
  (let-values (((bk flags cpu-gqa-min cpu-mla-min cpu-ssm-min
                 moe-4sg-b moe-4sg-dim moe-rms-b swiglu-max mproj-max cgraph-max)
                (resolve-dag-desc-params backend audit-0ulp? b-ridge regime read-env? overrides)))
    (let* ((raw-nodes   (build-arch-compute-dag arch-kind n-layers))
           (fused-nodes (fuse-compute-dag raw-nodes bk flags))
           (n-raw       (:- (length raw-nodes) :fixnum))
           (n-fused     (:- (length fused-nodes) :fixnum))
           (dig         (scheme-dag-digest-fnv64
                          flags cpu-gqa-min cpu-mla-min cpu-ssm-min
                          moe-4sg-b moe-4sg-dim moe-rms-b
                          swiglu-max mproj-max cgraph-max)))
      (make-lowered-dag
        dig flags cpu-gqa-min cpu-mla-min cpu-ssm-min
        moe-4sg-b moe-4sg-dim moe-rms-b
        swiglu-max mproj-max cgraph-max
        (if (fx> generation 0) generation 1)
        bk arch-kind regime audit-0ulp?
        n-raw n-fused (fx- n-raw n-fused) fused-nodes))))

;;; Incremental Compute DAG repair: reuses the fused Compute DAG node list in O(1)
;;; when only regime/threshold calibration changes (recomputing only the 10-field
;;; descriptor & canonical FNV-64 digest), and re-fuses only if fusion topology
;;; flags or layer count change. Guaranteed bit-identical to cold lowering.
(def (repair-scheme-dag (prev : lowered-dag)
                        (new-regime : :symbol := 'mixed)
                        (new-b-ridge : :fixnum := 16)
                        (new-audit-0ulp? : :boolean := #t)
                        (n-layers : :fixnum := 4)
                        (read-env? : :boolean := #f)
                        (overrides : :list := '()))
  => lowered-dag
  (using (p prev :- lowered-dag)
    (let-values (((bk flags cpu-gqa-min cpu-mla-min cpu-ssm-min
                   moe-4sg-b moe-4sg-dim moe-rms-b swiglu-max mproj-max cgraph-max)
                  (resolve-dag-desc-params p.backend new-audit-0ulp? new-b-ridge new-regime read-env? overrides)))
      (let* ((same-topo?
              (and (fx= p.unfused-nodes (arch-unfused-node-count p.arch-kind n-layers))
                   (= (bitwise-and flags +dag-topology-flags-mask+)
                      (bitwise-and p.flags +dag-topology-flags-mask+))))
             (dig (scheme-dag-digest-fnv64
                    flags cpu-gqa-min cpu-mla-min cpu-ssm-min
                    moe-4sg-b moe-4sg-dim moe-rms-b
                    swiglu-max mproj-max cgraph-max))
             (next-gen (fx+ p.generation 1)))
        (if same-topo?
          (make-lowered-dag
            dig flags cpu-gqa-min cpu-mla-min cpu-ssm-min
            moe-4sg-b moe-4sg-dim moe-rms-b
            swiglu-max mproj-max cgraph-max
            next-gen bk p.arch-kind new-regime new-audit-0ulp?
            p.unfused-nodes p.fused-nodes p.saved-dispatches p.nodes)
          (let* ((raw-nodes   (build-arch-compute-dag p.arch-kind n-layers))
                 (fused-nodes (fuse-compute-dag raw-nodes bk flags))
                 (n-raw       (:- (length raw-nodes) :fixnum))
                 (n-fused     (:- (length fused-nodes) :fixnum)))
            (make-lowered-dag
              dig flags cpu-gqa-min cpu-mla-min cpu-ssm-min
              moe-4sg-b moe-4sg-dim moe-rms-b
              swiglu-max mproj-max cgraph-max
              next-gen bk p.arch-kind new-regime new-audit-0ulp?
              n-raw n-fused (fx- n-raw n-fused) fused-nodes)))))))

;;; Exact semantic equivalence ignoring monotonic `generation` counter.
(def (lowered-dag-equivalent? (a : lowered-dag) (b : lowered-dag))
  => :boolean
  (using ((da a :- lowered-dag)
          (db b :- lowered-dag))
    (and (= da.digest db.digest)
         (= da.flags db.flags)
         (fx= da.cpu-gqa-min-ops db.cpu-gqa-min-ops)
         (fx= da.cpu-mla-min-ops db.cpu-mla-min-ops)
         (fx= da.cpu-ssm-min-ops db.cpu-ssm-min-ops)
         (fx= da.metal-moe-4sg-min-batch db.metal-moe-4sg-min-batch)
         (fx= da.metal-moe-4sg-min-dim db.metal-moe-4sg-min-dim)
         (fx= da.metal-moe-rms-min-batch db.metal-moe-rms-min-batch)
         (fx= da.metal-fused-swiglu-max-b db.metal-fused-swiglu-max-b)
         (fx= da.metal-multi-proj-max-b db.metal-multi-proj-max-b)
         (fx= da.cuda-graph-max-batch db.cuda-graph-max-batch)
         (eq? da.backend db.backend)
         (eq? da.arch-kind db.arch-kind)
         (eq? da.regime db.regime)
         (eq? da.audit-0ulp? db.audit-0ulp?)
         (fx= da.unfused-nodes db.unfused-nodes)
         (fx= da.fused-nodes db.fused-nodes))))

(def (lowered-dag->alist (dag : lowered-dag))
  => :list
  (using (d dag :- lowered-dag)
    (list (cons "owner" "gerbil-scheme")
          (cons "dag_digest_fnv64" (number->string d.digest 16))
          (cons "flags" d.flags)
          (cons "scheme_owned" (flag-on? d.flags +dag-scheme-owned+))
          (cons "require_0ulp" (flag-on? d.flags +dag-require-0ulp+))
          (cons "generation" d.generation)
          (cons "backend" (symbol->string d.backend))
          (cons "arch_kind" (symbol->string d.arch-kind))
          (cons "regime" (symbol->string d.regime))
          (cons "unfused_nodes" d.unfused-nodes)
          (cons "fused_nodes" d.fused-nodes)
          (cons "saved_dispatches" d.saved-dispatches)
          (cons "cpu_gqa_min_ops" d.cpu-gqa-min-ops)
          (cons "cpu_mla_min_ops" d.cpu-mla-min-ops)
          (cons "cpu_ssm_min_ops" d.cpu-ssm-min-ops)
          (cons "metal_moe_4sg_min_batch" d.metal-moe-4sg-min-batch)
          (cons "metal_moe_4sg_min_dim" d.metal-moe-4sg-min-dim)
          (cons "metal_moe_rms_min_batch" d.metal-moe-rms-min-batch)
          (cons "metal_fused_swiglu_max_b" d.metal-fused-swiglu-max-b)
          (cons "metal_multi_proj_max_b" d.metal-multi-proj-max-b)
          (cons "cuda_graph_max_batch" d.cuda-graph-max-batch)
          (cons "cuda_splitk_gqa" (flag-on? d.flags +dag-cuda-splitk-gqa+))
          (cons "cuda_ptq1_alg_collapse" (flag-on? d.flags +dag-cuda-ptq1-alg-collapse+))
          (cons "metal_ptq1_q2t" (flag-on? d.flags +dag-metal-ptq1-q2t+))
          (cons "metal_gdn_state_f16" (flag-on? d.flags +dag-metal-gdn-state-f16+))
          (cons "metal_ptq1_amx_prefill" (flag-on? d.flags +dag-metal-ptq1-amx-prefill+))
          (cons "cuda_selective_logits" (flag-on? d.flags +dag-cuda-selective-logits+))
          (cons "cuda_looped_depth" (flag-on? d.flags +dag-cuda-looped-depth+))
          (cons "cuda_ptq1_q2t" (flag-on? d.flags +dag-cuda-ptq1-q2t+))
          (cons "cuda_gdn_state_f16" (flag-on? d.flags +dag-cuda-gdn-state-f16+))
          (cons "metal_mmap_weights" (flag-on? d.flags +dag-metal-mmap-weights+))
          (cons "metal_gdn_state_q8" (flag-on? d.flags +dag-metal-gdn-state-q8+))
          (cons "cuda_lineage_gqa" (flag-on? d.flags +dag-cuda-lineage-gqa+))
          (cons "cuda_splitk_mla" (flag-on? d.flags +dag-cuda-splitk-mla+))
          (cons "cuda_gdn_state_q8" (flag-on? d.flags +dag-cuda-gdn-state-q8+))
          (cons "cuda_lineage_mla" (flag-on? d.flags +dag-cuda-lineage-mla+)))))
