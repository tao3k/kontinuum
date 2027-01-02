;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Scheme Staging Compiler -> Unbounded Flat Execution Plan Bytecode
;;; (`compiler/graph-ir/plan-bytecode.ss`):
;;;   Implements Leverage 2 Pillar 1 (`composable-continuation-program-and-plan-ir.org`
;;;   Route 2 Level 1) & mirrors `dev/proofs/lean/ComposableContinuationProgramAndPlanIr.lean`:
;;;     Pass 1: Homoiconic S-expr expansion of declarative model architectures
;;;             (`gqa-dense`, `gqa-qknorm`, `gqa-moe`, `mla-moe`, `mla-dsa-moe`,
;;;             `hybrid-ssm-moe`, `looped-qwen35-ptq1`, or caller-authored S-expr specs)
;;;             into compact or full heterogeneous unrolled per-layer `plan-op` streams.
;;;     Pass 2: Homoiconic fusion rewriting (`residual-add + next-layer rmsnorm` ->
;;;             `RESIDUAL_RMS_NEXT`, Layer-4 External Provider annotation on FastCommodity).
;;;     Pass 3: Static scratch-slot non-aliasing verification (Lean Thm 4) &
;;;             fail-closed `Audit0ULP` custody verification (Lean Thm 3).
;;;     Pass 4: Flat `u32vector` wire packing (4 uint32 words/op, up to 4096 ops)
;;;             + canonical 64-bit FNV-64 digest matching `csrc/core/plan_bytecode.c`.
;;;
;;;   Typed AOT compiled module so it links directly into
;;;   AOT Actor-Fanout `kontinuum-serve` via `build.ss --server`.

(import (only-in :tao3k/kontinuum/std/ops/hash-ops
                 +fnv64-offset+ +u64-mask+ +u32-mask+ fnv64-mix-u32))

(export (struct-out plan-op)
        (struct-out compiled-plan)
        +plan-magic+
        +plan-version+
        +plan-max-ops+
        +plan-layer-per-iter+
        +scratch-x+
        +scratch-xb+
        +scratch-xb2+
        +scratch-q+
        +scratch-k+
        +scratch-v+
        +scratch-hb+
        +scratch-hb2+
        +scratch-x-rot+
        +scratch-ssm-o+
        +scratch-kv-cache+
        +scratch-count+
        +scratch-none+
        +plan-op-rmsnorm-att+
        +plan-op-qkv-proj+
        +plan-op-qk-norm+
        +plan-op-rope-scatter+
        +plan-op-gqa-attn+
        +plan-op-mla-latent-proj+
        +plan-op-mla-dense-attn+
        +plan-op-mla-sparse-dsa+
        +plan-op-o-proj+
        +plan-op-residual-rms-ffn+
        +plan-op-dense-swiglu-ffn+
        +plan-op-sparse-moe-ffn+
        +plan-op-residual-add+
        +plan-op-ssm-deltanet+
        +plan-op-residual-rms-next+
        +plan-op-fwht-rotate+
        +plan-op-rmsnorm-fwht-fused+
        +plan-op-residual-rms-fwht-next+
        +plan-op-ext-provider-linear+
        +plan-op-ext-provider-attn+
        +plan-op-loop-workspace-enter+
        +plan-op-loop-cross-pass-mix+
        +plan-op-loop-anchor-save+
        +plan-op-loop-cd-hidden+
        +plan-op-hc-pre-mix+
        +plan-op-hc-post-inject+
        +plan-op-ple-gather-proj+
        +plan-op-qsa-prep-index+
        +plan-op-qsa-sparse-attn+
        +plan-op-gdn-moe-super-run+
        +plan-op-qsa-post-moe-fused+
        +plan-op-set-interact-decide+
        +plan-op-count+
        +plan-flag-audit-0ulp-ok+
        +plan-flag-allow-inplace+
        +plan-flag-fused-next-rms+
        +plan-flag-use-ext-prov+
        +plan-flag-known-mask+
        +plan-gdn-ro-mode-write+
        +plan-gdn-ro-mode-readonly+
        +plan-gdn-ro-mode-tree-wy+
        arch-spec->sexpr
        expand-model-plan-sexpr
        fuse-plan-ops
        verify-plan-liveness-and-custody
        verify-latent-plan-coordinate-invariants
        plan-bytecode-digest-fnv64
        emit-plan-bytecode
        compile-plan-bytecode
        compile-sexpr-model-plan
        compile-latent-loop-plan)

