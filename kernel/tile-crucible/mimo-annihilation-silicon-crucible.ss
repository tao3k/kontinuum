;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Silicon Crucible for MIMO `8x8` Dark-Slot Multiplexing, Ordered-Spine
;;; Fused `RMSNorm + Q4_0_GPU`, and Super-Block IEEE-754 Machine-Epsilon
;;; Annihilation (`kernel/tile-crucible/mimo-annihilation-silicon-crucible.ss`).
;;;
;;; Pure Gerbil Scheme (Tier-4 `Kernel.tile-crucible`, ZERO C/FFI imports — drives
;;; Apple Silicon strictly through the blind `mtl-cap-*` capability interface).

(import (only-in :clan/poo/object .def .o .@ .call force-object)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 fnv64-f32vector f32-bit-equal?)
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/msl-staging-core
                 emit-msl-sexpr)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-annihilation-ast
                 emit-super-affine-annihilation-msl
                 emit-gqa-super-affine-annihilation-msl)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/gpu-quant-tiles
                 Q4GpuTilePackOp.)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/mimo-dark-slot-tiles
                 emit-mimo-dark-slot-tiles-ast)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/ordered-spine-fused-quant-tiles
                 FusedRmsNormQ4TileLinearOp.)
        (only-in :tao3k/kontinuum/kernel/tile-schedule/ordered-egraph-cps-mimo
                 evaluate-super-affine-ieee-annihilation)
        (only-in :tao3k/kontinuum/std/contracts/gpu-tape-capability
                 gpu-cap-healthy?
                 gpu-cap-compile-pso!
                 gpu-cap-buf-alloc!
                 gpu-cap-buf-xfer!
                 gpu-cap-cb-dispatch-batch!)
        "./silicon-crucible-helpers.ss"
        :std/sync/atomic)

(export
  emit-mimo-and-fused-rmsnorm-msl
  run-mimo-dark-slot-metal-eval
  run-fused-rmsnorm-q4gpu-metal-eval
  run-super-affine-annihilation-metal-eval
  run-gqa-super-affine-annihilation-metal-eval
  mimo-dark-slot-shape-valid?
  fused-rmsnorm-q4gpu-shape-valid?
  super-affine-shape-valid?
  gqa-super-affine-shape-valid?
  crucible-seed-gqa-qkv-buffers
  mimo-crucible-kernel-known?
  mimo-annihilation-crucible-sealed?
  MimoAnnihilationSiliconCrucible.)

(declare (block) (standard-bindings) (extended-bindings))

