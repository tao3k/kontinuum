;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Typed 5-Tier NPU Memory-Space, Fractal-Layout & Directed Pipe-Channel
;;; Compile-Time Algebra (`kernel/s-tile-lang/npu-memory.ss`).
;;; Private implementation layer of `:tao3k/kontinuum/kernel/s-tile-lang`;
;;; re-exported via `kernel/s-tile-lang/objects.ss`.
;;;
;;; Encodes hardware physical redlines as compile-time POO / Scheme AST
;;; invariants so illegal cross-tier copies, misaligned DMA/fractal transfers,
;;; invalid Cube operand layouts, or Vector reads of Cube L0 buffers fail
;;; immediately at Scheme AST construction time rather than hanging NPU cores.
;;;
;;; Strictly ZERO C/FFI, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .o .@ .cc force-object)
        (only-in :clan/poo/type define-type Type. Record Symbol Bool Or Exactly))

(export
  NpuMemSpaceSymbol
  NpuLayoutSymbol
  NpuPipeSymbol
  NpuTileDescriptorType
  +ascend-910b-sram-pools-bytes+
  (struct-out npu-tile-desc)
  npu-mem-space?
  npu-layout?
  npu-pipe?
  npu-space-min-align-bytes
  npu-space-allowed-layout?
  npu-space->c-qualifier
  npu-dma-route-legal?
  npu-pipe-for-route
  npu-vec-space-legal?
  npu-tile-desc-coherent?
  make-checked-npu-tile-desc
  npu-tile-desc-slot-bytes
  npu-tile-desc-total-bytes
  assert-npu-dma-route-legal!
  assert-npu-vec-space-legal!
  assert-npu-cube-operands-legal!
  assert-npu-pipe-event-legal!)

(declare (block) (standard-bindings) (extended-bindings))

;; ---------------------------------------------------------------------------
;; 1. Closed-Alphabet NPU Hardware Spaces, Layouts & Directed Pipes
;; ---------------------------------------------------------------------------

(def (%make-eq-sym-set syms)
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (s) (hash-put! ht s #t)) syms)
    ht))

