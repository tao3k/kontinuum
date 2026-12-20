;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; First-Class POO Prologue/Epilogue Port-Bijection Protocol, Explicit Tensor
;;; Port-Slot Ledger, Generic Parameter/Slot Traversal, Dual-Track Layer-4
;;; VSync / Audit0ULP Custody Gate, and Zero-POO Compiled Execution Plan
;;; (`CompiledTileOpPlan` / `TileOpPlanIface`).
;;;
;;; Strictly ZERO vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.
;;; POO prototypes exist strictly at Blueprint / Compile time; hot execution
;;; consumes only flat immutable `compiled-tile-op-plan` structs via static
;;; `:std/interface` dispatch with explicit EMMU-KV leased DPS buffers.

(import :std/interface
        (only-in :clan/poo/object .def .@ .cc .call .has? object?)
        (only-in :clan/poo/type define-type Record Symbol Bool Or Exactly)
        :tao3k/kontinuum/std/contracts/types
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  ;; Contracts & Domain Symbols
  ResidencyTierSymbol
  PortOwnershipSymbol
  ExecutionTrackSymbol
  LinearCustodyTrackSymbol
  TilePrologueContract
  ;; First-Class Orthogonal Prologue Mixins
  PrologueBase.
  IdentityPrologue.
  RmsNormQ8Prologue.
  RopeRotatePrologue.
  SparseIndexGatherPrologue.
  AddressingTraitBase.
  BlockGatherAddressingPrologue.
  resolve-prologue-proto
  ;; Explicit Port-Slot Ledger & Aliasing/Residency Predicates
  port-align-up
  (struct-out tensor-port-slot)
  port-ranges-disjoint?
  dps-aliasing-sound?
  port-slots-aliasing-sound?
  can-fuse-port-tiers?
  port-edge-admitted?
  ;; Generic Model-Agnostic Parameter / Slot Traversal & Dual-Track Custody
  tile-op-default-port-slots
  fold-tile-op-slots
  tile-op-weight-slots
  tile-op-state-slots
  tile-op-dps-output-slots
  tile-op-slot-bytes-by-tier
  tile-op-execution-track
  (struct-out vendor-blas-custody-plan)
  plan-vendor-blas-custody
  ;; Zero-POO Compiled Execution Plan & Static `:std/interface`
  (struct-out compiled-tile-op-plan)
  (struct-out structured-tile-kernel-ir)
  (interface-out TileOpPlanIface)
  compile-tile-op-blueprint->plan
  make-tile-op-plan-iface
  admit-dps-plan-bindings?
  verify-structured-ir-port-bijection)

;; ---------------------------------------------------------------------------
;; 1. Domain Symbols & Composable `TilePrologueContract`
;; ---------------------------------------------------------------------------