;;; Exact constants matching `csrc/include/kont_plan_bytecode.h`.
(def +plan-magic+          #x4B504C4E) ;; "KPLN"
(def +plan-version+        1)
(def +plan-max-ops+        4096)
(def +plan-layer-per-iter+ #xFFFF)

;;; Static logical scratch-buffer slots colored by Scheme.
(def +scratch-x+        0)
(def +scratch-xb+       1)
(def +scratch-xb2+      2)
(def +scratch-q+        3)
(def +scratch-k+        4)
(def +scratch-v+        5)
(def +scratch-hb+       6)
(def +scratch-hb2+      7)
(def +scratch-x-rot+    8)
(def +scratch-ssm-o+    9)
(def +scratch-kv-cache+ 10)
(def +scratch-count+    11)
(def +scratch-none+     255)

;;; Flat execution plan opcodes (`kont_plan_opcode_t`).
(def +plan-op-rmsnorm-att+            0)
(def +plan-op-qkv-proj+               1)
(def +plan-op-qk-norm+                2)
(def +plan-op-rope-scatter+           3)
(def +plan-op-gqa-attn+               4)
(def +plan-op-mla-latent-proj+        5)
(def +plan-op-mla-dense-attn+         6)
(def +plan-op-mla-sparse-dsa+         7)
(def +plan-op-o-proj+                 8)
(def +plan-op-residual-rms-ffn+       9)
(def +plan-op-dense-swiglu-ffn+       10)
(def +plan-op-sparse-moe-ffn+         11)
(def +plan-op-residual-add+           12)
(def +plan-op-ssm-deltanet+           13)
(def +plan-op-residual-rms-next+      14)
(def +plan-op-fwht-rotate+            15)
(def +plan-op-rmsnorm-fwht-fused+     16)
(def +plan-op-residual-rms-fwht-next+ 17)
(def +plan-op-ext-provider-linear+    18)
(def +plan-op-ext-provider-attn+      19)
(def +plan-op-loop-workspace-enter+   20)
(def +plan-op-loop-cross-pass-mix+    21)
(def +plan-op-loop-anchor-save+       22)
(def +plan-op-loop-cd-hidden+         23)
(def +plan-op-hc-pre-mix+             24)
(def +plan-op-hc-post-inject+         25)
(def +plan-op-ple-gather-proj+        26)
(def +plan-op-qsa-prep-index+         27)
(def +plan-op-qsa-sparse-attn+        28)
(def +plan-op-gdn-moe-super-run+      29)
(def +plan-op-qsa-post-moe-fused+     30)
(def +plan-op-set-interact-decide+    31)
(def +plan-op-count+                  32)

;;; Per-op custody & fusion flags.
(def +plan-flag-audit-0ulp-ok+  1)
(def +plan-flag-allow-inplace+  2)
(def +plan-flag-fused-next-rms+ 4)
(def +plan-flag-use-ext-prov+   8)
(def +plan-flag-known-mask+     #x0F)

;;; `param1` GDN/SSM read-only coordinate mode (`RFC-0009` / `RFC-0011`):
;;; 0 = linear write, 1 = coordinate-frozen read-only latent pass, 2 = Tree-WY.
(def +plan-gdn-ro-mode-write+    0)
(def +plan-gdn-ro-mode-readonly+ 1)
(def +plan-gdn-ro-mode-tree-wy+  2)

(def +plan-fnv64-offset+ +fnv64-offset+)
(def +plan-u64-mask+     +u64-mask+)
(def +plan-u32-mask+     +u32-mask+)

(defstruct plan-op
  ((opcode    : :fixnum)
   (src-a     : :fixnum)
   (src-b     : :fixnum)
   (dst       : :fixnum)
   (flags     : :fixnum)
   (layer-idx : :fixnum)
   (param0    : :integer)
   (param1    : :integer))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#plan-op)

(defstruct compiled-plan
  ((ops              : :list)
   (u32-words        : :u32vector)
   (op-count         : :fixnum)
   (n-layers         : :fixnum)
   (regime           : :symbol)
   (generation       : :fixnum)
   (audit-0ulp?      : :boolean)
   (unrolled?        : :boolean)
   (ext-provider-ops : :fixnum)
   (fused-saved-ops  : :fixnum)
   (digest           : :integer)
   (arch-kind        : :symbol)
   (backend          : :symbol))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#compiled-plan)

(def (plan-regime->code (regime : :symbol)) => :fixnum
  (case regime
    ((decode)  0)
    ((prefill) 1)
    ((mixed)   2)
    (else      (error "Unknown plan bytecode regime" regime))))

(def (plan-fnv64-mix-u32 (h : :integer) (v : :integer)) => :integer
  (:- (fnv64-mix-u32 h v) :integer))

(def (pack-plan-op-w0 (op : plan-op)) => :integer
  (using (o op :- plan-op)
    (bitwise-ior (bitwise-and o.opcode #xFFFF)
                 (arithmetic-shift (bitwise-and o.src-a #xFF) 16)
                 (arithmetic-shift (bitwise-and o.src-b #xFF) 24))))

(def (pack-plan-op-w1 (op : plan-op)) => :integer
  (using (o op :- plan-op)
    (bitwise-ior (bitwise-and o.dst #xFF)
                 (arithmetic-shift (bitwise-and o.flags #xFF) 8)
                 (arithmetic-shift (bitwise-and o.layer-idx #xFFFF) 16))))

;;; Canonical 64-bit FNV-64 digest matching `kont_plan_program_digest_fnv64` in
;;; `csrc/core/plan_bytecode.c` bit-for-bit.
(def (plan-bytecode-digest-fnv64 (ops : :list)
                                 (n-layers : :fixnum)
                                 (regime : :symbol)
                                 (audit-0ulp? : :boolean)
                                 (scheme-owned? : :boolean := #t))
  => :integer
  (let* ((op-count (length ops))
         (h0 +plan-fnv64-offset+)
         (h1 (plan-fnv64-mix-u32 h0 +plan-magic+))
         (h2 (plan-fnv64-mix-u32 h1 +plan-version+))
         (h3 (plan-fnv64-mix-u32 h2 op-count))
         (h4 (plan-fnv64-mix-u32 h3 n-layers))
         (h5 (plan-fnv64-mix-u32 h4 (plan-regime->code regime)))
         (hdr-bits (bitwise-ior (if audit-0ulp? 1 0)
                                (if scheme-owned? 256 0)))
         (h6 (plan-fnv64-mix-u32 h5 hdr-bits)))
    (let lp ((rest ops) (h h6))
      (if (null? rest)
        (if (= h 0) 1 h)
        (let* ((op (car rest))
               (w0 (pack-plan-op-w0 op))
               (w1 (pack-plan-op-w1 op))
               (h-a (plan-fnv64-mix-u32 h w0))
               (h-b (plan-fnv64-mix-u32 h-a w1))
               (h-c (plan-fnv64-mix-u32 h-b (plan-op-param0 op)))
               (h-d (plan-fnv64-mix-u32 h-c (plan-op-param1 op))))
          (lp (cdr rest) h-d))))))

;;; =========================================================================
;;; Pass 1: Homoiconic Declarative Model Architecture S-Expression Expansion
;;; =========================================================================
;;; Any new model family (DeepSeek MLA/DSA, Qwen3.5 Hybrid-SSM, Looped-PTQ1,
;;; or custom experimental topology) is declared as pure Scheme S-expression
;;; data:
;;;   (model-plan
;;;     (arch <symbol>)
;;;     (n-layers <fixnum>)
;;;     (unroll? <bool>)
;;;     (layer-schedule <list-of-layer-kind-symbols>) ;; e.g. '(ssm ssm ssm gqa ...)
;;;     (qk-norm? <bool>)
;;;     (ffn <dense-swiglu | sparse-moe>)
;;;     (hadamard? <bool>)
;;;     (looped? <bool>))

(def (arch-spec->sexpr (arch-kind : :symbol)
                       (n-layers : :fixnum)
                       (qk-norm? : :boolean := #f)
                       (layer-kinds : :list := '())
                       (ple-layer-id : :fixnum := -2))
  => :list
  (let* ((eff-layers (if (fx> n-layers 0) n-layers 1))
         (is-hc-qsa? (or (eq? arch-kind 'hc-gdn-qsa-moe)
                         (eq? arch-kind 'qwen4-moe)))
         (is-hybrid? (or (eq? arch-kind 'hybrid-ssm-moe)
                         (eq? arch-kind 'looped-qwen35-ptq1)
                         is-hc-qsa?))
         (default-sched
           (let lp ((l 0) (acc '()))
             (if (fx>= l eff-layers)
               (reverse acc)
               (let ((k (case arch-kind
                          ((hc-gdn-qsa-moe qwen4-moe)
                           (if (fx= (fxmodulo l 4) 3) 'hc-qsa 'hc-gdn))
                          ((hybrid-ssm-moe looped-qwen35-ptq1)
                           (if (fx= (fxmodulo l 4) 3) 'gqa 'ssm))
                          ((mla-dsa-moe) 'mla-dsa)
                          ((mla-moe)     'mla)
                          (else          'gqa))))
                 (lp (fx+ l 1) (cons k acc))))))
         (norm-lk (lambda (k)
                    (if is-hc-qsa?
                      (case k
                        ((qsa gqa hc-qsa) 'hc-qsa)
                        (else             'hc-gdn))
                      k)))
         (sched (if (and (pair? layer-kinds) (fx= (length layer-kinds) eff-layers))
                  (map norm-lk layer-kinds)
                  default-sched))
         (ffn (case arch-kind
                ((gqa-moe mla-moe mla-dsa-moe hybrid-ssm-moe hc-gdn-qsa-moe qwen4-moe)
                 'sparse-moe)
                (else 'dense-swiglu)))
         ;; Unroll heterogeneous Hybrid-SSM / Looped / HC+GDN+QSA schedules per layer
         ;; so every physical layer carries its own explicit bytecode slice.
         (unroll? (and (or is-hybrid? (pair? layer-kinds))
                       (fx<= (fx* eff-layers 10) +plan-max-ops+)))
         (eff-ple (if (fx>= ple-layer-id -1)
                    ple-layer-id
                    (if (and is-hc-qsa? (fx> eff-layers 1)) 1 -1))))
    `(model-plan
       (arch ,arch-kind)
       (n-layers ,eff-layers)
       (unroll? ,unroll?)
       (layer-schedule ,sched)
       (qk-norm? ,(or qk-norm? (eq? arch-kind 'gqa-qknorm) is-hc-qsa?))
       (ffn ,ffn)
       (hadamard? ,(eq? arch-kind 'looped-qwen35-ptq1))
       (looped? ,(eq? arch-kind 'looped-qwen35-ptq1))
       (ple-layer-id ,eff-ple)
       (hc-streams ,(if is-hc-qsa? 4 0)))))

(def (sexpr-field (spec : :list) (key : :symbol) default)
  (let lp ((rest (if (pair? spec) (cdr spec) '())))
    (cond
      ((null? rest) default)
      ((and (pair? (car rest)) (eq? (caar rest) key) (pair? (cdar rest)))
       (cadar rest))
      (else (lp (cdr rest))))))

(def (expand-single-layer-ops (layer-kind : :symbol)
                              (ffn-kind : :symbol)
                              (qk-norm? : :boolean)
                              (layer-idx : :fixnum)
                              (gdn-ro-mode : :fixnum := 0)
                              (skip-ffn? : :boolean := #f))
  => :list
  (let* ((f0     +plan-flag-audit-0ulp-ok+)
         (finp   (bitwise-ior +plan-flag-audit-0ulp-ok+ +plan-flag-allow-inplace+))
         (ffn-op (if (eq? ffn-kind 'sparse-moe)
                   +plan-op-sparse-moe-ffn+
                   +plan-op-dense-swiglu-ffn+))
         (ro?    (fx= gdn-ro-mode +plan-gdn-ro-mode-readonly+)))
    (cond
      ((eq? layer-kind 'hc-gdn)
       (append
         (list
           (make-plan-op +plan-op-hc-pre-mix+ +scratch-x+ +scratch-none+ +scratch-xb+ f0 layer-idx 0 0)
           (make-plan-op +plan-op-ssm-deltanet+ +scratch-xb+ +scratch-kv-cache+ +scratch-ssm-o+ f0 layer-idx 0 gdn-ro-mode)
           (make-plan-op +plan-op-hc-post-inject+ +scratch-x+ +scratch-ssm-o+ +scratch-x+ finp layer-idx 0 0))
         (if skip-ffn?
           '()
           (list
             (make-plan-op +plan-op-hc-pre-mix+ +scratch-x+ +scratch-none+ +scratch-xb+ f0 layer-idx 1 0)
             (make-plan-op ffn-op +scratch-xb+ +scratch-none+ +scratch-xb2+ f0 layer-idx 0 0)
             (make-plan-op +plan-op-hc-post-inject+ +scratch-x+ +scratch-xb2+ +scratch-x+ finp layer-idx 1 0)))))
      ((eq? layer-kind 'hc-qsa)
       (append
         (list
           (make-plan-op +plan-op-hc-pre-mix+ +scratch-x+ +scratch-none+ +scratch-xb+ f0 layer-idx 0 0)
           (make-plan-op +plan-op-qsa-prep-index+ +scratch-xb+ +scratch-kv-cache+ +scratch-q+ f0 layer-idx 0 (if ro? 1 0))
           (make-plan-op +plan-op-qsa-sparse-attn+ +scratch-q+ +scratch-kv-cache+ +scratch-xb2+ f0 layer-idx 0 (if ro? 1 0))
           (make-plan-op +plan-op-hc-post-inject+ +scratch-x+ +scratch-xb2+ +scratch-x+ finp layer-idx 0 0))
         (if skip-ffn?
           '()
           (list
             (make-plan-op +plan-op-hc-pre-mix+ +scratch-x+ +scratch-none+ +scratch-xb+ f0 layer-idx 1 0)
             (make-plan-op ffn-op +scratch-xb+ +scratch-none+ +scratch-xb2+ f0 layer-idx 0 0)
             (make-plan-op +plan-op-hc-post-inject+ +scratch-x+ +scratch-xb2+ +scratch-x+ finp layer-idx 1 0)))))
      (else
       (let* ((pre  (list (make-plan-op +plan-op-rmsnorm-att+ +scratch-x+ +scratch-none+
                                        +scratch-xb+ f0 layer-idx 0 0)))
              (attn (case layer-kind
                      ((ssm)
                       (list
                         (make-plan-op +plan-op-ssm-deltanet+ +scratch-xb+ +scratch-kv-cache+
                                       +scratch-ssm-o+ f0 layer-idx 0 gdn-ro-mode)
                         (make-plan-op +plan-op-o-proj+ +scratch-ssm-o+ +scratch-none+
                                       +scratch-xb2+ f0 layer-idx 0 0)))
                      ((mla mla-dsa)
                       (list
                         (make-plan-op +plan-op-mla-latent-proj+ +scratch-xb+ +scratch-none+
                                       +scratch-q+ f0 layer-idx 0 0)
                         (make-plan-op (if (eq? layer-kind 'mla-dsa)
                                         +plan-op-mla-sparse-dsa+
                                         +plan-op-mla-dense-attn+)
                                       +scratch-q+ +scratch-kv-cache+
                                       +scratch-xb+ f0 layer-idx 0 (if ro? 1 0))
                         (make-plan-op +plan-op-o-proj+ +scratch-xb+ +scratch-none+
                                       +scratch-xb2+ f0 layer-idx 0 0)))
                      (else
                       (append
                         (list (make-plan-op +plan-op-qkv-proj+ +scratch-xb+ +scratch-none+
                                             +scratch-q+ f0 layer-idx 0 0))
                         (if qk-norm?
                           (list (make-plan-op +plan-op-qk-norm+ +scratch-q+ +scratch-k+
                                               +scratch-q+ finp layer-idx 0 0))
                           '())
                         (if ro?
                           '()
                           (list (make-plan-op +plan-op-rope-scatter+ +scratch-q+ +scratch-k+
                                               +scratch-kv-cache+ f0 layer-idx 0 0)))
                         (list
                           (make-plan-op +plan-op-gqa-attn+ +scratch-q+ +scratch-kv-cache+
                                         +scratch-xb+ f0 layer-idx 0 (if ro? 1 0))
                           (make-plan-op +plan-op-o-proj+ +scratch-xb+ +scratch-none+
                                         +scratch-xb2+ f0 layer-idx 0 0))))))
              (post (if skip-ffn?
                      (list (make-plan-op +plan-op-residual-add+ +scratch-x+ +scratch-xb2+
                                          +scratch-x+ finp layer-idx 0 0))
                      (list
                        (make-plan-op +plan-op-residual-rms-ffn+ +scratch-x+ +scratch-xb2+
                                      +scratch-xb+ f0 layer-idx 0 0)
                        (make-plan-op ffn-op +scratch-xb+ +scratch-none+
                                      +scratch-xb2+ f0 layer-idx 0 0)
                        (make-plan-op +plan-op-residual-add+ +scratch-x+ +scratch-xb2+
                                      +scratch-x+ finp layer-idx 0 0)))))
         (append pre attn post))))))

(def (expand-model-plan-sexpr (spec : :list))
  => :list
  (unless (and (pair? spec) (eq? (car spec) 'model-plan))
    (error "Expected (model-plan ...) declarative Scheme spec" spec))
  (let* ((n-layers (sexpr-field spec 'n-layers 1))
         (unroll?  (sexpr-field spec 'unroll? #f))
         (sched    (sexpr-field spec 'layer-schedule '(gqa)))
         (qk-norm? (sexpr-field spec 'qk-norm? #f))
         (ffn-kind (sexpr-field spec 'ffn 'dense-swiglu))
         (looped?  (sexpr-field spec 'looped? #f))
         (ple-id   (sexpr-field spec 'ple-layer-id -1))
         (hc-s     (sexpr-field spec 'hc-streams 0))
         (gdn-ro   (sexpr-field spec 'gdn-ro-mode +plan-gdn-ro-mode-write+))
         (exit-l   (sexpr-field spec 'exit-layer n-layers))
         (keep-up? (sexpr-field spec 'preserve-upper-recurrent-spine? #t))
         (core-s   (sexpr-field spec 'core-start (if (and (fixnum? n-layers) (fx>= n-layers 40)) 24 0)))
         (core-e   (sexpr-field spec 'core-end   (if (and (fixnum? n-layers) (fx>= n-layers 40)) 40 0)))
         (f0       +plan-flag-audit-0ulp-ok+)
         (finp     (bitwise-ior +plan-flag-audit-0ulp-ok+ +plan-flag-allow-inplace+)))
    (unless (and (fixnum? n-layers) (fx> n-layers 0))
      (error "Expected positive integer n-layers in (model-plan ...)" n-layers))
    (unless (and (fixnum? gdn-ro) (fx>= gdn-ro 0) (fx<= gdn-ro 2))
      (error "Invalid gdn-ro-mode in (model-plan ...)" gdn-ro))
    (when (and (fx< exit-l n-layers) (not keep-up?))
      (error "Fail-closed BEL-F2a: sub-depth exit MUST preserve upper recurrent spine" exit-l n-layers))
    (if (or unroll? (fx< exit-l n-layers))
      (let lp ((l 0) (rest sched) (acc '()))
        (if (fx>= l n-layers)
          acc
          (let* ((lk (if (pair? rest) (car rest) 'gqa))
                 (skip-ffn? (fx>= l exit-l))
                 (pre-ple
                   (if (and (fx>= ple-id 0) (fx= l ple-id))
                     (list (make-plan-op +plan-op-ple-gather-proj+ +scratch-x+ +scratch-none+
                                         +scratch-x+ finp l 0 0))
                     '()))
                 (lops (expand-single-layer-ops lk ffn-kind qk-norm? l gdn-ro skip-ffn?))
                 ;; Stage XV-3: Annotate Looped T=3 declarative transitions with the
                 ;; 4 certified stateless Looped opcodes (monotonic layer-idx preserved).
                 (pre-loop
                   (if (and looped? (fx> core-e core-s) (fx>= l core-s) (fx< l core-e))
                     (append
                       (if (fx= l core-s)
                         (list (make-plan-op +plan-op-loop-workspace-enter+ +scratch-x+ +scratch-none+
                                             +scratch-x+ finp l 0 0))
                         '())
                       (list (make-plan-op +plan-op-loop-cross-pass-mix+ +scratch-x+ +scratch-none+
                                           +scratch-x+ finp l (fx- l core-s) 0)))
                     '()))
                 (post-loop
                   (cond
                     ((and looped? (fx> core-s 0) (fx= (fx+ l 1) core-s))
                      (list (make-plan-op +plan-op-loop-anchor-save+ +scratch-x+ +scratch-none+
                                          +scratch-x+ finp l 0 0)))
                     ((and looped? (fx> core-e core-s) (fx= (fx+ l 1) core-e))
                      (list (make-plan-op +plan-op-loop-anchor-save+ +scratch-x+ +scratch-none+
                                          +scratch-x+ finp l 1 0)
                            (make-plan-op +plan-op-loop-cd-hidden+ +scratch-x+ +scratch-none+
                                          +scratch-x+ finp l 0 0)))
                     (else '())))
                 (post-hc
                   (if (and (fx> hc-s 0) (fx= (fx+ l 1) n-layers))
                     (list (make-plan-op +plan-op-hc-pre-mix+ +scratch-x+ +scratch-none+
                                         +scratch-xb+ f0 l 2 0))
                     '())))
            (lp (fx+ l 1) (if (pair? rest) (cdr rest) '())
                (append acc pre-ple pre-loop lops post-loop post-hc)))))
      (let ((lk (if (pair? sched) (car sched) 'gqa)))
        (expand-single-layer-ops lk ffn-kind qk-norm? +plan-layer-per-iter+ gdn-ro #f)))))

;;; =========================================================================
;;; Pass 2: Homoiconic Fusion Rewriting & Layer-4 Provider Annotation
;;; =========================================================================

(def (annotate-provider-op (op : plan-op) (backend : :symbol) (audit-0ulp? : :boolean))
  => plan-op
  (using (o op :- plan-op)
    ;; On CUDA FastCommodity (never Audit0ULP!), mark dense/attention ops for
    ;; Layer-4 Bare-Device-Pointer External Providers (cuBLASLt/CUTLASS/FlashInfer).
    (if (and (not audit-0ulp?)
             (eq? backend 'cuda-sm90)
             (or (fx= o.opcode +plan-op-gqa-attn+)
                 (fx= o.opcode +plan-op-mla-dense-attn+)
                 (fx= o.opcode +plan-op-o-proj+)))
      (make-plan-op o.opcode o.src-a o.src-b o.dst
                    (bitwise-ior (bitwise-and o.flags (bitwise-not +plan-flag-audit-0ulp-ok+))
                                 +plan-flag-use-ext-prov+)
                    o.layer-idx o.param0 o.param1)
      op)))

(def (plan-list-drop (xs : :list) (n : :fixnum)) => :list
  (let lp ((r xs) (k n))
    (if (or (fx<= k 0) (null? r)) r (lp (cdr r) (fx- k 1)))))

(def (plan-op-is? (op : plan-op) (code : :fixnum) (l : :fixnum)) => :boolean
  (and (fx= (plan-op-opcode op) code) (fx= (plan-op-layer-idx op) l)))

(def (hc-gdn-layer-at? (xs : :list) (expect-l : :fixnum)) => :boolean
  (and (not (fx= expect-l +plan-layer-per-iter+))
       (pair? xs) (pair? (cdr xs)) (pair? (cddr xs))
       (pair? (cdddr xs)) (pair? (cddddr xs)) (pair? (cdr (cddddr xs)))
       (let ((o0 (car xs)) (o1 (cadr xs)) (o2 (caddr xs))
             (o3 (cadddr xs)) (o4 (car (cddddr xs))) (o5 (cadr (cddddr xs))))
         (and (plan-op-is? o0 +plan-op-hc-pre-mix+ expect-l) (= (plan-op-param0 o0) 0)
              (plan-op-is? o1 +plan-op-ssm-deltanet+ expect-l)
              (plan-op-is? o2 +plan-op-hc-post-inject+ expect-l) (= (plan-op-param0 o2) 0)
              (plan-op-is? o3 +plan-op-hc-pre-mix+ expect-l) (= (plan-op-param0 o3) 1)
              (plan-op-is? o4 +plan-op-sparse-moe-ffn+ expect-l)
              (plan-op-is? o5 +plan-op-hc-post-inject+ expect-l) (= (plan-op-param0 o5) 1)))))

(def (qsa-post-moe-at? (xs : :list) (expect-l : :fixnum)) => :boolean
  (and (pair? xs) (pair? (cdr xs)) (pair? (cddr xs))
       (pair? (cdddr xs)) (pair? (cddddr xs))
       (let ((o0 (car xs)) (o1 (cadr xs)) (o2 (caddr xs))
             (o3 (cadddr xs)) (o4 (car (cddddr xs))))
         (and (plan-op-is? o0 +plan-op-qsa-sparse-attn+ expect-l)
              (plan-op-is? o1 +plan-op-hc-post-inject+ expect-l) (= (plan-op-param0 o1) 0)
              (plan-op-is? o2 +plan-op-hc-pre-mix+ expect-l) (= (plan-op-param0 o2) 1)
              (plan-op-is? o3 +plan-op-sparse-moe-ffn+ expect-l)
              (plan-op-is? o4 +plan-op-hc-post-inject+ expect-l) (= (plan-op-param0 o4) 1)))))

;;; Returns `(values fused-ops saved-op-count)`.
(def (fuse-plan-ops (ops : :list) (backend : :symbol) (audit-0ulp? : :boolean))
  (let ((is-gpu? (or (eq? backend 'apple-metal) (eq? backend 'cuda-sm90)))
        (finp    (bitwise-ior +plan-flag-audit-0ulp-ok+ +plan-flag-allow-inplace+)))
    (let lp ((rest ops) (acc '()) (saved 0))
      (cond
        ((null? rest)
         (values (reverse acc) saved))
        ;; Model-blind Super-CB fusion: consecutive 4-stream HC + GDN + MoE layers
        ;; (never crossing PLE or QSA) collapse into one `GDN_MOE_SUPER_RUN(param0: run)`.
        ((and is-gpu? (hc-gdn-layer-at? rest (plan-op-layer-idx (car rest))))
         (let ((l0 (plan-op-layer-idx (car rest))))
           (let rlp ((cur rest) (cur-l l0) (run 0))
             (if (hc-gdn-layer-at? cur cur-l)
               (rlp (plan-list-drop cur 6) (fx+ cur-l 1) (fx+ run 1))
               (let ((fused (make-plan-op +plan-op-gdn-moe-super-run+
                                          +scratch-x+ +scratch-kv-cache+ +scratch-x+
                                          finp l0 run (plan-op-param1 (cadr rest)))))
                 (lp cur (cons fused acc) (fx+ saved (fx- (fx* run 6) 1))))))))
        ;; Model-blind QSA post-index fusion: `QSA_SPARSE_ATTN + HC_POST + HC_PRE + MOE + HC_POST`
        ;; collapses into one `QSA_POST_MOE_FUSED` op on GPU.
        ((and is-gpu? (qsa-post-moe-at? rest (plan-op-layer-idx (car rest))))
         (let* ((l0    (plan-op-layer-idx (car rest)))
                (fused (make-plan-op +plan-op-qsa-post-moe-fused+
                                     +scratch-q+ +scratch-kv-cache+ +scratch-x+
                                     finp l0 0 0)))
           (lp (plan-list-drop rest 5) (cons fused acc) (fx+ saved 4))))
        ;; Cross-layer fusion: `RESIDUAL_ADD(layer L)` followed immediately by
        ;; `RMSNORM_ATT(layer L+1)` collapses into `RESIDUAL_RMS_NEXT(layer L)` on GPU,
        ;; saving 1 kernel launch & 1 full hidden-state DRAM round-trip per layer!
        ((and is-gpu?
              (pair? (cdr rest))
              (fx= (plan-op-opcode (car rest)) +plan-op-residual-add+)
              (fx= (plan-op-opcode (cadr rest)) +plan-op-rmsnorm-att+)
              (not (fx= (plan-op-layer-idx (car rest)) +plan-layer-per-iter+))
              (fx= (fx+ (plan-op-layer-idx (car rest)) 1)
                   (plan-op-layer-idx (cadr rest))))
         (let* ((r-op (car rest))
                (fused (make-plan-op
                         +plan-op-residual-rms-next+
                         +scratch-x+
                         +scratch-xb2+
                         +scratch-xb+
                         (bitwise-ior +plan-flag-audit-0ulp-ok+ +plan-flag-fused-next-rms+)
                         (plan-op-layer-idx r-op)
                         (plan-op-layer-idx (cadr rest))
                         0)))
           (lp (cddr rest) (cons fused acc) (fx+ saved 1))))
        (else
         (let ((a-op (annotate-provider-op (car rest) backend audit-0ulp?)))
           (lp (cdr rest) (cons a-op acc) saved)))))))

;;; =========================================================================
;;; Pass 3: Static Scratch-Slot Non-Aliasing & Fail-Closed Audit0ULP Custody
;;; =========================================================================

(def (scratch-slot-valid? (s : :fixnum) (allow-none? : :boolean)) => :boolean
  (if (fx= s +scratch-none+)
    allow-none?
    (and (fx>= s 0) (fx< s +scratch-count+))))

;;; Mirrors Lean Theorems 3 & 4 (`planAudit0UlpAdmissible` & `opScratchNonAliasing`).
;;; Returns `'ok` or a descriptive error symbol fail-closed.
(def (verify-plan-liveness-and-custody (ops : :list)
                                       (n-layers : :fixnum)
                                       (audit-0ulp? : :boolean))
  => :symbol
  (let ((cnt (length ops)))
    (cond
      ((or (fx<= cnt 0) (fx> cnt +plan-max-ops+)) 'invalid-op-count)
      ((fx<= n-layers 0) 'invalid-n-layers)
      (else
       (let lp ((rest ops) (prev-layer -1) (saw-unrolled? #f) (saw-per-iter? #f))
         (if (null? rest)
           'ok
           (using (o (car rest) :- plan-op)
             (cond
               ((or (fx< o.opcode 0) (fx>= o.opcode +plan-op-count+))
                'unknown-opcode)
               ((not (= (bitwise-and o.flags (bitwise-not +plan-flag-known-mask+)) 0))
                'unknown-op-flags)
               ((not (and (scratch-slot-valid? o.src-a #t)
                          (scratch-slot-valid? o.src-b #t)
                          (scratch-slot-valid? o.dst #f)))
                'invalid-scratch-slot)
               ;; Lean Thm 3: Audit0ULP rejects ANY instruction lacking 0-ULP certification
               ;; or invoking an uncertified external provider opcode/flag.
               ((and audit-0ulp?
                     (or (= (bitwise-and o.flags +plan-flag-audit-0ulp-ok+) 0)
                         (not (= (bitwise-and o.flags +plan-flag-use-ext-prov+) 0))
                         (fx= o.opcode +plan-op-ext-provider-linear+)
                         (fx= o.opcode +plan-op-ext-provider-attn+)))
                'audit-0ulp-violation)
               ;; Enforce 32-bit unsigned wire bounds on immediate parameters (no silent truncation).
               ((or (< o.param0 0) (> o.param0 +plan-u32-mask+)
                    (< o.param1 0) (> o.param1 +plan-u32-mask+))
                'param-out-of-bounds)
               ;; Lean Thm 4: Non-in-place instructions MUST NOT alias `dst` with `src-a`/`src-b`.
               ((and (= (bitwise-and o.flags +plan-flag-allow-inplace+) 0)
                     (or (and (not (fx= o.src-a +scratch-none+)) (fx= o.dst o.src-a))
                         (and (not (fx= o.src-b +scratch-none+)) (fx= o.dst o.src-b))))
                'scratch-slot-alias-violation)
               ((fx= o.layer-idx +plan-layer-per-iter+)
                (if saw-unrolled?
                  'mixed-unrolled-and-compact
                  (lp (cdr rest) prev-layer #f #t)))
               ((or (fx< o.layer-idx 0) (fx>= o.layer-idx n-layers))
                'layer-idx-out-of-bounds)
               ((and saw-unrolled? (fx< o.layer-idx prev-layer))
                'non-monotonic-layer-idx)
               (saw-per-iter?
                'mixed-unrolled-and-compact)
               (else
                (lp (cdr rest) o.layer-idx #t #f))))))))))

;;; =========================================================================
;;; Pass 4: Flat `u32vector` Wire Emission & Canonical FNV-64 Digest
;;; =========================================================================

(def (emit-plan-bytecode (ops : :list)
                         (n-layers : :fixnum)
                         (regime : :symbol)
                         (generation : :fixnum)
                         (audit-0ulp? : :boolean)
                         (fused-saved-ops : :fixnum)
                         (arch-kind : :symbol)
                         (backend : :symbol))
  => compiled-plan
  (when (fx< generation 0)
    (error "emit-plan-bytecode: generation must be non-negative" generation))
  (when (fx< fused-saved-ops 0)
    (error "emit-plan-bytecode: fused-saved-ops must be non-negative" fused-saved-ops))
  (let ((verdict (verify-plan-liveness-and-custody ops n-layers audit-0ulp?)))
    (unless (eq? verdict 'ok)
      (error "Fail-closed Scheme Plan Bytecode verification rejected program" verdict arch-kind)))
  (let* ((cnt (length ops))
         (vec (make-u32vector (fx* cnt 4) 0))
         (ext-cnt 0)
         (unrolled? #f))
    (let lp ((rest ops) (i 0))
      (unless (null? rest)
        (using (o (car rest) :- plan-op)
          (let ((base (fx* i 4)))
            (u32vector-set! vec base          (pack-plan-op-w0 o))
            (u32vector-set! vec (fx+ base 1)  (pack-plan-op-w1 o))
            (u32vector-set! vec (fx+ base 2)  (bitwise-and o.param0 +plan-u32-mask+))
            (u32vector-set! vec (fx+ base 3)  (bitwise-and o.param1 +plan-u32-mask+))
            (when (not (fx= o.layer-idx +plan-layer-per-iter+))
              (set! unrolled? #t))
            (when (or (fx= o.opcode +plan-op-ext-provider-linear+)
                      (fx= o.opcode +plan-op-ext-provider-attn+)
                      (not (= (bitwise-and o.flags +plan-flag-use-ext-prov+) 0)))
              (set! ext-cnt (fx+ ext-cnt 1)))))
        (lp (cdr rest) (fx+ i 1))))
    (let ((dig (plan-bytecode-digest-fnv64 ops n-layers regime audit-0ulp? #t)))
      (make-compiled-plan ops vec cnt n-layers regime generation
                          audit-0ulp? unrolled? ext-cnt fused-saved-ops
                          dig arch-kind backend))))

;;; Top-level 4-pass Scheme compiler from declarative `(model-plan ...)` S-expression.
(def (compile-sexpr-model-plan (spec : :list)
                               (backend : :symbol)
                               (audit-0ulp? : :boolean)
                               (regime : :symbol := 'mixed)
                               (generation : :fixnum := 1))
  => compiled-plan
  (unless (and (pair? spec) (eq? (car spec) 'model-plan))
    (error "Expected (model-plan ...) declarative Scheme spec" spec))
  (let* ((arch-kind (sexpr-field spec 'arch 'custom-sexpr))
         (n-layers  (sexpr-field spec 'n-layers 1))
         (raw-ops   (expand-model-plan-sexpr spec)))
    (let-values (((fused-ops saved) (fuse-plan-ops raw-ops backend audit-0ulp?)))
      (emit-plan-bytecode fused-ops n-layers regime generation audit-0ulp?
                          saved arch-kind backend))))

;;; Static verifier for `RFC-0009` / `RFC-0011` coordinate-frozen continuous
;;; latent plans (`gdnRoMode == 1`, zero `rope-scatter` KV writes).
(def (verify-latent-plan-coordinate-invariants (plan : compiled-plan))
  (let lp ((rest (compiled-plan-ops plan)) (ssm-ro-cnt 0))
    (if (null? rest)
      (if (fx> ssm-ro-cnt 0) 'ok 'no-readonly-recurrent-spine)
      (using (o (car rest) :- plan-op)
        (cond
          ((fx= o.opcode +plan-op-rope-scatter+)
           'latent-plan-mutates-kv-rope-scatter)
          ((or (fx= o.opcode +plan-op-ssm-deltanet+)
               (fx= o.opcode +plan-op-gdn-moe-super-run+))
           (if (= o.param1 +plan-gdn-ro-mode-readonly+)
             (lp (cdr rest) (fx+ ssm-ro-cnt 1))
             'latent-plan-gdn-not-readonly))
          (else
           (lp (cdr rest) ssm-ro-cnt)))))))

;;; Convenience entry point compiling a coordinate-frozen `gdnRoMode = 1`
;;; continuous latent loop (and optional `BEL-1` sub-depth MoE exit) plan.
(def (compile-latent-loop-plan (arch-kind : :symbol)
                               (n-layers : :fixnum)
                               (backend : :symbol)
                               (audit-0ulp? : :boolean)
                               (exit-layer : :fixnum := -1)
                               (generation : :fixnum := 1))
  (let* ((base-spec (arch-spec->sexpr arch-kind n-layers))
         (eff-exit  (if (and (fx> exit-layer 0) (fx<= exit-layer n-layers))
                      exit-layer
                      n-layers))
         (spec      (append base-spec
                            (list (list 'gdn-ro-mode +plan-gdn-ro-mode-readonly+)
                                  (list 'exit-layer eff-exit)
                                  (list 'preserve-upper-recurrent-spine? #t))))
         (plan      (compile-sexpr-model-plan spec backend audit-0ulp? 'decode generation))
         (inv       (verify-latent-plan-coordinate-invariants plan)))
    (unless (eq? inv 'ok)
      (error "Fail-closed latent-loop plan invariant violation" inv arch-kind))
    plan))

;;; Convenience entry point from native model parameters.
(def (compile-plan-bytecode (arch-kind : :symbol)
                            (n-layers : :fixnum)
                            (backend : :symbol)
                            (audit-0ulp? : :boolean)
                            (regime : :symbol := 'mixed)
                            (generation : :fixnum := 1)
                            (qk-norm? : :boolean := #f)
                            (layer-kinds : :list := '())
                            (ple-layer-id : :fixnum := -2))
  => compiled-plan
  (let ((spec (arch-spec->sexpr arch-kind n-layers qk-norm? layer-kinds ple-layer-id)))
    (compile-sexpr-model-plan spec backend audit-0ulp? regime generation)))
