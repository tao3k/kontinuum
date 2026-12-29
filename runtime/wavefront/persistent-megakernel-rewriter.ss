;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Dual-Occupancy Hardware-Parametric Persistent Megakernel VM Subgraph Rewriter
;;; (`runtime/wavefront/persistent-megakernel-rewriter.ss`):
;;;   Intercepts real `B = 1` dense decode subgraphs inside `graph-tape-encoder`
;;;   and lowers them into resident work-stealing GPU Megakernel VM dispatches
;;;   (`slot 7`, compiled with `fast-math = 1` matching `slot 0`/`slot 1`) across
;;;   both `128t` (`k_res <= 4`, up to `4 * C` resident TGs) and `256t`
;;;   (`k_res <= 2`, up to `2 * C` resident TGs) `Q4_0_GPU` occupancy points:
;;;     - `ffn-chain2` (6-8 ops -> 1 dispatch): two adjacent Q4_0 FFN blocks.
;;;     - `ffn4` / `ffn3` (3-4 ops -> 1 dispatch): RMSNorm -> GLU -> Down+Res.
;;;     - `qkv4` (4 ops -> 1 dispatch): RMSNorm -> Q -> K -> V.
;;;     - `cat2` (4 ops -> 1 dispatch): GDN RMSNorm -> Linear_A + Linear_B + Concat.
;;;
;;; Formal Verification Alignment (`tao3k/lean-poo`):
;;;   - `PersistentMegakernelVmSafety.lean`, `Q4GpuPersistentMegakernelSafety.lean`,
;;;     and `DualOccupancyQ4GpuPvmSafety.lean`.
;;;
;;; Strictly ZERO C/FFI, ZERO `make-mutex`, ZERO hardcoded core counts, ZERO env vars.

(import (only-in :clan/poo/object .@)
        (only-in :tao3k/kontinuum/profiles/platforms/platform-profile
                 active-accelerator-profile)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-vm-ast
                 +persistent-vm-ctrl-slot-words+
                 +persistent-vm-ctrl-slot-bytes+
                 emit-persistent-megakernel-vm-msl)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-q4gpu-ast
                 +persistent-vm-q4gpu-tg-threads+
                 +persistent-vm-q4gpu-sram-bytes+)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-dual-occupancy-ast
                 +persistent-vm-dual-occ-tg-threads+
                 +persistent-vm-dual-occ-sram-bytes+)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/persistent-megakernel-direct-proj-ast
                 +direct-proj-b1-tg-threads+
                 +direct-proj-b1-sram-bytes+)
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "gpu-weight-arena.ss"
        "persistent-megakernel-matcher.ss")

(export
  +persistent-vm-lib-slot+
  +persistent-vm-default-k-res+
  +persistent-vm-max-ctrl-slots+
  +persistent-vm-max-resident-threads-per-core+
  +persistent-vm-max-core-sram-bytes+
  persistent-megakernel-effective-k-res
  persistent-megakernel-bank
  persistent-megakernel-bank?
  persistent-megakernel-bank-gpu-cores
  persistent-megakernel-bank-k-res
  persistent-megakernel-bank-q4gpu-tg-threads
  persistent-megakernel-bank-profile
  persistent-megakernel-bank-q4gpu-enabled?
  persistent-megakernel-bank-set-k-res!
  persistent-megakernel-bank-set-q4gpu-tg-threads!
  persistent-megakernel-bank-set-profile!
  persistent-megakernel-bank-reset-stats!
  persistent-megakernel-bank-create!
  persistent-megakernel-bank-free!
  persistent-megakernel-bank-install-rewriter!
  persistent-megakernel-bank-restore-rewriter!
  with-persistent-megakernel-rewriter
  persistent-megakernel-bank-stats)

(def +persistent-vm-lib-slot+       7)
(def +persistent-vm-default-k-res+  3)
(def +persistent-vm-max-ctrl-slots+ 128)
;; Proven dual hardware co-residency ceilings (`DualOccupancyQ4GpuPvmSafety.lean` Theorem 5):
;; BOTH `eff_k_res * tg_threads <= 512` AND `eff_k_res * sram_bytes <= 49,152` prevent
;; Apple Silicon GPU Watchdog deadlocks across 32-layer models.
(def +persistent-vm-max-resident-threads-per-core+ 512)
(def +persistent-vm-max-core-sram-bytes+           49152)
(def +persistent-vm-raw-q4-sram-bytes+             8260)

(def (%active-gpu-cores) => :fixnum
  (let ((c (:- (.@ (active-accelerator-profile) compute-units) :fixnum)))
    (if (fx> c 0) c 1)))

(def (%h-scratch (bid : :fixnum)) => :fixnum
  (if (pvm-valid-buf? bid) (fxior +gpu-buf-scratch+ bid) +gpu-buf-none+))

(def (%h-weight (wid : :fixnum)) => :fixnum
  (if (pvm-valid-buf? wid) (fxior +gpu-buf-weight+ wid) +gpu-buf-none+))

(def (%ceil-div8 n) => :fixnum
  (fxarithmetic-shift-right (fx+ n 7) 3))

(def (%ceil-div32 n) => :fixnum
  (fxarithmetic-shift-right (fx+ n 31) 5))

(def (%ceil-div64 n) => :fixnum
  (fxarithmetic-shift-right (fx+ n 63) 6))

