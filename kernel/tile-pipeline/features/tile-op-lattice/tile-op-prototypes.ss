;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; First-Class POO Tile Operator Prototype Lattice & Single-Source-of-Truth
;;; Registry (`kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes.ss`).
;;;
;;; Pure Native POO Composition (`.mix` C3-MRO + `.cc` override, ZERO nested
;;; indirection, ZERO custom composition wrapper, ZERO MOP, ZERO `Any`):
;;;   (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule.
;;;         LinearStoreEpilogue. PairedKVerifyMatrixOp.)
;;;
;;; Every operator prototype satisfies `TileOpContract` (composable `Record`
;;; contract) and unifies 5-backend GPU Tile AST emission (`TileLoweringBase.`)
;;; with algebraic Pareto/SRAM/Occupancy descriptors (`tile-dispatch-solver`).
;;; Strictly ZERO raw vendor GPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutex.

(import (only-in :clan/poo/object .def .@ .call .mix .cc)
        (only-in :clan/poo/type validate element?)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast tile-kernel-ast->c-tree)
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/paired-k-dequant-helpers
                 emit-pk-q4k-stage-bk128-lane16
                 emit-pk-load-w-kmajor-bk32)
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/npu-disaggregated-waves
        :tao3k/kontinuum/kernel/s-tile-lang/objects)

(export
  (import: :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-mixins)
  (import: :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/npu-disaggregated-waves)
  (struct-out c-tree-resource-report)
  c-type-gpr-words
  c-tree-has-unsafe-exp-inverse-decay?
  analyze-c-tree-resources
  analyze-tile-op-resources
  TileOpBase.
  TiledMmaSkeleton.
  RegisterStreamSkeleton.
  OnlineAttentionSkeleton.
  ChunkRecurrentSkeleton.
  PairedKVerifyMatrixOp.
  PairedKMegaMatrixOp.
  ZeroShiftHoistedGemvOp.
  RecurrentGdnTileOp.
  AttentionSuperTileOp.
  tile-op-content-key
  validate-tile-op
  +paired-k-verify-op-catalog+
  +paired-k-shortlist-op-catalog+
  +paired-k-mega-op-catalog+
  +zshift-hoisted-op-catalog+
  tile-op-catalog-descriptors
  emit-tile-op-catalog-ast)

;; ---------------------------------------------------------------------------
;; 1. Deterministic Content-Addressed Key (64-bit FNV-1a over canonical tuple)
;; ---------------------------------------------------------------------------

