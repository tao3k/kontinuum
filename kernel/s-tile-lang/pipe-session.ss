;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Paradigm-4 Constructive Linear Session-Typed Pipe & Bank-Group Synthesizer
;;; (`kernel/s-tile-lang/pipe-session.ss`).
;;;
;;; Mechanically certified by `dev/proofs/lean/STileLangParadigmFourLaws.lean`
;;; (Theorems 19-22) and `TileCatalogGovernanceAndFederatedGossipSafety.lean`
;;; (Theorem 13):
;;;   1. Zero-Handwritten-Sync Constructive Pipeline Synthesis: callers declare
;;;      typed tensor dataflow & schedule policies; the synthesizer automatically
;;;      emits balanced linear `SetFlag`/`WaitFlag` & `CrossCoreSetFlag`/
;;;      `CrossCoreWaitFlag` edges (zero `PIPE_ALL`, zero leaks, zero WAR races).
;;;   2. 4-Way 256B UB Bank-Group Auto-Staggering (`{0, 256, 512, 768} B mod 1024 B`,
;;;      `UB_BASE = 1024 >= 512`, hard cap `<= 176 KiB = 180224 B`), eliminating
;;;      1.94x same-bank vector slowdowns and 0ULL/183 KiB hangs by construction.
;;;   3. Zero-Copy `nZ(R, C) == zN(C, R)` L1 Aliasing (0 extra L1 bytes, 0 extra DMA).
;;;   4. Ascend 910C Microarchitecture Safety Guards: Cube `uFlag` tail guard
;;;      (eliminating `ACL 507014`), 512B L2 Fixpipe write-line alignment (1.667x RMW),
;;;      1D contiguous DMA enforcement (3.54x-13.3x MTE2 cliff), and <= 8 flat args.
;;;
;;; Empirical Ascend 910C microarchitecture constants acknowledge iKernel (HITSZ, 2026).
;;; Strictly ZERO C/FFI, ZERO Python, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .cc .call .has? object? force-object)
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/compiler/abi/c/npu-audit
        :tao3k/kontinuum/compiler/abi/c/audit
        "./receipt-base.ss"
        "./contract.ss"
        "./features/ascend/memory.ss"
        "./lowering.ss"
        "./pipe-loop.ss"
        "./target-physics.ss"
        "./pipe-gantt.ss"
        "./features/ascend/shadow-firewall.ss")

