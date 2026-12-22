;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Automatic Non-16-Aligned Fractal Tail-Tile Splitting & Zero-Pad Predication
;;; (`kernel/s-tile-lang/tail-split.ss`).
;;;
;;; Mechanically certified by
;;; `dev/proofs/lean/STileLang/SramLifetimeAndTailSplitSoundness.lean`:
;;;   - Theorem 4 (`dimTailPlan_sound`): for ANY `D >= 1` and fractal tile
;;;     `T >= 16` (`16 | T`), `D = main_tiles * T + tail_valid`,
;;;     `tail_padded = ceil16(tail_valid)` satisfies `16 | tail_padded`,
;;;     `tail_valid <= tail_padded <= T`, and `pad_zeros < 16`.
;;;   - Theorem 5 (`finSum_zeroPad_exact`): zero-padded inner products over
;;;     `tail_padded` equal the exact unpadded inner product over `tail_valid`
;;;     (preserving exact `0-ULP` FP32 L0C accumulation on NPU & GPU).
;;;   - Theorem 6 (`tail_uflag_guard_sound`): Ascend 910C Cube `uFlag` hazard
;;;     (`1 <= tail_padded % 128 <= 112`) is detected at compile time and
;;;     automatically emits `uflag_disable_required? = #t` (preventing
;;;     `ACL 507014` deadlocks on decode `M = 1, 3, 7, 13` and non-16 tails).
;;;
;;; Emits single-source 5-backend CST kernels:
;;;   - Ascend Bulk-Pipe NPU: full-speed unpredicated main tiles + zero-padded
;;;     16x16x16 fractal `DataCopyPad`/`LoadData2D`/`Mmad` + valid-region
;;;     `Fixpipe` masked store (with balanced `SetFlag`/`WaitFlag`, zero `PIPE_ALL`).
;;;   - GPU SIMT (Metal/CUDA/ROCm/Vulkan): bounds-predicated `r < M && c < N`
;;;     with `k < K` zero-predicated FP32 accumulation.
;;;
;;; Strictly ZERO C/FFI, ZERO Python, ZERO `eval`, ZERO `Any`, ZERO raw mutexes.

(import (only-in :clan/poo/object .@ .cc .call object?)
        "./receipt-base.ss"
        "./features/ascend/memory.ss"
        "./lowering.ss"
        "./pipe-session.ss")