(def (%fnv1a-str (s : :string)) => :string
  (let ((n (string-length s)))
    (let lp ((i 0) (h #xcbf29ce484222325))
      (if (fx>= i n)
        (number->string (bitwise-and h #xfffffffffffffff) 16)
        (let* ((b  (char->integer (string-ref s i)))
               (h1 (bitwise-xor h b))
               (h2 (bitwise-and (* h1 #x100000001b3) #xffffffffffffffff)))
          (lp (fx+ i 1) h2))))))

(def (tile-op-content-key op) => :string
  (let* ((pro-id (.@ op prologue-id))
         (base-sig (string-append
                     (symbol->string (.@ op op-family)) "|"
                     (symbol->string (.@ op epilogue-id)) "|"
                     (.@ op qname) "|"
                     (number->string (.@ op bm)) "x"
                     (number->string (.@ op bn)) "x"
                     (number->string (.@ op bk)) "+p"
                     (number->string (.@ op bank-pad)) "w"
                     (number->string (.@ op warps)) "|"
                     (symbol->string (.@ op accum-prec)) "|"
                     (call-with-output-string (lambda (p) (write (.@ op transforms) p)))))
         (sig (if (eq? pro-id 'identity)
                base-sig
                (string-append base-sig "|p:" (symbol->string pro-id)))))
    (%fnv1a-str sig)))

(def (validate-tile-op op)
  (validate TileOpContract op))

;; `< 1 ms` CAKE-style pre-compile static hardware resource & hazard audit over
;; the lowered `c-node` CST of any POO Tile Operator Prototype.
(def (analyze-tile-op-resources op
                                (L MetalTileLowering.)
                                max-sram-bytes: (max-sram-bytes : :fixnum := 32768)
                                max-gprs: (max-gprs #f)
                                occupancy-cliff-gprs: (cliff-gprs : :fixnum := 64)
                                forbid-indirect-core?: (forbid-indirect-core? : :boolean := #t))
  (let* ((bid         (.@ L backend-id))
         (ast         (.call op .emit-ast L))
         (tree        (tile-kernel-ast->c-tree bid ast))
         (bpw         (with-catch (lambda (_e) 4.0)
                                  (lambda () (quant-dtype-bytes-per-weight (.@ op dtype-sym)))))
         (sw-v        (.@ op staged-weights))
         (bm-v        (.@ op bm))
         (bn-v        (.@ op bn))
         (bk-v        (.@ op bk))
         (tg-th       (fxmax 1 (.@ op tg-threads)))
         (audit-0ulp? (eq? (.@ op accum-prec) 'fp32-zero-ulp))
         ;; Enforce KDA Two-Stage Law: any operator claiming `prologue-id: 'identity`
         ;; (and non-shortlist epilogue) MUST NOT embed dynamic routing/gather in its core loop!
         (core-only?  (and (eq? (.@ op prologue-id) 'identity)
                           (not (eq? (.@ op epilogue-id) 'closed-set-shortlist))))
         (tg-dram     (fxmax 1 (inexact->exact
                                 (round (+ (* (exact->inexact (fx* sw-v (fx* bn-v bk-v))) bpw)
                                           (exact->inexact (fx* bm-v (fx* bk-v 2)))))))))
    (analyze-c-tree-resources tree
      tg-threads: tg-th
      dram-kloop-bytes: tg-dram
      max-sram-bytes: max-sram-bytes
      max-gprs: max-gprs
      occupancy-cliff-gprs: cliff-gprs
      require-audit-0ulp?: audit-0ulp?
      forbid-indirect-core?: (and forbid-indirect-core? core-only?))))

;; ---------------------------------------------------------------------------
;; 2. Core POO Tile Operator Prototypes (Native `.mix` C3 Inheritance!)
;; ---------------------------------------------------------------------------

(.def (TileOpBase. self [PrecisionBase. PrologueBase. QuantizerBase. ScheduleProfileBase. EpilogueBase.])
  op-family:              'paired-k-verify
  feature-name:           'paired-k-zerospill-mma
  tile-family:            'compact-sram-mma
  warp-size:              32
  batch-coverage-mode:    'multi-pass-tiled
  requires-half-staging?: #t
  uses-matrix-engine?:    #t
  custom-tag:             #f
  kmajor-bk32?:           (and (eq? (.@ self op-family) 'paired-k-verify)
                               (fx= (.@ self bm) 32)
                               (fx= (.@ self bk) 64)
                               (fx= (.@ self warps) 8)
                               (not (.@ self shortlist?))
                               (memq (.@ self epilogue-id)
                                     '(linear-store swiglu warp-argmax softcap-argmax))
                               (memq (.@ self dtype-sym) '(q4_k q4_0 q8_0 q6_k))
                               #t)
  kmajor-bk64?:           (and (eq? (.@ self op-family) 'paired-k-verify)
                               (memq (.@ self bm) '(8 16))
                               (fx= (.@ self bk) 64)
                               (fx= (.@ self warps) 8)
                               (memq (.@ self epilogue-id)
                                     '(linear-store swiglu warp-argmax softcap-argmax closed-set-shortlist))
                               (memq (.@ self dtype-sym) '(q4_k q4_0 q8_0 q6_k))
                               #t)
  eff-bk:          (if (.@ self kmajor-bk32?) 32 (.@ self bk))
  ;; Auto-derived algebraic physics, tile geometry algebra & canonical identity
  ;; (recomputed on any `.mix`/`.cc`!)
  stride-k:        (fx+ (.@ self eff-bk) (.@ self bank-pad))
  tg-threads:      (fx* (.@ self warps) (.@ self warp-size))
  sA-layout:       (make-affine-tile-layout (.@ self bm) (.@ self eff-bk) (.@ self bank-pad) 2)
  sB-layout:       (make-affine-tile-layout (.@ self bn) (.@ self eff-bk) (.@ self bank-pad) 2)
  coop-copy-a:     (if (and (.@ self uses-matrix-engine?) (fx>= (.@ self eff-bk) 4))
                     (make-coop-copy-plan (.@ self tg-threads) (.@ self bm) (.@ self eff-bk) 4)
                     #f)
  split-k-warps?:  (and (.@ self uses-matrix-engine?)
                        (fx= (.@ self staged-weights) 1)
                        (eq? (.@ self dtype-sym) 'q4_k)
                        (fx= (.@ self bm) 8)
                        (fx= (.@ self bn) 16)
                        (fx= (.@ self bk) 128)
                        (fx= (.@ self warps) 4))
  mma-grid:        (if (.@ self uses-matrix-engine?)
                     (make-mma-warp-grid (.@ self bm) (.@ self bn) (.@ self eff-bk)
                                         (if (.@ self split-k-warps?) 1 (.@ self warps))
                                         (.@ self accum-prec)
                                         (.@ self staged-weights))
                     #f)
  register-stream: (if (not (.@ self uses-matrix-engine?))
                     (make-register-stream-plan (.@ self bm) (.@ self bn)
                                                (.@ self warps) (.@ self dtype-sym))
                     #f)
  operand-a-reuse: (if (fx= (.@ self staged-weights) 2) 2 4)
  impl-name:       (if (eq? (.@ self accum-prec) 'fp16-high-throughput)
                     'paired-k-zerospill-verify-mma-fp16
                     'paired-k-zerospill-verify-mma-fp32)
  sram-bytes:      (fx+ (cond
                          ((.@ self kmajor-bk32?)
                           (let* ((sw (.@ self staged-weights))
                                  (sb-str (if (fx= sw 2) 36 68)))
                             (fx* 2 (fx+ (fx* (.@ self bm) 36)
                                         (fx* sw (fx* 32 sb-str))))))
                          ((.@ self kmajor-bk64?)
                           (let* ((sw (.@ self staged-weights))
                                  (sb-str (if (fx= sw 2) 36 68)))
                             (fx* 2 (fx+ (fx* (.@ self bm) (.@ self stride-k))
                                         (fx* sw (fx* 64 sb-str))))))
                          (else
                           (compute-tile-sram-bytes
                             (.@ self tile-family) (.@ self bm) (.@ self bn) (.@ self bk)
                             (.@ self bank-pad) (.@ self staged-weights) 2)))
                        (fx+ (.@ self prologue-sram-bytes)
                             (.@ self epilogue-sram-bytes)))
  live-mmas:       (compute-live-mma-accumulators
                     (.@ self tile-family) (.@ self bm) (.@ self bn) (.@ self warps)
                     (.@ self staged-weights) 8 8 (.@ self accum-prec))
  port-slots:      (tile-op-default-port-slots self)
  execution-track: (tile-op-execution-track self)
  content-key:     (tile-op-content-key self)
  pso-name:        (let* ((tag  (if (eq? (.@ self accum-prec) 'fp16-high-throughput) "f16" "f32"))
                          (base (string-append (.@ self pso-prefix) "_pk_v"
                                               (number->string (.@ self bm)) "_"
                                               tag "_" (.@ self qname)))
                          (ct   (.@ self custom-tag)))
                     (cond
                       (ct (string-append base "_" ct))
                       ((or (pair? (.@ self transforms))
                            (not (eq? (.@ self prologue-id) 'identity)))
                        (string-append base "_c" (substring (.@ self content-key) 0 8)))
                       (else base)))
  .analyze-resources:
    (lambda ((L MetalTileLowering.)
             (max-sram-bytes 32768)
             (max-gprs #f)
             (cliff-gprs 64)
             (forbid-indirect-core? #t))
      (analyze-tile-op-resources self L
        max-sram-bytes: max-sram-bytes
        max-gprs: max-gprs
        occupancy-cliff-gprs: cliff-gprs
        forbid-indirect-core?: forbid-indirect-core?))
  .compile-plan:
    (lambda ()
      (compile-tile-op-blueprint->plan self))
  .to-descriptor:
    (lambda ()
      (make-algebraic-tile-descriptor
        (.@ self feature-name) (.@ self impl-name) (.@ self tile-family)
        (.@ self op-kind) (.@ self dtype-sym) (.@ self pso-name)
        (.@ self bm) (.@ self bn) (.@ self eff-bk) (.@ self tg-threads)
        stripe-n: (.@ self bn)
        bank-pad: (.@ self bank-pad)
        staged-weights: (.@ self staged-weights)
        warps-per-tg: (.@ self warps)
        accumulator-precision: (.@ self accum-prec)
        operand-a-reuse: (.@ self operand-a-reuse)
        batch-coverage-mode: (.@ self batch-coverage-mode)
        min-batch: (.@ self min-batch)
        max-batch: (.@ self max-batch)
        requires-half-staging?: (.@ self requires-half-staging?)
        uses-matrix-engine?: (.@ self uses-matrix-engine?)))
  .emit-ast:
    (lambda (L)
      (error "TileOpBase.: abstract .emit-ast must be overridden" (.@ self op-family))))

;; Unified Algebraic Tiled-MMA Skeleton (`Linear`, `SwiGLU`, `LMHead`, `ClosedSetShortlist`).
;; Strictly ZERO `cond` on `prologue-id`, `epilogue-id`, OR `shortlist?`, AND strictly ZERO
;; manual `if-compile m8?/m32?` pyramids: all staging, shortlist column routing, accumulator
;; grids, and K-MAC loops derive via open-recursive `self` hooks over `sA-layout`,
;; `coop-copy-a`, and `mma-grid`!
(.def (PairedKVerifyMatrixOp. self [TileOpBase.])
  op-family: 'paired-k-verify
  .emit-load-sa:
    (lambda (L x-sym k-sym)
      (emit-coop-stage-tile! L (.@ self coop-copy-a) (.@ self sA-layout)
                             'sA x-sym k-sym 'bm self))
  .emit-structured-ir:
    (lambda (L)
      (let* ((ep-args  (.call self .epilogue-args L))
             (pr-args  (.call self .prologue-args L (length ep-args)))
             (all-args (append ep-args pr-args))
             (kast     (.call self .emit-ast L))
             (decls    (map tensor-port-slot-port-id (.@ self port-slots)))
             (pnames   (.call self .prologue-arg-names))
             (enames   (.call self .epilogue-arg-names)))
        (make-structured-tile-kernel-ir
          (.@ self pso-name)
          (.@ self prologue-id)
          (.@ self epilogue-id)
          decls
          pnames
          enames
          (length all-args)
          kast)))
  .emit-ast:
    (lambda (L)
      (let* ((bm       (.@ self bm))
             (bn       (.@ self bn))
             (km32?    (.@ self kmajor-bk32?))
             (km64?    (.@ self kmajor-bk64?))
             (km?      (or km32? km64?))
             (bk       (.@ self eff-bk))
             (bk128?   (fx= bk 128))
             (k-sh     (cond (km32? 5) (bk128? 7) (else 6)))
             (mr-sh    (cond (km32? 3) (bk128? 5) (else 4)))
             (mc-msk   (cond (km32? 7) (bk128? 31) (else 15)))
             (sk       (.@ self stride-k))
             (grid     (.@ self mma-grid))
             (dual?    (fx= (.@ self staged-weights) 2))
             (sb-str   (if dual? 36 68))
             (lane16-q4k? (.@ self split-k-warps?))
             (ndim     (.@ self n-dim-sym))
             (kdim     (.@ self k-dim-sym))
             (qname    (.@ self qname))
             (ridx     (.call self .row-index-expr L))
             (ep-args  (.call self .epilogue-args L))
             (pr-args  (.call self .prologue-args L (length ep-args)))
             (all-args (append ep-args pr-args))
             (nm       (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((splice-args all-args))
          (decl uint n0 (* (gid-x) (u ,bn)))
          (decl uint b0 (* (gid-y) (u ,bm)))
          (if (or (>= n0 ,ndim) (>= b0 B)) ((return)))
          (decl uint bm (call min (u ,bm) (- B b0)))
          (decl uint nk64 (shr ,kdim (u ,k-sh)))
          (local-array half sA (* bm sk))
          (if-compile km?
            ((if-compile dual?
               ((local-array half sBg (* bk sb-str))
                (local-array half sBu (* bk sb-str)))
               ((local-array half sB  (* bk sb-str)))))
            ((if-compile dual?
               ((local-array half sBg (* bn sk))
                (local-array half sBu (* bn sk)))
               ((local-array half sB  (* bn sk))))))
          (splice (emit-mma-grid-decls L grid coords?: (not lane16-q4k?)))
          (decl uint mr0 (shr tid (u ,mr-sh)))
          (decl uint mc4 (shl (bit-and tid (u ,mc-msk)) (u 2)))
          (if-compile dual?
            ((decl uint is_up (shr tid (u ,(if (fx= (.@ self warps) 4) 6 7))))
             (decl uint t_sub (bit-and tid (u ,(if (fx= (.@ self warps) 4) 63 127))))
             (decl uint lr    (shr t_sub (u 2)))
             (decl uint wq    (bit-and t_sub (u 3)))
             (decl (gptr-ro uchar) wptr (?: (== is_up (u 0)) Wg Wu))
             (decl (lptr-rw half)  wdst (?: (== is_up (u 0)) sBg sBu)))
            ((if-compile lane16-q4k?
               ((decl uint sg_w  (shr tid (u 5)))
                (decl uint ln_w  (bit-and tid (u 31)))
                (decl uint sub_r (shr ln_w (u 4)))
                (decl uint hl    (bit-and ln_w (u 15)))
                (decl uint kc0   (shl sg_w (u 5))))
               ((decl uint lr (shr tid (u 2)))
                (decl uint wq (bit-and tid (u 3)))))))
          (for (decl uint kp (u 0)) (< kp nk64) (++ kp)
            (decl uint k0 (shl kp (u ,k-sh)))
            (splice (.call self .emit-load-sa L 'X kdim))
            (if-compile km32?
              ((if-compile dual?
                 ((splice (emit-pk-load-w-kmajor-bk32 qname L 'wptr ridx ndim kdim 'k0 'wq 'lr 'wdst 36)))
                 ((splice (emit-pk-load-w-kmajor-bk32 qname L 'W ridx ndim kdim 'k0 'wq 'lr 'sB 68)))))
              ((if-compile km64?
                 ((if-compile dual?
                    ((splice (.call self .emit-epilogue-stage-w-km64 L 'wptr ridx ndim 'nk64 'kp 'wq 'lr 'wdst 36)))
                    ((splice (.call self .emit-epilogue-stage-w-km64 L 'W ridx ndim 'nk64 'kp 'wq 'lr 'sB 68)))))
                 ((if-compile dual?
                    ((splice (.call self .emit-pk-stage-w L 'wptr ridx ndim 'nk64 'kp 'wq `(+ wdst (* lr (u ,sk))))))
                    ((if-compile lane16-q4k?
                       ((for-unroll (it '(0 1))
                          (scope
                            (decl uint lr (+ (+ (shl sg_w (u 2)) (u ,(* it 2))) sub_r))
                            (splice (emit-pk-q4k-stage-bk128-lane16 L 'W ridx ndim 'nk64 'kp 'hl `(+ sB (* lr (u ,sk))))))))
                       ((splice (.call self .emit-epilogue-stage-w L 'W ridx ndim 'nk64 'kp 'wq `(+ sB (* lr (u ,sk)))))))))))))
            (barrier)
            (if-compile lane16-q4k?
              ((pragma-unroll)
               (for (decl uint kk (u 0)) (< kk (u 32)) (+= kk (u 8))
                 (mma-frag a0)
                 (mma-frag b0)
                 (mma-frag b1)
                 (mma-load a0 sA sk (+ kc0 kk) (u 0) #f)
                 (mma-load b0 sB sk (+ kc0 kk) (u 0) #t)
                 (mma-load b1 sB sk (+ kc0 kk) (u 8) #t)
                 (mma-mulacc c0 a0 b0)
                 (mma-mulacc c1 a0 b1)))
              ((splice (if km?
                         (if dual?
                           (emit-mma-grid-k-mac! L grid 'sA 'sBg 'sBu sk sb-kmajor?: #t sb-stride: 36 unroll?: #t)
                           (emit-mma-grid-k-mac! L grid 'sA 'sB  #f   sk sb-kmajor?: #t sb-stride: 68 unroll?: #t))
                         (if dual?
                           (emit-mma-grid-k-mac! L grid 'sA 'sBg 'sBu sk)
                           (emit-mma-grid-k-mac! L grid 'sA 'sB  #f   sk))))))
            (barrier))
          (splice (.call self .emit-epilogue L))))))

;; Canonical Algebraic Skeleton Alias #1: Tiled-MMA Skeleton
(def TiledMmaSkeleton. PairedKVerifyMatrixOp.)

;; BM=64 Mega-Wave Prefill Prototype.
(.def (PairedKMegaMatrixOp. self [TileOpBase.])
  op-family: 'paired-k-mega
  impl-name: (if (eq? (.@ self accum-prec) 'fp16-high-throughput)
               'paired-k-zerospill-mma-fp16
               'paired-k-zerospill-mma-fp32)
  pso-name:  (let ((tag (if (eq? (.@ self accum-prec) 'fp16-high-throughput) "f16" "f32")))
               (string-append (.@ self pso-prefix) "_pk_m64_" tag "_" (.@ self qname))))

;; B=1/2/4 Compressed-Weight Zero-Shift Hoisted GEMV Prototype.
(.def (ZeroShiftHoistedGemvOp. self [TileOpBase.])
  op-family:              'zero-shift-hoisted
  feature-name:           'compressed-weight-zero-shift-tiles
  tile-family:            'zero-shift-hoisted-gemv
  batch-coverage-mode:    'exact-single-pass
  requires-half-staging?: #f
  uses-matrix-engine?:    #f
  impl-name:              'two-lane-coalesced-hoisted-nibble-gemv
  operand-a-reuse:        (if (fx= (.@ self bm) 1) 1 4)
  pso-name:               (string-append (.@ self pso-prefix) "_zshift_"
                                         (.@ self qname) "_m" (number->string (.@ self bm))))

;; Canonical Algebraic Skeleton Alias #2: Zero-SRAM Register-Stream Skeleton
(def RegisterStreamSkeleton. ZeroShiftHoistedGemvOp.)

(def (%sym->c-ident (s : :symbol)) => :string
  (let* ((raw (symbol->string s))
         (n   (string-length raw))
         (out (make-string n #\_)))
    (let lp ((i 0))
      (when (fx< i n)
        (let ((ch (string-ref raw i)))
          (string-set! out i (if (char=? ch #\-) #\_ ch)))
        (lp (fx+ i 1))))
    out))

;; First-Class Recurrent GDN / SSM Copy-on-Write (CoW) Prototype.
(.def (RecurrentGdnTileOp. self [TileOpBase.])
  op-family: 'recurrent-gdn feature-name: 'fused-gdn-recurrence
  tile-family: 'register-specialized-gemv
  head-dim: 128 unroll-float4s: 8 chunk-size: 8
  bm: 1 bn: 128 bk: 128 bank-pad: 0 warps: 4 min-batch: 1 max-batch: 4
  requires-half-staging?: #f uses-matrix-engine?: #f
  chunk-recurrent-plan: (make-chunk-recurrent-plan (.@ self head-dim) (.@ self chunk-size)
                                                   (.@ self unroll-float4s) (.@ self warps))
  reg-floats-per-lane: (chunk-recurrent-plan-state-regs-lane (.@ self chunk-recurrent-plan))
  pso-name: (let ((base (string-append "mg_gdn_rec_d" (number->string (.@ self head-dim))
                                       "_c" (number->string (.@ self chunk-size))
                                       "_" (.@ self qname))))
              (if (eq? (.@ self prologue-id) 'identity)
                base
                (string-append base "_" (%sym->c-ident (.@ self prologue-id)))))
  .emit-ast:
    (lambda (L)
      (let* ((bn       (.@ self bn))
             (tg-th    (.@ self tg-threads))
             (xfs      (.@ self transforms))
             (base-b   (tile-args L
                         ((ro uchar W 0)
                          (ro float X 1)
                          (rw float Y 2)
                          (ro float S_in 3)
                          (rw float S_out 4))))
             (pr-args  (.call self .prologue-args L 5))
             (nb       (+ 5 (length pr-args)))
             (sc-args  (list (.call L .const-arg 'uint 'N nb)
                             (.call L .const-arg 'uint 'K (+ nb 1))
                             (.call L .const-arg 'uint 'B (+ nb 2))
                             (.call L .const-arg 'uint 'alpha_milli (+ nb 3))))
             (all-args (append base-b pr-args sc-args))
             (nm       (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((splice-args all-args))
          (decl uint n0 (* (gid-x) (u ,bn)))
          (decl uint b0 (gid-y))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl float alpha (* (f 0.001) (call float alpha_milli)))
          (for (decl uint col tid) (< col (u ,bn)) (set! col (+ col (u ,tg-th)))
            (decl uint d (+ n0 col))
            (if (< d N)
              ((decl ulong idx (+ (* (call ulong b0) (call ulong N)) (call ulong d)))
               (decl ulong x_idx (+ (* (call ulong b0) (call ulong K)) (call ulong (% d K))))
               (decl float x_val (ref X x_idx))
               (decl float w_sc (* (f 0.0078125) (- (call float (ref W (% idx K))) (f 128.0))))
               (decl float k_val (* x_val w_sc))
               (decl float s_prev (ref S_in idx))
               (decl float pred (warp-sum (* s_prev k_val)))
               (decl float err (- x_val pred))
               (decl float s_next (+ (* alpha s_prev) (* (f 0.35) (* err k_val))))
               (decl float y_out (* s_next k_val))
               (splice (emit-epilogue-transform-chain L 'y_out xfs))
               (set! (ref S_out idx) s_next)
               (set! (ref Y idx) y_out))))))))

;; Canonical Algebraic Skeleton Alias #4: Chunked WY / SSM Recurrent Skeleton
(def ChunkRecurrentSkeleton. RecurrentGdnTileOp.)

;; First-Class Epistemic Super32 Interval-Pruning & GQA-Folded CoW Attention Prototype.
(.def (AttentionSuperTileOp. self [TileOpBase.])
  op-family: 'epistemic-super-attention feature-name: 'sram-q-flash-super-attention
  tile-family: 'compact-sram-mma
  head-dim: 128 super-stride: 32 sram-q-rows: 16 gqa-fold: 8
  bm: 16 bn: 64 bk: 128 bank-pad: 4 warps: 8 min-batch: 1 max-batch: 4096
  online-attn-plan: (make-online-attention-plan (.@ self sram-q-rows) (.@ self super-stride)
                                                (.@ self head-dim) 64 (.@ self warps))
  pso-name: (let ((base (string-append "mg_super_attn_d" (number->string (.@ self head-dim))
                                       "_s" (number->string (.@ self super-stride))
                                       "_" (.@ self qname))))
              (if (eq? (.@ self prologue-id) 'identity)
                base
                (string-append base "_" (%sym->c-ident (.@ self prologue-id)))))
  .emit-ast:
    (lambda (L)
      (let* ((bn       (.@ self bn))
             (tg-th    (.@ self tg-threads))
             (xfs      (.@ self transforms))
             (base-b   (tile-args L
                         ((ro uchar KV_env 0)
                          (ro float Q 1)
                          (rw float Y 2)
                          (ro float KV_in 3)
                          (rw float KV_out 4))))
             (pr-args  (.call self .prologue-args L 5))
             (nb       (+ 5 (length pr-args)))
             (sc-args  (list (.call L .const-arg 'uint 'N nb)
                             (.call L .const-arg 'uint 'K (+ nb 1))
                             (.call L .const-arg 'uint 'B (+ nb 2))
                             (.call L .const-arg 'uint 'gqa_theta_milli (+ nb 3))))
             (all-args (append base-b pr-args sc-args))
             (nm       (string->symbol (.@ self pso-name))))
        (tile-kernel-2d-tid L nm
          ((splice-args all-args))
          (decl uint n0 (* (gid-x) (u ,bn)))
          (decl uint b0 (gid-y))
          (if (or (>= n0 N) (>= b0 B)) ((return)))
          (decl uint gqa_fold (call max (u 1) (/ gqa_theta_milli (u 1000))))
          (decl float theta_ulp (* (f 0.001) (call float (% gqa_theta_milli (u 1000)))))
          (decl uint hkv (/ (gid-x) gqa_fold))
          (for (decl uint col tid) (< col (u ,bn)) (set! col (+ col (u ,tg-th)))
            (decl uint d (+ n0 col))
            (if (< d N)
              ((decl ulong idx (+ (* (call ulong b0) (call ulong N)) (call ulong d)))
               (decl ulong q_idx (+ (* (call ulong b0) (call ulong K)) (call ulong (% d K))))
               (decl ulong env_lo (% (+ (* (call ulong hkv) (call ulong K)) (call ulong (% d K))) (call ulong K)))
               (decl ulong env_hi (% (+ env_lo (u 32)) (call ulong K)))
               (decl float q_val (ref Q q_idx))
               (decl float b_raw_a (* (f 0.0078125) (- (call float (ref KV_env env_lo)) (f 128.0))))
               (decl float b_raw_b (* (f 0.0078125) (- (call float (ref KV_env env_hi)) (f 128.0))))
               (decl float k_lo (call min b_raw_a b_raw_b))
               (decl float k_hi (call max b_raw_a b_raw_b))
               (decl float kv_prev (ref KV_in idx))
               (decl float m_anchor (warp-max (* kv_prev q_val)))
               (decl float ub_lane (call max (* q_val k_lo) (* q_val k_hi)))
               (decl float ub_blk (warp-sum ub_lane))
               (decl float s_next kv_prev)
               (decl float y_out (* kv_prev q_val))
               (if (>= (+ ub_blk theta_ulp) m_anchor)
                 ((decl float k_mid (* (f 0.5) (+ k_lo k_hi)))
                  (decl float w_exp (call exp (call clamp (- (* q_val k_mid) m_anchor) (neg (f 12.0)) (f 0.0))))
                  (decl float z_sum (+ (f 1.0) (warp-sum w_exp)))
                  (set! s_next (+ (* (/ (f 1.0) z_sum) kv_prev) (* (/ w_exp z_sum) k_mid)))
                  (set! y_out (* s_next (+ q_val k_mid)))))
               (splice (emit-epilogue-transform-chain L 'y_out xfs))
               (set! (ref KV_out idx) s_next)
               (set! (ref Y idx) y_out))))))))

;; Canonical Algebraic Skeleton Alias #3: Online-Softmax Flash Attention Skeleton
(def OnlineAttentionSkeleton. AttentionSuperTileOp.)

;; ---------------------------------------------------------------------------
;; 3. Native `.mix` / `.cc` Canonical Single-Source-of-Truth Catalogs
;; ---------------------------------------------------------------------------

(def (%mix-verify-catalog ep quants profs)
  (apply append
    (map (lambda (prof)
           (apply append
             (map (lambda (prec-m)
                    (map (lambda (q)
                           (.mix prec-m q prof ep PairedKVerifyMatrixOp.))
                         quants))
                  (list Fp16HighThroughput. Fp32ZeroUlp.))))
         profs)))

(def +paired-k-verify-op-catalog+
  (let ((profs    (list NarrowVerify8Pad4Schedule. NarrowVerify16Pad4Schedule. NarrowVerify32Pad4Schedule.))
        (lm-profs (list NarrowVerify8Pad4Schedule.
                        NarrowVerify16Pad4Schedule.
                        (.cc NarrowVerify32Pad4Schedule. max-batch: 4096))))
    (append
      (%mix-verify-catalog LinearStoreEpilogue.
        (list QuantQ4_0. QuantQ5_0. QuantQ8_0. QuantQ4_K. QuantQ5_K. QuantQ6_K.) profs)
      ;; High-occupancy `BN=32, 4-warp (128t)` compact-SRAM AMX verify tiles for
      ;; `B in 2..8` (`5,440 B`, `6` TGs/core) and `B in 9..16` (`6,528 B`, `5` TGs/core)
      ;; dense linear projections (`Q5_0`/`Q8_0`/`Q4_K`/`Q6_K`).
      (apply append
        (map (lambda (sched)
               (apply append
                 (map (lambda (prec-m)
                        (map (lambda (q)
                               (.cc (.mix prec-m q sched LinearStoreEpilogue. PairedKVerifyMatrixOp.)
                                 bn: 32 custom-tag: "w4"))
                             (list QuantQ5_0. QuantQ8_0. QuantQ4_K. QuantQ6_K.)))
                      (list Fp16HighThroughput. Fp32ZeroUlp.))))
             (list NarrowVerify8W4Schedule. NarrowVerify16W4Schedule.)))
      (%mix-verify-catalog SwiGluEpilogue.
        (list QuantQ4_0. QuantQ8_0. QuantQ4_K.) profs)
      (%mix-verify-catalog WarpArgmaxEpilogue.
        (list QuantQ4_0. QuantQ6_K.) lm-profs)
      ;; Single-Read Half-Superblock `BK=128, BN=32, 4-warp` (`10,560 B` for `BM=8`,
      ;; `12,672 B` for `BM=16`) `Q6_K` & `Q4_K` verify MMA tiles:
      ;; cuts redundant superblock header loads and K-loop barriers in half across `B = 2..16`.
      (apply append
        (map (lambda (sched)
               (apply append
                 (map (lambda (ep)
                        (map (lambda (prec-m)
                               (.cc (.mix prec-m QuantQ6_K. sched ep PairedKVerifyMatrixOp.)
                                 bn: 32 custom-tag: "bk128"))
                             (list Fp16HighThroughput. Fp32ZeroUlp.)))
                      (list LinearStoreEpilogue. WarpArgmaxEpilogue.))))
             (list NarrowVerify8Bk128W4Schedule. NarrowVerify16Bk128W4Schedule.)))
      ;; High-occupancy 16-lane coalesced `BK=128, BN=16, 4-warp` (`6,336 B` SRAM -> `5` TGs/core,
      ;; 2 rows/warp = 4x fewer cache lines per warp load; `CoalescedQ4kBn16AndTurnTailHorizonConservationLaw.lean`).
      (map (lambda (prec-m)
             (.cc (.mix prec-m QuantQ4_K. NarrowVerify8Bk128W4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.)
               bn: 16 custom-tag: "bk128"))
           (list Fp16HighThroughput. Fp32ZeroUlp.))
      ;; Single-pass wide-output `BN=32, BK=128, 4-warp` (`10,560 B` for `BM=8`, `12,672 B` for `BM=16`,
      ;; exact `tid >> 2` row bijection, zero split-K reduction barrier, mandatory `Fp32ZeroUlp.`
      ;; accumulator so single-warp K-reduction across `K >= 2048` has zero FP16 drift;
      ;; `WideVerifyBk128ShortlistHotMoeAndEarlyAdviseLaw.lean` Section 3).
      (list
        (.cc (.mix Fp32ZeroUlp. QuantQ4_K. NarrowVerify8Bk128W4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.)
          bn: 32 custom-tag: "bk128_bn32")
        (.cc (.mix Fp32ZeroUlp. QuantQ4_K. NarrowVerify16Bk128W4Schedule. LinearStoreEpilogue. PairedKVerifyMatrixOp.)
          bn: 32 custom-tag: "bk128_bn32"))
      ;; Single-Read Half-Superblock `BK=128, BN=16, 4-warp` (`10,560 B` SRAM -> `3` TGs/core)
      ;; dual-weight `Q4_K` SwiGLU verify MMA tiles (`Pillar7Bk128DualWeightTilePhysicsAndAstRescueLaw.lean`).
      (map (lambda (prec-m)
             (.cc (.mix prec-m QuantQ4_K. NarrowVerify8Bk128W4Schedule. SwiGluEpilogue. PairedKVerifyMatrixOp.)
               bn: 16 custom-tag: "bk128"))
           (list Fp16HighThroughput. Fp32ZeroUlp.))
      ;; Single-pass 8-warp (`256t`, `19,008 B` SRAM) wide-output `BN=32, BK=128`
      ;; `Fp32ZeroUlp` dual-weight `Q4_K` SwiGLU verify tile (`FastCoalescerWideBk128AndIndCacheCloneLaw.lean`):
      ;; eliminates both `BN <= 16` activation-reread fragmentation and `BK=64` superblock header rereads.
      (list
        (.cc (.mix Fp32ZeroUlp. QuantQ4_K. NarrowVerify8Bk128W8Schedule. SwiGluEpilogue. PairedKVerifyMatrixOp.)
          bn: 32 custom-tag: "bk128_bn32")))))

(def +paired-k-shortlist-op-catalog+
  (list
    (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify8Pad4Schedule.  ClosedSetShortlistEpilogue. PairedKVerifyMatrixOp.)
    (.mix Fp16HighThroughput. QuantQ6_K. NarrowVerify8Pad4Schedule.  ClosedSetShortlistEpilogue. PairedKVerifyMatrixOp.)
    (.mix Fp16HighThroughput. QuantQ4_0. NarrowVerify16Pad4Schedule. ClosedSetShortlistEpilogue. PairedKVerifyMatrixOp.)
    (.mix Fp16HighThroughput. QuantQ6_K. NarrowVerify16Pad4Schedule. ClosedSetShortlistEpilogue. PairedKVerifyMatrixOp.)))

(def (%mix-mega-catalog ep quants)
  (apply append
    (map (lambda (q)
           (map (lambda (prec-m)
                  (.mix prec-m q MegaPrefill64Schedule. ep PairedKMegaMatrixOp.))
                (list Fp16HighThroughput. Fp32ZeroUlp.)))
         quants)))

(def (%mix-moe-mega-catalog ep kind pso-pfx quants)
  (apply append
    (map (lambda (q)
           (map (lambda (prec-m)
                  (let* ((tag (if (eq? (.@ prec-m accum-prec) 'fp16-high-throughput) "f16" "f32"))
                         (nm  (string-append pso-pfx tag "_" (.@ q qname))))
                    (.cc (.mix prec-m q MegaPrefill64Schedule. ep PairedKMegaMatrixOp.)
                      op-kind: kind pso-name: nm)))
                (list Fp16HighThroughput. Fp32ZeroUlp.)))
         quants)))

(def +paired-k-mega-op-catalog+
  (append
    (%mix-mega-catalog LinearStoreEpilogue.
      (list QuantQ4_0. QuantQ5_0. QuantQ8_0. QuantQ4_K. QuantQ5_K. QuantQ6_K.))
    (%mix-mega-catalog SwiGluEpilogue.
      (list QuantQ4_0. QuantQ8_0. QuantQ4_K.))
    (%mix-moe-mega-catalog SwiGluEpilogue.      'moe-gate-up "mg_moe_gu_pk_" (list QuantQ4_0. QuantIQ4_XS.))
    (%mix-moe-mega-catalog LinearStoreEpilogue. 'moe-down    "mg_moe_dn_pk_" (list QuantQ4_0. QuantQ4_K.))))

(def (%mix-zshift-catalog ep kind pso-pfx q bm-bn-specs)
  (let lp ((xs bm-bn-specs) (prev 0) (acc '()))
    (if (null? xs)
      (reverse acc)
      (let* ((bm-v (caar xs)) (bn-v (cdar xs)) (lo-v (fx+ prev 1))
             (dt   (.@ q dtype-sym))
             (sx-q4k? (and (eq? dt 'q4_k)
                           (or (and (eq? kind 'linear) (fx>= bm-v 4))
                               (and (eq? kind 'gated-linear-unit) (fx= bm-v 4)))))
             (ws-v (cond
                     ((and (eq? dt 'q4_0) (fx>= bm-v 4) (or (fx>= bn-v 8) (eq? kind 'gated-linear-unit))) 4)
                     ((and (eq? dt 'q6_k) (memq kind '(linear lm-head shared-expert-down))) 4)
                     ((and (eq? dt 'q4_k) (eq? kind 'shared-expert-down)) 4)
                     ((and (eq? dt 'q4_k) (memq kind '(linear gated-linear-unit)) (fx>= bm-v 2)) 4)
                     ((and (eq? dt 'q5_0) (eq? kind 'linear) (fx>= bm-v 2)) 4)
                     (else 2)))
             (nm-v (string-append pso-pfx (.@ q qname) "_m" (number->string bm-v)))
             (op   (.cc (.mix Fp32ZeroUlp. q HoistedGemv1Schedule. ep ZeroShiftHoistedGemvOp.)
                     op-kind: kind bm: bm-v bn: bn-v warps: ws-v
                     bk: (if sx-q4k? 256 (.@ HoistedGemv1Schedule. bk))
                     requires-half-staging?: sx-q4k?
                     min-batch: lo-v max-batch: bm-v pso-name: nm-v)))
        (lp (cdr xs) bm-v (cons op acc))))))

(def +zshift-hoisted-op-catalog+
  (append
    (%mix-zshift-catalog LinearStoreEpilogue. 'linear               "mg_qmm_zshift_"     QuantQ4_0. '((1 . 4) (2 . 8) (4 . 8)))
    (%mix-zshift-catalog SwiGluEpilogue.      'gated-linear-unit    "mg_glu_zshift_"     QuantQ4_0. '((1 . 4) (2 . 4) (4 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'linear               "mg_qmm_zshift_"     QuantQ4_K. '((1 . 4) (2 . 8) (4 . 8) (8 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'linear               "mg_qmm_zshift_"     QuantQ5_0. '((1 . 4) (2 . 4)))
    (%mix-zshift-catalog SwiGluEpilogue.      'gated-linear-unit    "mg_glu_zshift_"     QuantQ4_K. '((1 . 4) (2 . 4) (4 . 4) (8 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'shared-expert-down   "mg_shexp_down_zshift_" QuantQ4_K. '((1 . 4) (2 . 4) (4 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'linear               "mg_qmm_zshift_"        QuantQ6_K. '((1 . 4) (2 . 4) (4 . 4) (8 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'shared-expert-down   "mg_shexp_down_zshift_" QuantQ6_K. '((1 . 4) (2 . 4) (4 . 4)))
    (%mix-zshift-catalog WarpArgmaxEpilogue.  'lm-head              "mg_lmhead_zshift_"  QuantQ6_K. '((1 . 16) (2 . 8) (4 . 8) (8 . 4)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'hyperconnection-down "mg_hc_down_zshift_" QuantQ8_0. '((1 . 2) (2 . 2) (4 . 2) (8 . 2)))
    (%mix-zshift-catalog LinearStoreEpilogue. 'hyperconnection-up   "mg_hc_up_zshift_"   QuantQ6_K. '((1 . 4) (2 . 4) (4 . 4) (8 . 2)))
    (%mix-zshift-catalog WarpArgmaxEpilogue.  'lm-head              "mg_lmhead_zshift_"  QuantQ4_0. '((1 . 8) (2 . 8) (4 . 8)))))

(def (tile-op-catalog-descriptors catalog) => :list
  (map (lambda (op) (.call op .to-descriptor)) catalog))

(def (emit-tile-op-catalog-ast catalog (L MetalTileLowering.)) => :list
  (map (lambda (op) (.call op .emit-ast L)) catalog))