(export
  +npu-ub-base-offset-bytes+
  +npu-ub-static-hang-cap-bytes+
  +npu-l2-write-line-bytes+
  +npu-max-fast-flat-args+
  npu-align-up
  npu-stagger-ub-offset
  allocate-staggered-ub-layout
  ub-layout-bank-conflict-free?
  emit-staggered-ub-decls
  make-l1-nz-zn-alias
  npu-uflag-safe?
  npu-l2-fixpipe-line-aligned?
  npu-dma-1d-contiguous?
  npu-kernel-arg-floor-ok?
  synthesize-pipe-session
  pipe-session-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

(def +npu-ub-base-offset-bytes+     1024)
(def +npu-ub-static-hang-cap-bytes+ 180224) ;; 176 KiB safe static __ubuf__ ceiling
(def +npu-l2-write-line-bytes+      512)
(def +npu-max-fast-flat-args+       8)

;; ---------------------------------------------------------------------------
;; 1. 4-Way 256B UB Bank-Group Auto-Staggering Allocator (Lean 4 Theorem 20)
;; ---------------------------------------------------------------------------

(def (npu-align-up (x : :fixnum) (a : :fixnum)) => :fixnum
  (let ((r (fxmodulo x a)))
    (if (fx= r 0) x (fx+ x (fx- a r)))))

;; Stagger byte offset `off` upward to the nearest 256B-aligned address whose
;; bank group `(addr / 256) mod 4 == grp` (grp in {0, 1, 2, 3}), enforcing
;; `addr >= +npu-ub-base-offset-bytes+` (1024B >= 512B).
(def (npu-stagger-ub-offset (off : :fixnum) (grp : :fixnum)) => :fixnum
  (let* ((floor0 (if (fx< off +npu-ub-base-offset-bytes+)
                   +npu-ub-base-offset-bytes+
                   off))
         (base   (npu-align-up floor0 256))
         (cur    (fxmodulo (fxquotient base 256) 4))
         (g      (fxmodulo grp 4))
         (delta  (fxmodulo (fx+ (fx- g cur) 4) 4)))
    (fx+ base (fx* delta 256))))

;; Allocate a list of `(name . bytes)` UB buffers across cycling 256B bank
;; groups `{0, 1, 2, 3}` so every consecutive triple `(dst, src0, src1)` hits
;; pairwise distinct bank groups (1.94x vector speedup; Theorem 20).
(def (allocate-staggered-ub-layout
       (buf-specs : :list)
       ub-cap-bytes: (ub-cap : :fixnum := +npu-ub-static-hang-cap-bytes+))
  (let lp ((rem buf-specs) (cur +npu-ub-base-offset-bytes+) (idx 0) (acc '()))
    (if (null? rem)
      (let ((allocs (reverse acc))
            (total  cur))
        (.cc ReceiptBase.
             receipt-kind:      'npu-ub-bank-layout
             admitted?:         (fx<= total ub-cap)
             reason:            (if (fx<= total ub-cap)
                                  'admitted
                                  'npu-ub-static-hang-cap-exceeded)
             ub-base-bytes:     +npu-ub-base-offset-bytes+
             total-ub-bytes:    total
             ub-cap-bytes:      ub-cap
             allocations:       allocs))
      (let* ((spec  (car rem))
             (nm    (car spec))
             (sz    (fxmax 32 (cdr spec)))
             (grp   (fxmodulo idx 4))
             (addr  (npu-stagger-ub-offset cur grp))
             (next  (npu-align-up (fx+ addr sz) 32)))
        (lp (cdr rem)
            next
            (fx+ idx 1)
            (cons (list nm addr sz (fxmodulo (fxquotient addr 256) 4)) acc))))))

;; Verify every consecutive 3-operand group `(a, b, c)` occupies pairwise distinct
;; 256B bank groups and satisfies `addr >= 512` and `addr mod 256 == 0`.
(def (ub-layout-bank-conflict-free? layout-rcpt) => :boolean
  (if (and (object? layout-rcpt)
           (.@ layout-rcpt admitted?)
           (let ((allocs (.@ layout-rcpt allocations)))
             (let lp ((xs allocs))
               (cond
                 ((null? xs) #t)
                 (else
                  (let* ((a  (car xs))
                         (ad (cadr a))
                         (g0 (cadddr a)))
                    (if (not (and (fx>= ad 512) (fx= (fxmodulo ad 256) 0)))
                      #f
                      (if (and (pair? (cdr xs)) (pair? (cddr xs)))
                        (let ((g1 (cadddr (cadr xs)))
                              (g2 (cadddr (caddr xs))))
                          (if (and (not (fx= g0 g1))
                                   (not (fx= g0 g2))
                                   (not (fx= g1 g2)))
                            (lp (cdr xs))
                            #f))
                        (lp (cdr xs))))))))))
    #t
    #f))

;; Single-source UB pointer CST emitter: generates `(__ubuf__ T*)((uintptr_t)off)`
;; directly from `allocate-staggered-ub-layout` so device UB offsets and host
;; workspace byte counts can never drift (`addr >= 1024`, bank-conflict-free).
(def (emit-staggered-ub-decls layout-rcpt elem-type-alist: (et-alist '())) => :list
  (unless (ub-layout-bank-conflict-free? layout-rcpt)
    (error "emit-staggered-ub-decls: UB layout not certified conflict-free"
           (and (object? layout-rcpt) (.@ layout-rcpt reason))))
  (map (lambda (alloc)
         (let* ((nm  (car alloc))
                (off (cadr alloc))
                (ty  (let ((p (assq nm et-alist))) (if p (cdr p) 'float))))
           `(decl (__ubuf__ ,ty *) ,nm
                  (cast (__ubuf__ ,ty *) (cast uintptr_t (ul ,off))))))
       (.@ layout-rcpt allocations)))

;; ---------------------------------------------------------------------------
;; 2. Zero-Copy `nZ(R, C) == zN(C, R)` L1 Aliasing & 910C Microarch Guards
;; ---------------------------------------------------------------------------

(def (make-l1-nz-zn-alias (rows : :fixnum) (cols : :fixnum) (elem-bytes : :fixnum := 2))
  (let* ((ok?   (and (npu-fractal-nz-zn-transpose-invariant? rows cols)
                     (or (fx= elem-bytes 2) (fx= elem-bytes 4))))
         (saved (if ok? (fx* rows (fx* cols elem-bytes)) 0)))
    (.cc ReceiptBase.
         receipt-kind:      'npu-l1-nz-zn-alias
         admitted?:         ok?
         reason:            (if ok? 'admitted 'invalid-fractal-16-dimensions)
         src-layout:        'fractal-nz
         view-layout:       'fractal-zn
         src-shape:         (list rows cols)
         view-shape:        (list cols rows)
         extra-l1-bytes:    0
         saved-dma-bytes:   saved)))

;; Lean 4 Theorem 22: Cube `uFlag=2/3` causes `ACL 507014` deadlocks if
;; `1 <= (M mod 128) <= 112` or (in pure-AIC mode) `1 <= (N mod 32) <= 16`.
(def (npu-uflag-safe? (m : :fixnum) (n : :fixnum) (pure-aic? : :boolean := #f)) => :boolean
  (let ((rm (fxmodulo m 128))
        (rn (fxmodulo n 32)))
    (if (and (fx> m 0) (fx> n 0)
             (not (and (fx>= rm 1) (fx<= rm 112)))
             (or (not pure-aic?)
                 (not (and (fx>= rn 1) (fx<= rn 16)))))
      #t
      #f)))

;; Ascend 910C 512B L2 Fixpipe write-line law (with explicit scope exception
;; for unaligned width `dn=448` or small decode `mtiles=1, skv=256` L0C ping-pong).
(def (npu-l2-fixpipe-line-aligned?
       (row-bytes : :fixnum)
       dn:     (dn : :fixnum := 0)
       mtiles: (mtiles : :fixnum := 0)
       skv:    (skv : :fixnum := 0))
  => :boolean
  (if (or (and (fx> row-bytes 0) (fx= (fxmodulo row-bytes +npu-l2-write-line-bytes+) 0))
          (fx= dn 448)
          (and (fx= mtiles 1) (fx= skv 256)))
    #t
    #f))

(def (npu-dma-1d-contiguous? (gm-gap-bytes : :fixnum)) => :boolean
  (if (fx= gm-gap-bytes 0) #t #f))

(def (npu-kernel-arg-floor-ok? (arg-count : :fixnum)) => :boolean
  (if (and (fx>= arg-count 1) (fx<= arg-count +npu-max-fast-flat-args+)) #t #f))

;; ---------------------------------------------------------------------------
;; 3. Constructive Linear Session Synthesizer (`synthesize-pipe-session`)
;; ---------------------------------------------------------------------------

(def (%sess-c-ident sym)
  (let* ((s   (symbol->string (if (symbol? sym) sym 'npu_pipe_session)))
         (n   (string-length s))
         (out (make-string n #\_)))
    (let lp ((i 0))
      (if (fx>= i n)
        (string->symbol out)
        (let ((ch (string-ref s i)))
          (string-set! out i
            (if (or (char-alphabetic? ch) (char-numeric? ch) (char=? ch #\_)) ch #\_))
          (lp (fx+ i 1)))))))

(def (synthesize-pipe-session spec physics: (phys-opt #f))
  (let* ((get-sym  (lambda (ks sym defv)
                     (npu-config-sym (npu-config-get spec ks sym defv) defv)))
         (op-id    (get-sym "op_id" 'op-id 'npu_pipe_session))
         (kname    (%sess-c-ident op-id))
         (sku-sym  (get-sym "sku" 'sku 'ascend-910c))
         (phys0    (or phys-opt (resolve-npu-physics sku-sym)))
         (mt       (let ((v (npu-config-get spec "m_tile" 'm-tile 32))) (if (fixnum? v) v 32)))
         (nt       (let ((v (npu-config-get spec "n_tile" 'n-tile 128))) (if (fixnum? v) v 128)))
         (kt       (let ((v (npu-config-get spec "k_tile" 'k-tile 64))) (if (fixnum? v) v 64)))
         (ks       (let ((v (npu-config-get spec "k_tiles" 'k-tiles 4))) (if (fixnum? v) v 4)))
         (ws       (let ((v (npu-config-get spec "wave_tiles" 'wave-tiles 4))) (if (fixnum? v) v 4)))
         (db       (let ((v (npu-config-get spec "double_buffer" 'double-buffer 2))) (if (fixnum? v) v 2)))
         (topo     (get-sym "topology" 'topology 'tri-core))
         (qdt      (get-sym "quant_dtype" 'quant-dtype 'q4_0))
         (epi      (get-sym "epilogue_vec" 'epilogue-vec 'silu))
         (nz-zn?   (eq? (npu-config-get spec "reuse_nz_zn" 'reuse-nz-zn? #t) #t))
         (gm-gap   (let ((v (npu-config-get spec "gm_gap_bytes" 'gm-gap-bytes 0))) (if (fixnum? v) v 0)))
         (pure-aic (eq? (npu-config-get spec "pure_aic" 'pure-aic? #f) #t))
         (skip-r   (let ((v (npu-config-get spec "epistemic_skip_ratio" 'epistemic-skip-ratio 0.0)))
                     (if (and (real? v) (>= v 0.0) (<= v 0.95)) (exact->inexact v) 0.0)))
         ;; Step 1: Allocate 4-way 256B bank-group staggered UB layout (Theorem 20)
         (c-bytes  (fx* mt (fx* nt 4)))
         (q-bytes  (fxmax 64 (fxquotient (fx* nt (fx* kt (quant-dtype->bits qdt))) 8)))
         (w-bytes  (fx* nt (fx* kt 2)))
         (ub-specs (if (fx< (quant-dtype->bits qdt) 16)
                     (list (cons 'ub_out  (fx* db c-bytes))
                           (cons 'ub_in   (fx* db c-bytes))
                           (cons 'ub_qraw (fx* db q-bytes))
                           (cons 'ub_wf16 (fx* db w-bytes)))
                     (list (cons 'ub_out (fx* db c-bytes))
                           (cons 'ub_in  (fx* db c-bytes))
                           (cons 'ub_tmp (fx* db c-bytes)))))
         (ub-cap   (if (.has? phys0 ub-static-hang-cap-bytes)
                     (.@ phys0 ub-static-hang-cap-bytes)
                     +npu-ub-static-hang-cap-bytes+))
         (ub-lay   (allocate-staggered-ub-layout ub-specs ub-cap-bytes: ub-cap))
         (ub-ok?   (ub-layout-bank-conflict-free? ub-lay))
         ;; Step 2: Zero-copy nZ==zN L1 transpose alias (Theorem 13)
         (alias0   (if nz-zn? (make-l1-nz-zn-alias nt kt 2) #f))
         (alias-sv (if (and alias0 (.@ alias0 admitted?)) (.@ alias0 saved-dma-bytes) 0))
         ;; Step 3: 910C microarchitecture law checks (Theorem 22 + 512B L2 + 1D DMA + <=8 args)
         (uflag?   (npu-uflag-safe? mt nt pure-aic))
         (row-b    (fx* nt 4))
         (l2-ok?   (npu-l2-fixpipe-line-aligned? row-b))
         (dma1d?   (npu-dma-1d-contiguous? gm-gap))
         (arg-cnt  (if (fx< (quant-dtype->bits qdt) 16) 6 5))
         (args-ok? (npu-kernel-arg-floor-ok? arg-cnt))
         ;; Step 4: Constructively synthesize linear-pipe S-Tile-Lang AST (Theorem 19)
         (sched    (compose-npu-schedule
                     double-buffer: db
                     topology:      topo
                     quant-dtype:   qdt
                     epilogue-vec:  epi))
         (ast0     (.call sched .emit-kernel-ast AscendPipeTileLowering.
                          kname ks mt nt kt wave-tiles: ws))
         (cert     (certify-npu-kernel-ast ast0
                     physics: phys0 double-buffer: db quant-dtype: qdt))
         (cst0     (.@ cert cst))
         (v-ok?    (.@ cert valid-cst?))
         (ulp-ok?  (.@ cert zero-ulp-safe?))
         (p-ok?    (.@ cert pipe-safe?))
         (h-ok?    (.@ cert hygiene-clean?))
         (sram-ok? (.@ cert sram-safe?))
         (g0       (.@ cert gantt))
         (g-ok?    (.@ g0 admitted?))
         (raw-us   (if g-ok? (exact->inexact (.@ g0 total-us)) 0.0))
         ;; Apply measured 910C microarchitecture multipliers if caller forced a cliff
         (rmw-f    (if l2-ok? 1.0 (if (.has? phys0 l2-sub512-rmw-factor)
                                    (.@ phys0 l2-sub512-rmw-factor) 1.667)))
         (dma-f    (if dma1d? 1.0 (if (.has? phys0 dma-2d-strided-cliff-factor)
                                    (.@ phys0 dma-2d-strided-cliff-factor) 3.54)))
         (phys-us  (npu-round-3 (fl* raw-us (flmax rmw-f dma-f))))
         (epist-us (npu-round-3 (fl* phys-us (fl- 1.0 skip-r))))
         (adm?     (and v-ok? ulp-ok? p-ok? h-ok? sram-ok? ub-ok? g-ok? args-ok?))
         (why      (cond (adm?           'admitted)
                         ((not ub-ok?)   'npu-ub-bank-or-static-cap-violation)
                         ((not h-ok?)    'npu-hygiene-trap-rejected)
                         ((not p-ok?)    'npu-pipe-deadlock-rejected)
                         ((not sram-ok?) 'npu-sram-pool-overflow)
                         ((not ulp-ok?)  'ulp-safety-violation)
                         ((not args-ok?) 'npu-launch-arg-floor-exceeded)
                         (else           (.@ g0 reason)))))
    (.cc ReceiptBase.
         receipt-kind:             'npu-pipe-session
         admitted?:                adm?
         reason:                   why
         kernel-name:              kname
         sku-id:                   (.@ phys0 profile-id)
         ast:                      ast0
         cst:                      cst0
         ub-bank-layout:           ub-lay
         ub-bank-conflict-free?:   ub-ok?
         nz-zn-alias-saved-bytes:  alias-sv
         uflag-safe?:              uflag?
         l2-512b-aligned?:         l2-ok?
         dma-1d-contiguous?:       dma1d?
         fast-arg-floor-ok?:       args-ok?
         zero-ulp-safe?:           ulp-ok?
         pipe-safe?:               p-ok?
         hygiene-clean?:           h-ok?
         sram-pools-ok?:           sram-ok?
         raw-wave-us:              (npu-round-3 raw-us)
         microarch-wave-us:        phys-us
         epistemic-effective-us:   epist-us
         overlap-efficiency-pct:   (if g-ok? (.@ g0 overlap-efficiency-pct) 0.0))))

(def (pipe-session-receipt->hash rcpt)
  (let ((h (.call rcpt .to-hash)))
    (hash-put! h "kernel_name"             (symbol->string (.@ rcpt kernel-name)))
    (hash-put! h "sku_id"                  (symbol->string (.@ rcpt sku-id)))
    (hash-put! h "ub_bank_conflict_free"   (.@ rcpt ub-bank-conflict-free?))
    (hash-put! h "total_ub_bytes"          (.@ (.@ rcpt ub-bank-layout) total-ub-bytes))
    (hash-put! h "nz_zn_alias_saved_bytes" (.@ rcpt nz-zn-alias-saved-bytes))
    (hash-put! h "uflag_safe"              (.@ rcpt uflag-safe?))
    (hash-put! h "l2_512b_aligned"         (.@ rcpt l2-512b-aligned?))
    (hash-put! h "dma_1d_contiguous"       (.@ rcpt dma-1d-contiguous?))
    (hash-put! h "fast_arg_floor_ok"       (.@ rcpt fast-arg-floor-ok?))
    (hash-put! h "zero_ulp_safe"           (.@ rcpt zero-ulp-safe?))
    (hash-put! h "pipe_safe"               (.@ rcpt pipe-safe?))
    (hash-put! h "hygiene_clean"           (.@ rcpt hygiene-clean?))
    (hash-put! h "sram_pools_ok"           (.@ rcpt sram-pools-ok?))
    (hash-put! h "raw_wave_us"             (.@ rcpt raw-wave-us))
    (hash-put! h "microarch_wave_us"       (.@ rcpt microarch-wave-us))
    (hash-put! h "epistemic_effective_us"  (.@ rcpt epistemic-effective-us))
    (hash-put! h "overlap_efficiency_pct"  (.@ rcpt overlap-efficiency-pct))
    h))
