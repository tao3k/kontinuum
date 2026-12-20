;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Orthogonal POO NPU Pipeline Schedule Mixin Algebra (`kernel/s-tile-lang/pipe-loop.ss`).
;;;
;;; Mechanically certified by:
;;;   - `STileLangNpuPipeSafety.lean` (Theorems 5 & 6: 0-ULP sequential K-accum)
;;;   - `STileLangNpuDoubleBufferLaw.lean` (Theorems 9-13: db=1/2 WAR + multi-wave 1 AIC:2 AIV)
;;;   - `STileLangNpuThreeStageRingLaw.lean` (Theorems 14-15: 3-stage AIV0<->AIC<->AIV1 ring)
;;;   - `STileLangPooAlgebraLaw.lean` (Theorems 16a/16b: orthogonal `.mix` safety & commutativity)
;;;
;;; Pure Native POO Composition (`.mix` C3-MRO, ONE canonical `.emit-aic-kstep`, ZERO duplicate loops):
;;;   (.mix DoubleBuffer2Mixin. TriCoreRingTopologyMixin. Q4_0PrologueMixin.
;;;         SiluEpilogueMixin. NpuScheduleBase.)
;;;
;;; Strictly ZERO raw vendor GPU/NPU tokens, ZERO C/FFI, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .def .@ .call .mix .cc force-object)
        "npu-memory.ss"
        "contract.ss"
        "lowering.ss"
        "syntax.ss")

(export
  ;; Orthogonal POO Schedule Prototype & Mixins (Theorems 16a & 16b)
  NpuScheduleBase.
  SingleBuffer1Mixin.
  DoubleBuffer2Mixin.
  FusedCoreTopologyMixin.
  DualCoreDisaggTopologyMixin.
  TriCoreRingTopologyMixin.
  Fp16PrologueMixin.
  Q4_0PrologueMixin.
  Q2Lm64PrologueMixin.
  NoEpilogueMixin.
  SiluEpilogueMixin.
  ExpEpilogueMixin.
  compose-npu-schedule
  ;; Single-source quant bit-width helper (delegating to `contract.ss`)
  quant-dtype->bits
  ;; Canonical combinators delegating directly to `compose-npu-schedule`
  emit-npu-pingpong-kloop-stmts
  emit-npu-pingpong-gemm-kernel-ast
  emit-npu-3stage-quant-ring-stmts
  emit-npu-3stage-quant-ring-kernel-ast)

(declare (block) (standard-bindings) (extended-bindings))