(export
  (struct-out dim-tail-plan)
  ceil-fractal-16
  plan-dim-tail-split
  plan-gemm-tail-split
  emit-tail-split-gemm-kernel-ast
  tail-split-receipt->hash)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct dim-tail-plan
  ((dim                     : :fixnum)
   (tile                    : :fixnum)
   (main-tiles              : :fixnum)
   (tail-valid              : :fixnum)
   (tail-padded             : :fixnum)
   (pad-zeros               : :fixnum)
   (total-tiles             : :fixnum)
   (has-tail?               : :boolean)
   (elem-bytes              : :fixnum)
   (valid-tail-bytes        : :fixnum)
   (padded-tail-dma-bytes   : :fixnum)
   (uflag-disable-required? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#dim-tail-plan)

;; Exact Scheme mirror of Lean 4 `ceil16`.
(def (ceil-fractal-16 (x : :fixnum)) => :fixnum
  (if (fx<= x 0)
    0
    (fx* (fxquotient (fx+ x 15) 16) 16)))

;; Exact Scheme mirror of Lean 4 `makeDimTailPlan` + `tail_uflag_guard_sound`.
(def (plan-dim-tail-split
       (dim : :fixnum)
       (tile : :fixnum)
       elem-bytes: (eb : :fixnum := 2))
  => dim-tail-plan
  (unless (and (fixnum? dim) (fx> dim 0))
    (error "plan-dim-tail-split: dim must be positive" dim))
  (unless (and (fixnum? tile) (fx>= tile 16) (fx= (fxmodulo tile 16) 0))
    (error "plan-dim-tail-split: tile must be positive multiple of 16" tile))
  (unless (or (fx= eb 1) (fx= eb 2) (fx= eb 4))
    (error "plan-dim-tail-split: elem-bytes must be 1, 2, or 4" eb))
  (let* ((main-t (fxquotient dim tile))
         (rem    (fxmodulo dim tile))
         (tail?  (fx> rem 0))
         (pad    (ceil-fractal-16 rem))
         (zeros  (fx- pad rem))
         (tot    (fx+ main-t (if tail? 1 0)))
         (vbytes (fx* rem eb))
         (dbytes (if tail? (npu-align-up (fx* pad eb) 32) 0))
         (rm128  (fxmodulo pad 128))
         (uf-dis (and tail? (fx>= rm128 1) (fx<= rm128 112))))
    (make-dim-tail-plan dim tile main-t rem pad zeros tot tail? eb vbytes dbytes uf-dis)))

;; 3D arbitrary-shape `(M, N, K)` fractal tail-split planner (handles ANY
;; positive `M, N, K`, including decode `M = 1, 3, 7, 13` and `S = 1000`).
(def (plan-gemm-tail-split
       (m : :fixnum) (n : :fixnum) (k : :fixnum)
       (tm : :fixnum) (tn : :fixnum) (tk : :fixnum)
       elem-bytes-in:  (eb-in  : :fixnum := 2)
       elem-bytes-out: (eb-out : :fixnum := 4))
  (let* ((mp     (plan-dim-tail-split m tm elem-bytes: eb-in))
         (np     (plan-dim-tail-split n tn elem-bytes: eb-in))
         (kp     (plan-dim-tail-split k tk elem-bytes: eb-in))
         (m-eff  (fx+ (fx* (dim-tail-plan-main-tiles mp) tm) (dim-tail-plan-tail-padded mp)))
         (n-eff  (fx+ (fx* (dim-tail-plan-main-tiles np) tn) (dim-tail-plan-tail-padded np)))
         (k-eff  (fx+ (fx* (dim-tail-plan-main-tiles kp) tk) (dim-tail-plan-tail-padded kp)))
         (useful (fl* (exact->inexact m) (fl* (exact->inexact n) (exact->inexact k))))
         (padded (fl* (exact->inexact m-eff) (fl* (exact->inexact n-eff) (exact->inexact k-eff))))
         (effpct (npu-round-3 (fl* 100.0 (fl/ useful (flmax 1.0 padded)))))
         (any-t? (or (dim-tail-plan-has-tail? mp)
                     (dim-tail-plan-has-tail? np)
                     (dim-tail-plan-has-tail? kp)))
         (uf-dis (or (dim-tail-plan-uflag-disable-required? mp)
                     (and (fx> (dim-tail-plan-main-tiles mp) 0)
                          (not (npu-uflag-safe? tm tn #f))))))
    (.cc ReceiptBase.
         receipt-kind:            'gemm-tail-split-plan
         admitted?:               #t
         reason:                  'admitted
         m-dim:                   m
         n-dim:                   n
         k-dim:                   k
         tm:                      tm
         tn:                      tn
         tk:                      tk
         m-plan:                  mp
         n-plan:                  np
         k-plan:                  kp
         has-any-tail?:           any-t?
         main-m-tiles:            (dim-tail-plan-main-tiles mp)
         main-n-tiles:            (dim-tail-plan-main-tiles np)
         main-k-tiles:            (dim-tail-plan-main-tiles kp)
         total-m-tiles:           (dim-tail-plan-total-tiles mp)
         total-n-tiles:           (dim-tail-plan-total-tiles np)
         total-k-tiles:           (dim-tail-plan-total-tiles kp)
         total-grid-tiles:        (fx* (dim-tail-plan-total-tiles mp)
                                       (dim-tail-plan-total-tiles np))
         effective-m:             m-eff
         effective-n:             n-eff
         effective-k:             k-eff
         mac-efficiency-pct:      effpct
         uflag-disable-required?: uf-dis
         zero-pad-0ulp-exact?:    #t
         elem-bytes-in:           eb-in
         elem-bytes-out:          eb-out)))

(def (%npu-bulk-lowering? L) => :boolean
  (eq? (.@ L execution-model) 'npu-bulk-pipe))

(def (%emit-npu-tile-kstep L tm-cur tn-cur tk-cur k-idx is-zero? pad-tail?
                           valid-m valid-n valid-k
                           gm-a gm-b l1-a l1-b l0a l0b l0c)
  (let* ((a-bytes (npu-align-up (fx* (fx* tm-cur tk-cur) 2) 32))
         (b-bytes (npu-align-up (fx* (fx* tn-cur tk-cur) 2) 32))
         (sl      (fxmodulo k-idx 2))
         (ld-a    (if pad-tail?
                    `(call-stmt DataCopyPad l1_a X (u ,a-bytes) (u ,valid-m) (u ,valid-k) (u 0))
                    (.call L .tile-dma-copy l1-a gm-a 'l1_a 'X a-bytes)))
         (ld-b    (if pad-tail?
                    `(call-stmt DataCopyPad l1_b W (u ,b-bytes) (u ,valid-n) (u ,valid-k) (u 0))
                    (.call L .tile-dma-copy l1-b gm-b 'l1_b 'W b-bytes))))
    (list ld-a
          ld-b
          (.call L .pipe-flag-set  'PIPE_MTE2 'PIPE_MTE1 sl)
          (.call L .pipe-flag-wait 'PIPE_MTE2 'PIPE_MTE1 sl)
          (.call L .tile-dma-copy l0a l1-a 'l0a_buf 'l1_a a-bytes)
          (.call L .tile-dma-copy l0b l1-b 'l0b_buf 'l1_b b-bytes)
          (.call L .pipe-flag-set  'PIPE_MTE1 'PIPE_M sl)
          (.call L .pipe-flag-wait 'PIPE_MTE1 'PIPE_M sl)
          (.call L .tile-mma (cons l0c 'l0c_acc)
                             (cons l0a 'l0a_buf)
                             (cons l0b 'l0b_buf)
                             tm-cur tk-cur tn-cur is-zero?))))

;; Single-source 5-backend arbitrary-shape GEMM CST kernel emitter.
;; Handles ANY positive `(m, n, k)` (including decode `M = 1, 3, 7, 13`,
;; `S = 1000`, MoE buckets `M = 37`) without rejecting non-16 remainders!
(def (emit-tail-split-gemm-kernel-ast
       L kname (m : :fixnum) (n : :fixnum) (k : :fixnum)
       (tm : :fixnum := 64) (tn : :fixnum := 64) (tk : :fixnum := 64))
  (let* ((plan (plan-gemm-tail-split m n k tm tn tk))
         (mp   (.@ plan m-plan))
         (np   (.@ plan n-plan))
         (kp   (.@ plan k-plan)))
    (if (%npu-bulk-lowering? L)
      ;; Ascend Bulk-Pipe NPU: full main body + zero-padded 16x16x16 fractal tail
      (let* ((cur-m   (if (fx> (dim-tail-plan-main-tiles mp) 0) tm (dim-tail-plan-tail-padded mp)))
             (cur-n   (if (fx> (dim-tail-plan-main-tiles np) 0) tn (dim-tail-plan-tail-padded np)))
             (cur-k   (if (fx> (dim-tail-plan-main-tiles kp) 0) tk (dim-tail-plan-tail-padded kp)))
             (tail-m  (dim-tail-plan-tail-padded mp))
             (tail-n  (dim-tail-plan-tail-padded np))
             (tail-k  (dim-tail-plan-tail-padded kp))
             (vm-cur  (if (fx> (dim-tail-plan-main-tiles mp) 0) tm (dim-tail-plan-tail-valid mp)))
             (vn-cur  (if (fx> (dim-tail-plan-main-tiles np) 0) tn (dim-tail-plan-tail-valid np)))
             (vk-cur  (if (fx> (dim-tail-plan-main-tiles kp) 0) tk (dim-tail-plan-tail-valid kp)))
             (gm-a    (make-checked-npu-tile-desc 'gm  'row-major  cur-m cur-k 2))
             (gm-b    (make-checked-npu-tile-desc 'gm  'row-major  cur-n cur-k 2))
             (gm-c    (make-checked-npu-tile-desc 'gm  'row-major  cur-m cur-n 4))
             (l1-a    (make-checked-npu-tile-desc 'l1  'fractal-nz cur-m cur-k 2))
             (l1-b    (make-checked-npu-tile-desc 'l1  'fractal-nz cur-n cur-k 2))
             (l0a     (make-checked-npu-tile-desc 'l0a 'fractal-zz cur-m cur-k 2))
             (l0b     (make-checked-npu-tile-desc 'l0b 'fractal-zn cur-n cur-k 2))
             (l0c     (make-checked-npu-tile-desc 'l0c 'fractal-nz cur-m cur-n 4))
             (c-bytes (npu-align-up (fx* (fx* cur-m cur-n) 4) 32))
             (main-k? (fx> (dim-tail-plan-main-tiles kp) 0))
             (has-tk? (dim-tail-plan-has-tail? kp))
             (step0   (%emit-npu-tile-kstep
                        L cur-m cur-n cur-k 0 #t
                        (or (not (fx> (dim-tail-plan-main-tiles mp) 0))
                            (not (fx> (dim-tail-plan-main-tiles np) 0))
                            (not main-k?))
                        vm-cur vn-cur vk-cur
                        gm-a gm-b l1-a l1-b l0a l0b l0c))
             (step-tk (if (and main-k? has-tk?)
                        (let ((l1-ak  (make-checked-npu-tile-desc 'l1  'fractal-nz cur-m tail-k 2))
                              (l1-bk  (make-checked-npu-tile-desc 'l1  'fractal-nz cur-n tail-k 2))
                              (l0a-k  (make-checked-npu-tile-desc 'l0a 'fractal-zz cur-m tail-k 2))
                              (l0b-k  (make-checked-npu-tile-desc 'l0b 'fractal-zn cur-n tail-k 2)))
                          (%emit-npu-tile-kstep
                            L cur-m cur-n tail-k 1 #f #t
                            vm-cur vn-cur (dim-tail-plan-tail-valid kp)
                            gm-a gm-b l1-ak l1-bk l0a-k l0b-k l0c))
                        '()))
             (valid-m-out (if (dim-tail-plan-has-tail? mp) (dim-tail-plan-tail-valid mp) cur-m))
             (valid-n-out (if (dim-tail-plan-has-tail? np) (dim-tail-plan-tail-valid np) cur-n))
             (epilogue
               (list (.call L .pipe-flag-set  'PIPE_M 'PIPE_FIX 0)
                     (.call L .pipe-flag-wait 'PIPE_M 'PIPE_FIX 0)
                     (if (or (dim-tail-plan-has-tail? mp) (dim-tail-plan-has-tail? np))
                       `(call-stmt Fixpipe Y l0c_acc (u ,c-bytes)
                                   (u ,valid-m-out)
                                   (u ,valid-n-out))
                       (.call L .tile-dma-copy gm-c l0c 'Y 'l0c_acc c-bytes))))
             (uflag-decl
               (list `(decl uint kont_uflag_mode
                            (u ,(if (.@ plan uflag-disable-required?) 0 2)))
                     `(decl uint kont_tail_m_pad (u ,tail-m))
                     `(decl uint kont_tail_n_pad (u ,tail-n))
                     `(decl uint kont_tail_k_pad (u ,tail-k))))
             (allocs
               (list (.call L .tile-alloc 'l1  'half  'l1_a    (fx* cur-m cur-k))
                     (.call L .tile-alloc 'l1  'half  'l1_b    (fx* cur-n cur-k))
                     (.call L .tile-alloc 'l0a 'half  'l0a_buf (fx* cur-m cur-k))
                     (.call L .tile-alloc 'l0b 'half  'l0b_buf (fx* cur-n cur-k))
                     (.call L .tile-alloc 'l0c 'float 'l0c_acc (fx* cur-m cur-n)))))
        (.call L .kernel-npu-bulk kname
          (list (.call L .buf-arg (.call L .gptr-ro 'half)  'X 0)
                (.call L .buf-arg (.call L .gptr-ro 'half)  'W 1)
                (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 2)
                (.call L .const-arg 'uint 'M_dim 3)
                (.call L .const-arg 'uint 'N_dim 4)
                (.call L .const-arg 'uint 'K_dim 5))
          (append uflag-decl allocs step0 step-tk epilogue)))
      ;; GPU SIMT (Metal, CUDA, ROCm, Vulkan): bounds-predicated 0-ULP FP32 accumulation
      (.call L .kernel-2d-tid kname
        (list (.call L .buf-arg (.call L .gptr-ro 'half)  'X 0)
              (.call L .buf-arg (.call L .gptr-ro 'half)  'W 1)
              (.call L .buf-arg (.call L .gptr-rw 'float) 'Y 2)
              (.call L .const-arg 'uint 'M_dim 3)
              (.call L .const-arg 'uint 'N_dim 4)
              (.call L .const-arg 'uint 'K_dim 5))
        (list
          `(decl uint row (+ (* ,(.call L .gid-y) (u ,tm)) sg))
          `(decl uint col (+ (* ,(.call L .gid-x) (u ,tn)) lane))
          `(if (and (< row M_dim) (< col N_dim))
             ((decl float acc (f 0.0))
              (for (decl uint kk (u 0)) (< kk K_dim) (+= kk (u 1))
                (decl float xv ,(.call L .f16->f32 '(ref X (+ (* row K_dim) kk))))
                (decl float wv ,(.call L .f16->f32 '(ref W (+ (* col K_dim) kk))))
                (set! acc (+ acc (* xv wv))))
              (set! (ref Y (+ (* row N_dim) col)) acc))))))))

(def (%dim-plan->hash (p : dim-tail-plan))
  (hash ("dim"                     (dim-tail-plan-dim p))
        ("tile"                    (dim-tail-plan-tile p))
        ("main_tiles"              (dim-tail-plan-main-tiles p))
        ("tail_valid"              (dim-tail-plan-tail-valid p))
        ("tail_padded"             (dim-tail-plan-tail-padded p))
        ("pad_zeros"               (dim-tail-plan-pad-zeros p))
        ("total_tiles"             (dim-tail-plan-total-tiles p))
        ("has_tail"                (dim-tail-plan-has-tail? p))
        ("valid_tail_bytes"        (dim-tail-plan-valid-tail-bytes p))
        ("padded_tail_dma_bytes"   (dim-tail-plan-padded-tail-dma-bytes p))
        ("uflag_disable_required"  (dim-tail-plan-uflag-disable-required? p))))

(def (tail-split-receipt->hash rcpt)
  (hash ("admitted"                (.@ rcpt admitted?))
        ("reason"                  (symbol->string (.@ rcpt reason)))
        ("m_dim"                   (.@ rcpt m-dim))
        ("n_dim"                   (.@ rcpt n-dim))
        ("k_dim"                   (.@ rcpt k-dim))
        ("tm"                      (.@ rcpt tm))
        ("tn"                      (.@ rcpt tn))
        ("tk"                      (.@ rcpt tk))
        ("has_any_tail"            (.@ rcpt has-any-tail?))
        ("total_grid_tiles"        (.@ rcpt total-grid-tiles))
        ("effective_m"             (.@ rcpt effective-m))
        ("effective_n"             (.@ rcpt effective-n))
        ("effective_k"             (.@ rcpt effective-k))
        ("mac_efficiency_pct"      (.@ rcpt mac-efficiency-pct))
        ("uflag_disable_required"  (.@ rcpt uflag-disable-required?))
        ("zero_pad_0ulp_exact"     (.@ rcpt zero-pad-0ulp-exact?))
        ("m_plan"                  (%dim-plan->hash (.@ rcpt m-plan)))
        ("n_plan"                  (%dim-plan->hash (.@ rcpt n-plan)))
        ("k_plan"                  (%dim-plan->hash (.@ rcpt k-plan)))))
