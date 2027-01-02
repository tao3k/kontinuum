;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Homoiconic Metal 3 MSL Staging, Real-Data Quantized/FP32 Tensor Seeding &
;;; Blind 256B GPU Tape Timing Adapter (`kernel/tile-crucible/hardware-timing.ss`).

(import :std/sync/atomic
        :std/sync/concurrent
        (only-in :clan/poo/object .def .o .@ .call .cc .has? object? force-object)
        (only-in :clan/poo/type define-type Type. Function. Record Symbol String Bool Or Exactly element?)
        (only-in :clan/poo/number Integer)
        :tao3k/kontinuum/std/contracts/types
        (only-in :tao3k/kontinuum/std/ops/completion-gate
                 make-completion-fifo-gate
                 call-with-completion-fifo-gate)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u16-le! u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/stratified-quant f32->f16-rn)
        :tao3k/kontinuum/compiler/abi/c/tree
        :tao3k/kontinuum/compiler/abi/c/audit
        :tao3k/kontinuum/compiler/abi/c-ast
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/graph-base-quant
        :tao3k/kontinuum/kernel/tile-pipeline/features/tile-op-lattice/tile-op-prototypes
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        (only-in :tao3k/kontinuum/std/contracts/gpu-tape-capability
                 gpu-cap-is-healthy
                 gpu-cap-compile-pso!
                 gpu-cap-buf-alloc!
                 gpu-cap-buf-free!
                 gpu-cap-buf-xfer!
                 gpu-cap-cb-dispatch-batch!)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port))

(export
  MetalTimingFallbackPolicySymbol
  U32VectorObjType
  U8VectorObjType
  GpuTapeActuatorContract
  MetalTimerStatsContract
  seed-real-quant-weights-u8
  seed-real-f32-tensor-u8
  seed-real-rope-table-u8
  seed-real-u32-indices-u8
  audit-f32-output-buffer-u8
  MetalTapeActuator.
  make-deterministic-mock-tape-actuator
  stage-tile-op-metal-msl
  pack-tile-op-dispatch-words!
  make-metal-crucible-measure-fn
  hardware-timing-dtype-known?
  hardware-timing-op-family-supported?
  hardware-timing-sealed?)

(declare (block) (standard-bindings) (extended-bindings))