(def +npu-mem-space-set+
  (%make-eq-sym-set '(gm l1 l0a l0b l0c ub)))

(def +npu-layout-set+
  (%make-eq-sym-set '(row-major contiguous fractal-nz fractal-zz fractal-zn)))

(def +npu-pipe-set+
  (%make-eq-sym-set '(PIPE_S PIPE_V PIPE_M PIPE_MTE1 PIPE_MTE2 PIPE_MTE3 PIPE_FIX)))

;; Default single-core Ascend 910B on-chip SRAM pool budgets (bytes).
;; Callers targeting other NPU SKUs override via POO `.cc` / keyword budgets.
(def +ascend-910b-sram-pools-bytes+
  '((ub  . 196608)
    (l1  . 524288)
    (l0a . 65536)
    (l0b . 65536)
    (l0c . 131072)))

(def (npu-mem-space? s) => :boolean
  (if (and (symbol? s) (hash-ref +npu-mem-space-set+ s #f)) #t #f))

(def (npu-layout? s) => :boolean
  (if (and (symbol? s) (hash-ref +npu-layout-set+ s #f)) #t #f))

(def (npu-pipe? s) => :boolean
  (if (and (symbol? s) (hash-ref +npu-pipe-set+ s #f)) #t #f))

(define-type (NpuMemSpaceSymbol @ Type.)
  .element?: npu-mem-space?)

(define-type (NpuLayoutSymbol @ Type.)
  .element?: npu-layout?)

(define-type (NpuPipeSymbol @ Type.)
  .element?: npu-pipe?)

;; Hardware minimum byte alignment per NPU address space:
;;   GM / UB      : 32B datablock alignment
;;   L1 / L0A/L0B : 512B fractal block alignment
;;   L0C          : 1024B FP32 fractal accumulator alignment
(def (npu-space-min-align-bytes (space : :symbol)) => :fixnum
  (case space
    ((gm ub)      32)
    ((l1 l0a l0b) 512)
    ((l0c)        1024)
    (else         (error "npu-space-min-align-bytes: unknown NPU memory space" space))))

;; Legal layout-to-space binding enforcing DaVinci fractal physical rules.
(def (npu-space-allowed-layout? (space : :symbol) (layout : :symbol)) => :boolean
  (case space
    ((gm)  (or (eq? layout 'row-major) (eq? layout 'contiguous) (eq? layout 'fractal-nz)))
    ((l1)  (or (eq? layout 'fractal-nz) (eq? layout 'fractal-zn) (eq? layout 'contiguous)))
    ((l0a) (eq? layout 'fractal-zz))
    ((l0b) (eq? layout 'fractal-zn))
    ((l0c) (eq? layout 'fractal-nz))
    ((ub)  (or (eq? layout 'contiguous) (eq? layout 'row-major)))
    (else  #f)))

(def (npu-space->c-qualifier (space : :symbol)) => :symbol
  (case space
    ((gm)  '__gm__)
    ((l1)  '__cbuf__)
    ((l0a) '__ca__)
    ((l0b) '__cb__)
    ((l0c) '__cc__)
    ((ub)  '__ubuf__)
    (else  (error "npu-space->c-qualifier: unknown NPU memory space" space))))

;; Authorized physical DMA routes between the 5-tier NPU memory hierarchy.
;; Explicitly forbids illegal bypasses such as `gm -> l0c`, `gm -> l0a`,
;; `ub -> l0a`, `l0a -> ub`, `l0c -> l0a`, etc.
(def (npu-pipe-for-route (src : :symbol) (dst : :symbol))
  (cond
    ((and (eq? src 'gm)  (eq? dst 'l1))  'PIPE_MTE2)
    ((and (eq? src 'gm)  (eq? dst 'ub))  'PIPE_MTE2)
    ((and (eq? src 'l1)  (eq? dst 'l0a)) 'PIPE_MTE1)
    ((and (eq? src 'l1)  (eq? dst 'l0b)) 'PIPE_MTE1)
    ((and (eq? src 'l1)  (eq? dst 'ub))  'PIPE_MTE1)
    ((and (eq? src 'ub)  (eq? dst 'gm))  'PIPE_MTE3)
    ((and (eq? src 'ub)  (eq? dst 'l1))  'PIPE_MTE3)
    ((and (eq? src 'l0c) (eq? dst 'gm))  'PIPE_FIX)
    ((and (eq? src 'l0c) (eq? dst 'l1))  'PIPE_FIX)
    ((and (eq? src 'l0c) (eq? dst 'ub))  'PIPE_FIX)
    (else #f)))

(def (npu-dma-route-legal? (src : :symbol) (dst : :symbol)) => :boolean
  (if (npu-pipe-for-route src dst) #t #f))

;; Vector engine (AIV) may ONLY read/write Unified Buffer (`ub`).
(def (npu-vec-space-legal? (space : :symbol)) => :boolean
  (eq? space 'ub))

;; ---------------------------------------------------------------------------
;; 2. Typed NPU Tile Descriptor `(Space x Layout x AlignBytes)`
;; ---------------------------------------------------------------------------

(defstruct npu-tile-desc
  ((space         : :symbol)
   (layout        : :symbol)
   (align-bytes   : :fixnum)
   (rows          : :fixnum)
   (cols          : :fixnum)
   (elem-bytes    : :fixnum)
   (double-buffer : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#npu-tile-desc)

(def (%pow2-pos? (n : :fixnum)) => :boolean
  (and (fx> n 0) (fx= (fxand n (fx- n 1)) 0)))

(def (%align-up (n : :fixnum) (a : :fixnum)) => :fixnum
  (let ((r (fxmodulo n a)))
    (if (fx= r 0) n (fx+ n (fx- a r)))))

(def (npu-tile-desc-coherent? d) => :boolean
  (if (and (npu-tile-desc? d)
           (let ((sp (npu-tile-desc-space d))
                 (ly (npu-tile-desc-layout d))
                 (al (npu-tile-desc-align-bytes d))
                 (rw (npu-tile-desc-rows d))
                 (cl (npu-tile-desc-cols d))
                 (eb (npu-tile-desc-elem-bytes d))
                 (db (npu-tile-desc-double-buffer d)))
             (and (npu-mem-space? sp)
                  (npu-layout? ly)
                  (npu-space-allowed-layout? sp ly)
                  (fixnum? al) (%pow2-pos? al)
                  (fx>= al (npu-space-min-align-bytes sp))
                  (fixnum? rw) (fx> rw 0)
                  (fixnum? cl) (fx> cl 0)
                  (fixnum? eb) (or (fx= eb 1) (fx= eb 2) (fx= eb 4))
                  (fixnum? db) (or (fx= db 1) (fx= db 2))
                  ;; Cube fractal spaces require 16-aligned matrix tile dims.
                  (or (not (memq sp '(l0a l0b l0c)))
                      (and (fx= (fxmodulo rw 16) 0)
                           (fx= (fxmodulo cl 16) 0)))
                  ;; L0C accumulator natively mandates 4-byte FP32 for 0-ULP invariance.
                  (or (not (eq? sp 'l0c))
                      (fx= eb 4))
                  ;; Row byte span must be 32B-aligned for hardware DMA/SIMD bursts.
                  (fx= (fxmodulo (fx* cl eb) 32) 0))))
    #t #f))

(define-type (NpuTileDescriptorType @ Type.)
  .element?: npu-tile-desc-coherent?)

(def (make-checked-npu-tile-desc (space : :symbol)
                                 (layout : :symbol)
                                 (rows : :fixnum)
                                 (cols : :fixnum)
                                 (elem-bytes : :fixnum := 2)
                                 align-bytes: (align-opt #f)
                                 double-buffer: (db : :fixnum := 2))
  => npu-tile-desc
  (unless (npu-mem-space? space)
    (error "make-checked-npu-tile-desc: unknown NPU memory space" space))
  (let* ((min-al (npu-space-min-align-bytes space))
         (al     (or align-opt min-al))
         (d      (make-npu-tile-desc space layout al rows cols elem-bytes db)))
    (unless (npu-tile-desc-coherent? d)
      (error "make-checked-npu-tile-desc: violates NPU space/layout/alignment/fractal invariant"
             space layout al rows cols elem-bytes db))
    d))

(def (npu-tile-desc-slot-bytes (d : npu-tile-desc)) => :fixnum
  (unless (npu-tile-desc-coherent? d)
    (error "npu-tile-desc-slot-bytes: incoherent npu-tile-desc" d))
  (%align-up (fx* (fx* (npu-tile-desc-rows d) (npu-tile-desc-cols d))
                  (npu-tile-desc-elem-bytes d))
             (npu-tile-desc-align-bytes d)))

(def (npu-tile-desc-total-bytes (d : npu-tile-desc)) => :fixnum
  (fx* (npu-tile-desc-slot-bytes d) (npu-tile-desc-double-buffer d)))

;; ---------------------------------------------------------------------------
;; 3. Fail-Closed Compile-Time Hardware Redline Assertions
;; ---------------------------------------------------------------------------

(def (assert-npu-dma-route-legal! (src-desc : npu-tile-desc)
                                  (dst-desc : npu-tile-desc)
                                  (byte-len : :fixnum))
  => :symbol
  (unless (and (npu-tile-desc-coherent? src-desc)
               (npu-tile-desc-coherent? dst-desc))
    (error "assert-npu-dma-route-legal!: incoherent source or destination tile descriptor"
           src-desc dst-desc))
  (let* ((src-sp (npu-tile-desc-space src-desc))
         (dst-sp (npu-tile-desc-space dst-desc))
         (pipe   (npu-pipe-for-route src-sp dst-sp)))
    (unless pipe
      (error "assert-npu-dma-route-legal!: illegal cross-tier NPU DMA route" src-sp dst-sp))
    (unless (and (fixnum? byte-len) (fx> byte-len 0) (fx= (fxmodulo byte-len 32) 0))
      (error "assert-npu-dma-route-legal!: DMA transfer byte length must be a positive multiple of 32B"
             byte-len src-sp dst-sp))
    pipe))

(def (assert-npu-vec-space-legal! (desc : npu-tile-desc) (who : :string := "tile-vec")) => :boolean
  (unless (npu-tile-desc-coherent? desc)
    (error (string-append who ": incoherent NPU tile descriptor") desc))
  (let ((sp (npu-tile-desc-space desc)))
    (unless (npu-vec-space-legal? sp)
      (error (string-append who ": Vector unit can only access Unified Buffer (ub), not " (symbol->string sp))
             desc))
    #t))

(def (assert-npu-cube-operands-legal! (l0c-desc : npu-tile-desc)
                                      (l0a-desc : npu-tile-desc)
                                      (l0b-desc : npu-tile-desc)
                                      (m : :fixnum)
                                      (k : :fixnum)
                                      (n : :fixnum))
  => :boolean
  (unless (and (npu-tile-desc-coherent? l0c-desc)
               (npu-tile-desc-coherent? l0a-desc)
               (npu-tile-desc-coherent? l0b-desc))
    (error "assert-npu-cube-operands-legal!: incoherent Cube tile descriptor" l0c-desc l0a-desc l0b-desc))
  (unless (and (eq? (npu-tile-desc-space l0c-desc) 'l0c)
               (eq? (npu-tile-desc-space l0a-desc) 'l0a)
               (eq? (npu-tile-desc-space l0b-desc) 'l0b))
    (error "assert-npu-cube-operands-legal!: Cube Mmad requires (l0c, l0a, l0b) spaces"
           (npu-tile-desc-space l0c-desc) (npu-tile-desc-space l0a-desc) (npu-tile-desc-space l0b-desc)))
  (unless (and (fx> m 0) (fx> k 0) (fx> n 0)
               (fx= (fxmodulo m 16) 0)
               (fx= (fxmodulo k 16) 0)
               (fx= (fxmodulo n 16) 0))
    (error "assert-npu-cube-operands-legal!: Cube Mmad requires 16x16x16 fractal shape multiples" m k n))
  #t)

(def (assert-npu-pipe-event-legal! (src-pipe : :symbol)
                                   (dst-pipe : :symbol)
                                   (ev-id : :fixnum))
  => :boolean
  (unless (and (npu-pipe? src-pipe) (npu-pipe? dst-pipe))
    (error "assert-npu-pipe-event-legal!: unknown NPU hardware pipe" src-pipe dst-pipe))
  (when (eq? src-pipe dst-pipe)
    (error "assert-npu-pipe-event-legal!: directed pipe flag cannot target the same pipe" src-pipe))
  (unless (and (fixnum? ev-id) (fx>= ev-id 0) (fx<= ev-id 1))
    (error "assert-npu-pipe-event-legal!: ping-pong event_id must be in {0, 1}" ev-id))
  #t)

(for-each force-object
          (list NpuMemSpaceSymbol NpuLayoutSymbol NpuPipeSymbol NpuTileDescriptorType))