(define-type ResidencyTierSymbol
  (Or (Exactly 'hot-gpu)
      (Exactly 'warm-uma)
      (Exactly 'cold-bitplane)
      (Exactly 'packstore)))

(define-type PortOwnershipSymbol
  (Or (Exactly 'read-only)
      (Exactly 'dps-out)
      (Exactly 'cow-state)))

(define-type ExecutionTrackSymbol
  (Or (Exactly 'vendor-blas-primitive)
      (Exactly 'portable-tile-ast)))

(define-type LinearCustodyTrackSymbol
  (Or (Exactly 'audit-0ulp)
      (Exactly 'fast-commodity)
      (Exactly 'portable-tile-ast)))

(define-type TilePrologueContract
  (.cc (Record prologue-id:           [Symbol]
               prologue-sram-bytes:   [NonNegativeInt]
               requires-norm-weight?: [Bool]
               requires-rope-tables?: [Bool]
               requires-index-map?:   [Bool]
               identity-prologue?:    [Bool])
       identity: 'kontinuum.kernel.tile-prologue-mixin))

(def (port-align-up (n : :fixnum) (align : :fixnum)) => :fixnum
  (let ((rem (fxmodulo n align)))
    (if (fx= rem 0) n (fx+ n (fx- align rem)))))

;; ---------------------------------------------------------------------------
;; 2. First-Class Orthogonal Prologue Mixins (Dual-Interpretation Stage DSL)
;;    Each Prologue owns:
;;      - `.prologue-port-specs`    : extra EMMU-tracked read-only buffer ports
;;      - `.prologue-args`          : 5-backend portable kernel buffer args
;;      - `.emit-prologue-row-idx`  : logical row -> physical source row expr
;;      - `.emit-prologue-vec4`     : exact 4-lane in-register portable AST
;;      - `.eval-prologue-vec4`     : co-located host numerical reference oracle
;; ---------------------------------------------------------------------------

(.def (PrologueBase. self)
  prologue-id:           'identity
  prologue-sram-bytes:   0
  requires-norm-weight?: #f
  requires-rope-tables?: #f
  requires-index-map?:   #f
  identity-prologue?:    #t
  .prologue-port-specs:  (lambda (_bm _bn _bk) '())
  .prologue-args:        (lambda (_L _next-slot) '())
  .prologue-arg-names:   (lambda () '())
  .emit-prologue-row-idx: (lambda (_L r-expr) `(+ b0 ,r-expr))
  .emit-prologue-vec4:   (lambda (_L _vec-sym _r-expr _col-expr) '())
  .eval-prologue-vec4:   (lambda (x0 x1 x2 x3 _aux) (values x0 x1 x2 x3)))

(.def (IdentityPrologue. self [PrologueBase.])
  prologue-id:           'identity
  prologue-sram-bytes:   0
  requires-norm-weight?: #f
  requires-rope-tables?: #f
  requires-index-map?:   #f
  identity-prologue?:    #t)

;; Exact Fused RMSNorm-Affine Prologue:
;;   y[r, k] = x[r, k] * inv_rms[b0 + r] * norm_w[k]
(.def (RmsNormQ8Prologue. self [PrologueBase.])
  prologue-id:           'rmsnorm-q8
  prologue-sram-bytes:   2048
  requires-norm-weight?: #t
  requires-rope-tables?: #f
  requires-index-map?:   #f
  identity-prologue?:    #f
  .prologue-port-specs:
    (lambda (bm _bn bk)
      (list (list 'inv-rms 'activation 'hot-gpu 'fp32 64 (port-align-up (fx* bm 4) 64))
            (list 'norm-w  'weight     'hot-gpu 'fp32 64 (port-align-up (fx* bk 4) 64))))
  .prologue-arg-names:
    (lambda () '(inv-rms norm-w))
  .prologue-args:
    (lambda (L next-slot)
      (list (.call L .buf-arg (.call L .gptr-ro 'float) 'inv_rms next-slot)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'norm_w  (fx+ next-slot 1))))
  .emit-prologue-vec4:
    (lambda (L vec-sym r-expr col-expr)
      (tile-ir-stmts L
        (decl float inv_s (ref inv_rms (+ b0 ,r-expr)))
        (decl float4 nv (ld-ro float4 (+ norm_w ,col-expr)))
        (set! (field ,vec-sym x) (* (* (field ,vec-sym x) inv_s) (field nv x)))
        (set! (field ,vec-sym y) (* (* (field ,vec-sym y) inv_s) (field nv y)))
        (set! (field ,vec-sym z) (* (* (field ,vec-sym z) inv_s) (field nv z)))
        (set! (field ,vec-sym w) (* (* (field ,vec-sym w) inv_s) (field nv w)))))
  .eval-prologue-vec4:
    (lambda (x0 x1 x2 x3 aux)
      (let ((inv-s (list-ref aux 0))
            (g0    (list-ref aux 1))
            (g1    (list-ref aux 2))
            (g2    (list-ref aux 3))
            (g3    (list-ref aux 4)))
        (values (* (* x0 inv-s) g0)
                (* (* x1 inv-s) g1)
                (* (* x2 inv-s) g2)
                (* (* x3 inv-s) g3)))))

;; Exact Pairwise Rotary Position Embedding (RoPE) Prologue:
;;   (x0', y0') = (x0*c0 - y0*s0, y0*c0 + x0*s0)
;;   (x1', y1') = (x1*c1 - y1*s1, y1*c1 + x1*s1)
(.def (RopeRotatePrologue. self [PrologueBase.])
  prologue-id:           'rope-rotate
  prologue-sram-bytes:   1024
  requires-norm-weight?: #f
  requires-rope-tables?: #t
  requires-index-map?:   #f
  identity-prologue?:    #f
  .prologue-port-specs:
    (lambda (bm _bn bk)
      (let ((tb (port-align-up (fx* bm (fx* bk 4)) 64)))
        (list (list 'cos-tab 'activation 'hot-gpu 'fp32 64 tb)
              (list 'sin-tab 'activation 'hot-gpu 'fp32 64 tb))))
  .prologue-arg-names:
    (lambda () '(cos-tab sin-tab))
  .prologue-args:
    (lambda (L next-slot)
      (list (.call L .buf-arg (.call L .gptr-ro 'float) 'cos_tab next-slot)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'sin_tab (fx+ next-slot 1))))
  .emit-prologue-vec4:
    (lambda (L vec-sym r-expr col-expr)
      (tile-ir-stmts L
        (decl ulong r_off (+ (* (call ulong (+ b0 ,r-expr)) (call ulong K)) ,col-expr))
        (decl float4 cv (ld-ro float4 (+ cos_tab r_off)))
        (decl float4 sv (ld-ro float4 (+ sin_tab r_off)))
        (decl float rx0 (field ,vec-sym x))
        (decl float ry0 (field ,vec-sym y))
        (decl float rx1 (field ,vec-sym z))
        (decl float ry1 (field ,vec-sym w))
        (set! (field ,vec-sym x) (- (* rx0 (field cv x)) (* ry0 (field sv x))))
        (set! (field ,vec-sym y) (+ (* ry0 (field cv x)) (* rx0 (field sv x))))
        (set! (field ,vec-sym z) (- (* rx1 (field cv z)) (* ry1 (field sv z))))
        (set! (field ,vec-sym w) (+ (* ry1 (field cv z)) (* rx1 (field sv z))))))
  .eval-prologue-vec4:
    (lambda (x0 y0 x1 y1 aux)
      (let ((c0 (list-ref aux 0))
            (s0 (list-ref aux 1))
            (c1 (list-ref aux 2))
            (s1 (list-ref aux 3)))
        (values (- (* x0 c0) (* y0 s0))
                (+ (* y0 c0) (* x0 s0))
                (- (* x1 c1) (* y1 s1))
                (+ (* y1 c1) (* x1 s1))))))

;; Exact Row-Indirection Sparse Gather Prologue:
;;   src_r = idx_map[b0 + r]
(.def (SparseIndexGatherPrologue. self [PrologueBase.])
  prologue-id:           'sparse-index-gather
  prologue-sram-bytes:   1024
  requires-norm-weight?: #f
  requires-rope-tables?: #f
  requires-index-map?:   #t
  identity-prologue?:    #f
  .prologue-port-specs:
    (lambda (bm _bn _bk)
      (list (list 'idx-map 'index 'warm-uma 'u32 64 (port-align-up (fx* bm 4) 64))))
  .prologue-arg-names:
    (lambda () '(idx-map))
  .prologue-args:
    (lambda (L next-slot)
      (list (.call L .buf-arg (.call L .gptr-ro 'uint) 'idx_map next-slot)))
  .emit-prologue-row-idx:
    (lambda (_L r-expr) `(ref idx_map (+ b0 ,r-expr)))
  .eval-prologue-vec4:
    (lambda (x0 x1 x2 x3 _aux) (values x0 x1 x2 x3)))

;; KDA Two-Stage Progressive Synthesis Addressing Trait:
;; Keeps inner micro-kernels strictly contiguous fixed-shape `(M_tile, N_tile, K_tile)`
;; while outer `BlockGatherAddressingPrologue.` composes EmmuKvBranchingTree page
;; indirection or MoE compacted token-expert gather + routing-weight scaling.
(def AddressingTraitBase. SparseIndexGatherPrologue.)

(.def (BlockGatherAddressingPrologue. self [SparseIndexGatherPrologue.])
  prologue-id:         'block-gather-addressing
  prologue-sram-bytes: 1024
  .prologue-port-specs:
    (lambda (bm _bn _bk)
      (let ((nb (port-align-up (fx* bm 4) 64)))
        (list (list 'idx-map     'index      'warm-uma 'u32  64 nb)
              (list 'route-scale 'activation 'hot-gpu  'fp32 64 nb))))
  .prologue-arg-names:
    (lambda () '(idx-map route-scale))
  .prologue-args:
    (lambda (L next-slot)
      (list (.call L .buf-arg (.call L .gptr-ro 'uint)  'idx_map     next-slot)
            (.call L .buf-arg (.call L .gptr-ro 'float) 'route_scale (fx+ next-slot 1))))
  .emit-prologue-vec4:
    (lambda (L vec-sym r-expr _col-expr)
      (tile-ir-stmts L
        (decl float rw_s (ref route_scale (+ b0 ,r-expr)))
        (set! (field ,vec-sym x) (* (field ,vec-sym x) rw_s))
        (set! (field ,vec-sym y) (* (field ,vec-sym y) rw_s))
        (set! (field ,vec-sym z) (* (field ,vec-sym z) rw_s))
        (set! (field ,vec-sym w) (* (field ,vec-sym w) rw_s))))
  .eval-prologue-vec4:
    (lambda (x0 x1 x2 x3 aux)
      (let ((w (if (pair? aux) (car aux) 1.0)))
        (values (* x0 w) (* x1 w) (* x2 w) (* x3 w)))))

(def (resolve-prologue-proto (id : :symbol))
  (case id
    ((identity)                IdentityPrologue.)
    ((rmsnorm-q8)              RmsNormQ8Prologue.)
    ((rope-rotate)             RopeRotatePrologue.)
    ((sparse-index-gather)     SparseIndexGatherPrologue.)
    ((block-gather-addressing) BlockGatherAddressingPrologue.)
    (else #f)))

;; ---------------------------------------------------------------------------
;; 3. Explicit Tensor Port-Slot Ledger & Residency / Linear-DPS Predicates
;; ---------------------------------------------------------------------------

(defstruct tensor-port-slot
  ((port-id          : :symbol)
   (role             : :symbol)   ;; 'activation | 'weight | 'output | 'recurrent-state | 'index
   (residency-tier   : :symbol)   ;; 'hot-gpu | 'warm-uma | 'cold-bitplane | 'packstore
   (dtype            : :symbol)
   (alignment-bytes  : :fixnum)
   (byte-offset      : :fixnum)
   (byte-length      : :fixnum)
   (ownership        : :symbol)   ;; 'read-only | 'dps-out | 'cow-state
   (exclusive-lease? : :boolean))
  id: tao3k/kontinuum/kernel/tile-pipeline#tensor-port-slot
  transparent: #t
  final: #t)

(def (%valid-residency-tier? (t : :symbol)) => :boolean
  (if (memq t '(hot-gpu warm-uma cold-bitplane packstore)) #t #f))

(def (%valid-ownership? (o : :symbol)) => :boolean
  (if (memq o '(read-only dps-out cow-state)) #t #f))

(def (%power-of-two? (n : :fixnum)) => :boolean
  (and (fx> n 0) (fx= (fxand n (fx- n 1)) 0)))

(def (port-ranges-disjoint? (off-a : :fixnum) (len-a : :fixnum)
                            (off-b : :fixnum) (len-b : :fixnum)) => :boolean
  (and (fx>= len-a 0)
       (fx>= len-b 0)
       (or (fx<= (fx+ off-a len-a) off-b)
           (fx<= (fx+ off-b len-b) off-a))))

(def (can-fuse-port-tiers? (producer-tier : :symbol) (consumer-tier : :symbol)) => :boolean
  (and (%valid-residency-tier? producer-tier)
       (%valid-residency-tier? consumer-tier)
       (eq? producer-tier consumer-tier)))

(def (port-edge-admitted? (producer-tier : :symbol)
                          (consumer-tier : :symbol)
                          (explicit-migration? : :boolean)) => :boolean
  (and (%valid-residency-tier? producer-tier)
       (%valid-residency-tier? consumer-tier)
       (or (eq? producer-tier consumer-tier)
           explicit-migration?)))

(def (dps-aliasing-sound? (dst : tensor-port-slot) (other : tensor-port-slot)) => :boolean
  (using ((d dst   :- tensor-port-slot)
          (s other :- tensor-port-slot))
    (and (eq? d.ownership 'dps-out)
         d.exclusive-lease?
         (%power-of-two? d.alignment-bytes)
         (fx> d.byte-length 0)
         (fx>= d.byte-offset 0)
         (fx= (fxmodulo d.byte-offset d.alignment-bytes) 0)
         (port-ranges-disjoint? d.byte-offset d.byte-length s.byte-offset s.byte-length))))

(def (port-slots-aliasing-sound? (slots : :list)) => :boolean
  (let ((valid-all?
         (let lp ((xs slots)) => :boolean
           (if (null? xs)
             #t
             (let ((s (car xs)))
               (if (and (tensor-port-slot? s)
                        (%valid-residency-tier? (tensor-port-slot-residency-tier s))
                        (%valid-ownership? (tensor-port-slot-ownership s))
                        (%power-of-two? (tensor-port-slot-alignment-bytes s))
                        (fx> (tensor-port-slot-byte-length s) 0)
                        (fx>= (tensor-port-slot-byte-offset s) 0)
                        (fx= (fxmodulo (tensor-port-slot-byte-offset s)
                                       (tensor-port-slot-alignment-bytes s))
                             0))
                 (lp (cdr xs))
                 #f))))))
    (if (not valid-all?)
      #f
      ;; Every `dps-out` port must hold an exclusive lease and be byte-disjoint
      ;; from every other port (`read-only`, `cow-state`, or distinct `dps-out`).
      (let outer ((xs slots)) => :boolean
        (if (null? xs)
          #t
          (let ((s (:- (car xs) tensor-port-slot)))
            (if (not (eq? (tensor-port-slot-ownership s) 'dps-out))
              (outer (cdr xs))
              (let inner ((ys slots)) => :boolean
                (if (null? ys)
                  (outer (cdr xs))
                  (let ((o (:- (car ys) tensor-port-slot)))
                    (if (eq? s o)
                      (inner (cdr ys))
                      (if (dps-aliasing-sound? s o)
                        (inner (cdr ys))
                        #f))))))))))))

;; ---------------------------------------------------------------------------
;; 4. Generic Model-Agnostic Parameter / Slot Traversal & Dual-Track Custody
;; ---------------------------------------------------------------------------

;; Derive canonical non-overlapping default port-slot ledger directly from any
;; pure POO TileOp blueprint (symmetric Prologue + Epilogue fixed-point co-derivation).
(def (tile-op-default-port-slots op) => :list
  (let* ((bm       (:- (.@ op bm) :fixnum))
         (bn       (:- (.@ op bn) :fixnum))
         (bk       (:- (.@ op bk) :fixnum))
         (eff-n    (if (.has? op .logical-n-domain)
                     (:- (.call op .logical-n-domain bn) :fixnum)
                     bn))
         (dt       (:- (.@ op dtype-sym) :symbol))
         (fam      (:- (.@ op op-family) :symbol))
         (st-w     (:- (.@ op staged-weights) :fixnum))
         (pro-ps   (:- (.call op .prologue-port-specs bm bn bk) :list))
         (epi-ps   (if (.has? op .epilogue-port-specs)
                     (:- (.call op .epilogue-port-specs bm eff-n bk) :list)
                     '()))
         (out-b    (port-align-up (fx* bm (fx* eff-n 4)) 64))
         (epi-outs (if (.has? op .epilogue-output-port-specs)
                     (:- (.call op .epilogue-output-port-specs bm eff-n) :list)
                     (list (list 'y 'output 'hot-gpu 'fp32 64 out-b))))
         (act-b    (port-align-up (fx* bm (fx* bk 4)) 64))
         (w-b      (port-align-up (fx* eff-n (fxmax 64 bk)) 64))
         (off      0)
         (slots    '()))
    (def (push-slot! id role tier dtype align len own lease?)
      (let ((cur (port-align-up off align)))
        (set! slots (cons (make-tensor-port-slot id role tier dtype align cur len own lease?) slots))
        (set! off (fx+ cur len))))
    (push-slot! 'x 'activation 'hot-gpu 'fp32 64 act-b 'read-only #f)
    (push-slot! 'w 'weight (if (eq? dt 'q2_lm64) 'cold-bitplane 'hot-gpu) dt 64 w-b 'read-only #f)
    (when (fx>= st-w 2)
      (push-slot! 'w-up 'weight 'hot-gpu dt 64 w-b 'read-only #f))
    ;; Co-derived directly from both Prologue and Epilogue open-recursive hooks
    ;; (single source of truth under POO fixed-point `self` semantics).
    (for-each
      (lambda (ps)
        (push-slot! (list-ref ps 0) (list-ref ps 1) (list-ref ps 2)
                    (list-ref ps 3) (list-ref ps 4) (list-ref ps 5)
                    'read-only #f))
      pro-ps)
    (for-each
      (lambda (es)
        (push-slot! (list-ref es 0) (list-ref es 1) (list-ref es 2)
                    (list-ref es 3) (list-ref es 4) (list-ref es 5)
                    'read-only #f))
      epi-ps)
    (when (or (eq? fam 'recurrent-gdn) (eq? fam 'epistemic-super-attention))
      (push-slot! 'state 'recurrent-state 'hot-gpu 'fp32 64 (port-align-up (fx* bm (fx* bk 4)) 64) 'cow-state #f))
    (for-each
      (lambda (os)
        (push-slot! (list-ref os 0) (list-ref os 1) (list-ref os 2)
                    (list-ref os 3) (list-ref os 4) (list-ref os 5)
                    'dps-out #t))
      epi-outs)
    (reverse slots)))

;; Pure dual-track backend router (matches Lean 4 Theorem 5 & SysML v2):
;; Standard unquantized dense linear store with identity prologue & empty
;; epilogue transforms may route to thin vendor BLAS; all fused/quantized ops
;; route through Kontinuum's portable Tile AST synthesizer.
(def (tile-op-execution-track op) => :symbol
  (let* ((id-pro?   (:- (.@ op identity-prologue?) :boolean))
         (dt        (:- (.@ op dtype-sym) :symbol))
         (dense?    (if (memq dt '(fp16 bf16 fp32)) #t #f))
         (ep-id     (:- (.@ op epilogue-id) :symbol))
         (lin?      (eq? ep-id 'linear-store))
         (xfs       (.@ op transforms)))
    (if (and id-pro? dense? lin? (null? xfs))
      'vendor-blas-primitive
      'portable-tile-ast)))

;; Second-Order Red-Blue Closure `R2-3`:
;; Layer-4 Dual-Track Custody Gate isolating `Audit0ULP` non-Split-K determinism
;; from `FastCommodity` heuristics while enforcing Chunked-M `<= 1500 us` VSync slicing.
(defstruct vendor-blas-custody-plan
  ((admitted-track            : :symbol)   ;; 'audit-0ulp | 'fast-commodity | 'portable-tile-ast
   (execution-track           : :symbol)   ;; 'vendor-blas-primitive | 'portable-tile-ast
   (deterministic-non-split-k? : :boolean)
   (batch-m                   : :fixnum)
   (chunk-m-rows              : :fixnum)
   (num-chunks                : :fixnum)
   (slice-us                  : :flonum)
   (max-vsync-slice-us        : :fixnum))
  id: tao3k/kontinuum/kernel/tile-pipeline#vendor-blas-custody-plan
  transparent: #t
  final: #t)

(def (plan-vendor-blas-custody
       op
       (batch-m            : :fixnum := 64)
       (est-total-us       : :real   := 900.0)
       audit-0ulp?:        (audit-0ulp? #t)
       vendor-non-split-k?:(non-split-k? #t)
       max-vsync-slice-us: (max-slice-us 1500))
  => vendor-blas-custody-plan
  (let* ((eff-m     (fxmax 1 batch-m))
         (cap-us    (fxmax 100 max-slice-us))
         (tot-us    (max 0.1 (exact->inexact est-total-us)))
         (base-trk  (if (compiled-tile-op-plan? op)
                      (compiled-tile-op-plan-execution-track op)
                      (:- (.@ op execution-track) :symbol)))
         (n-chunks  (fxmax 1 (inexact->exact (ceiling (/ tot-us (exact->inexact cap-us))))))
         (chunk-m   (fxmax 1 (fxquotient (fx+ eff-m (fx- n-chunks 1)) n-chunks)))
         (eff-chs   (fxmax 1 (fxquotient (fx+ eff-m (fx- chunk-m 1)) chunk-m)))
         (slice-us  (/ tot-us (exact->inexact eff-chs))))
    (if (not (eq? base-trk 'vendor-blas-primitive))
      (make-vendor-blas-custody-plan
        'portable-tile-ast 'portable-tile-ast #t eff-m chunk-m eff-chs slice-us cap-us)
      (if audit-0ulp?
        (if non-split-k?
          (make-vendor-blas-custody-plan
            'audit-0ulp 'vendor-blas-primitive #t eff-m chunk-m eff-chs slice-us cap-us)
          ;; Fail-closed demotion: heuristic workspace or Split-K vendor kernels
          ;; break batch invariance (`batch_ulp_diff != 0`) and MUST demote to FastCommodity!
          (make-vendor-blas-custody-plan
            'fast-commodity 'vendor-blas-primitive #f eff-m chunk-m eff-chs slice-us cap-us))
        (make-vendor-blas-custody-plan
          'fast-commodity 'vendor-blas-primitive non-split-k? eff-m chunk-m eff-chs slice-us cap-us)))))

(def (%extract-slots-from-item item)
  (cond
    ((compiled-tile-op-plan? item) (compiled-tile-op-plan-port-slots item))
    ((object? item)                (:- (.@ item port-slots) :list))
    ((list? item)                  item)
    (else                          '())))

;; Generic model-agnostic fold over any single op/plan or heterogeneous list of ops/plans.
(def (fold-tile-op-slots (fn : :procedure) init ops-or-plan)
  (let ((items (if (and (list? ops-or-plan)
                        (or (null? ops-or-plan)
                            (not (tensor-port-slot? (car ops-or-plan)))))
                 ops-or-plan
                 (list ops-or-plan))))
    (let outer ((xs items) (acc init))
      (if (null? xs)
        acc
        (let inner ((ss (%extract-slots-from-item (car xs))) (a acc))
          (if (null? ss)
            (outer (cdr xs) a)
            (inner (cdr ss) (fn a (car ss)))))))))

(def (tile-op-weight-slots ops-or-plan) => :list
  (reverse
    (fold-tile-op-slots
      (lambda (acc (s : tensor-port-slot))
        (if (eq? (tensor-port-slot-role s) 'weight) (cons s acc) acc))
      '()
      ops-or-plan)))

(def (tile-op-state-slots ops-or-plan) => :list
  (reverse
    (fold-tile-op-slots
      (lambda (acc (s : tensor-port-slot))
        (if (eq? (tensor-port-slot-ownership s) 'cow-state) (cons s acc) acc))
      '()
      ops-or-plan)))

(def (tile-op-dps-output-slots ops-or-plan) => :list
  (reverse
    (fold-tile-op-slots
      (lambda (acc (s : tensor-port-slot))
        (if (eq? (tensor-port-slot-ownership s) 'dps-out) (cons s acc) acc))
      '()
      ops-or-plan)))

(def (tile-op-slot-bytes-by-tier ops-or-plan) => :list
  (let ((hot  0)
        (warm 0)
        (cold 0)
        (pack 0)
        (tot  0))
    (fold-tile-op-slots
      (lambda (_acc (s : tensor-port-slot))
        (let ((t (tensor-port-slot-residency-tier s))
              (b (tensor-port-slot-byte-length s)))
          (set! tot (fx+ tot b))
          (case t
            ((hot-gpu)       (set! hot  (fx+ hot b)))
            ((warm-uma)      (set! warm (fx+ warm b)))
            ((cold-bitplane) (set! cold (fx+ cold b)))
            ((packstore)     (set! pack (fx+ pack b))))))
      #f
      ops-or-plan)
    `((hot-gpu       . ,hot)
      (warm-uma      . ,warm)
      (cold-bitplane . ,cold)
      (packstore     . ,pack)
      (total         . ,tot))))

;; ---------------------------------------------------------------------------
;; 5. Zero-POO Compiled Execution Plan (`compiled-tile-op-plan` + `TileOpPlanIface`)
;; ---------------------------------------------------------------------------

(defstruct compiled-tile-op-plan
  ((content-key      : :string)
   (pso-name         : :string)
   (op-family        : :symbol)
   (prologue-id      : :symbol)
   (epilogue-id      : :symbol)
   (dtype-sym        : :symbol)
   (execution-track  : :symbol)
   (sram-bytes       : :fixnum)
   (live-mmas        : :fixnum)
   (port-slots       : :list)
   (total-slot-bytes : :fixnum))
  id: tao3k/kontinuum/kernel/tile-pipeline#compiled-tile-op-plan
  transparent: #t
  final: #t)

;; First-class auditable Stage-IR pairing the lowered 5-backend kernel AST
;; with its declared `port-slots` and emitted Prologue + Epilogue buffer names.
(defstruct structured-tile-kernel-ir
  ((pso-name            : :string)
   (prologue-id         : :symbol)
   (epilogue-id         : :symbol)
   (declared-port-ids   : :list)
   (prologue-arg-names  : :list)
   (epilogue-arg-names  : :list)
   (emitted-arg-count   : :fixnum)
   (kernel-ast          : :t))
  id: tao3k/kontinuum/kernel/tile-pipeline#structured-tile-kernel-ir
  transparent: #t
  final: #t)

;; Mechanical 1-to-1 bijection audit: every Prologue AND Epilogue buffer emitted
;; into the kernel signature MUST exist in `declared-port-ids` (zero ghost buffers!).
(def (verify-structured-ir-port-bijection (ir : structured-tile-kernel-ir)) => :boolean
  (let ((decls (structured-tile-kernel-ir-declared-port-ids ir))
        (pargs (structured-tile-kernel-ir-prologue-arg-names ir))
        (eargs (structured-tile-kernel-ir-epilogue-arg-names ir))
        (kast  (structured-tile-kernel-ir-kernel-ast ir)))
    (and (pair? kast)
         (not (not (memq (car kast) '(kernel cuda-global-kernel ascend-aicore-kernel vk-compute-kernel))))
         (fx> (structured-tile-kernel-ir-emitted-arg-count ir) 0)
         (let lp-p ((xs pargs)) => :boolean
           (cond
             ((null? xs) #t)
             ((memq (car xs) decls) (lp-p (cdr xs)))
             (else #f)))
         (let lp-e ((ys eargs)) => :boolean
           (cond
             ((null? ys) #t)
             ((memq (car ys) decls) (lp-e (cdr ys)))
             (else #f))))))

(interface TileOpPlanIface
  (content-key)
  (pso-name)
  (op-family)
  (prologue-id)
  (epilogue-id)
  (execution-track)
  (sram-bytes)
  (live-mmas)
  (port-slots)
  (total-slot-bytes)
  (admit-dps-bindings? bindings))

(def (admit-dps-plan-bindings? (plan : compiled-tile-op-plan) (bindings : :list)) => :boolean
  (let ((expected (compiled-tile-op-plan-port-slots plan)))
    (and (fx= (length bindings) (length expected))
         (port-slots-aliasing-sound? bindings)
         (let lp ((es expected) (bs bindings)) => :boolean
           (if (null? es)
             #t
             (let ((e (:- (car es) tensor-port-slot))
                   (b (:- (car bs) tensor-port-slot)))
               (if (and (eq? (tensor-port-slot-port-id e) (tensor-port-slot-port-id b))
                        (eq? (tensor-port-slot-ownership e) (tensor-port-slot-ownership b))
                        (can-fuse-port-tiers? (tensor-port-slot-residency-tier e)
                                              (tensor-port-slot-residency-tier b))
                        (fx>= (tensor-port-slot-byte-length b)
                              (tensor-port-slot-byte-length e)))
                 (lp (cdr es) (cdr bs))
                 #f)))))))

(def (compile-tile-op-blueprint->plan op) => compiled-tile-op-plan
  (let* ((slots (:- (.@ op port-slots) :list))
         (tmap  (tile-op-slot-bytes-by-tier slots))
         (tot   (:- (cdr (assq 'total tmap)) :fixnum)))
    (unless (port-slots-aliasing-sound? slots)
      (error "compile-tile-op-blueprint->plan: unsound port-slot aliasing or alignment"
             (.@ op pso-name)))
    (make-compiled-tile-op-plan
      (:- (.@ op content-key) :string)
      (:- (.@ op pso-name) :string)
      (:- (.@ op op-family) :symbol)
      (:- (.@ op prologue-id) :symbol)
      (:- (.@ op epilogue-id) :symbol)
      (:- (.@ op dtype-sym) :symbol)
      (:- (.@ op execution-track) :symbol)
      (:- (.@ op sram-bytes) :fixnum)
      (:- (.@ op live-mmas) :fixnum)
      slots
      tot)))

(defstruct %tile-op-plan-adapter
  ((plan : compiled-tile-op-plan))
  final: #t)

(defmethod {content-key %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-content-key (%tile-op-plan-adapter-plan self))))
(defmethod {pso-name %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-pso-name (%tile-op-plan-adapter-plan self))))
(defmethod {op-family %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-op-family (%tile-op-plan-adapter-plan self))))
(defmethod {prologue-id %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-prologue-id (%tile-op-plan-adapter-plan self))))
(defmethod {epilogue-id %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-epilogue-id (%tile-op-plan-adapter-plan self))))
(defmethod {execution-track %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-execution-track (%tile-op-plan-adapter-plan self))))
(defmethod {sram-bytes %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-sram-bytes (%tile-op-plan-adapter-plan self))))
(defmethod {live-mmas %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-live-mmas (%tile-op-plan-adapter-plan self))))
(defmethod {port-slots %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-port-slots (%tile-op-plan-adapter-plan self))))
(defmethod {total-slot-bytes %tile-op-plan-adapter}
  (lambda (self) (compiled-tile-op-plan-total-slot-bytes (%tile-op-plan-adapter-plan self))))
(defmethod {admit-dps-bindings? %tile-op-plan-adapter}
  (lambda (self bindings)
    (admit-dps-plan-bindings? (%tile-op-plan-adapter-plan self) bindings)))

(def (make-tile-op-plan-iface (plan : compiled-tile-op-plan))
  (TileOpPlanIface (make-%tile-op-plan-adapter plan)))