;; Load-time immutable O(1) eq-hash registries for zero-allocation dispatch checks.
(def +quant-seed-dtype-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'q4_0 #t)
    (hash-put! ht 'q8_0 #t)
    (hash-put! ht 'q2_lm64 #t)
    (hash-put! ht 'fp16 #t)
    ht))

(def +cow-op-family-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'recurrent-gdn #t)
    (hash-put! ht 'epistemic-super-attention #t)
    ht))

(def +supported-hw-op-family-set+
  (let ((ht (make-hash-table-eq)))
    (hash-put! ht 'paired-k-verify #t)
    (hash-put! ht 'recurrent-gdn #t)
    (hash-put! ht 'epistemic-super-attention #t)
    ht))

(def (hardware-timing-dtype-known? sym) => :boolean
  (if (and (symbol? sym) (hash-ref +quant-seed-dtype-set+ sym #f)) #t #f))

(def (hardware-timing-op-family-supported? sym) => :boolean
  (if (and (symbol? sym) (hash-ref +supported-hw-op-family-set+ sym #f)) #t #f))

;; ---------------------------------------------------------------------------
;; 1. Symbolic Policies & Composable `Record` Contracts (ZERO `Any`)
;; ---------------------------------------------------------------------------

(define-type MetalTimingFallbackPolicySymbol
  (Or (Exactly 'pareto-model-when-unavailable)
      (Exactly 'require-hardware)))

(define-type (U32VectorObjType @ Type.)
  identity: 'tile-crucible/u32vector-obj
  .element?: u32vector?)

(define-type (U8VectorObjType @ Type.)
  identity: 'tile-crucible/u8vector-obj
  .element?: u8vector?)

(define-type GpuTapeActuatorContract
  (.cc (Record actuator-id:   [Symbol]
               is-healthy:    [(.cc Function. inputs: [] outputs: [Integer])]
               compile-pso!:  [(.cc Function. inputs: [String String] outputs: [Integer])]
               buf-alloc!:    [(.cc Function. inputs: [Integer] outputs: [Integer])]
               buf-free!:     [(.cc Function. inputs: [Integer] outputs: [Integer]) optional: #t]
               buf-xfer!:     [(.cc Function. inputs: [Integer Integer U8VectorObjType Integer Integer]
                                              outputs: [Integer])]
               dispatch-ns!:  [(.cc Function. inputs: [U32VectorObjType Integer Integer]
                                              outputs: [Integer])])
       identity: 'kontinuum.kernel.tile-crucible.gpu-tape-actuator))

(define-type MetalTimerStatsContract
  (.cc (Record actuator-id:         [Symbol]
               hardware-healthy?:   [Bool]
               compiled-psos:       [NonNegativeInt]
               allocated-buffers:   [NonNegativeInt]
               uploaded-bytes:      [NonNegativeInt]
               verified-readbacks:  [NonNegativeInt]
               hardware-dispatches: [NonNegativeInt]
               fallback-dispatches: [NonNegativeInt]
               last-msl-bytes:      [NonNegativeInt]
               last-rotation-slots: [NonNegativeInt])
       identity: 'kontinuum.kernel.tile-crucible.metal-timer-stats))

;; ---------------------------------------------------------------------------
;; 2. Real-Data Quantized / IEEE-754 FP32 Tensor Seeders & Readback Auditor
;; ---------------------------------------------------------------------------

(def (%splitmix32 (state : :integer)) => :fixnum
  (let* ((z1 (bitwise-and (+ state #x9E3779B9) #xFFFFFFFF))
         (z2 (bitwise-and (* (bitwise-xor z1 (arithmetic-shift z1 -16)) #x85EBCA6B) #xFFFFFFFF))
         (z3 (bitwise-and (* (bitwise-xor z2 (arithmetic-shift z2 -13)) #xC2B2AE35) #xFFFFFFFF)))
    (bitwise-and (bitwise-xor z3 (arithmetic-shift z3 -16)) #x7FFFFFFF)))

(def (%u8-get-u32-le (buf : :u8vector) (off : :fixnum)) => :integer
  (+ (u8vector-ref buf off)
     (arithmetic-shift (u8vector-ref buf (fx+ off 1)) 8)
     (arithmetic-shift (u8vector-ref buf (fx+ off 2)) 16)
     (arithmetic-shift (u8vector-ref buf (fx+ off 3)) 24)))

(def (seed-real-quant-weights-u8 (dtype-sym : :symbol)
                                 (byte-len : :fixnum)
                                 (seed : :integer := #x517CC1B7))
  => :u8vector
  (let* ((n   (fxmax 64 byte-len))
         (buf (make-u8vector n 0)))
    (case dtype-sym
      ((q4_0)
       (let lp ((off 0) (st seed) (blk 0))
         (if (fx> (fx+ off 18) n)
           (begin
             (let tail ((i off))
               (when (fx< i n) (u8vector-set! buf i #x96) (tail (fx+ i 1))))
             buf)
           (let* ((s1   (%splitmix32 st))
                  (sc16 (f32->f16-rn (+ 0.035 (* 0.012 (exact->inexact (fxmodulo blk 11)))))))
             (u8-put-u16-le! buf off sc16)
             (let q-lp ((j 0) (cur s1))
               (when (fx< j 16)
                 (let* ((nx (%splitmix32 cur))
                        (lo (fx+ 1 (fxmodulo nx 14)))
                        (hi (fx+ 1 (fxmodulo (fxquotient nx 17) 14))))
                   (u8vector-set! buf (fx+ off 2 j) (fxior lo (fxarithmetic-shift-left hi 4)))
                   (q-lp (fx+ j 1) nx))))
             (lp (fx+ off 18) s1 (fx+ blk 1))))))
      ((q8_0)
       (let lp ((off 0) (st seed) (blk 0))
         (if (fx> (fx+ off 34) n)
           (begin
             (let tail ((i off))
               (when (fx< i n) (u8vector-set! buf i #x15) (tail (fx+ i 1))))
             buf)
           (let* ((s1   (%splitmix32 st))
                  (sc16 (f32->f16-rn (+ 0.018 (* 0.005 (exact->inexact (fxmodulo blk 13)))))))
             (u8-put-u16-le! buf off sc16)
             (let q-lp ((j 0) (cur s1))
               (when (fx< j 32)
                 (let* ((nx (%splitmix32 cur))
                        (sv (fx- (fxmodulo nx 127) 63))
                        (ub (fxand (if (fx= sv 0) 7 sv) #xFF)))
                   (u8vector-set! buf (fx+ off 2 j) ub)
                   (q-lp (fx+ j 1) nx))))
             (lp (fx+ off 34) s1 (fx+ blk 1))))))
      ((q2_lm64)
       (let lp ((off 0) (st seed) (blk 0))
         (if (fx> (fx+ off 18) n)
           (begin
             (let tail ((i off))
               (when (fx< i n) (u8vector-set! buf i #x6B) (tail (fx+ i 1))))
             buf)
           (let* ((s1   (%splitmix32 st))
                  (sc16 (f32->f16-rn (+ 0.025 (* 0.008 (exact->inexact (fxmodulo blk 17)))))))
             (u8-put-u16-le! buf off sc16)
             (let q-lp ((j 0) (cur s1))
               (when (fx< j 16)
                 (let* ((nx (%splitmix32 cur))
                        (bp (fxior 1 (fxand nx #xFD))))
                   (u8vector-set! buf (fx+ off 2 j) bp)
                   (q-lp (fx+ j 1) nx))))
             (lp (fx+ off 18) s1 (fx+ blk 1))))))
      (else
       (let lp ((off 0) (st seed))
         (if (fx> (fx+ off 2) n)
           buf
           (let* ((nx   (%splitmix32 st))
                  (val  (+ 0.04 (* 0.015 (exact->inexact (fx- (fxmodulo nx 29) 14)))))
                  (fp16 (f32->f16-rn (if (< (abs val) 0.005) 0.045 val))))
             (u8-put-u16-le! buf off fp16)
             (lp (fx+ off 2) nx))))))))

(def (seed-real-f32-tensor-u8 (elem-count : :fixnum)
                              amplitude:      (amp 0.75)
                              positive-only?: (pos-only? #f)
                              seed:           (seed #x243F6A88))
  => :u8vector
  (unless (and (real? amp)
               (let ((fa (exact->inexact amp)))
                 (and (not (flnan? fa)) (not (flinfinite? fa)) (fl> fa 0.0))))
    (error "seed-real-f32-tensor-u8: amplitude must be a positive finite real" amp))
  (let* ((cnt (fxmax 16 elem-count))
         (buf (make-u8vector (fx* cnt 4) 0))
         (a   (exact->inexact amp)))
    (let lp ((i 0) (st seed))
      (if (fx>= i cnt)
        buf
        (let* ((nx   (%splitmix32 st))
               (unit (fl/ (exact->inexact (fx+ 1 (fxmodulo nx 2047))) 2048.0))
               (val  (if pos-only?
                       (fl+ 0.75 (fl* 0.50 unit))
                       (let ((signed (fl* a (fl- (fl* 2.0 unit) 1.0))))
                         (if (fl< (flabs signed) 0.02) 0.125 signed)))))
          (u8-put-u32-le! buf (fx* i 4) (##flonum->ieee754-32 val))
          (lp (fx+ i 1) nx))))))

(def (seed-real-rope-table-u8 (elem-count : :fixnum) (is-sin? : :boolean))
  => :u8vector
  (let* ((cnt (fxmax 16 elem-count))
         (buf (make-u8vector (fx* cnt 4) 0)))
    (let lp ((i 0))
      (if (fx>= i cnt)
        buf
        (let* ((theta (fl* 0.0175 (exact->inexact (fxmodulo i 256))))
               (val   (if is-sin? (flsin theta) (flcos theta))))
          (u8-put-u32-le! buf (fx* i 4) (##flonum->ieee754-32 val))
          (lp (fx+ i 1)))))))

(def (seed-real-u32-indices-u8 (elem-count : :fixnum)
                               (modulus : :fixnum)
                               (seed : :integer := #x13198A2E))
  => :u8vector
  (let* ((cnt (fxmax 16 elem-count))
         (mod (fxmax 1 modulus))
         (buf (make-u8vector (fx* cnt 4) 0)))
    (let lp ((i 0) (st seed))
      (if (fx>= i cnt)
        buf
        (let* ((nx  (%splitmix32 st))
               (idx (fxmodulo (fx+ i (fxmodulo nx mod)) mod)))
          (u8-put-u32-le! buf (fx* i 4) idx)
          (lp (fx+ i 1) nx))))))

(def (audit-f32-output-buffer-u8 (buf : :u8vector))
  (let* ((nwords (fxquotient (u8vector-length buf) 4))
         (digest (fnv64-u8vector buf)))
    (let lp ((i 0) (nz 0) (bad 0))
      (if (fx>= i nwords)
        (values digest nz bad)
        (let* ((w   (%u8-get-u32-le buf (fx* i 4)))
               (mag (bitwise-and w #x7FFFFFFF))
               (exp (bitwise-and (arithmetic-shift w -23) #xFF)))
          (lp (fx+ i 1)
              (if (> mag 0) (fx+ nz 1) nz)
              (if (= exp #xFF) (fx+ bad 1) bad)))))))

;; ---------------------------------------------------------------------------
;; 3. Live Apple Metal Blind-Tape Actuator & Data-Aware Deterministic Mock
;; ---------------------------------------------------------------------------

(.def (MetalTapeActuator. self [])
  actuator-id:  'apple-metal-blind-tape
  is-healthy:   (lambda () (gpu-cap-is-healthy))
  compile-pso!: (lambda (msl-src fn-name) (gpu-cap-compile-pso! msl-src fn-name))
  buf-alloc!:   (lambda (nbytes) (gpu-cap-buf-alloc! nbytes))
  buf-free!:    (lambda (buf-id) (gpu-cap-buf-free! buf-id))
  buf-xfer!:    (lambda (buf-id byte-off u8-vec byte-len is-write)
                  (gpu-cap-buf-xfer! buf-id byte-off u8-vec byte-len is-write))
  dispatch-ns!: (lambda (ops-u32 n-ops iters)
                  (gpu-cap-cb-dispatch-batch! ops-u32 n-ops iters)))

(def (make-deterministic-mock-tape-actuator
       base-ns-per-dispatch:  (base-ns 18000)
       cb-commit-overhead-ns: (cb-ovh-ns 9500)
       bank-conflict-penalty: (bc-mult 1.42))
  (unless (and (fixnum? base-ns) (fx> base-ns 0))
    (error "make-deterministic-mock-tape-actuator: base-ns-per-dispatch must be positive fixnum" base-ns))
  (unless (and (fixnum? cb-ovh-ns) (fx>= cb-ovh-ns 0))
    (error "make-deterministic-mock-tape-actuator: cb-commit-overhead-ns must be non-negative fixnum" cb-ovh-ns))
  (unless (and (real? bc-mult)
               (let ((fb (exact->inexact bc-mult)))
                 (and (not (flnan? fb)) (not (flinfinite? fb)) (fl> fb 0.0))))
    (error "make-deterministic-mock-tape-actuator: bank-conflict-penalty must be positive finite real" bc-mult))
  (let ((gate      (make-completion-fifo-gate))
        (next-pso  10)
        (next-buf  100)
        (pso-meta  (make-hash-table-eq))
        (pso-dedup (make-hash-table))
        (buf-store (make-hash-table-eq)))
    (def (%fill-f32-slab! slab (seed : :integer))
      (when (u8vector? slab)
        (let ((nw (fxmin 256 (fxquotient (u8vector-length slab) 4))))
          (let lp ((i 0) (st seed))
            (when (fx< i nw)
              (let* ((nx   (%splitmix32 st))
                     (fbit (bitwise-ior #x3F000000 (bitwise-and nx #x007FFFFF))))
                (u8-put-u32-le! slab (fx* i 4) fbit)
                (lp (fx+ i 1) nx)))))))
    (def (%slab-vec bid)
      (let ((e (hash-ref buf-store bid #f)))
        (and (pair? e) (cdr e))))
    (def (%slab-len bid)
      (let ((e (hash-ref buf-store bid #f)))
        (if (pair? e) (car e) 0)))
    (def (%slab-prefix-seed bid fallback)
      (let ((v (%slab-vec bid)))
        (if (u8vector? v)
          (bitwise-and (fnv64-u8vector (subu8vector v 0 (fxmin 128 (u8vector-length v))))
                       #x7FFFFFFF)
          fallback)))
    (def (%simulate-op-write! ops-u32 w0)
      (let* ((pid  (u32vector-ref ops-u32 w0))
             (nb   (fxmin 12 (u32vector-ref ops-u32 (fx+ w0 1))))
             (nsc  (fxmin 10 (u32vector-ref ops-u32 (fx+ w0 2))))
             (b0   (if (fx>= nb 1) (u32vector-ref ops-u32 (fx+ w0 10)) -1))
             (b1   (if (fx>= nb 2) (u32vector-ref ops-u32 (fx+ w0 11)) -1))
             (b2   (if (fx>= nb 3) (u32vector-ref ops-u32 (fx+ w0 12)) -1))
             (b3   (if (fx>= nb 4) (u32vector-ref ops-u32 (fx+ w0 13)) -1))
             (b4   (if (fx>= nb 5) (u32vector-ref ops-u32 (fx+ w0 14)) -1))
             (cow? (and (fx>= nb 5) (fx= nsc 4)
                        (let ((tag (u32vector-ref ops-u32 (fx+ w0 25))))
                          (or (= tag 920) (= tag 8125))))))
        (if cow?
          ;; Stateful CoW layout (RecurrentGdn / AttentionSuper): (W=b0, X=b1, Y=b2, S_in=b3 [ro!], S_out=b4 [rw!])
          (let* ((s-w    (%slab-prefix-seed b0 #x13579BDF))
                 (s-x    (%slab-prefix-seed b1 #x2468ACE1))
                 (s-sin  (%slab-prefix-seed b3 #x55AA33CC))
                 (y-seed (bitwise-xor s-w (bitwise-xor s-x (bitwise-xor s-sin (fx* pid 2246822519)))))
                 (c-seed (bitwise-xor y-seed #x6C62272E)))
            (%fill-f32-slab! (%slab-vec b2) y-seed)
            (%fill-f32-slab! (%slab-vec b4) c-seed))
          (let* ((out-id (cond
                           ((and (fx>= nb 4) (hash-key? buf-store b3)
                                 (>= (%slab-len b3) (%slab-len b2)))
                            b3)
                           ((fx>= nb 3) b2)
                           (else b1)))
                 (s0     (%slab-prefix-seed b0 #x13579BDF))
                 (s1     (%slab-prefix-seed b1 #x2468ACE1))
                 (seed   (bitwise-xor s0 (bitwise-xor s1 (fx* pid 2654435761)))))
            (%fill-f32-slab! (%slab-vec out-id) seed)))))
    (.o actuator-id: 'deterministic-mock-metal-tape
        is-healthy:  (lambda () 1)
        compile-pso!:
          (lambda (msl-src fn-name)
            (if (or (not (string? msl-src)) (not (string? fn-name))
                    (fx= (string-length msl-src) 0) (fx= (string-length fn-name) 0))
              -1
              (call-with-completion-fifo-gate gate
                (lambda ()
                  (let* ((ck  (cons fn-name msl-src))
                         (hit (hash-get pso-dedup ck)))
                    (if (fixnum? hit)
                      hit
                      (let ((pid next-pso))
                        (set! next-pso (fx+ next-pso 1))
                        (hash-put! pso-dedup ck pid)
                        (hash-put! pso-meta pid (cons fn-name (string-length msl-src)))
                        pid)))))))
        buf-alloc!:
          (lambda (nbytes)
            (if (<= nbytes 0)
              -1
              (call-with-completion-fifo-gate gate
                (lambda ()
                  (let ((bid next-buf))
                    (set! next-buf (fx+ next-buf 1))
                    ;; Store logical capacity + bounded 64 KiB backing window so multi-regime
                    ;; mock sweeps never exhaust the Scheme heap with unused zero-padded megabytes.
                    (hash-put! buf-store bid (cons nbytes (make-u8vector (min nbytes 65536) 0)))
                    bid)))))
        buf-free!:
          (lambda (buf-id)
            (call-with-completion-fifo-gate gate
              (lambda ()
                (if (hash-key? buf-store buf-id)
                  (begin (hash-remove! buf-store buf-id) 0)
                  -1))))
        buf-xfer!:
          (lambda (buf-id byte-off u8-vec byte-len is-write)
            (if (or (not (u8vector? u8-vec))
                    (not (or (fx= is-write 0) (fx= is-write 1))))
              -1
              (call-with-completion-fifo-gate gate
                (lambda ()
                  (let ((entry (hash-ref buf-store buf-id #f)))
                    (if (or (not (pair? entry)) (< byte-off 0) (<= byte-len 0)
                            (> (+ byte-off byte-len) (car entry))
                            (> byte-len (u8vector-length u8-vec)))
                      -1
                      (let* ((slab (cdr entry))
                             (cap  (u8vector-length slab))
                             (avail (max 0 (min byte-len (- cap byte-off)))))
                        (if (fx= is-write 1)
                          (when (fx> avail 0)
                            (subu8vector-move! u8-vec 0 avail slab byte-off))
                          (begin
                            (when (fx> avail 0)
                              (subu8vector-move! slab byte-off (+ byte-off avail) u8-vec 0))
                            (let lp-z ((i avail))
                              (when (fx< i byte-len)
                                (u8vector-set! u8-vec i 0)
                                (lp-z (fx+ i 1))))))
                        1)))))))
        dispatch-ns!:
          (lambda (ops-u32 n-ops iters)
            (if (or (<= n-ops 0) (<= iters 0)
                    (fx< (u32vector-length ops-u32) (fx* n-ops 32)))
              0
              (call-with-completion-fifo-gate gate
                (lambda ()
                  (let lp-op ((k 0) (sum-ns 0))
                    (if (fx>= k n-ops)
                      (let* ((overlap-disc (if (fx>= n-ops 2) 0.86 1.0))
                             (body-ns      (inexact->exact (round (* (exact->inexact sum-ns) overlap-disc)))))
                        (* (+ cb-ovh-ns body-ns) iters))
                      (let* ((w0     (fx* k 32))
                             (gx     (u32vector-ref ops-u32 (fx+ w0 3)))
                             (gy     (u32vector-ref ops-u32 (fx+ w0 4)))
                             (bx     (u32vector-ref ops-u32 (fx+ w0 6)))
                             (blocks (max 1 (fx* gx gy)))
                             (per-op (max 1000
                                          (inexact->exact
                                            (round (* (exact->inexact base-ns)
                                                      (+ 0.35 (* 0.015 (exact->inexact (min 128 blocks))))
                                                      (if (fx= bx 256) 1.0 bc-mult)))))))
                        (%simulate-op-write! ops-u32 w0)
                        (lp-op (fx+ k 1) (+ sum-ns per-op))))))))))))

;; ---------------------------------------------------------------------------
;; 4. Homoiconic `TileOpContract` -> Validated Metal 3 MSL Source Staging
;; ---------------------------------------------------------------------------

(def +staged-msl-cache+ (make-concurrent-table))

(def (stage-tile-op-metal-msl op) => :string
  (let* ((ck  (.@ op content-key))
         (hit (concurrent-table-ref +staged-msl-cache+ ck #f)))
    (if (string? hit)
      hit
      (let* ((kast (.call op .emit-ast MetalTileLowering.))
             (unit (sexpr->c-tree
                     (cons 'msl-unit
                           (append (emit-graph-quant-helpers-ast)
                                   (list kast)))
                     #f))
             (_val (c-tree-validate! unit))
             (msl  (c-tree->string unit)))
        (concurrent-table-set! +staged-msl-cache+ ck msl)
        msl))))

;; ---------------------------------------------------------------------------
;; 5. Exact 32-Word Blind Tape Descriptor Packing with Cold-DRAM SLC Rotation
;; ---------------------------------------------------------------------------

(def (%cdiv-pos (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxmax 1 (fxquotient (fx+ a (fx- b 1)) (fxmax 1 b))))

(def (%epilogue-buffer-and-scalar-layout op (B : :fixnum) (N : :fixnum) (K : :fixnum)
                                         w-bid w-up-bid x-bid y-bid idx-bid blk-i-bid
                                         pro-bids)
  (if (hash-ref +cow-op-family-set+ (.@ op op-family) #f)
    ;; Stateful CoW bindings: `idx-bid` = S_in/KV_in (`ro`), `blk-i-bid` = S_out/KV_out (`rw`)
    (values (append (list w-bid x-bid y-bid idx-bid blk-i-bid) pro-bids)
            (list N K B (if (eq? (.@ op op-family) 'epistemic-super-attention) 8125 920)))
    (let* ((ep-id   (.@ op epilogue-id))
           (n-blks  (%cdiv-pos N (.@ op bn)))
           (sc-f32  (if (.has? op softcap-default)
                      (##flonum->ieee754-32 (exact->inexact (.@ op softcap-default)))
                      0)))
      (case ep-id
        ((swiglu)
         (values (append (list w-bid w-up-bid x-bid y-bid) pro-bids)
                 (list N K B 0)))
        ((warp-argmax softcap-argmax)
         (values (append (list w-bid x-bid y-bid blk-i-bid) pro-bids)
                 (list N K B sc-f32 n-blks)))
        ((closed-set-shortlist)
         (values (append (list w-bid x-bid idx-bid y-bid blk-i-bid) pro-bids)
                 (list N K B sc-f32 n-blks)))
        (else
         (values (append (list w-bid x-bid y-bid) pro-bids)
                 (list N K B 0)))))))

(def (pack-tile-op-dispatch-words!
       op (pso-id : :fixnum)
       (B : :fixnum) (N : :fixnum) (K : :fixnum)
       (w-bids : :vector) (w-up-bids : :vector)
       (x-bid : :fixnum) (y-bid : :fixnum)
       (idx-bid : :fixnum) (blk-i-bid : :fixnum)
       (pro-bids : :list))
  => :u32vector
  (unless (and (fx>= pso-id 0) (fx> B 0) (fx> N 0) (fx> K 0)
               (fx> (vector-length w-bids) 0)
               (fx> (vector-length w-up-bids) 0)
               (fx>= x-bid 0) (fx>= y-bid 0)
               (fx>= idx-bid 0) (fx>= blk-i-bid 0))
    (error "pack-tile-op-dispatch-words!: invalid pso-id, shape, rotation vectors, or buffer ids"
           pso-id B N K (vector-length w-bids) (vector-length w-up-bids)
           x-bid y-bid idx-bid blk-i-bid))
  (let* ((rot    (vector-length w-bids))
         (bm     (fxmax 1 (.@ op bm)))
         (bn     (fxmax 1 (.@ op bn)))
         (gx     (%cdiv-pos N bn))
         (gy     (%cdiv-pos B bm))
         (bx     (fxmax 32 (.@ op tg-threads)))
         (ops-v  (make-u32vector (fx* rot 32) 0)))
    (let lp-r ((r 0))
      (when (fx< r rot)
        (let ((wb  (vector-ref w-bids r))
              (wub (vector-ref w-up-bids (fxmodulo r (fxmax 1 (vector-length w-up-bids))))))
          (let-values (((bufs imms)
                        (%epilogue-buffer-and-scalar-layout
                          op B N K wb wub x-bid y-bid idx-bid blk-i-bid pro-bids)))
            (let ((w0  (fx* r 32))
                  (nb  (fxmin 12 (length bufs)))
                  (nsc (fxmin 10 (length imms))))
              (u32vector-set! ops-v w0          pso-id)
              (u32vector-set! ops-v (fx+ w0 1)  nb)
              (u32vector-set! ops-v (fx+ w0 2)  nsc)
              (u32vector-set! ops-v (fx+ w0 3)  gx)
              (u32vector-set! ops-v (fx+ w0 4)  gy)
              (u32vector-set! ops-v (fx+ w0 5)  1)
              (u32vector-set! ops-v (fx+ w0 6)  bx)
              (u32vector-set! ops-v (fx+ w0 7)  1)
              (u32vector-set! ops-v (fx+ w0 8)  1)
              (let lp-b ((bs bufs) (bi 0))
                (when (and (pair? bs) (fx< bi nb))
                  (u32vector-set! ops-v (fx+ w0 10 bi) (car bs))
                  (lp-b (cdr bs) (fx+ bi 1))))
              (let lp-c ((cs imms) (ci 0))
                (when (and (pair? cs) (fx< ci nsc))
                  (u32vector-set! ops-v (fx+ w0 22 ci)
                                  (bitwise-and (car cs) #xFFFFFFFF))
                  (lp-c (cdr cs) (fx+ ci 1)))))))
        (lp-r (fx+ r 1))))
    ops-v))

;; ---------------------------------------------------------------------------
;; 6. Real-Data Seeding Drop-In `measure-us-fn` Factory for `def-tile-crucible`
;; ---------------------------------------------------------------------------

(def (make-metal-crucible-measure-fn
       actuator:        (act MetalTapeActuator.)
       warmup-iters:    (warmup 1)
       timed-iters:     (iters 3)
       max-alloc-rot:   (max-rot 16)
       seed-real-data?: (seed-data? #t)
       fallback-policy: (fb-policy 'pareto-model-when-unavailable)
       calibration:     (cal +default-tile-solver-calibration+))
  (unless (element? GpuTapeActuatorContract act)
    (error "make-metal-crucible-measure-fn: invalid GpuTapeActuatorContract" act))
  (unless (element? MetalTimingFallbackPolicySymbol fb-policy)
    (error "make-metal-crucible-measure-fn: invalid fallback-policy" fb-policy))
  (unless (and (fixnum? warmup) (fx>= warmup 0)
               (fixnum? iters) (fx>= iters 1)
               (fixnum? max-rot) (fx>= max-rot 1))
    (error "make-metal-crucible-measure-fn: warmup >= 0 and iters/max-rot >= 1 required"
           warmup iters max-rot))
  (let ((pso-cache    (make-concurrent-table))
        (arena-cache  (make-concurrent-table))
        (n-psos       (make-atomic-fxbox 0))
        (n-bufs       (make-atomic-fxbox 0))
        (n-up-bytes   (make-atomic-fxbox 0))
        (n-readbacks  (make-atomic-fxbox 0))
        (n-hw-runs    (make-atomic-fxbox 0))
        (n-fb-runs    (make-atomic-fxbox 0))
        (last-msl-len (make-atomic-fxbox 0))
        (last-rot     (make-atomic-fxbox 0)))
    (def (alloc-and-seed! nb payload-u8)
      (let* ((eff-nb (max 64 nb))
             (bid    ((.@ act buf-alloc!) eff-nb)))
        (when (fx>= bid 0)
          (atomic-fxbox-fetch-add! n-bufs 1 (memory-order relaxed))
          (when (and seed-data? (u8vector? payload-u8))
            (let* ((plen (min eff-nb (u8vector-length payload-u8)))
                   (rc   ((.@ act buf-xfer!) bid 0 payload-u8 plen 1)))
              (when (fx> rc 0)
                (atomic-fxbox-fetch-add! n-up-bytes plen (memory-order relaxed))))))
        bid))
    (def (ensure-pso! op)
      (let* ((ck  (.@ op content-key))
             (hit (concurrent-table-ref pso-cache ck #f)))
        (if hit
          hit
          (let* ((msl (with-catch
                        (lambda (e)
                          (display "[hardware-timing] MSL staging failed: " (host-console-error-port))
                          (display-exception e (host-console-error-port))
                          #f)
                        (lambda () (stage-tile-op-metal-msl op))))
                 (pid (if (string? msl)
                        ((.@ act compile-pso!) msl (.@ op pso-name))
                        -1)))
            (when (string? msl)
              (atomic-fxbox-set! last-msl-len (string-length msl) (memory-order release)))
            (when (fx>= pid 0)
              (atomic-fxbox-fetch-add! n-psos 1 (memory-order relaxed))
              (concurrent-table-set! pso-cache ck pid))
            (if (fx>= pid 0) pid #f)))))
    (def (ensure-arena! op (B : :fixnum) (N : :fixnum) (K : :fixnum) (eff-rot : :fixnum))
      (let* ((dt   (.@ op dtype-sym))
             (st-w (fxmax 1 (.@ op staged-weights)))
             (pro  (.@ op prologue-id))
             (akey (list dt st-w pro B N K eff-rot))
             (hit  (concurrent-table-ref arena-cache akey #f)))
        (if hit
          hit
          (let* ((bpw    (quant-dtype-bytes-per-weight dt))
                 (wb-sz  (max 256 (inexact->exact (ceiling (* (exact->inexact N) (exact->inexact K) bpw)))))
                 (xb-sz  (max 256 (* B K 4)))
                 (yb-sz  (max 256 (* B N 4)))
                 (w-seed (and seed-data? (seed-real-quant-weights-u8 dt (min wb-sz 65536) #x517CC1B7)))
                 (x-seed (and seed-data? (seed-real-f32-tensor-u8 (min (* B K) 16384))))
                 (w-vec  (make-vector eff-rot -1))
                 (wu-vec (make-vector eff-rot -1))
                 (ok?    #t))
            (let lp ((i 0))
              (when (fx< i eff-rot)
                (let ((b0 (alloc-and-seed! wb-sz w-seed))
                      (b1 (if (fx>= st-w 2) (alloc-and-seed! wb-sz w-seed) 0)))
                  (if (or (fx< b0 0) (and (fx>= st-w 2) (fx< b1 0)))
                    (set! ok? #f)
                    (begin
                      (vector-set! w-vec i b0)
                      (vector-set! wu-vec i (if (fx>= st-w 2) b1 b0))))
                  (lp (fx+ i 1)))))
            (let* ((cow?      (if (hash-ref +cow-op-family-set+ (.@ op op-family) #f) #t #f))
                   (x-bid     (alloc-and-seed! xb-sz x-seed))
                   (y-bid     (alloc-and-seed! yb-sz #f))
                   (idx-bid   (if cow?
                                (alloc-and-seed! yb-sz (and seed-data? (seed-real-f32-tensor-u8 (min (* B N) 16384) seed: #x7F4A7C15)))
                                (alloc-and-seed! (max 256 (* N 4))
                                                 (and seed-data? (seed-real-u32-indices-u8 (min N 4096) N)))))
                   (blk-i-bid (alloc-and-seed! (if cow? yb-sz (max 256 (* B (%cdiv-pos N 32) 4))) #f))
                   (pro-bids  (case pro
                                ((rmsnorm-q8)
                                 (list (alloc-and-seed! (max 256 (* B 4))
                                                        (and seed-data? (seed-real-f32-tensor-u8 (max 16 B) positive-only?: #t)))
                                       (alloc-and-seed! (max 256 (* K 4))
                                                        (and seed-data? (seed-real-f32-tensor-u8 (min K 16384) positive-only?: #t)))))
                                ((rope-rotate)
                                 (list (alloc-and-seed! xb-sz (and seed-data? (seed-real-rope-table-u8 (min (* B K) 16384) #f)))
                                       (alloc-and-seed! xb-sz (and seed-data? (seed-real-rope-table-u8 (min (* B K) 16384) #t)))))
                                ((sparse-index-gather)
                                 (list (alloc-and-seed! (max 256 (* B 4))
                                                        (and seed-data? (seed-real-u32-indices-u8 (max 16 B) (max 1 B))))))
                                (else '()))))
              (if (or (not ok?) (fx< x-bid 0) (fx< y-bid 0)
                      (fx< idx-bid 0) (fx< blk-i-bid 0)
                      (let lp ((ps pro-bids))
                        (and (pair? ps) (or (fx< (car ps) 0) (lp (cdr ps))))))
                #f
                (let ((bundle (list w-vec wu-vec x-bid y-bid idx-bid blk-i-bid pro-bids yb-sz)))
                  (concurrent-table-set! arena-cache akey bundle)
                  bundle)))))))
    (def (fallback-us desc hw B N K)
      (if (eq? fb-policy 'require-hardware)
        (error "make-metal-crucible-measure-fn: Metal GPU hardware required but unavailable or compilation failed"
               (.@ act actuator-id))
        (begin
          (atomic-fxbox-fetch-add! n-fb-runs 1 (memory-order relaxed))
          (tile-descriptor-predict-us desc hw B N K cal))))
    (def (measure-fn op desc hw B N K rot)
      (let ((eff-rot (fxmax 1 (fxmin max-rot rot))))
        (atomic-fxbox-set! last-rot eff-rot (memory-order release))
        (if (or (not (fx= ((.@ act is-healthy)) 1))
                (not (hash-ref +supported-hw-op-family-set+ (.@ op op-family) #f)))
          (fallback-us desc hw B N K)
          (let ((pid (ensure-pso! op)))
            (if (not pid)
              (fallback-us desc hw B N K)
              (let ((arena (ensure-arena! op B N K eff-rot)))
                (if (not arena)
                  (fallback-us desc hw B N K)
                  (let* ((ops-u32 (pack-tile-op-dispatch-words!
                                    op pid B N K
                                    (list-ref arena 0) (list-ref arena 1)
                                    (list-ref arena 2) (list-ref arena 3)
                                    (list-ref arena 4) (list-ref arena 5)
                                    (list-ref arena 6)))
                         (_warm   (when (fx> warmup 0)
                                    ((.@ act dispatch-ns!) ops-u32 eff-rot warmup)))
                         (eff-it  (fxmax 1 iters))
                         (tot-ns  ((.@ act dispatch-ns!) ops-u32 eff-rot eff-it)))
                    (if (<= tot-ns 0)
                      (fallback-us desc hw B N K)
                      (begin
                        (when seed-data?
                          (let* ((rb-len (min 256 (list-ref arena 7)))
                                 (rb-buf (make-u8vector rb-len 0))
                                 (rc     ((.@ act buf-xfer!) (list-ref arena 3) 0 rb-buf rb-len 0)))
                            (when (fx> rc 0)
                              (atomic-fxbox-fetch-add! n-readbacks 1 (memory-order relaxed)))))
                        (atomic-fxbox-fetch-add! n-hw-runs 1 (memory-order relaxed))
                        (max 0.05
                             (/ (exact->inexact tot-ns)
                                (* 1000.0
                                   (exact->inexact eff-rot)
                                   (exact->inexact eff-it))))))))))))))
    (def (stats-fn)
      (.o actuator-id:         (.@ act actuator-id)
          hardware-healthy?:   (fx= ((.@ act is-healthy)) 1)
          compiled-psos:       (atomic-fxbox-ref n-psos (memory-order acquire))
          allocated-buffers:   (atomic-fxbox-ref n-bufs (memory-order acquire))
          uploaded-bytes:      (atomic-fxbox-ref n-up-bytes (memory-order acquire))
          verified-readbacks:  (atomic-fxbox-ref n-readbacks (memory-order acquire))
          hardware-dispatches: (atomic-fxbox-ref n-hw-runs (memory-order acquire))
          fallback-dispatches: (atomic-fxbox-ref n-fb-runs (memory-order acquire))
          last-msl-bytes:      (atomic-fxbox-ref last-msl-len (memory-order acquire))
          last-rotation-slots: (atomic-fxbox-ref last-rot (memory-order acquire))))
    (values measure-fn stats-fn)))

(def (hardware-timing-sealed?) => :boolean
  (and (fx= (hash-length +quant-seed-dtype-set+) 4)
       (fx= (hash-length +cow-op-family-set+) 2)
       (fx= (hash-length +supported-hw-op-family-set+) 3)
       (object? MetalTapeActuator.)
       #t))

(force-object MetalTapeActuator.)