(def +mimo-max-batch-rows+ 8)
(def +mimo-tile-n-align+ 32)
(def +mimo-tile-k-align+ 64)
(def +f32-bits-0p125+ (##flonum->ieee754-32 0.125))
(def +f32-bits-0p0+ (##flonum->ieee754-32 0.0))

;; Load-time immutable O(1) primary-spine expert set and kernel entrypoint registry.
(def +mimo-primary-spine-expert-set+
  (let ((ht (make-hash-table-eq)))
    (for-each (lambda (e) (hash-put! ht e #t)) '(3 7 15 31 42 63 77 99))
    ht))

(def +mimo-crucible-kernel-set+
  (let ((ht (make-hash-table)))
    (for-each (lambda (k) (hash-put! ht k #t))
      '("mg_pack_q4_gpu_tile"
        "mg_mimo_qmm_q4gpu_m8"
        "mg_mimo_moe_subset_gate_b"
        "mg_coherent_ticket_handoff_b"
        "kont_ref_rmsnorm_256"
        "mg_rmsnorm_qmm_q4gpu_m8"
        "kont_super_envelope_build"
        "kont_ref_full_attn"
        "kont_super_annihilation_attn"
        "kont_gqa_super_envelope_build"
        "kont_gqa_ref_full_attn"
        "kont_gqa_super_annihilation_attn"))
    ht))

(def *mimo-fused-msl-cache* (make-atomic-box #f))

(def (mimo-crucible-kernel-known? name) => :boolean
  (and (string? name) (hash-ref +mimo-crucible-kernel-set+ name #f) #t))

(def (mimo-dark-slot-shape-valid? N K B-pri B-tot iters) => :boolean
  (and (fixnum? N) (fx> N 0) (fx= (fxand N (fx- +mimo-tile-n-align+ 1)) 0)
       (fixnum? K) (fx> K 0) (fx= (fxand K (fx- +mimo-tile-k-align+ 1)) 0)
       (fixnum? B-pri) (fixnum? B-tot)
       (fx>= B-pri 1) (fx< B-pri B-tot) (fx<= B-tot +mimo-max-batch-rows+)
       (fixnum? iters) (fx> iters 0)))

(def (fused-rmsnorm-q4gpu-shape-valid? N K B iters) => :boolean
  (and (fixnum? N) (fx> N 0) (fx= (fxand N (fx- +mimo-tile-n-align+ 1)) 0)
       (fixnum? K) (fx> K 0) (fx= (fxand K (fx- +mimo-tile-k-align+ 1)) 0)
       (fixnum? B) (fx>= B 1) (fx<= B +mimo-max-batch-rows+)
       (fixnum? iters) (fx> iters 0)))

(def (super-affine-shape-valid? B N-kv D sink-blocks local-blocks warmup-iters measure-iters) => :boolean
  (and (fixnum? B) (fx> B 0)
       (fixnum? N-kv) (fx> N-kv 0)
       (fixnum? D) (fx> D 0)
       (fixnum? sink-blocks) (fx>= sink-blocks 0)
       (fixnum? local-blocks) (fx>= local-blocks 0)
       (fixnum? warmup-iters) (fx>= warmup-iters 0)
       (fixnum? measure-iters) (fx> measure-iters 0)))

(def (gqa-super-affine-shape-valid? H-q H-kv N-kv D sink-blocks local-blocks iters) => :boolean
  (and (fixnum? H-q) (fx> H-q 0)
       (fixnum? H-kv) (fx> H-kv 0)
       (fx= (fxmodulo H-q H-kv) 0)
       (fixnum? N-kv) (fx> N-kv 0)
       (fixnum? D) (fx> D 0)
       (fixnum? sink-blocks) (fx>= sink-blocks 0)
       (fixnum? local-blocks) (fx>= local-blocks 0)
       (fixnum? iters) (fx> iters 0)))

;; ── Pure-AST MSL Unit: Q4_0_GPU Pack + MIMO Dark-Slot + Fused RMSNorm ────────

(def (emit-mimo-and-fused-rmsnorm-msl) => :string
  (let ((cached (atomic-box-ref *mimo-fused-msl-cache* (memory-order acquire))))
    (if (string? cached)
      cached
      (let* ((L MetalTileLowering.)
             (k-pack  ((.@ Q4GpuTilePackOp. .emit-ast) L))
             (k-mimos (emit-mimo-dark-slot-tiles-ast L))
             (k-fused ((.@ FusedRmsNormQ4TileLinearOp. .emit-ast) L))
             (k-ref-rms
              (tile-kernel-2d-tid L 'kont_ref_rmsnorm_256
                ((ro float X 0) (ro float W_norm 1) (rw float X_norm 2)
                 (const uint K 3) (const uint B 4) (const float eps 5))
                (decl uint b (gid-x))
                (if (>= b B) ((return)))
                (local-array float sSh 8)
                (local-array float sInv 1)
                (decl uint n4 (shr K (int 2)))
                (decl (gptr-ro float4) x4 (cast-ro float4 (+ X (* (call ulong b) (call ulong K)))))
                (decl (gptr-ro float4) w4 (cast-ro float4 W_norm))
                (decl (gptr-rw float4) o4 (cast (gptr-rw float4) (+ X_norm (* (call ulong b) (call ulong K)))))
                (decl float4 s4 (call float4 (f 0.0)))
                (for (decl uint i tid) (< i n4) (+= i (u 256))
                  (decl float4 v (ref x4 i))
                  (set! s4 (fma v v s4)))
                (decl float ss (warp-sum (+ (+ (field s4 x) (field s4 y)) (+ (field s4 z) (field s4 w)))))
                (if (== lane (u 0)) ((set! (ref sSh sg) ss)))
                (barrier)
                (if (< tid (u 32))
                  ((decl float wv (?: (< tid (u 8)) (ref sSh tid) (f 0.0)))
                   (decl float tot (warp-sum wv))
                   (if (== tid (u 0))
                     ((set! (ref sInv (u 0)) (call rsqrt (+ (/ tot (call float K)) eps)))))))
                (barrier)
                (decl float inv (ref sInv (u 0)))
                (for (decl uint i tid) (< i n4) (+= i (u 256))
                  (set! (ref o4 i) (* (* (ref x4 i) inv) (ref w4 i))))))
             (rendered
              (emit-msl-sexpr
                (append (list 'msl-unit '(include <metal_stdlib>) '(using metal) k-pack)
                        k-mimos
                        (list k-fused k-ref-rms)))))
        (atomic-box-compare-and-swap! *mimo-fused-msl-cache* #f rendered (memory-order acquire-release))
        rendered))))

;; ── 1. Live Metal 3 MIMO 8x8 Dark-Slot + MoE Subset Gate + Ticket Handoff ──

(def (run-mimo-dark-slot-metal-eval
       N: (N 2048) K: (K 2048) B-pri: (B-pri 2) B-tot: (B-tot 8)
       iters: (iters 25))
  (cond
    ((not (mimo-dark-slot-shape-valid? N K B-pri B-tot iters))
     (hash (ok? #f) (reason 'invalid-shape)))
    ((not (gpu-cap-healthy?))
     (hash (ok? #f) (reason 'metal-device-unavailable)))
    (else
    (let* ((msl      (emit-mimo-and-fused-rmsnorm-msl))
           (p-pack   (gpu-cap-compile-pso! msl "mg_pack_q4_gpu_tile"))
           (p-mimo   (gpu-cap-compile-pso! msl "mg_mimo_qmm_q4gpu_m8"))
           (p-moe    (gpu-cap-compile-pso! msl "mg_mimo_moe_subset_gate_b"))
           (p-ticket (gpu-cap-compile-pso! msl "mg_coherent_ticket_handoff_b")))
      (if (or (< p-pack 0) (< p-mimo 0) (< p-moe 0) (< p-ticket 0))
        (hash (ok? #f) (reason 'pso-compile-failed)
              (psos (list p-pack p-mimo p-moe p-ticket)))
        (with-crucible-buf-scope
          (lambda ()
            (let* ((rng      (make-atomic-box #x13572468))
                   (w-raw    (crucible-seed-q4-0-weights-u8 N K 0.08 rng))
                   (x-all    (crucible-seed-f32-vec (* B-tot K) 0.5 rng))
                   (nt32     (fxquotient (+ N 31) 32))
                   (nk64     (fxarithmetic-shift-right K 6))
                   (b-wraw   (crucible-alloc-upload-u8! w-raw))
                   (b-wgpu   (gpu-cap-buf-alloc! (* nt32 nk64 1152)))
                   (b-x      (crucible-alloc-upload-f32! x-all))
                   (b-y-pri  (crucible-alloc-upload-f32! (make-f32vector (* B-tot N) 0.0)))
                   (b-y-mimo (crucible-alloc-upload-f32! (make-f32vector (* B-tot N) 0.0)))
                   (b-y-dark (crucible-alloc-upload-f32! (make-f32vector (* B-tot N) 0.0)))
                   (pri-mask (- (arithmetic-shift 1 B-pri) 1))
                   (all-mask (- (arithmetic-shift 1 B-tot) 1))
                   (drk-mask (bitwise-xor all-mask pri-mask))
                   (op1      (make-u32vector 32 0))
                   (y-pri    (make-f32vector (* B-tot N) 0.0))
                   (y-mimo   (make-f32vector (* B-tot N) 0.0))
                   (y-dark   (make-f32vector (* B-tot N) 0.0)))
              (crucible-pack-cap-op! op1 0 p-pack nt32 nk64 1 128 1 1 (list b-wraw b-wgpu) (list N K))
              (gpu-cap-cb-dispatch-batch! op1 1 1)
              ;; Standalone narrow primary wave vs full 8-row MIMO multiplexed wave
              (crucible-pack-cap-op! op1 0 p-mimo nt32 1 1 128 1 1 (list b-wgpu b-x b-y-pri) (list N K B-pri pri-mask 0))
              (gpu-cap-cb-dispatch-batch! op1 1 3)
              (let ((pri-ns (gpu-cap-cb-dispatch-batch! op1 1 iters)))
                (gpu-cap-buf-xfer! b-y-pri 0 y-pri (* B-tot N 4) 0)
                (crucible-pack-cap-op! op1 0 p-mimo nt32 1 1 128 1 1 (list b-wgpu b-x b-y-mimo) (list N K B-tot all-mask 0))
                (gpu-cap-cb-dispatch-batch! op1 1 3)
                (let ((mimo-ns (gpu-cap-cb-dispatch-batch! op1 1 iters)))
                  (gpu-cap-buf-xfer! b-y-mimo 0 y-mimo (* B-tot N 4) 0)
                  (crucible-pack-cap-op! op1 0 p-mimo nt32 1 1 128 1 1 (list b-wgpu b-x b-y-dark) (list N K B-tot drk-mask 0))
                  (gpu-cap-cb-dispatch-batch! op1 1 1)
                  (gpu-cap-buf-xfer! b-y-dark 0 y-dark (* B-tot N 4) 0)
                  ;; MoE strict primary-spine expert-subset gate check
                  (let* ((pri-0ulp?    (f32-bit-equal? y-pri y-mimo (* B-pri N)))
                         (pri-max-diff (crucible-f32-max-abs-diff y-pri y-mimo (* B-pri N)))
                         (dark-0ulp?   (crucible-f32-range-bit-equal? y-dark y-mimo (* B-pri N) (* B-tot N)))
                         (finite-ok?   (crucible-f32-all-finite-nonzero? y-mimo (* B-tot N)))
                         (K-top        8)
                         (tot-e        (* B-tot K-top))
                         (pri-es       '#(3 7 15 31 42 63 77 99 3 7 15 31 42 63 77 99))
                         (drk-on-es    '#(3 7 15 31 42 63 77 99))
                         (drk-off-es   '#(5 42 11 99 20 88 120 127))
                         (top-idx      (make-u32vector tot-e 0))
                         (top-w        (make-f32vector tot-e 0.125))
                         (dropped      (make-u32vector 1 0)))
                    (let lp ((i 0))
                      (when (fx< i (* B-pri K-top))
                        (u32vector-set! top-idx i (vector-ref pri-es (fxmodulo i (vector-length pri-es))))
                        (lp (fx+ i 1))))
                    ;; Dark row `B_pri`: 100% on-spine -> MUST stay 0-ULP intact!
                    ;; Dark rows `B_pri+1 .. B_tot-1`: off-spine contaminated -> MUST be 100% whole-row evicted!
                    (let lp ((r B-pri))
                      (when (fx< r B-tot)
                        (let ((src (if (fx= r B-pri) drk-on-es drk-off-es)))
                          (let klp ((k 0))
                            (when (fx< k K-top)
                              (u32vector-set! top-idx (+ (* r K-top) k) (vector-ref src k))
                              (klp (fx+ k 1)))))
                        (lp (fx+ r 1))))
                    (let* ((b-tidx      (crucible-alloc-upload-u32! top-idx))
                           (b-tw        (crucible-alloc-upload-f32! top-w))
                           (b-drop      (crucible-alloc-upload-u32! dropped))
                           (top-idx-out (make-u32vector tot-e 0))
                           (top-w-out   (make-f32vector tot-e 0.0))
                           (drop-out    (make-u32vector 1 0))
                           (b-ring      (crucible-alloc-upload-u32! (make-u32vector 8 0)))
                           (ring-out    (make-u32vector 8 0)))
                      (crucible-pack-cap-op! op1 0 p-moe 1 1 1 256 1 1 (list b-tidx b-tw b-drop) (list B-pri B-tot K-top))
                      (gpu-cap-cb-dispatch-batch! op1 1 1)
                      (gpu-cap-buf-xfer! b-tidx 0 top-idx-out (* tot-e 4) 0)
                      (gpu-cap-buf-xfer! b-tw   0 top-w-out   (* tot-e 4) 0)
                      (gpu-cap-buf-xfer! b-drop 0 drop-out    4           0)
                      ;; Coherent monotonic atomic multi-WG ticket epoch handoff check (Theorem 44)
                      (crucible-pack-cap-op! op1 0 p-ticket 1 1 1 32 1 1 (list b-ring) (list 0 1 64 1))
                      (gpu-cap-cb-dispatch-batch! op1 1 1)
                      (crucible-pack-cap-op! op1 0 p-ticket 1 1 1 32 1 1 (list b-ring) (list 0 1 64 1))
                      (gpu-cap-cb-dispatch-batch! op1 1 1)
                      ;; 4 concurrent workgroups in epoch 2 -> must reach 128 + 4 = 132 (0 lost increments!)
                      (crucible-pack-cap-op! op1 0 p-ticket 4 1 1 32 1 1 (list b-ring) (list 0 2 64 1))
                      (gpu-cap-cb-dispatch-batch! op1 1 1)
                      (gpu-cap-buf-xfer! b-ring 0 ring-out 32 0)
                      (let* ((moe-pri-exact?
                              (let lp ((i 0))
                                (or (fx>= i (* (+ B-pri 1) K-top))
                                    (and (= (u32vector-ref top-idx-out i) (u32vector-ref top-idx i))
                                         (= (##flonum->ieee754-32 (f32vector-ref top-w-out i))
                                            +f32-bits-0p125+)
                                         (lp (fx+ i 1))))))
                             (moe-off-spine-zero?
                              (let lp ((i (* (+ B-pri 1) K-top)))
                                (or (fx>= i tot-e)
                                    (and (hash-ref +mimo-primary-spine-expert-set+
                                                   (u32vector-ref top-idx-out i) #f)
                                         (= (##flonum->ieee754-32 (f32vector-ref top-w-out i))
                                            +f32-bits-0p0+)
                                         (lp (fx+ i 1))))))
                             (expected-drops (* (- B-tot B-pri 1) K-top))
                             (got-drops      (u32vector-ref drop-out 0))
                             (ticket-final   (u32vector-ref ring-out 0))
                             (ticket-ok?     (= ticket-final 132))
                             (pri-us         (/ (exact->inexact pri-ns) (* 1000.0 iters)))
                             (mimo-us        (/ (exact->inexact mimo-ns) (* 1000.0 iters)))
                             (eff-row-gain   (* (/ (exact->inexact B-tot) (exact->inexact B-pri))
                                                (/ pri-us (max 1e-6 mimo-us)))))
                        (hash
                          (ok? (and pri-0ulp? dark-0ulp? finite-ok?
                                    moe-pri-exact? moe-off-spine-zero?
                                    (= got-drops expected-drops) ticket-ok?))
                          (primary-zero-ulp? pri-0ulp?)
                          (dark-zero-ulp? dark-0ulp?)
                          (primary-max-diff pri-max-diff)
                          (pri-us pri-us)
                          (mimo-us mimo-us)
                          (latency-ratio (/ mimo-us (max 1e-6 pri-us)))
                          (effective-row-gain eff-row-gain)
                          (moe-pri-exact? moe-pri-exact?)
                          (moe-off-spine-zero? moe-off-spine-zero?)
                          (moe-dropped-off-spine got-drops)
                          (ticket-final ticket-final)
                          (ticket-ok? ticket-ok?)))))))))))))))

;; ── 2. Ordered-Spine Fused `RMSNorm + Q4_0_GPU` Zero-ULP Parity & Speedup ──

(def (run-fused-rmsnorm-q4gpu-metal-eval
       N: (N 2048) K: (K 2048) B: (B 8) iters: (iters 25))
  (cond
    ((not (fused-rmsnorm-q4gpu-shape-valid? N K B iters))
     (hash (ok? #f) (reason 'invalid-shape)))
    ((not (gpu-cap-healthy?))
     (hash (ok? #f) (reason 'metal-device-unavailable)))
    (else
    (let* ((msl     (emit-mimo-and-fused-rmsnorm-msl))
           (p-pack  (gpu-cap-compile-pso! msl "mg_pack_q4_gpu_tile"))
           (p-rms   (gpu-cap-compile-pso! msl "kont_ref_rmsnorm_256"))
           (p-qmm   (gpu-cap-compile-pso! msl "mg_mimo_qmm_q4gpu_m8"))
           (p-fused (gpu-cap-compile-pso! msl "mg_rmsnorm_qmm_q4gpu_m8")))
      (if (or (< p-pack 0) (< p-rms 0) (< p-qmm 0) (< p-fused 0))
        (hash (ok? #f) (reason 'pso-compile-failed)
              (psos (list p-pack p-rms p-qmm p-fused)))
        (with-crucible-buf-scope
          (lambda ()
            (let* ((rng      (make-atomic-box #xCAFE4321))
                   (w-raw    (crucible-seed-q4-0-weights-u8 N K 0.08 rng))
                   (x-in     (crucible-seed-f32-vec (* B K) 0.6 rng))
                   (w-norm   (crucible-seed-f32-vec K 1.1 rng))
                   (nt32     (fxquotient (+ N 31) 32))
                   (nk64     (fxarithmetic-shift-right K 6))
                   (eps-u32  (crucible-f32->u32-bits 1.0e-6))
                   (all-mask (- (arithmetic-shift 1 B) 1))
                   (b-wraw   (crucible-alloc-upload-u8! w-raw))
                   (b-wgpu   (gpu-cap-buf-alloc! (* nt32 nk64 1152)))
                   (b-x      (crucible-alloc-upload-f32! x-in))
                   (b-wn     (crucible-alloc-upload-f32! w-norm))
                   (b-xn     (crucible-alloc-upload-f32! (make-f32vector (* B K) 0.0)))
                   (b-y-ref  (crucible-alloc-upload-f32! (make-f32vector (* B N) 0.0)))
                   (b-y-fus  (crucible-alloc-upload-f32! (make-f32vector (* B N) 0.0)))
                   (op-pack  (make-u32vector 32 0))
                   (ops-ref  (make-u32vector 64 0))
                   (ops-fus  (make-u32vector 32 0))
                   (y-ref    (make-f32vector (* B N) 0.0))
                   (y-fus    (make-f32vector (* B N) 0.0)))
              (crucible-pack-cap-op! op-pack 0 p-pack nt32 nk64 1 128 1 1 (list b-wraw b-wgpu) (list N K))
              (gpu-cap-cb-dispatch-batch! op-pack 1 1)
              (crucible-pack-cap-op! ops-ref 0 p-rms B 1 1 256 1 1 (list b-x b-wn b-xn) (list K B eps-u32))
              (crucible-pack-cap-op! ops-ref 1 p-qmm nt32 1 1 128 1 1 (list b-wgpu b-xn b-y-ref) (list N K B all-mask 0))
              (crucible-pack-cap-op! ops-fus 0 p-fused nt32 1 1 128 1 1 (list b-wgpu b-x b-wn b-y-fus) (list N K B 0 0 eps-u32))
              (gpu-cap-cb-dispatch-batch! ops-ref 2 3)
              (gpu-cap-cb-dispatch-batch! ops-fus 1 3)
              (let* ((ref-ns  (gpu-cap-cb-dispatch-batch! ops-ref 2 iters))
                     (fus-ns  (gpu-cap-cb-dispatch-batch! ops-fus 1 iters)))
                (gpu-cap-buf-xfer! b-y-ref 0 y-ref (* B N 4) 0)
                (gpu-cap-buf-xfer! b-y-fus 0 y-fus (* B N 4) 0)
                (let* ((eq?     (f32-bit-equal? y-ref y-fus (* B N)))
                       (max-d   (crucible-f32-max-abs-diff y-ref y-fus (* B N)))
                       (ref-us  (/ (exact->inexact ref-ns) (* 1000.0 iters)))
                       (fus-us  (/ (exact->inexact fus-ns) (* 1000.0 iters)))
                       (fn-ok?  (crucible-f32-all-finite-nonzero? y-fus (* B N))))
                  (hash
                    (ok? (and eq? fn-ok?))
                    (zero-ulp? eq?)
                    (max-abs-diff max-d)
                    (fnv64-ref (fnv64-f32vector y-ref (* B N)))
                    (fnv64-fused (fnv64-f32vector y-fus (* B N)))
                    (ref-us ref-us)
                    (fused-us fus-us)
                    (speedup (/ ref-us (max 1e-6 fus-us))))))))))))))

;; ── 3. Single-Head / Batched Super32 Directed-Affine IEEE-754 Annihilation ──

(def (run-super-affine-annihilation-metal-eval
       (B : :fixnum := 4)
       (N-kv : :fixnum := 4096)
       (D : :fixnum := 128)
       (sink-blocks : :fixnum := 1)
       (local-blocks : :fixnum := 1)
       (warmup-iters : :fixnum := 2)
       (measure-iters : :fixnum := 10))
  (cond
    ((not (super-affine-shape-valid? B N-kv D sink-blocks local-blocks warmup-iters measure-iters))
     (hash (ok? #f) (reason 'invalid-shape)))
    ((not (gpu-cap-healthy?))
     (hash (ok? #f) (reason 'metal-device-unavailable)))
    (else
    (let* ((n-blocks (quotient (+ N-kv 31) 32))
           (scale    (/ 1.0 (sqrt (exact->inexact D))))
           (cutoff   (+ 18.0 (log (exact->inexact (max 1 n-blocks))) 6.0))
           (oracle   (evaluate-super-affine-ieee-annihilation
                       (f32vector 1.0 -1.0 1.0 -1.0)
                       (f32vector -0.1 -0.1 -0.1 -0.1)
                       (f32vector  0.1  0.1  0.1  0.1)
                       0.5 40.0 (make-f32vector 4 0.5) n-blocks #t #f))
           (msl-src  (emit-super-affine-annihilation-msl))
           (p-env    (gpu-cap-compile-pso! msl-src "kont_super_envelope_build"))
           (p-ref    (gpu-cap-compile-pso! msl-src "kont_ref_full_attn"))
           (p-ann    (gpu-cap-compile-pso! msl-src "kont_super_annihilation_attn")))
      (if (or (< p-env 0) (< p-ref 0) (< p-ann 0))
        (hash (ok? #f) (reason 'pso-compile-failed)
              (psos (list p-env p-ref p-ann)))
        (let* ((rng     (make-atomic-box #x55AA3311))
               (q-vec   (make-f32vector (* B D) 0.0))
               (k-vec   (crucible-seed-f32-vec (* N-kv D) 0.12 rng))
               (v-vec   (crucible-seed-f32-vec (* N-kv D) 0.50 rng))
               (z-stats (make-u32vector 4 0))
               (stats   (make-u32vector 4 0))
               (o-ref   (make-f32vector (* B D) 0.0))
               (o-ann   (make-f32vector (* B D) 0.0)))
          (let blp ((b 0))
            (when (fx< b B)
              (let dlp ((d 0))
                (when (fx< d D)
                  (f32vector-set! q-vec (fx+ (fx* b D) d) (if (even? d) 1.0 -1.0))
                  (dlp (fx+ d 1))))
              (blp (fx+ b 1))))
          (for-each
            (lambda (tok)
              (when (fx< tok N-kv)
                (let dlp ((d 0))
                  (when (fx< d D)
                    (f32vector-set! k-vec (fx+ (fx* tok D) d) (if (even? d) 3.6 -3.6))
                    (f32vector-set! v-vec (fx+ (fx* tok D) d)
                                    (+ 0.5 (* 0.01 (exact->inexact (fxmodulo d 17)))))
                    (dlp (fx+ d 1))))))
            (list 0 1 2 3 (quotient N-kv 2)))
          (with-crucible-buf-scope
            (lambda ()
              (let* ((b-q     (crucible-alloc-upload-f32! q-vec))
                     (b-k     (crucible-alloc-upload-f32! k-vec))
                     (b-v     (crucible-alloc-upload-f32! v-vec))
                     (b-kmin  (gpu-cap-buf-alloc! (* n-blocks D 4)))
                     (b-kmax  (gpu-cap-buf-alloc! (* n-blocks D 4)))
                     (b-o     (gpu-cap-buf-alloc! (* B D 4)))
                     (b-stats (gpu-cap-buf-alloc! 16))
                     (bufs    (list b-q b-k b-v b-kmin b-kmax b-o b-stats))
                     (imms    (list B N-kv D n-blocks
                                    (crucible-f32->u32-bits scale)
                                    (crucible-f32->u32-bits cutoff)
                                    sink-blocks local-blocks))
                     (env-ops (make-u32vector 32 0))
                     (ref-ops (make-u32vector 32 0))
                     (ann-ops (make-u32vector 32 0)))
                (crucible-pack-cap-op! env-ops 0 p-env n-blocks 1 1 128 1 1 bufs imms)
                (crucible-pack-cap-op! ref-ops 0 p-ref B        1 1 128 1 1 bufs imms)
                (crucible-pack-cap-op! ann-ops 0 p-ann B        1 1 128 1 1 bufs imms)
                (gpu-cap-cb-dispatch-batch! env-ops 1 1)
                (gpu-cap-buf-xfer! b-stats 0 z-stats 16 1)
                (gpu-cap-cb-dispatch-batch! ref-ops 1 1)
                (gpu-cap-buf-xfer! b-o 0 o-ref (* B D 4) 0)
                (gpu-cap-buf-xfer! b-stats 0 z-stats 16 1)
                (gpu-cap-cb-dispatch-batch! ann-ops 1 1)
                (gpu-cap-buf-xfer! b-o 0 o-ann (* B D 4) 0)
                (gpu-cap-buf-xfer! b-stats 0 stats 16 0)
                (when (fx> warmup-iters 0)
                  (gpu-cap-cb-dispatch-batch! ref-ops 1 warmup-iters)
                  (gpu-cap-cb-dispatch-batch! ann-ops 1 warmup-iters))
                (let* ((ref-ns   (gpu-cap-cb-dispatch-batch! ref-ops 1 measure-iters))
                       (ann-ns   (gpu-cap-cb-dispatch-batch! ann-ops 1 measure-iters))
                       (ref-us   (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact measure-iters))))
                       (ann-us   (/ (exact->inexact ann-ns) (* 1000.0 (exact->inexact measure-iters))))
                       (speedup  (if (> ann-us 0.0) (/ ref-us ann-us) 0.0))
                       (skipped  (u32vector-ref stats 0))
                       (evaled   (u32vector-ref stats 1))
                       (tot-blks (+ skipped evaled))
                       (skip-pct (if (> tot-blks 0)
                                   (* 100.0 (/ (exact->inexact skipped) (exact->inexact tot-blks)))
                                   0.0))
                       (ref-h    (fnv64-f32vector o-ref (* B D)))
                       (ann-h    (fnv64-f32vector o-ann (* B D)))
                       (bit-eq?  (f32-bit-equal? o-ref o-ann (* B D)))
                       (finite?  (crucible-f32-all-finite-nonzero? o-ann (* B D)))
                       (max-d    (crucible-f32-max-abs-diff o-ref o-ann (* B D))))
                  (hash (ok?              (and bit-eq? finite? (= ref-h ann-h) (> skipped 0)))
                        (zero-ulp?        bit-eq?)
                        (finite?          finite?)
                        (oracle-admitted? (.@ oracle skip-v-block?))
                        (cutoff           cutoff)
                        (skipped-blocks   skipped)
                        (evaluated-blocks evaled)
                        (skip-pct         skip-pct)
                        (ref-fnv64        ref-h)
                        (ann-fnv64        ann-h)
                        (max-diff         max-d)
                        (ref-us           ref-us)
                        (ann-us           ann-us)
                        (speedup          speedup)
                        (shape            (list B N-kv D)))))))))))))

(def (crucible-seed-gqa-qkv-buffers (H-q : :fixnum) (H-kv : :fixnum) (N-kv : :fixnum) (D : :fixnum))
  (unless (gqa-super-affine-shape-valid? H-q H-kv N-kv D 0 0 1)
    (error "crucible-seed-gqa-qkv-buffers: invalid GQA shape" H-q H-kv N-kv D))
  (let* ((rng      (make-atomic-box #x99887766))
         (q-vec    (make-f32vector (* H-q D) 0.0))
         (k-vec    (crucible-seed-f32-vec (* H-kv N-kv D) 0.12 rng))
         (v-vec    (crucible-seed-f32-vec (* H-kv N-kv D) 0.50 rng))
         (kv-h-str (* N-kv D))
         (gqa-r    (fxquotient H-q H-kv)))
    (let hlp ((hkv 0))
      (when (fx< hkv H-kv)
        (let ((hq0 (fx* hkv gqa-r)))
          (let glp ((g 0))
            (when (fx< g gqa-r)
              (let dlp ((d 0))
                (when (fx< d D)
                  (f32vector-set! q-vec (+ (* (+ hq0 g) D) d) (if (even? d) 1.0 -1.0))
                  (dlp (fx+ d 1))))
              (glp (fx+ g 1))))
          (for-each
            (lambda (tok)
              (when (fx< tok N-kv)
                (let dlp ((d 0))
                  (when (fx< d D)
                    (f32vector-set! k-vec (+ (* hkv kv-h-str) (* tok D) d)
                                    (if (even? d) 3.8 -3.8))
                    (f32vector-set! v-vec (+ (* hkv kv-h-str) (* tok D) d)
                                    (+ 0.5 (* 0.01 (exact->inexact (fxmodulo d 17)))))
                    (dlp (fx+ d 1))))))
            (list 0 1 2 3 (quotient N-kv 2))))
        (hlp (fx+ hkv 1))))
    (values q-vec k-vec v-vec)))

;; ── 4. Long-Context Multi-Head GQA Super32 IEEE-754 Annihilation ────────────

(def (run-gqa-super-affine-annihilation-metal-eval
       H-q: (H-q 16) H-kv: (H-kv 2) N-kv: (N-kv 16384) D: (D 128)
       sink-blocks: (sink-blocks 2) local-blocks: (local-blocks 2) iters: (iters 3))
  (cond
    ((not (gqa-super-affine-shape-valid? H-q H-kv N-kv D sink-blocks local-blocks iters))
     (hash (ok? #f) (reason 'invalid-shape)))
    ((not (gpu-cap-healthy?))
     (hash (ok? #f) (reason 'metal-device-unavailable)))
    (else
    (let* ((msl   (emit-gqa-super-affine-annihilation-msl))
           (p-env (gpu-cap-compile-pso! msl "kont_gqa_super_envelope_build"))
           (p-ref (gpu-cap-compile-pso! msl "kont_gqa_ref_full_attn"))
           (p-ann (gpu-cap-compile-pso! msl "kont_gqa_super_annihilation_attn")))
      (if (or (< p-env 0) (< p-ref 0) (< p-ann 0))
        (hash (ok? #f) (reason 'pso-compile-failed)
              (psos (list p-env p-ref p-ann)))
        (let* ((n-blocks (fxquotient (+ N-kv 31) 32))
               (scale    (/ 1.0 (sqrt (exact->inexact D))))
               (cutoff   (+ 18.0 (log (exact->inexact (max 1 n-blocks))) 6.0)))
          (let-values (((q-vec k-vec v-vec) (crucible-seed-gqa-qkv-buffers H-q H-kv N-kv D)))
            (with-crucible-buf-scope
            (lambda ()
              (let* ((b-q     (crucible-alloc-upload-f32! q-vec))
                     (b-k     (crucible-alloc-upload-f32! k-vec))
                     (b-v     (crucible-alloc-upload-f32! v-vec))
                     (b-kmin  (gpu-cap-buf-alloc! (* H-kv n-blocks D 4)))
                     (b-kmax  (gpu-cap-buf-alloc! (* H-kv n-blocks D 4)))
                     (b-o-ref (gpu-cap-buf-alloc! (* H-q D 4)))
                     (b-o-ann (gpu-cap-buf-alloc! (* H-q D 4)))
                     (b-st-r  (crucible-alloc-upload-u32! (make-u32vector 4 0)))
                     (b-st-a  (crucible-alloc-upload-u32! (make-u32vector 4 0)))
                     (sl-pack (bitwise-ior (arithmetic-shift sink-blocks 16) local-blocks))
                     (imms    (list H-q H-kv N-kv D n-blocks
                                    (crucible-f32->u32-bits scale) (crucible-f32->u32-bits cutoff) sl-pack))
                     (op-env  (make-u32vector 32 0))
                     (op-ref  (make-u32vector 32 0))
                     (op-ann  (make-u32vector 32 0))
                     (o-ref   (make-f32vector (* H-q D) 0.0))
                     (o-ann   (make-f32vector (* H-q D) 0.0))
                     (st-a    (make-u32vector 4 0)))
                (crucible-pack-cap-op! op-env 0 p-env n-blocks H-kv 1 128 1 1
                               (list b-q b-k b-v b-kmin b-kmax b-o-ref b-st-r) imms)
                (crucible-pack-cap-op! op-ref 0 p-ref H-q 1 1 128 1 1
                               (list b-q b-k b-v b-kmin b-kmax b-o-ref b-st-r) imms)
                (crucible-pack-cap-op! op-ann 0 p-ann H-q 1 1 128 1 1
                               (list b-q b-k b-v b-kmin b-kmax b-o-ann b-st-a) imms)
                (gpu-cap-cb-dispatch-batch! op-env 1 1)
                (gpu-cap-cb-dispatch-batch! op-ref 1 1)
                (gpu-cap-cb-dispatch-batch! op-ann 1 1)
                (gpu-cap-buf-xfer! b-o-ref 0 o-ref (* H-q D 4) 0)
                (gpu-cap-buf-xfer! b-o-ann 0 o-ann (* H-q D 4) 0)
                (gpu-cap-buf-xfer! b-st-a  0 st-a  16          0)
                (let* ((eq?     (f32-bit-equal? o-ref o-ann (* H-q D)))
                       (max-d   (crucible-f32-max-abs-diff o-ref o-ann (* H-q D)))
                       (skipped (u32vector-ref st-a 0))
                       (evaled  (u32vector-ref st-a 1))
                       (tot     (max 1 (+ skipped evaled)))
                       (ref-ns  (gpu-cap-cb-dispatch-batch! op-ref 1 iters))
                       (ann-ns  (gpu-cap-cb-dispatch-batch! op-ann 1 iters))
                       (ref-us  (/ (exact->inexact ref-ns) (* 1000.0 (exact->inexact iters))))
                       (ann-us  (/ (exact->inexact ann-ns) (* 1000.0 (exact->inexact iters))))
                       (fn-ok?  (crucible-f32-all-finite-nonzero? o-ann (* H-q D))))
                  (hash
                    (ok? (and eq? fn-ok? (> skipped 0)))
                    (zero-ulp? eq?)
                    (max-abs-diff max-d)
                    (H-q H-q) (H-kv H-kv) (N-kv N-kv) (D D)
                    (cutoff cutoff)
                    (skipped-blocks skipped)
                    (evaluated-blocks evaled)
                    (skip-pct (* 100.0 (/ (exact->inexact skipped) (exact->inexact tot))))
                    (ref-us ref-us)
                    (ann-us ann-us)
                    (speedup (/ ref-us (max 1e-6 ann-us)))))))))))))))

(.def MimoAnnihilationSiliconCrucible.
  identity:               'kernel/tile-crucible/mimo-annihilation-silicon-crucible
  emit-mimo-fused-msl:    emit-mimo-and-fused-rmsnorm-msl
  run-mimo-dark-slot:     run-mimo-dark-slot-metal-eval
  run-fused-rmsnorm-q4:   run-fused-rmsnorm-q4gpu-metal-eval
  run-super-annihilation: run-super-affine-annihilation-metal-eval
  run-gqa-annihilation:   run-gqa-super-affine-annihilation-metal-eval)

(force-object MimoAnnihilationSiliconCrucible.)

(def (mimo-annihilation-crucible-sealed?) => :boolean
  (and (fx= (hash-length +mimo-crucible-kernel-set+) 12)
       (fx= (hash-length +mimo-primary-spine-expert-set+) 8)
       (eq? (.@ MimoAnnihilationSiliconCrucible. identity)
            'kernel/tile-crucible/mimo-annihilation-silicon-crucible)
       (mimo-crucible-kernel-known? "mg_mimo_qmm_q4gpu_m8")
       (mimo-crucible-kernel-known? "kont_gqa_super_annihilation_attn")))