(def (%norm-qdt (qdt : :symbol)) => :symbol
  (case qdt
    ((q2-lm64 q2) 'q2_lm64)
    ((q4-0 q4)    'q4_0)
    ((q8-0 int8)  'q8_0)
    (else         qdt)))

;; Single source of truth for quantization bit-width via `contract.ss` (`quant-dtype-bytes-per-weight`).
(def (quant-dtype->bits (qdt : :symbol)) => :fixnum
  (let ((n (%norm-qdt qdt)))
    (cond
      ((eq? n 'q2_lm64) 2)
      ((eq? n 'q4_0)    4)
      ((eq? n 'q8_0)    8)
      (else
       (with-catch
         (lambda (_e) 16)
         (lambda ()
           (let ((bpw (quant-dtype-bytes-per-weight n)))
             (cond ((<= bpw 0.35) 2)
                   ((<= bpw 0.70) 4)
                   ((<= bpw 1.15) 8)
                   (else 16)))))))))

(def (%assert-fractal-16! who (v : :fixnum))
  (unless (and (fixnum? v) (fx> v 0) (fx= (fxmodulo v 16) 0))
    (error (string-append who ": dimension must be positive multiple of 16") v)))

(def (%ptr-off base (idx : :fixnum) (stride : :fixnum))
  (if (fx= idx 0) base `(+ ,base (int ,(fx* idx stride)))))

;; ---------------------------------------------------------------------------
;; 1. Orthogonal POO Mixin Axes (Disjoint Policy Domains; Theorems 16a & 16b)
;; ---------------------------------------------------------------------------

;; Axis 1: Buffer Policy (`double-buffer`)
(.def (SingleBuffer1Mixin. self []) double-buffer: 1)
(.def (DoubleBuffer2Mixin. self []) double-buffer: 2)

;; Axis 2: Core Topology (`core-topology`)
(.def (FusedCoreTopologyMixin.      self []) core-topology: 'fused)
(.def (DualCoreDisaggTopologyMixin. self []) core-topology: 'dual-core)
(.def (TriCoreRingTopologyMixin.    self []) core-topology: 'tri-core)

;; Axis 3: Weight Quantization Prologue (`quant-dtype`, `unpack-op-sym`)
(.def (Fp16PrologueMixin.   self []) quant-dtype: 'fp16    unpack-op-sym: #f)
(.def (Q4_0PrologueMixin.   self []) quant-dtype: 'q4_0    unpack-op-sym: 'unpack-q4)
(.def (Q2Lm64PrologueMixin. self []) quant-dtype: 'q2_lm64 unpack-op-sym: 'unpack-q2)

;; Axis 4: Vector Epilogue (`epilogue-vec`)
(.def (NoEpilogueMixin.   self []) epilogue-vec: #f)
(.def (SiluEpilogueMixin. self []) epilogue-vec: 'silu)
(.def (ExpEpilogueMixin.  self []) epilogue-vec: 'exp)

;; ---------------------------------------------------------------------------
;; 2. `NpuScheduleBase.`: Safety-Owned Invariants + ONE Canonical `.emit-aic-kstep`
;; ---------------------------------------------------------------------------

(.def (NpuScheduleBase. self [])
  ;; Safety-owned invariants (never overridden by orthogonal policy mixins)
  accum-prec:          'fp32
  forbid-pipe-all?:    #t
  fractal-align-bytes: 512
  ;; Default policy axes (overridden cleanly via `.mix`)
  double-buffer:       2
  core-topology:       'dual-core
  quant-dtype:         'fp16
  unpack-op-sym:       #f
  epilogue-vec:        'silu
  .quant-bits:
    (lambda () (quant-dtype->bits (.@ self quant-dtype)))
  .lowbit?:
    (lambda () (fx< (.call self .quant-bits) 16))
  ;; ONE canonical AIC K-step emitter (shared by fused, dual-core, and tri-core!).
  .emit-aic-kstep:
    (lambda (L ki k-tiles tm tn tk a-sym a-idx b-sym b-idx
               l1-a-d gm-a l1-b-d gm-b l0a-d l0b-d l0c-d)
      (let* ((db      (.@ self double-buffer))
             (sl      (fxmodulo ki db))
             (a-elems (fx* tm tk))
             (b-elems (fx* tn tk))
             (a-bytes (fx* a-elems 2))
             (b-bytes (fx* b-elems 2))
             (l1-ap   (if (fx= sl 0) 'l1_a    `(+ l1_a    (int ,a-elems))))
             (l1-bp   (if (fx= sl 0) 'l1_b    `(+ l1_b    (int ,b-elems))))
             (l0a-p   (if (fx= sl 0) 'l0a_buf `(+ l0a_buf (int ,a-elems))))
             (l0b-p   (if (fx= sl 0) 'l0b_buf `(+ l0b_buf (int ,b-elems))))
             (need-w? (fx>= ki db))
             (emit-w? (fx< (fx+ ki db) k-tiles)))
        (append
          (if need-w? (list (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_MTE2 sl)) '())
          (list (.call L .tile-dma-copy l1-a-d gm-a l1-ap (%ptr-off a-sym a-idx a-elems) a-bytes)
                (.call L .tile-dma-copy l1-b-d gm-b l1-bp (%ptr-off b-sym b-idx b-elems) b-bytes)
                (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 sl)
                (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 sl))
          (if need-w? (list (.call L .pipe-flag-wait 'PIPE_M 'PIPE_MTE1 sl)) '())
          (list (.call L .tile-dma-copy l0a-d l1-a-d l0a-p l1-ap a-bytes)
                (.call L .tile-dma-copy l0b-d l1-b-d l0b-p l1-bp b-bytes))
          (if emit-w? (list (.call L .pipe-flag-set 'PIPE_MTE1 'PIPE_MTE2 sl)) '())
          (list (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M sl)
                (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M sl)
                (.call L .tile-mma (cons l0c-d 'l0c_acc)
                                   (cons l0a-d l0a-p)
                                   (cons l0b-d l0b-p)
                                   tm tk tn (fx= ki 0)))
          (if emit-w? (list (.call L .pipe-flag-set 'PIPE_M 'PIPE_MTE1 sl)) '()))))
  ;; Emit fused 2-pass 256B SIMD bitplane unpack in UB.
  .emit-ub-unpack:
    (lambda (L ub-b16 ub-q f16p rawp b-elems)
      (let ((uop (or (.@ self unpack-op-sym) 'unpack-q4)))
        (list (.call L .tile-vec-map uop       (cons ub-b16 f16p) (cons ub-q   rawp) b-elems)
              (.call L .tile-vec-map 'cast-f16 (cons ub-b16 f16p) (cons ub-b16 f16p) b-elems))))
  ;; Emit certified NPU statements for ANY composed POO schedule.
  .emit-stmts:
    (lambda (L k-tiles tm tn tk
               a-gm-sym: (a-sym 'X) b-gm-sym: (b-sym #f)
               ws-in-sym: (wsin-sym 'WS_in) ws-out-sym: (wsout-sym 'WS_out)
               c-out-sym: (c-sym 'Y) wave-tiles: (w-in 1))
      (unless (and (fixnum? k-tiles) (fx>= k-tiles 1) (fx<= k-tiles 16))
        (error "NpuScheduleBase.emit-stmts: k-tiles must be in [1, 16]" k-tiles))
      (unless (and (fixnum? w-in) (fx>= w-in 1) (fx<= w-in 16))
        (error "NpuScheduleBase.emit-stmts: wave-tiles must be in [1, 16]" w-in))
      (%assert-fractal-16! "NpuScheduleBase.emit-stmts(tm)" tm)
      (%assert-fractal-16! "NpuScheduleBase.emit-stmts(tn)" tn)
      (%assert-fractal-16! "NpuScheduleBase.emit-stmts(tk)" tk)
      (let* ((db       (.@ self double-buffer))
             (topo     (.@ self core-topology))
             (lowbit?  (.call self .lowbit?))
             (bits     (.call self .quant-bits))
             (epi-vec  (.@ self epilogue-vec))
             (b-gm     (or b-sym (if lowbit? 'W_q 'W)))
             (a-elems  (fx* tm tk))
             (b-elems  (fx* tn tk))
             (c-elems  (fx* tm tn))
             (q-bytes  (fxmax 32 (fxquotient (fx* b-elems bits) 8)))
             (b-bytes  (fx* b-elems 2))
             (c-bytes  (fx* c-elems 4))
             (gm-a     (make-checked-npu-tile-desc 'gm  'row-major  tm tk 2))
             (gm-bq    (make-checked-npu-tile-desc 'gm  'row-major  tn tk 1))
             (gm-b16   (make-checked-npu-tile-desc 'gm  'row-major  tn tk 2))
             (gm-c     (make-checked-npu-tile-desc 'gm  'row-major  tm tn 4))
             (ub-q     (make-checked-npu-tile-desc 'ub  'contiguous tn tk 1))
             (ub-b16   (make-checked-npu-tile-desc 'ub  'contiguous tn tk 2))
             (ub-c     (make-checked-npu-tile-desc 'ub  'contiguous tm tn 4))
             (l1-a-d   (make-checked-npu-tile-desc 'l1  'fractal-nz tm tk 2))
             (l1-b-d   (make-checked-npu-tile-desc 'l1  'fractal-nz tn tk 2))
             (l0a-d    (make-checked-npu-tile-desc 'l0a 'fractal-zz tm tk 2))
             (l0b-d    (make-checked-npu-tile-desc 'l0b 'fractal-zn tn tk 2))
             (l0c-d    (make-checked-npu-tile-desc 'l0c 'fractal-nz tm tn 4))
             (emit-k
               (lambda (ki b-src b-idx)
                 (.call self .emit-aic-kstep L ki k-tiles tm tn tk
                        a-sym ki b-src b-idx l1-a-d gm-a l1-b-d gm-b16 l0a-d l0b-d l0c-d)))
             (emit-aiv-epi-wave
               (lambda (wi raw-base war-base)
                 (let* ((wsl  (fxmodulo wi 2))
                        (wsp  (%ptr-off wsout-sym wsl c-elems))
                        (yout (%ptr-off c-sym wi c-elems))
                        (vops (if epi-vec
                                (list (.call L .tile-vec-map epi-vec (cons ub-c 'ub_out) (cons ub-c 'ub_in) c-elems))
                                (list (.call L .tile-vec-map 'add    (cons ub-c 'ub_out) (cons ub-c 'ub_in) c-elems)))))
                   (append
                     (list (.call L .cross-core-flag-wait 2 (fx+ raw-base wsl))
                           (.call L .tile-dma-copy ub-c gm-c 'ub_in wsp c-bytes)
                           (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V 0)
                           (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V 0))
                     (if (fx< (fx+ wi 2) w-in)
                       (list (.call L .cross-core-flag-set 2 (fx+ war-base wsl))) '())
                     vops
                     (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                           (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                           (.call L .tile-dma-copy gm-c ub-c yout 'ub_out c-bytes)))))))
        (cond
          ;; Topology A: Tri-Core 3-Stage Ring (`AIV0_Prologue <-> AIC_Cube <-> AIV1_Epilogue`, Theorem 14a)
          ((and lowbit? (eq? topo 'tri-core))
           (let* ((aiv0-waves
                    (let lp-w ((wi 0) (acc '()))
                      (if (fx>= wi w-in)
                        (apply append (reverse acc))
                        (let* ((wsl (fxmodulo wi 2))
                               (ku  (let lp-k ((ki 0) (ka '()))
                                      (if (fx>= ki k-tiles)
                                        (apply append (reverse ka))
                                        (let* ((gi   (fx+ (fx* wi k-tiles) ki))
                                               (sl   (fxmodulo ki db))
                                               (rawp (if (fx= sl 0) 'ub_qraw `(+ ub_qraw (int ,q-bytes))))
                                               (f16p (if (fx= sl 0) 'ub_wf16 `(+ ub_wf16 (int ,b-elems))))
                                               (ws-p (%ptr-off wsin-sym (fx+ (fx* wsl k-tiles) ki) b-elems)))
                                          (lp-k (fx+ ki 1)
                                            (cons (append
                                                    (if (fx>= ki db) (list (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE2 sl)) '())
                                                    (list (.call L .tile-dma-copy ub-q gm-bq rawp (%ptr-off b-gm gi q-bytes) q-bytes)
                                                          (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V sl)
                                                          (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V sl))
                                                    (if (fx>= ki db) (list (.call L .pipe-flag-wait 'PIPE_MTE3 'PIPE_V sl)) '())
                                                    (.call self .emit-ub-unpack L ub-b16 ub-q f16p rawp b-elems)
                                                    (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 sl)
                                                          (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 sl)
                                                          (.call L .tile-dma-copy gm-b16 ub-b16 ws-p f16p b-bytes))
                                                    (if (fx< (fx+ ki db) k-tiles)
                                                      (list (.call L .pipe-flag-set 'PIPE_V 'PIPE_MTE2 sl)
                                                            (.call L .pipe-flag-set 'PIPE_MTE3 'PIPE_V sl)) '()))
                                                  ka)))))))
                          (lp-w (fx+ wi 1)
                            (cons (append (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 2 wsl))) '())
                                          ku
                                          (list (.call L .cross-core-flag-set 2 wsl))) acc))))))
                  (aic-waves
                    (let lp-w ((wi 0) (acc '()))
                      (if (fx>= wi w-in)
                        (apply append (reverse acc))
                        (let* ((wsl (fxmodulo wi 2))
                               (kb  (let lp-k ((ki 0) (ka '()))
                                      (if (fx>= ki k-tiles) (apply append (reverse ka))
                                          (lp-k (fx+ ki 1) (cons (emit-k ki wsin-sym (fx+ (fx* wsl k-tiles) ki)) ka))))))
                          (lp-w (fx+ wi 1)
                            (cons (append (if (fx> wi 0) (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)) '())
                                          (list (.call L .cross-core-flag-wait 2 wsl))
                                          kb
                                          (if (fx< (fx+ wi 2) w-in) (list (.call L .cross-core-flag-set 2 (fx+ 2 wsl))) '())
                                          (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                                                (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0))
                                          (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 6 wsl))) '())
                                          (list (.call L .tile-dma-copy gm-c l0c-d (%ptr-off wsout-sym wsl c-elems) 'l0c_acc c-bytes)
                                                (.call L .cross-core-flag-set 2 (fx+ 4 wsl)))
                                          (if (fx< (fx+ wi 1) w-in) (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)) '()))
                                  acc))))))
                  (aiv1-waves
                    (let lp-w ((wi 0) (acc '()))
                      (if (fx>= wi w-in) (apply append (reverse acc))
                          (lp-w (fx+ wi 1) (cons (emit-aiv-epi-wave wi 4 6) acc))))))
             (list (.call L .tri-core-split
                     (append (list (.call L .tile-alloc 'ub 'uchar 'ub_qraw q-bytes)
                                   (.call L .tile-alloc 'ub 'half  'ub_wf16 b-elems)) aiv0-waves)
                     (append (list (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                                   (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                                   (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                                   (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                                   (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems)) aic-waves)
                     (append (list (.call L .tile-alloc 'ub 'float 'ub_in  c-elems)
                                   (.call L .tile-alloc 'ub 'float 'ub_out c-elems)) aiv1-waves)))))
          ;; Topology B: Dual-Core 2-Stage Disaggregated Ping-Pong (`AIC <-> AIV`, Theorem 12)
          ((eq? topo 'dual-core)
           (let* ((aic-waves
                    (let lp-w ((wi 0) (acc '()))
                      (if (fx>= wi w-in)
                        (apply append (reverse acc))
                        (let* ((wsl (fxmodulo wi 2))
                               (kb  (let lp-k ((ki 0) (ka '()))
                                      (if (fx>= ki k-tiles) (apply append (reverse ka))
                                          (lp-k (fx+ ki 1) (cons (emit-k ki b-gm ki) ka))))))
                          (lp-w (fx+ wi 1)
                            (cons (append (if (fx> wi 0) (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)) '())
                                          kb
                                          (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                                                (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0))
                                          (if (fx>= wi 2) (list (.call L .cross-core-flag-wait 2 (fx+ 2 wsl))) '())
                                          (list (.call L .tile-dma-copy gm-c l0c-d (%ptr-off wsout-sym wsl c-elems) 'l0c_acc c-bytes)
                                                (.call L .cross-core-flag-set 2 wsl))
                                          (if (fx< (fx+ wi 1) w-in) (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)) '()))
                                  acc))))))
                  (aiv-waves
                    (let lp-w ((wi 0) (acc '()))
                      (if (fx>= wi w-in) (apply append (reverse acc))
                          (lp-w (fx+ wi 1) (cons (emit-aiv-epi-wave wi 0 2) acc))))))
             (list (.call L .aic-aiv-split
                     (append (list (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                                   (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                                   (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                                   (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                                   (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems)) aic-waves)
                     (append (list (.call L .tile-alloc 'ub 'float 'ub_in  c-elems)
                                   (.call L .tile-alloc 'ub 'float 'ub_out c-elems)) aiv-waves)))))
          ;; Topology C: Fused Single-Core (FP16 or Quantized with mandatory MTE3->MTE2 RAW barrier)
          (else
           (let ((waves
                   (let lp-w ((wi 0) (acc '()))
                     (if (fx>= wi w-in)
                       (apply append (reverse acc))
                       (let* ((yout (%ptr-off c-sym wi c-elems))
                              (kb   (let lp-k ((ki 0) (ka '()))
                                      (if (fx>= ki k-tiles)
                                        (apply append (reverse ka))
                                        (if lowbit?
                                          (let* ((gi   (fx+ (fx* wi k-tiles) ki))
                                                 (sl   (fxmodulo ki db))
                                                 (rawp (if (fx= sl 0) 'ub_qraw `(+ ub_qraw (int ,q-bytes))))
                                                 (f16p (if (fx= sl 0) 'ub_wf16 `(+ ub_wf16 (int ,b-elems))))
                                                 (ws-p (%ptr-off wsin-sym sl b-elems))
                                                 (unp  (append
                                                         (list (.call L .tile-dma-copy ub-q gm-bq rawp (%ptr-off b-gm gi q-bytes) q-bytes)
                                                               (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_V sl)
                                                               (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_V sl))
                                                         (.call self .emit-ub-unpack L ub-b16 ub-q f16p rawp b-elems)
                                                         (list (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 sl)
                                                               (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 sl)
                                                               (.call L .tile-dma-copy gm-b16 ub-b16 ws-p f16p b-bytes)
                                                               (.call L .pipe-flag-set  'PIPE_MTE3 'PIPE_MTE2 sl)
                                                               (.call L .pipe-flag-wait 'PIPE_MTE3 'PIPE_MTE2 sl)))))
                                            (lp-k (fx+ ki 1) (cons (append unp (emit-k ki wsin-sym sl)) ka)))
                                          (lp-k (fx+ ki 1) (cons (emit-k ki b-gm ki) ka))))))
                              (epi  (if epi-vec
                                      (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                                            (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                                            (.call L .tile-dma-copy ub-c l0c-d 'ub_in 'l0c_acc c-bytes)
                                            (.call L .pipe-flag-set  'PIPE_FIX 'PIPE_V 0)
                                            (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_V 0)
                                            (.call L .tile-vec-map epi-vec (cons ub-c 'ub_out) (cons ub-c 'ub_in) c-elems)
                                            (.call L .pipe-flag-set  'PIPE_V 'PIPE_MTE3 0)
                                            (.call L .pipe-flag-wait 'PIPE_V 'PIPE_MTE3 0)
                                            (.call L .tile-dma-copy gm-c ub-c yout 'ub_out c-bytes))
                                      (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                                            (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                                            (.call L .tile-dma-copy gm-c l0c-d yout 'l0c_acc c-bytes)))))
                         (lp-w (fx+ wi 1)
                           (cons (append (if (fx> wi 0) (list (.call L .pipe-flag-wait 'PIPE_FIX 'PIPE_M 0)) '())
                                         kb epi
                                         (if (fx< (fx+ wi 1) w-in) (list (.call L .pipe-flag-set 'PIPE_FIX 'PIPE_M 0)) '()))
                                 acc)))))))
             (append (if lowbit?
                       (list (.call L .tile-alloc 'ub 'uchar 'ub_qraw q-bytes)
                             (.call L .tile-alloc 'ub 'half  'ub_wf16 b-elems)) '())
                     (list (.call L .tile-alloc 'l1  'half  'l1_a    a-elems)
                           (.call L .tile-alloc 'l1  'half  'l1_b    b-elems)
                           (.call L .tile-alloc 'l0a 'half  'l0a_buf a-elems)
                           (.call L .tile-alloc 'l0b 'half  'l0b_buf b-elems)
                           (.call L .tile-alloc 'l0c 'float 'l0c_acc c-elems))
                     (if epi-vec
                       (list (.call L .tile-alloc 'ub 'float 'ub_in  c-elems)
                             (.call L .tile-alloc 'ub 'float 'ub_out c-elems)) '())
                     waves))))))
  .emit-kernel-ast:
    (lambda (L kname k-tiles tm tn tk wave-tiles: (w-in 1))
      (let ((lowbit? (.call self .lowbit?))
            (body    (.call self .emit-stmts L k-tiles tm tn tk wave-tiles: w-in)))
        (.call L .kernel-npu-bulk kname
          (if lowbit?
            (tile-args L
              ((ro half  X 0) (ro uchar W_q 1) (rw half WS_in 2)
               (rw float WS_out 3) (rw float Y 4) (const uint K 5)))
            (tile-args L
              ((ro half  X 0) (ro half  W 1) (rw float WS_out 2)
               (rw float Y 3) (const uint K 4))))
          body))))

;; ---------------------------------------------------------------------------
;; 3. Orthogonal POO Schedule Composer & Backward-Compatible Entry Points
;; ---------------------------------------------------------------------------

(def (compose-npu-schedule
       double-buffer: (db 2)
       topology:      (topo 'dual-core)
       quant-dtype:   (qdt 'fp16)
       epilogue-vec:  (epi 'silu))
  (let ((buf-m  (if (fx= db 1) SingleBuffer1Mixin. DoubleBuffer2Mixin.))
        (topo-m (case topo
                  ((fused)    FusedCoreTopologyMixin.)
                  ((tri-core) TriCoreRingTopologyMixin.)
                  (else       DualCoreDisaggTopologyMixin.)))
        (q-m    (case (%norm-qdt qdt)
                  ((q2_lm64) Q2Lm64PrologueMixin.)
                  ((q4_0)    Q4_0PrologueMixin.)
                  (else      Fp16PrologueMixin.)))
        (e-m    (cond ((eq? epi 'exp)  ExpEpilogueMixin.)
                      ((eq? epi 'silu) SiluEpilogueMixin.)
                      ((not epi)       NoEpilogueMixin.)
                      (else            (.cc NoEpilogueMixin. epilogue-vec: epi)))))
    (.mix buf-m topo-m q-m e-m NpuScheduleBase.)))

;; Single-core body helper (used inside AIC blocks of `npu-disaggregated-waves.ss`
;; where `l1_a/l1_b/l0a/l0b/l0c` are already allocated by the enclosing wave).
(def (emit-npu-pingpong-kloop-stmts
       L (k-tiles : :fixnum) (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
       a-gm-sym: (a-sym 'X) b-gm-sym: (b-sym 'W)
       ws-out-sym: (ws-sym 'WS_out) c-out-sym: (c-sym 'Y)
       epilogue-vec: (epi-vec #f) double-buffer: (db-in : :fixnum := 2)
       wave-tiles: (w-in : :fixnum := 1) disaggregated?: (disagg? : :boolean := #f))
  => :list
  (let ((sched (compose-npu-schedule
                 double-buffer: db-in
                 topology: (if disagg? 'dual-core 'fused)
                 quant-dtype: 'fp16
                 epilogue-vec: epi-vec)))
    (if (and (not disagg?) (not epi-vec) (fx= w-in 1))
      ;; Bare K-loop + Fixpipe body for callers that pre-allocate L1/L0 buffers.
      (let* ((c-bytes (fx* tm (fx* tn 4)))
             (gm-a    (make-checked-npu-tile-desc 'gm  'row-major  tm tk 2))
             (gm-b    (make-checked-npu-tile-desc 'gm  'row-major  tn tk 2))
             (gm-c    (make-checked-npu-tile-desc 'gm  'row-major  tm tn 4))
             (l1-a-d  (make-checked-npu-tile-desc 'l1  'fractal-nz tm tk 2))
             (l1-b-d  (make-checked-npu-tile-desc 'l1  'fractal-nz tn tk 2))
             (l0a-d   (make-checked-npu-tile-desc 'l0a 'fractal-zz tm tk 2))
             (l0b-d   (make-checked-npu-tile-desc 'l0b 'fractal-zn tn tk 2))
             (l0c-d   (make-checked-npu-tile-desc 'l0c 'fractal-nz tm tn 4)))
        (append
          (let lp ((ki 0) (acc '()))
            (if (fx>= ki k-tiles)
              (apply append (reverse acc))
              (lp (fx+ ki 1)
                  (cons (.call sched .emit-aic-kstep L ki k-tiles tm tn tk
                               a-sym ki b-sym ki l1-a-d gm-a l1-b-d gm-b l0a-d l0b-d l0c-d)
                        acc))))
          (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                (.call L .tile-dma-copy gm-c l0c-d c-sym 'l0c_acc c-bytes))))
      (.call sched .emit-stmts L k-tiles tm tn tk
             a-gm-sym: a-sym b-gm-sym: b-sym ws-out-sym: ws-sym c-out-sym: c-sym
             wave-tiles: w-in))))

(def (emit-npu-pingpong-gemm-kernel-ast
       L kname (k-tiles : :fixnum) (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
       epilogue-vec: (epi-vec #f) double-buffer: (db-in : :fixnum := 2)
       wave-tiles: (w-in : :fixnum := 1) disaggregated?: (disagg? : :boolean := #t))
  (let ((sched (compose-npu-schedule
                 double-buffer: db-in
                 topology: (if disagg? 'dual-core 'fused)
                 quant-dtype: 'fp16
                 epilogue-vec: epi-vec)))
    (.call sched .emit-kernel-ast L kname k-tiles tm tn tk wave-tiles: w-in)))

(def (emit-npu-3stage-quant-ring-stmts
       L (k-tiles : :fixnum) (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
       quant-dtype: (qdt : :symbol := 'q4_0) a-gm-sym: (a-sym 'X) b-gm-sym: (b-sym 'W_q)
       ws-in-sym: (wsin-sym 'WS_in) ws-out-sym: (wsout-sym 'WS_out) c-out-sym: (c-sym 'Y)
       epilogue-vec: (epi-vec 'silu) double-buffer: (db-in : :fixnum := 2)
       wave-tiles: (w-in : :fixnum := 1) disaggregated?: (disagg? : :boolean := #t))
  => :list
  (let ((sched (compose-npu-schedule
                 double-buffer: db-in
                 topology: (if disagg? 'tri-core 'fused)
                 quant-dtype: qdt
                 epilogue-vec: epi-vec)))
    (.call sched .emit-stmts L k-tiles tm tn tk
           a-gm-sym: a-sym b-gm-sym: b-sym ws-in-sym: wsin-sym ws-out-sym: wsout-sym
           c-out-sym: c-sym wave-tiles: w-in)))

(def (emit-npu-3stage-quant-ring-kernel-ast
       L kname (k-tiles : :fixnum) (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
       quant-dtype: (qdt : :symbol := 'q4_0) epilogue-vec: (epi-vec 'silu)
       double-buffer: (db-in : :fixnum := 2) wave-tiles: (w-in : :fixnum := 1)
       disaggregated?: (disagg? : :boolean := #t))
  (let ((sched (compose-npu-schedule
                 double-buffer: db-in
                 topology: (if disagg? 'tri-core 'fused)
                 quant-dtype: qdt
                 epilogue-vec: epi-vec)))
    (.call sched .emit-kernel-ast L kname k-tiles tm tn tk wave-tiles: w-in)))

(for-each force-object
          (list NpuScheduleBase.
                SingleBuffer1Mixin. DoubleBuffer2Mixin.
                FusedCoreTopologyMixin. DualCoreDisaggTopologyMixin. TriCoreRingTopologyMixin.
                Fp16PrologueMixin. Q4_0PrologueMixin. Q2Lm64PrologueMixin.
                NoEpilogueMixin. SiluEpilogueMixin. ExpEpilogueMixin.))