(def (%normalize-pvm-profile p) => :symbol
  (if (eq? p 'direct-proj) 'direct-proj 'full-pvm))

;; Dual hardware-parametric co-residency cap (`DualOccupancyQ4GpuPvmSafety.lean` Theorem 5):
;; clamps `req-k` by BOTH `floor(512 / tg-threads)` AND `floor(49,152 / sram-bytes)`.
(def (persistent-megakernel-effective-k-res (req-k : :fixnum) (tg-threads : :fixnum)
                                            (sram-bytes : :fixnum := 0)) => :fixnum
  (let* ((safe-tg  (if (fx> tg-threads 0) tg-threads 128))
         (max-k-th (fxmax 1 (fxquotient +persistent-vm-max-resident-threads-per-core+ safe-tg)))
         (max-k-sr (if (fx> sram-bytes 0)
                     (fxmax 1 (fxquotient +persistent-vm-max-core-sram-bytes+ sram-bytes))
                     max-k-th)))
    (fxmin (fxmax 1 req-k) (fxmin max-k-th max-k-sr))))

(def (%resident-tgs (gpu-cores : :fixnum) (k-res : :fixnum) (tg-threads : :fixnum)
                    (sram-bytes : :fixnum) (max-tiles : :fixnum)) => :fixnum
  (let* ((eff-k (persistent-megakernel-effective-k-res k-res tg-threads sram-bytes))
         (cap   (fx* gpu-cores eff-k)))
    (if (fx<= max-tiles 0) 0 (fxmin cap max-tiles))))

(def (%normalize-q4gpu-tg-threads (tg : :fixnum)) => :fixnum
  (if (fx= tg +persistent-vm-dual-occ-tg-threads+)
    +persistent-vm-dual-occ-tg-threads+
    +persistent-vm-q4gpu-tg-threads+))

;; Verified hardware-resident Dual-Occupancy Persistent Megakernel VM bank.
(defstruct persistent-megakernel-bank
  ((prog                 : gpu-program)
   (gpu-cores            : :fixnum)
   (k-res                : :fixnum)
   (q4gpu-tg-threads     : :fixnum)
   (profile              : :symbol)
   (ctrl-buf-id          : :fixnum)
   (p-ffn-block          : :fixnum)
   (p-qkv-block          : :fixnum)
   (p-ffn-chain2         : :fixnum)
   (q4gpu-wmap           : :t)
   (p-q4gpu-ffn-block    : :fixnum)
   (p-q4gpu-qkv-block    : :fixnum)
   (p-q4gpu-ffn-chain2   : :fixnum)
   (p-q4gpu-cat2-block   : :fixnum)
   (p-q4gpu-t128-ffn     : :fixnum)
   (p-q4gpu-t128-qkv     : :fixnum)
   (p-q4gpu-t128-chain2  : :fixnum)
   (p-q4gpu-t128-cat2    : :fixnum)
   (p-direct-cat2-m1     : :fixnum)
   (p-direct-qkv-m1      : :fixnum)
   (p-direct-rms-qkv-m1  : :fixnum)
   (p-direct-qkv-m8      : :fixnum)
   (p-direct-qkv-m16     : :fixnum)
   (p-direct-rms-qkv-m8  : :fixnum)
   (p-direct-rms-qkv-m16 : :fixnum)
   (op-cache             : :vector)
   (next-ctrl-slot       : :fixnum)
   (ffn-chain2-hits      : :fixnum)
   (ffn-block-hits       : :fixnum)
   (qkv-block-hits       : :fixnum)
   (cat2-block-hits      : :fixnum)
   (direct-proj-hits     : :fixnum)
   (tri-qkv-wide-hits    : :fixnum)
   (rms-qkv-wide-hits    : :fixnum)
   (q4gpu-dispatches     : :fixnum)
   (ops-collapsed        : :fixnum)
   (dispatches-saved     : :fixnum)
   (fallback-skips       : :fixnum)
   (freed?               : :boolean))
  final: #t)

(def (persistent-megakernel-bank-q4gpu-enabled? (bank : persistent-megakernel-bank)) => :boolean
  (using (b bank :- persistent-megakernel-bank)
    (and (not b.freed?)
         (hash-table? b.q4gpu-wmap)
         (fx>= b.p-q4gpu-ffn-block 0)
         (fx>= b.p-q4gpu-qkv-block 0)
         (fx>= b.p-q4gpu-ffn-chain2 0)
         (fx>= b.p-q4gpu-cat2-block 0)
         (fx>= b.p-q4gpu-t128-ffn 0)
         (fx>= b.p-q4gpu-t128-qkv 0)
         (fx>= b.p-q4gpu-t128-chain2 0)
         (fx>= b.p-q4gpu-t128-cat2 0)
         (fx>= b.p-direct-cat2-m1 0)
         (fx>= b.p-direct-qkv-m1 0)
         (fx>= b.p-direct-rms-qkv-m1 0)
         (fx>= b.p-direct-qkv-m8 0)
         (fx>= b.p-direct-qkv-m16 0)
         (fx>= b.p-direct-rms-qkv-m8 0)
         (fx>= b.p-direct-rms-qkv-m16 0)
         #t)))

(def (%read-op-cached (bank : persistent-megakernel-bank) (idx : :fixnum))
  (using (b bank :- persistent-megakernel-bank)
    (let ((v (vector-ref b.op-cache idx)))
      (if v
        v
        (let ((nv (make-u32vector +gpu-op-meta-u32s+ 0)))
          (gpu-prog-read-op b.prog idx nv)
          (vector-set! b.op-cache idx nv)
          nv)))))

(def (%alloc-ctrl-offset! (bank : persistent-megakernel-bank)) => :fixnum
  (using (b bank :- persistent-megakernel-bank)
    (let ((slot (fxmodulo b.next-ctrl-slot +persistent-vm-max-ctrl-slots+)))
      (set! b.next-ctrl-slot (fx+ b.next-ctrl-slot 1))
      (fx* slot +persistent-vm-ctrl-slot-bytes+))))

(def (%use-q4gpu-t128? (b : persistent-megakernel-bank)) => :boolean
  (fx= (persistent-megakernel-bank-q4gpu-tg-threads b) +persistent-vm-dual-occ-tg-threads+))

(def (%active-q4gpu-tg-threads (b : persistent-megakernel-bank)) => :fixnum
  (if (%use-q4gpu-t128? b)
    +persistent-vm-dual-occ-tg-threads+
    +persistent-vm-q4gpu-tg-threads+))

(def (%active-sram-bytes (b : persistent-megakernel-bank) (q4gpu? : :boolean)) => :fixnum
  (cond
    ((and q4gpu? (%use-q4gpu-t128? b)) +persistent-vm-dual-occ-sram-bytes+)
    (q4gpu?                            +persistent-vm-q4gpu-sram-bytes+)
    (else                              +persistent-vm-raw-q4-sram-bytes+)))

;; Create and compile the Dual-Occupancy Persistent Megakernel VM shader library
;; (`slot 7`, `fast-math = 1` matching `slot 0`/`slot 1`) and allocate `ctrl`.
(def (persistent-megakernel-bank-create!
       (prog : gpu-program)
       k-res:            (k-res : :fixnum := +persistent-vm-default-k-res+)
       q4gpu-tg-threads: (q4gpu-tg-threads : :fixnum := +persistent-vm-q4gpu-tg-threads+)
       profile:          (profile : :symbol := 'full-pvm)
       q4gpu-arena:      (q4gpu-arena #f))
  (let* ((cores (max 1 (%active-gpu-cores)))
         (kr    (max 1 k-res))
         (q4tg  (%normalize-q4gpu-tg-threads q4gpu-tg-threads))
         (prof  (%normalize-pvm-profile profile))
         (wmap  (and (q4gpu-weight-arena? q4gpu-arena)
                     (q4gpu-weight-arena-wmap q4gpu-arena)))
         (nops  (gpu-prog-op-count prog))
         (msl   (emit-persistent-megakernel-vm-msl))
         (rc    (gpu-prog-load-library! prog +persistent-vm-lib-slot+ msl 1)))
    (if (not (fx= rc 0))
      (error "failed to compile Persistent Megakernel VM library" rc)
      (let* ((res       (lambda (nm) (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ nm -1 0 0 0 0)))
             (p-ffn     (res "kont_persistent_ffn_vm_block"))
             (p-qkv     (res "kont_persistent_qkv_vm_block"))
             (p-ch2     (res "kont_persistent_ffn_vm_chain2"))
             (p-g-ffn   (res "kont_persistent_ffn_vm_q4gpu_block"))
             (p-g-qkv   (res "kont_persistent_qkv_vm_q4gpu_block"))
             (p-g-ch2   (res "kont_persistent_ffn_vm_q4gpu_chain2"))
             (p-g-cat2  (res "kont_persistent_cat2_vm_q4gpu_block"))
             (p-128-ffn (res "kont_persistent_ffn_vm_q4gpu_t128_block"))
             (p-128-qkv (res "kont_persistent_qkv_vm_q4gpu_t128_block"))
             (p-128-ch2 (res "kont_persistent_ffn_vm_q4gpu_t128_chain2"))
             (p-128-cat (res "kont_persistent_cat2_vm_q4gpu_t128_block"))
             (p-d-cat1  (res "kont_direct_cat2_vm_q4gpu_m1"))
             (p-d-qkv1  (res "kont_direct_qkv_vm_q4gpu_m1"))
             (p-dr-qkv1 (res "kont_direct_rmsnorm_qkv_vm_q4gpu_m1"))
             (p-d-qkv8  (res "kont_direct_qkv_vm_q4gpu_m8"))
             (p-d-qkv16 (res "kont_direct_qkv_vm_q4gpu_m16"))
             (p-dr-qkv8 (res "kont_direct_rmsnorm_qkv_vm_q4gpu_m8"))
             (p-dr-qkv16 (res "kont_direct_rmsnorm_qkv_vm_q4gpu_m16"))
             (c-bytes   (fx* +persistent-vm-max-ctrl-slots+ +persistent-vm-ctrl-slot-bytes+))
             (c-buf     (gpu-prog-alloc-raw-buf! prog c-bytes 0)))
        (if (or (fx< p-ffn 0) (fx< p-qkv 0) (fx< p-ch2 0)
                (fx< p-g-ffn 0) (fx< p-g-qkv 0) (fx< p-g-ch2 0) (fx< p-g-cat2 0)
                (fx< p-128-ffn 0) (fx< p-128-qkv 0) (fx< p-128-ch2 0) (fx< p-128-cat 0)
                (fx< p-d-cat1 0) (fx< p-d-qkv1 0) (fx< p-dr-qkv1 0) (fx< p-d-qkv8 0) (fx< p-d-qkv16 0)
                (fx< p-dr-qkv8 0) (fx< p-dr-qkv16 0)
                (fx< c-buf 0))
          (begin
            (when (fx>= c-buf 0) (gpu-prog-free-buf! prog c-buf))
            (error "failed to resolve Persistent Megakernel VM PSOs or ctrl buffer"
                   p-ffn p-qkv p-ch2 p-g-ffn p-g-qkv p-g-ch2 p-g-cat2
                   p-128-ffn p-128-qkv p-128-ch2 p-128-cat
                   p-d-cat1 p-d-qkv1 p-dr-qkv1 p-d-qkv8 p-d-qkv16 p-dr-qkv8 p-dr-qkv16 c-buf))
          (begin
            (let ((zeros (make-u32vector (fx* +persistent-vm-max-ctrl-slots+ +persistent-vm-ctrl-slot-words+) 0)))
              (gpu-prog-write-u32! prog c-buf 0 zeros (u32vector-length zeros)))
            (make-persistent-megakernel-bank
              prog cores kr q4tg prof c-buf p-ffn p-qkv p-ch2
              wmap p-g-ffn p-g-qkv p-g-ch2 p-g-cat2
              p-128-ffn p-128-qkv p-128-ch2 p-128-cat
              p-d-cat1 p-d-qkv1 p-dr-qkv1 p-d-qkv8 p-d-qkv16 p-dr-qkv8 p-dr-qkv16
              (make-vector (max 1 nops) #f)
              0 0 0 0 0 0 0 0 0 0 0 0 #f)))))))

(def (persistent-megakernel-bank-free! (bank : persistent-megakernel-bank)) => :void
  (using (b bank :- persistent-megakernel-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (when (fx>= b.ctrl-buf-id 0)
        (gpu-prog-free-buf! b.prog b.ctrl-buf-id)
        (set! b.ctrl-buf-id -1))))
  (void))

(def (%ffn-q4gpu-bids (b : persistent-megakernel-bank) (m : pvm-ffn-match))
  (let ((wmap (persistent-megakernel-bank-q4gpu-wmap b)))
    (and (hash-table? wmap)
         (fx>= (persistent-megakernel-bank-p-q4gpu-ffn-block b) 0)
         (pvm-dim-valid-64? (pvm-ffn-match-H m))
         (pvm-dim-valid-64? (pvm-ffn-match-F m))
         (let ((bg (hash-get wmap (pvm-ffn-match-w-gate m)))
               (bu (hash-get wmap (pvm-ffn-match-w-up m)))
               (bd (hash-get wmap (pvm-ffn-match-w-down m))))
           (and (fixnum? bg) (fixnum? bu) (fixnum? bd)
                (vector bg bu bd))))))

(def (%qkv-q4gpu-bids (b : persistent-megakernel-bank) (m : pvm-qkv-match))
  (let ((wmap (persistent-megakernel-bank-q4gpu-wmap b)))
    (and (hash-table? wmap)
         (fx>= (persistent-megakernel-bank-p-q4gpu-qkv-block b) 0)
         (pvm-dim-valid-64? (pvm-qkv-match-H m))
         (let ((bq (hash-get wmap (pvm-qkv-match-w-q m)))
               (bk (hash-get wmap (pvm-qkv-match-w-k m)))
               (bv (hash-get wmap (pvm-qkv-match-w-v m))))
           (and (fixnum? bq) (fixnum? bk) (fixnum? bv)
                (vector bq bk bv))))))

(def (%cat2-q4gpu-bids (b : persistent-megakernel-bank) (m : pvm-cat2-match))
  (let ((wmap (persistent-megakernel-bank-q4gpu-wmap b)))
    (and (hash-table? wmap)
         (fx>= (persistent-megakernel-bank-p-q4gpu-cat2-block b) 0)
         (pvm-dim-valid-64? (pvm-cat2-match-H m))
         (let ((ba (hash-get wmap (pvm-cat2-match-w-a m)))
               (bb (hash-get wmap (pvm-cat2-match-w-b m))))
           (and (fixnum? ba) (fixnum? bb)
                (vector ba bb))))))

;; Emit a single `kont_persistent_ffn_vm[_q4gpu[_t128]]_block` dispatch (`3-4` ops -> `1`).
(def (%emit-ffn-block! (b : persistent-megakernel-bank) (m : pvm-ffn-match) emit-tg!) => :fixnum
  (using (m :- pvm-ffn-match)
    (let* ((gbids      (%ffn-q4gpu-bids b m))
           (q4gpu?     (and gbids #t))
           (tg-thr     (if q4gpu? (%active-q4gpu-tg-threads b) 128))
           (max-tiles  (if q4gpu?
                         (fxmax (%ceil-div32 m.F) (%ceil-div32 m.H))
                         (fxmax (%ceil-div8 m.F) (%ceil-div8 m.H))))
           (active-tgs (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                      (persistent-megakernel-bank-k-res b)
                                      tg-thr
                                      (%active-sram-bytes b q4gpu?)
                                      max-tiles))
           (ctrl-off   (%alloc-ctrl-offset! b))
           (flags      (fxior m.has-wn (fxarithmetic-shift-left m.is-res4 1)))
           (pso        (cond
                         ((and q4gpu? (%use-q4gpu-t128? b)) (persistent-megakernel-bank-p-q4gpu-t128-ffn b))
                         (q4gpu?                            (persistent-megakernel-bank-p-q4gpu-ffn-block b))
                         (else                              (persistent-megakernel-bank-p-ffn-block b))))
           (h-wg       (if q4gpu? (%h-scratch (vector-ref gbids 0)) (%h-weight m.w-gate)))
           (h-wu       (if q4gpu? (%h-scratch (vector-ref gbids 1)) (%h-weight m.w-up)))
           (h-wd       (if q4gpu? (%h-scratch (vector-ref gbids 2)) (%h-weight m.w-down))))
      (emit-tg!
        pso
        active-tgs 1 1 tg-thr 1 1
        `((0 ,(%h-scratch m.x-in))
          (1 ,(%h-scratch m.x-norm))
          (2 ,(%h-scratch m.h-mid))
          (3 ,(if (fx= m.has-wn 1) (%h-weight m.w-norm) (%h-scratch m.x-in)))
          (4 ,h-wg)
          (5 ,h-wu)
          (6 ,h-wd)
          (7 ,(%h-scratch (persistent-megakernel-bank-ctrl-buf-id b)) ,ctrl-off))
        `((8 ,m.H ,m.F ,m.act-kind ,flags)
          (9 ,m.eps-bits ,m.scale-bits ,active-tgs 0)))
      (when q4gpu? (set! (persistent-megakernel-bank-q4gpu-dispatches b) (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1)))
      (set! (persistent-megakernel-bank-ffn-block-hits b) (fx+ (persistent-megakernel-bank-ffn-block-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b) (fx+ (persistent-megakernel-bank-ops-collapsed b) m.ops-consumed))
      (set! (persistent-megakernel-bank-dispatches-saved b) (fx+ (persistent-megakernel-bank-dispatches-saved b) (fx- m.ops-consumed 1)))
      m.ops-consumed)))

;; Emit a single `kont_persistent_ffn_vm[_q4gpu[_t128]]_chain2` dispatch (`6-8` ops -> `1`).
(def (%emit-ffn-chain2! (b : persistent-megakernel-bank) (m0 : pvm-ffn-match) (m1 : pvm-ffn-match) emit-tg!) => :fixnum
  (let* ((H          (pvm-ffn-match-H m0))
         (F0         (pvm-ffn-match-F m0))
         (F1         (pvm-ffn-match-F m1))
         (g0         (%ffn-q4gpu-bids b m0))
         (g1         (%ffn-q4gpu-bids b m1))
         (q4gpu?     (and g0 g1 (fx>= (persistent-megakernel-bank-p-q4gpu-ffn-chain2 b) 0) #t))
         (tg-thr     (if q4gpu? (%active-q4gpu-tg-threads b) 128))
         (max-tiles  (if q4gpu?
                       (fxmax (%ceil-div32 (fxmax F0 F1)) (%ceil-div32 H))
                       (fxmax (%ceil-div8 (fxmax F0 F1)) (%ceil-div8 H))))
         (active-tgs (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                    (persistent-megakernel-bank-k-res b)
                                    tg-thr
                                    (%active-sram-bytes b q4gpu?)
                                    max-tiles))
         (ctrl-off   (%alloc-ctrl-offset! b))
         (pf         (fxior (fxand (pvm-ffn-match-act-kind m0) 3)
                            (fxarithmetic-shift-left (fxand (pvm-ffn-match-act-kind m1) 3) 2)
                            (fxarithmetic-shift-left (pvm-ffn-match-has-wn m0) 4)
                            (fxarithmetic-shift-left (pvm-ffn-match-has-wn m1) 5)
                            (fxarithmetic-shift-left (pvm-ffn-match-is-res4 m0) 6)
                            (fxarithmetic-shift-left (pvm-ffn-match-is-res4 m1) 7)))
         (total-ops  (fx+ (pvm-ffn-match-ops-consumed m0) (pvm-ffn-match-ops-consumed m1)))
         (pso        (cond
                       ((and q4gpu? (%use-q4gpu-t128? b)) (persistent-megakernel-bank-p-q4gpu-t128-chain2 b))
                       (q4gpu?                            (persistent-megakernel-bank-p-q4gpu-ffn-chain2 b))
                       (else                              (persistent-megakernel-bank-p-ffn-chain2 b)))))
    (emit-tg!
      pso
      active-tgs 1 1 tg-thr 1 1
      `((0  ,(%h-scratch (pvm-ffn-match-x-in m0)))
        (1  ,(%h-scratch (pvm-ffn-match-x-norm m0)))
        (2  ,(%h-scratch (pvm-ffn-match-h-mid m0)))
        (3  ,(%h-scratch (persistent-megakernel-bank-ctrl-buf-id b)) ,ctrl-off)
        (4  ,(if (fx= (pvm-ffn-match-has-wn m0) 1) (%h-weight (pvm-ffn-match-w-norm m0)) (%h-scratch (pvm-ffn-match-x-in m0))))
        (5  ,(if q4gpu? (%h-scratch (vector-ref g0 0)) (%h-weight (pvm-ffn-match-w-gate m0))))
        (6  ,(if q4gpu? (%h-scratch (vector-ref g0 1)) (%h-weight (pvm-ffn-match-w-up m0))))
        (7  ,(if q4gpu? (%h-scratch (vector-ref g0 2)) (%h-weight (pvm-ffn-match-w-down m0))))
        (8  ,(if (fx= (pvm-ffn-match-has-wn m1) 1) (%h-weight (pvm-ffn-match-w-norm m1)) (%h-scratch (pvm-ffn-match-x-in m0))))
        (9  ,(if q4gpu? (%h-scratch (vector-ref g1 0)) (%h-weight (pvm-ffn-match-w-gate m1))))
        (10 ,(if q4gpu? (%h-scratch (vector-ref g1 1)) (%h-weight (pvm-ffn-match-w-up m1))))
        (11 ,(if q4gpu? (%h-scratch (vector-ref g1 2)) (%h-weight (pvm-ffn-match-w-down m1)))))
      `((12 ,H ,F0 ,F1 ,pf)
        (13 ,(pvm-ffn-match-eps-bits m0) ,(pvm-ffn-match-scale-bits m0)
            ,(pvm-ffn-match-eps-bits m1) ,(pvm-ffn-match-scale-bits m1))
        (14 ,active-tgs 0 0 0)))
    (when q4gpu?
      (set! (persistent-megakernel-bank-q4gpu-dispatches b)
            (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1)))
    (set! (persistent-megakernel-bank-ffn-chain2-hits b)
          (fx+ (persistent-megakernel-bank-ffn-chain2-hits b) 1))
    (set! (persistent-megakernel-bank-ops-collapsed b)
          (fx+ (persistent-megakernel-bank-ops-collapsed b) total-ops))
    (set! (persistent-megakernel-bank-dispatches-saved b)
          (fx+ (persistent-megakernel-bank-dispatches-saved b) (fx- total-ops 1)))
    total-ops))

;; Emit a single `kont_persistent_qkv_vm[_q4gpu[_t128]]_block` dispatch (`4` ops -> `1`).
(def (%emit-qkv-block! (b : persistent-megakernel-bank) (m : pvm-qkv-match) emit-tg!) => :fixnum
  (using (m :- pvm-qkv-match)
    (let* ((gbids       (%qkv-q4gpu-bids b m))
           (q4gpu?      (and gbids #t))
           (tg-thr      (if q4gpu? (%active-q4gpu-tg-threads b) 128))
           (total-tiles (if q4gpu?
                          (fx+ (%ceil-div32 m.Nq) (fx+ (%ceil-div32 m.Nk) (%ceil-div32 m.Nv)))
                          (fx+ (%ceil-div8 m.Nq) (fx+ (%ceil-div8 m.Nk) (%ceil-div8 m.Nv)))))
           (active-tgs  (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                       (persistent-megakernel-bank-k-res b)
                                       tg-thr
                                       (%active-sram-bytes b q4gpu?)
                                       total-tiles))
           (ctrl-off    (%alloc-ctrl-offset! b))
           (flags       (fxior m.has-wn
                               (fxarithmetic-shift-left m.add-q 1)
                               (fxarithmetic-shift-left m.add-k 2)
                               (fxarithmetic-shift-left m.add-v 3)))
           (pso         (cond
                          ((and q4gpu? (%use-q4gpu-t128? b)) (persistent-megakernel-bank-p-q4gpu-t128-qkv b))
                          (q4gpu?                            (persistent-megakernel-bank-p-q4gpu-qkv-block b))
                          (else                              (persistent-megakernel-bank-p-qkv-block b)))))
      (emit-tg!
        pso
        active-tgs 1 1 tg-thr 1 1
        `((0 ,(%h-scratch m.x-in))
          (1 ,(%h-scratch m.x-norm))
          (2 ,(if (fx= m.has-wn 1) (%h-weight m.w-norm) (%h-scratch m.x-in)))
          (3 ,(if q4gpu? (%h-scratch (vector-ref gbids 0)) (%h-weight m.w-q)))
          (4 ,(if q4gpu? (%h-scratch (vector-ref gbids 1)) (%h-weight m.w-k)))
          (5 ,(if q4gpu? (%h-scratch (vector-ref gbids 2)) (%h-weight m.w-v)))
          (6 ,(%h-scratch m.out-q))
          (7 ,(%h-scratch m.out-k))
          (8 ,(%h-scratch m.out-v))
          (9 ,(%h-scratch (persistent-megakernel-bank-ctrl-buf-id b)) ,ctrl-off))
        `((10 ,m.H ,m.Nq ,m.Nk ,m.Nv)
          (11 ,m.eps-bits ,flags ,active-tgs 0)))
      (when q4gpu? (set! (persistent-megakernel-bank-q4gpu-dispatches b) (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1)))
      (set! (persistent-megakernel-bank-qkv-block-hits b) (fx+ (persistent-megakernel-bank-qkv-block-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b) (fx+ (persistent-megakernel-bank-ops-collapsed b) 4))
      (set! (persistent-megakernel-bank-dispatches-saved b) (fx+ (persistent-megakernel-bank-dispatches-saved b) 3))
      4)))

;; Emit a single `kont_persistent_cat2_vm_q4gpu[_t128]_block` dispatch (`4` ops -> `1`).
(def (%emit-cat2-block! (b : persistent-megakernel-bank) (m : pvm-cat2-match) gbids emit-tg!) => :fixnum
  (using (m :- pvm-cat2-match)
    (let* ((tg-thr      (%active-q4gpu-tg-threads b))
           (total-tiles (fx+ (%ceil-div32 m.N0) (%ceil-div32 m.N1)))
           (active-tgs  (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                       (persistent-megakernel-bank-k-res b)
                                       tg-thr
                                       (%active-sram-bytes b #t)
                                       total-tiles))
           (ctrl-off    (%alloc-ctrl-offset! b))
           (pso         (if (%use-q4gpu-t128? b)
                          (persistent-megakernel-bank-p-q4gpu-t128-cat2 b)
                          (persistent-megakernel-bank-p-q4gpu-cat2-block b))))
      (emit-tg!
        pso
        active-tgs 1 1 tg-thr 1 1
        `((0 ,(%h-scratch m.x-in))
          (1 ,(%h-scratch m.x-norm))
          (2 ,(if (fx= m.has-wn 1) (%h-weight m.w-norm) (%h-scratch m.x-in)))
          (3 ,(%h-scratch (vector-ref gbids 0)))
          (4 ,(%h-scratch (vector-ref gbids 1)))
          (5 ,(%h-scratch m.out-cat))
          (6 ,(%h-scratch (persistent-megakernel-bank-ctrl-buf-id b)) ,ctrl-off))
        `((7 ,m.H ,m.N0 ,m.N1 ,m.has-wn)
          (8 ,m.eps-bits ,active-tgs 0 0)))
      (set! (persistent-megakernel-bank-q4gpu-dispatches b) (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1))
      (set! (persistent-megakernel-bank-cat2-block-hits b) (fx+ (persistent-megakernel-bank-cat2-block-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b) (fx+ (persistent-megakernel-bank-ops-collapsed b) 4))
      (set! (persistent-megakernel-bank-dispatches-saved b) (fx+ (persistent-megakernel-bank-dispatches-saved b) 3))
      4)))

(def (%direct-qkv-q4gpu-bids (b : persistent-megakernel-bank) (m : pvm-direct-qkv-match))
  (let ((wmap (persistent-megakernel-bank-q4gpu-wmap b)))
    (and (hash-table? wmap)
         (pvm-dim-valid-64? (pvm-direct-qkv-match-K m))
         (let ((bq (hash-get wmap (pvm-direct-qkv-match-w-q m)))
               (bk (hash-get wmap (pvm-direct-qkv-match-w-k m)))
               (bv (hash-get wmap (pvm-direct-qkv-match-w-v m))))
           (and (fixnum? bq) (fixnum? bk) (fixnum? bv)
                (vector bq bk bv))))))

(def (%direct-cat2-q4gpu-bids (b : persistent-megakernel-bank) (m : pvm-direct-cat2-match))
  (let ((wmap (persistent-megakernel-bank-q4gpu-wmap b)))
    (and (hash-table? wmap)
         (pvm-dim-valid-64? (pvm-direct-cat2-match-K m))
         (let ((ba (hash-get wmap (pvm-direct-cat2-match-w-a m)))
               (bb (hash-get wmap (pvm-direct-cat2-match-w-b m))))
           (and (fixnum? ba) (fixnum? bb)
                (vector ba bb))))))

;; Emit barrier-free `B = 1` `4,096 B` SRAM direct-grid `Cat2` (`3` ops -> `1`).
(def (%emit-direct-cat2-m1! (b : persistent-megakernel-bank) (m : pvm-direct-cat2-match) gbids emit-tg!) => :fixnum
  (using (m :- pvm-direct-cat2-match)
    (let ((gx (fx+ (%ceil-div32 m.N0) (%ceil-div32 m.N1))))
      (emit-tg!
        (persistent-megakernel-bank-p-direct-cat2-m1 b)
        gx 1 1 +direct-proj-b1-tg-threads+ 1 1
        `((0 ,(%h-scratch (vector-ref gbids 0)))
          (1 ,(%h-scratch (vector-ref gbids 1)))
          (2 ,(%h-scratch m.x-buf))
          (3 ,(%h-scratch m.out-cat)))
        `((4 ,m.N0 ,m.N1 ,m.K 0)))
      (set! (persistent-megakernel-bank-q4gpu-dispatches b) (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1))
      (set! (persistent-megakernel-bank-direct-proj-hits b) (fx+ (persistent-megakernel-bank-direct-proj-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b) (fx+ (persistent-megakernel-bank-ops-collapsed b) 3))
      (set! (persistent-megakernel-bank-dispatches-saved b) (fx+ (persistent-megakernel-bank-dispatches-saved b) 2))
      3)))

;; Emit barrier-free `B = 1` `4,096 B` SRAM direct-grid `RMSNorm + QKV` (`4` ops -> `1`, `PB-2b`).
(def (%emit-direct-rms-qkv-m1! (b : persistent-megakernel-bank) (m : pvm-qkv-match) gbids emit-tg!) => :fixnum
  (using (m :- pvm-qkv-match)
    (let ((gx (fx+ (%ceil-div32 m.Nq) (fx+ (%ceil-div32 m.Nk) (%ceil-div32 m.Nv))))
          (fl (fxior m.add-q (fxarithmetic-shift-left m.add-k 1) (fxarithmetic-shift-left m.add-v 2))))
      (emit-tg! (persistent-megakernel-bank-p-direct-rms-qkv-m1 b) gx 1 1 +direct-proj-b1-tg-threads+ 1 1
                `((0 ,(%h-scratch (vector-ref gbids 0))) (1 ,(%h-scratch (vector-ref gbids 1)))
                  (2 ,(%h-scratch (vector-ref gbids 2))) (3 ,(%h-scratch m.x-in)) (4 ,(%h-weight m.w-norm))
                  (5 ,(%h-scratch m.out-q)) (6 ,(%h-scratch m.out-k)) (7 ,(%h-scratch m.out-v)))
                `((8 ,m.H ,m.Nq ,m.Nk ,m.Nv) (9 ,fl ,m.eps-bits 0 0)))
      (set! (persistent-megakernel-bank-q4gpu-dispatches b) (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1))
      (set! (persistent-megakernel-bank-direct-proj-hits b) (fx+ (persistent-megakernel-bank-direct-proj-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b) (fx+ (persistent-megakernel-bank-ops-collapsed b) 4))
      (set! (persistent-megakernel-bank-dispatches-saved b) (fx+ (persistent-megakernel-bank-dispatches-saved b) 3))
      4)))

;; Emit barrier-free `B = 1` `4,096 B` SRAM direct-grid `QKV` (`3` ops -> `1`).
(def (%emit-direct-qkv-m1! (b : persistent-megakernel-bank) (m : pvm-direct-qkv-match) gbids emit-tg!) => :fixnum
  (using (m :- pvm-direct-qkv-match)
    (let ((gx (fx+ (%ceil-div32 m.Nq) (fx+ (%ceil-div32 m.Nk) (%ceil-div32 m.Nv))))
          (fl (fxior m.add-q
                     (fxarithmetic-shift-left m.add-k 1)
                     (fxarithmetic-shift-left m.add-v 2))))
      (emit-tg!
        (persistent-megakernel-bank-p-direct-qkv-m1 b)
        gx 1 1 +direct-proj-b1-tg-threads+ 1 1
        `((0 ,(%h-scratch (vector-ref gbids 0)))
          (1 ,(%h-scratch (vector-ref gbids 1)))
          (2 ,(%h-scratch (vector-ref gbids 2)))
          (3 ,(%h-scratch m.x-buf))
          (4 ,(%h-scratch m.out-q))
          (5 ,(%h-scratch m.out-k))
          (6 ,(%h-scratch m.out-v)))
        `((7 ,m.K ,m.Nq ,m.Nk ,m.Nv)
          (8 ,fl 0 0 0)))
      (set! (persistent-megakernel-bank-q4gpu-dispatches b) (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1))
      (set! (persistent-megakernel-bank-direct-proj-hits b) (fx+ (persistent-megakernel-bank-direct-proj-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b) (fx+ (persistent-megakernel-bank-ops-collapsed b) 3))
      (set! (persistent-megakernel-bank-dispatches-saved b) (fx+ (persistent-megakernel-bank-dispatches-saved b) 2))
      3)))

;; Shared barrier-free wide-wave (`B in [3..64]`) `BN = 64` Dual-N MMA QKV emitter:
;;   - `w-norm < 0`: `3` ops (`Q + K + V`) -> `1` dispatch (`gy` at `+12`, `B` at `+192`).
;;   - `w-norm >= 0`: `4` ops (`RMSNorm + Q + K + V`) -> `1` dispatch (`gy` at `+12`, `B` at `+192`).
(def (%emit-direct-qkv-wide! (b : persistent-megakernel-bank) gbids
                             x-buf w-norm eps-bits oq ok ov K Nq Nk Nv add-q add-k add-v
                             (B : :fixnum) col emit-tg!) => :fixnum
  (let* ((rms? (fx>= w-norm 0))
         (pso  (cond ((and rms? (fx<= B 8)) (persistent-megakernel-bank-p-direct-rms-qkv-m8 b))
                     (rms?                  (persistent-megakernel-bank-p-direct-rms-qkv-m16 b))
                     ((fx<= B 8)            (persistent-megakernel-bank-p-direct-qkv-m8 b))
                     (else                  (persistent-megakernel-bank-p-direct-qkv-m16 b))))
         (gx   (fx+ (%ceil-div64 Nq) (fx+ (%ceil-div64 Nk) (%ceil-div64 Nv))))
         (gy   (if (fx<= B 16) 1 (fxquotient (fx+ B 15) 16)))
         (fl   (fxior add-q (fxarithmetic-shift-left add-k 1) (fxarithmetic-shift-left add-v 2)))
         (bufs (if rms?
                 `((0 ,(%h-scratch (vector-ref gbids 0))) (1 ,(%h-scratch (vector-ref gbids 1)))
                   (2 ,(%h-scratch (vector-ref gbids 2))) (3 ,(%h-scratch x-buf))
                   (4 ,(%h-weight w-norm)) (5 ,(%h-scratch oq)) (6 ,(%h-scratch ok)) (7 ,(%h-scratch ov)))
                 `((0 ,(%h-scratch (vector-ref gbids 0))) (1 ,(%h-scratch (vector-ref gbids 1)))
                   (2 ,(%h-scratch (vector-ref gbids 2))) (3 ,(%h-scratch x-buf))
                   (4 ,(%h-scratch oq)) (5 ,(%h-scratch ok)) (6 ,(%h-scratch ov)))))
         (imms (if rms?
                 `((8 ,K) (9 ,Nq) (10 ,Nk) (11 ,Nv) (12 ,B) (13 ,fl) (14 ,eps-bits))
                 `((7 ,K) (8 ,Nq) (9 ,Nk) (10 ,Nv) (11 ,B) (12 ,fl))))
         (b0   (emit-tg! pso gx gy 1 256 1 1 bufs imms))
         (nops (if rms? (if (fx> Nv 0) 4 3) 3)))
    (when col
      (tape-patch-record-batch-ceil-div! col (fx+ b0 12) 1 16)
      (tape-patch-record-batch-mul! col (fx+ b0 192) 1))
    (set! (persistent-megakernel-bank-q4gpu-dispatches b)
          (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1))
    (if rms?
      (set! (persistent-megakernel-bank-rms-qkv-wide-hits b)
            (fx+ (persistent-megakernel-bank-rms-qkv-wide-hits b) 1))
      (set! (persistent-megakernel-bank-tri-qkv-wide-hits b)
            (fx+ (persistent-megakernel-bank-tri-qkv-wide-hits b) 1)))
    (set! (persistent-megakernel-bank-ops-collapsed b)
          (fx+ (persistent-megakernel-bank-ops-collapsed b) nops))
    (set! (persistent-megakernel-bank-dispatches-saved b)
          (fx+ (persistent-megakernel-bank-dispatches-saved b) (fx- nops 1)))
    nops))

;; Install a composable multi-op `op-rewriter` on `tenc`:
;;   - `B in [3..64]` (`q4gpu?`): barrier-free `Tri-Proj QKV` (`3` ops -> `1` dispatch).
;;   - `B = 1`, `profile == 'direct-proj`: barrier-free `4 KiB`-SRAM direct-grid `Cat2` & `QKV`.
;;   - `B = 1`, `profile == 'full-pvm`: resident work-stealing `FFN-chain2` / `FFN` / `QKV` / `Cat2`.
(def (persistent-megakernel-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : persistent-megakernel-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev)))
         (read-op (lambda (idx) (%read-op-cached bank idx))))
    (using (b bank :- persistent-megakernel-bank)
      (graph-tape-set-op-rewriter!
        tenc
        (list 'persistent-megakernel-bank b.gpu-cores b.k-res b.q4gpu-tg-threads b.profile
              (and (hash-table? b.q4gpu-wmap) #t) (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (let ((op-end (fx+ i rem))
                (k0     (u32vector-ref op 0)))
            (cond
              (b.freed?
               (if prev-fn (prev-fn i op B emit-tg! rem) 0))
              ;; Wide-wave (`B in [3..64]`) barrier-free `RMSNorm + Tri-Proj QKV` (`4` ops -> `1`)
              ((and (fx>= B 3) (fx<= B 64) (fx= k0 +pvm-op-rmsnorm+) (hash-table? b.q4gpu-wmap)
                    (fx>= b.p-direct-rms-qkv-m8 0) (fx>= b.p-direct-rms-qkv-m16 0))
               (let* ((mq (or (pvm-match-wide-rmsnorm-qkv-at read-op i op-end)
                              (pvm-match-wide-rmsnorm-qk-at read-op i op-end)))
                      (gb (and mq (%qkv-q4gpu-bids bank mq))))
                 (if gb
                   (using (m mq :- pvm-qkv-match)
                     (%emit-direct-qkv-wide! bank gb m.x-in m.w-norm m.eps-bits
                                             m.out-q m.out-k m.out-v m.H m.Nq m.Nk m.Nv
                                             m.add-q m.add-k m.add-v B
                                             (graph-tape-encoder-patch-col tenc) emit-tg!))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
              ;; Wide-wave (`B in [3..64]`) barrier-free `Tri-Proj QKV` (`3` ops -> `1`)
              ((and (fx>= B 3) (fx<= B 64) (fx= k0 +pvm-op-linear+) (hash-table? b.q4gpu-wmap)
                    (fx>= b.p-direct-qkv-m8 0) (fx>= b.p-direct-qkv-m16 0))
               (let* ((mq (pvm-match-direct-qkv-at read-op i op-end))
                      (gb (and mq (%direct-qkv-q4gpu-bids bank mq))))
                 (if gb
                   (using (m mq :- pvm-direct-qkv-match)
                     (%emit-direct-qkv-wide! bank gb m.x-buf -1 0
                                             m.out-q m.out-k m.out-v m.K m.Nq m.Nk m.Nv
                                             m.add-q m.add-k m.add-v B
                                             (graph-tape-encoder-patch-col tenc) emit-tg!))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
              ;; Non-`B = 1` ops delegate cleanly
              ((not (fx= B 1))
               (when (fx= k0 +pvm-op-rmsnorm+)
                 (set! b.fallback-skips (fx+ b.fallback-skips 1)))
               (if prev-fn (prev-fn i op B emit-tg! rem) 0))
              ;; `B = 1` `'direct-proj` profile: `4,096 B` SRAM direct-grid `RMSNorm+QKV`, `Cat2` & `QKV`
              ((eq? b.profile 'direct-proj)
               (cond
                 ((and (fx= k0 +pvm-op-rmsnorm+) (hash-table? b.q4gpu-wmap) (fx>= b.p-direct-rms-qkv-m1 0))
                  (let* ((mq (pvm-match-qkv-at read-op i op-end))
                         (gb (and mq (fx= (pvm-qkv-match-has-wn mq) 1) (fx<= (pvm-qkv-match-H mq) 4096)
                                  (not (fx= (pvm-qkv-match-out-q mq) (pvm-qkv-match-x-in mq)))
                                  (not (fx= (pvm-qkv-match-out-k mq) (pvm-qkv-match-x-in mq)))
                                  (not (fx= (pvm-qkv-match-out-v mq) (pvm-qkv-match-x-in mq)))
                                  (pvm-scratch-buf-dead-after? read-op (pvm-qkv-match-x-norm mq) (fx+ i 4) op-end)
                                  (%qkv-q4gpu-bids bank mq))))
                    (if gb (%emit-direct-rms-qkv-m1! bank mq gb emit-tg!) (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
                 ((and (fx= k0 +pvm-op-linear+) (hash-table? b.q4gpu-wmap))
                  (cond
                    ((let* ((mc (pvm-match-direct-cat2-at read-op i op-end)) (gb (and mc (%direct-cat2-q4gpu-bids bank mc)))) (and gb (cons mc gb)))
                     => (lambda (p) (%emit-direct-cat2-m1! bank (car p) (cdr p) emit-tg!)))
                    ((let* ((mq (pvm-match-direct-qkv-at read-op i op-end)) (gb (and mq (%direct-qkv-q4gpu-bids bank mq)))) (and gb (cons mq gb)))
                     => (lambda (p) (%emit-direct-qkv-m1! bank (car p) (cdr p) emit-tg!)))
                    (else (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
                 (else (if prev-fn (prev-fn i op B emit-tg! rem) 0))))
              ;; `B = 1` `'full-pvm` profile: resident work-stealing `FFN-chain2` / `FFN` / `QKV` / `Cat2`
              ((not (fx= k0 +pvm-op-rmsnorm+))
               (if prev-fn (prev-fn i op B emit-tg! rem) 0))
              (else
               (let ((m0 (pvm-match-ffn-at read-op i op-end)))
                 (cond
                   (m0
                    (let* ((next-i (fx+ i (pvm-ffn-match-ops-consumed m0)))
                           (m1     (pvm-match-ffn-at read-op next-i op-end)))
                      (if (and m1
                               (fx= (pvm-ffn-match-x-in m1)   (pvm-ffn-match-x-in m0))
                               (fx= (pvm-ffn-match-x-norm m1) (pvm-ffn-match-x-norm m0))
                               (fx= (pvm-ffn-match-h-mid m1)  (pvm-ffn-match-h-mid m0))
                               (fx= (pvm-ffn-match-H m1)      (pvm-ffn-match-H m0)))
                        (%emit-ffn-chain2! bank m0 m1 emit-tg!)
                        (%emit-ffn-block! bank m0 emit-tg!))))
                   ((pvm-match-qkv-at read-op i op-end)
                    => (lambda (mq) (%emit-qkv-block! bank mq emit-tg!)))
                   ((let ((mc (pvm-match-cat2-at read-op i op-end)))
                      (and mc
                           (let ((gb (%cat2-q4gpu-bids bank mc)))
                             (and gb (cons mc gb)))))
                    => (lambda (p) (%emit-cat2-block! bank (car p) (cdr p) emit-tg!)))
                   (else
                    (set! b.fallback-skips (fx+ b.fallback-skips 1))
                    (if prev-fn (prev-fn i op B emit-tg! rem) 0))))))))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (persistent-megakernel-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-persistent-megakernel-rewriter (tenc : graph-tape-encoder)
                                          (bank : persistent-megakernel-bank) thunk)
  (let ((prev (persistent-megakernel-bank-install-rewriter! tenc bank)))
    (try
      (thunk)
      (finally
        (persistent-megakernel-bank-restore-rewriter! tenc prev)))))

(def (persistent-megakernel-bank-set-k-res! (bank : persistent-megakernel-bank) (k-res : :fixnum)) => :void
  (using (b bank :- persistent-megakernel-bank)
    (when (and (not b.freed?) (fx> k-res 0))
      (set! b.k-res k-res)
      (set! b.next-ctrl-slot 0)))
  (void))

(def (persistent-megakernel-bank-set-q4gpu-tg-threads! (bank : persistent-megakernel-bank) (tg : :fixnum)) => :void
  (using (b bank :- persistent-megakernel-bank)
    (unless b.freed?
      (set! b.q4gpu-tg-threads (%normalize-q4gpu-tg-threads tg))
      (set! b.next-ctrl-slot 0)))
  (void))

(def (persistent-megakernel-bank-set-profile! (bank : persistent-megakernel-bank) (prof : :symbol)) => :void
  (using (b bank :- persistent-megakernel-bank)
    (unless b.freed?
      (set! b.profile (%normalize-pvm-profile prof))
      (set! b.next-ctrl-slot 0)))
  (void))

(def (persistent-megakernel-bank-reset-stats! (bank : persistent-megakernel-bank)) => :void
  (using (b bank :- persistent-megakernel-bank)
    (set! b.next-ctrl-slot 0) (set! b.ffn-chain2-hits 0) (set! b.ffn-block-hits 0)
    (set! b.qkv-block-hits 0) (set! b.cat2-block-hits 0) (set! b.direct-proj-hits 0)
    (set! b.tri-qkv-wide-hits 0) (set! b.rms-qkv-wide-hits 0) (set! b.q4gpu-dispatches 0)
    (set! b.ops-collapsed 0) (set! b.dispatches-saved 0) (set! b.fallback-skips 0))
  (void))

(def (persistent-megakernel-bank-stats (bank : persistent-megakernel-bank)) => :list
  (using (b bank :- persistent-megakernel-bank)
    (let* ((q4gpu? (persistent-megakernel-bank-q4gpu-enabled? bank))
           (dir?   (eq? b.profile 'direct-proj))
           (tg-thr (cond (dir?   +direct-proj-b1-tg-threads+)
                         (q4gpu? (%active-q4gpu-tg-threads bank))
                         (else   128)))
           (sram   (if dir? +direct-proj-b1-sram-bytes+ (%active-sram-bytes bank q4gpu?)))
           (eff-k  (persistent-megakernel-effective-k-res b.k-res tg-thr sram)))
      `((gpu-cores         . ,b.gpu-cores)
        (profile           . ,b.profile)
        (k-res             . ,b.k-res)
        (effective-k-res   . ,eff-k)
        (tg-threads        . ,tg-thr)
        (sram-bytes        . ,sram)
        (q4gpu-enabled?    . ,q4gpu?)
        (max-active-tgs    . ,(fx* b.gpu-cores eff-k))
        (ffn-chain2-hits   . ,b.ffn-chain2-hits)
        (ffn-block-hits    . ,b.ffn-block-hits)
        (qkv-block-hits    . ,b.qkv-block-hits)
        (cat2-block-hits   . ,b.cat2-block-hits)
        (direct-proj-hits  . ,b.direct-proj-hits)
        (tri-qkv-wide-hits . ,b.tri-qkv-wide-hits)
        (rms-qkv-wide-hits . ,b.rms-qkv-wide-hits)
        (q4gpu-dispatches  . ,b.q4gpu-dispatches)
        (ops-collapsed     . ,b.ops-collapsed)
        (dispatches-saved  . ,b.dispatches-saved)
        (fallback-skips    . ,b.fallback-skips)
        (freed?            . ,b.freed?)))))
