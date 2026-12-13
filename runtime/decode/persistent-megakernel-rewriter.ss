;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Hardware-Parametric Persistent Megakernel VM Multi-Op Subgraph Rewriter
;;; (`runtime/decode/persistent-megakernel-rewriter.ss`):
;;;   Intercepts real `B = 1` dense decode subgraphs inside `graph-tape-encoder`
;;;   and lowers them into resident work-stealing GPU Megakernel VM dispatches
;;;   (`slot 7`, compiled with `fast-math = 1` matching `slot 0`/`slot 1`):
;;;     - `ffn-chain2` (6-8 ops -> 1 dispatch): two adjacent Q4_0 FFN blocks
;;;       sharing `x_in` across 12 POD buffers with on-chip cross-layer handoff.
;;;     - `ffn4` (4 ops -> 1 dispatch): `RMSNORM -> GLU_LINEAR(Q4_0) ->
;;;       LINEAR(Q4_0, add_y=0) -> RESIDUAL_ADD(dst=x_in)` when `y_down` is dead.
;;;     - `ffn3` (3 ops -> 1 dispatch): `RMSNORM -> GLU_LINEAR(Q4_0) ->
;;;       LINEAR(Q4_0, add_y=1, dst=x_in)`.
;;;     - `qkv4` (4 ops -> 1 dispatch): `RMSNORM -> LINEAR_Q(Q4_0) ->
;;;       LINEAR_K(Q4_0) -> LINEAR_V(Q4_0)` unified work-stealing tile ring.
;;;
;;; Formal Verification Alignment:
;;;   - Lean 4 (`tao3k/lean-poo`): `dev/proofs/lean/persistent-cps-mimo/PersistentMegakernelVmSafety.lean`
;;;   - Quint: `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_megakernel_lowering.qnt`
;;;     + `persistent_megakernel_lowering_adversarial.qnt` (`[NEG 23..26]`)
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
                 +persistent-vm-q4gpu-tg-threads+)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "gpu-native-weight-arena.ss")

(export
  +persistent-vm-lib-slot+
  +persistent-vm-default-k-res+
  +persistent-vm-max-ctrl-slots+
  +persistent-vm-max-resident-threads-per-core+
  persistent-megakernel-effective-k-res
  persistent-megakernel-bank
  persistent-megakernel-bank?
  persistent-megakernel-bank-gpu-cores
  persistent-megakernel-bank-k-res
  persistent-megakernel-bank-q4gpu-enabled?
  persistent-megakernel-bank-set-k-res!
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
(def +persistent-vm-quant-q4-0+     2)
;; Proven hardware co-residency ceiling (`Q4GpuPersistentMegakernelSafety.lean`):
;; `eff_k_res * tg_threads <= 512` at `<= 56 regs/thread` prevents Apple GPU Watchdog deadlocks.
(def +persistent-vm-max-resident-threads-per-core+ 512)

(def +op-rmsnorm+      1)
(def +op-linear+       4)
(def +op-glu-linear+   5)
(def +op-residual-add+ 21)

(def (%active-gpu-cores) => :fixnum
  (let ((c (:- (.@ (active-accelerator-profile) compute-units) :fixnum)))
    (if (fx> c 0) c 1)))

(def (%valid-buf? id) => :boolean
  (and (fixnum? id) (fx>= id 0) (fx< id #x0FFFFFFF)))

(def (%h-scratch (bid : :fixnum)) => :fixnum
  (if (%valid-buf? bid) (fxior +gpu-buf-scratch+ bid) +gpu-buf-none+))

(def (%h-weight (wid : :fixnum)) => :fixnum
  (if (%valid-buf? wid) (fxior +gpu-buf-weight+ wid) +gpu-buf-none+))

(def (%ceil-div8 n) => :fixnum
  (fxarithmetic-shift-right (fx+ n 7) 3))

(def (%ceil-div32 n) => :fixnum
  (fxarithmetic-shift-right (fx+ n 31) 5))

;; Hardware-parametric co-residency cap (`Q4GpuPersistentMegakernelSafety.lean`):
;; clamps `req-k` to `<= floor(512 / tg-threads)` (`<= 4` for `128t`, `<= 2` for `256t`).
(def (persistent-megakernel-effective-k-res (req-k : :fixnum) (tg-threads : :fixnum)) => :fixnum
  (let* ((safe-tg (if (fx> tg-threads 0) tg-threads 128))
         (max-k   (fxmax 1 (fxquotient +persistent-vm-max-resident-threads-per-core+ safe-tg))))
    (fxmin (fxmax 1 req-k) max-k)))

(def (%resident-tgs (gpu-cores : :fixnum) (k-res : :fixnum) (tg-threads : :fixnum) (max-tiles : :fixnum)) => :fixnum
  (let* ((eff-k (persistent-megakernel-effective-k-res k-res tg-threads))
         (cap   (fx* gpu-cores eff-k)))
    (if (fx<= max-tiles 0) 0 (fxmin cap max-tiles))))

(def (%dim-valid? n) => :boolean
  (and (fx> n 0) (fx= (fxand n 31) 0)))

(def (%dim-valid-64? n) => :boolean
  (and (fx> n 0) (fx= (fxand n 63) 0)))

;; Single matched FFN block (3-op or 4-op).
(defstruct pvm-ffn-match
  ((ops-consumed : :fixnum)
   (x-in         : :fixnum)
   (x-norm       : :fixnum)
   (h-mid        : :fixnum)
   (w-norm       : :fixnum)
   (has-wn       : :fixnum)
   (w-gate       : :fixnum)
   (w-up         : :fixnum)
   (w-down       : :fixnum)
   (H            : :fixnum)
   (F            : :fixnum)
   (act-kind     : :fixnum)
   (eps-bits     : :fixnum)
   (scale-bits   : :fixnum)
   (is-res4      : :fixnum)
   (y-down-buf   : :fixnum))
  final: #t)

;; Single matched QKV block (4-op).
(defstruct pvm-qkv-match
  ((x-in       : :fixnum)
   (x-norm     : :fixnum)
   (w-norm     : :fixnum)
   (has-wn     : :fixnum)
   (w-q        : :fixnum)
   (w-k        : :fixnum)
   (w-v        : :fixnum)
   (out-q      : :fixnum)
   (out-k      : :fixnum)
   (out-v      : :fixnum)
   (H          : :fixnum)
   (Nq         : :fixnum)
   (Nk         : :fixnum)
   (Nv         : :fixnum)
   (eps-bits   : :fixnum)
   (add-q      : :fixnum)
   (add-k      : :fixnum)
   (add-v      : :fixnum))
  final: #t)

;; Verified hardware-resident Persistent Megakernel VM bank attached to `prog`.
(defstruct persistent-megakernel-bank
  ((prog              : gpu-program)
   (gpu-cores         : :fixnum)
   (k-res             : :fixnum)
   (ctrl-buf-id       : :fixnum)
   (p-ffn-block       : :fixnum)
   (p-qkv-block       : :fixnum)
   (p-ffn-chain2      : :fixnum)
   (q4gpu-wmap        : :t)
   (p-q4gpu-ffn-block : :fixnum)
   (p-q4gpu-qkv-block : :fixnum)
   (p-q4gpu-ffn-chain2 : :fixnum)
   (op-cache          : :vector)
   (next-ctrl-slot    : :fixnum)
   (ffn-chain2-hits   : :fixnum)
   (ffn-block-hits    : :fixnum)
   (qkv-block-hits    : :fixnum)
   (q4gpu-dispatches  : :fixnum)
   (ops-collapsed     : :fixnum)
   (dispatches-saved  : :fixnum)
   (fallback-skips    : :fixnum)
   (freed?            : :boolean))
  final: #t)

(def (persistent-megakernel-bank-q4gpu-enabled? (bank : persistent-megakernel-bank)) => :boolean
  (using (b bank :- persistent-megakernel-bank)
    (and (not b.freed?)
         (hash-table? b.q4gpu-wmap)
         (fx>= b.p-q4gpu-ffn-block 0)
         (fx>= b.p-q4gpu-qkv-block 0)
         (fx>= b.p-q4gpu-ffn-chain2 0)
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

;; Conservative liveness check: returns `#t` iff scratch buffer `bid` is NOT read
;; by any op in `[start-idx .. nops)` before being overwritten (or never referenced).
(def (%scratch-buf-dead-after? (bank : persistent-megakernel-bank) (bid : :fixnum)
                               (start-idx : :fixnum) (nops : :fixnum)) => :boolean
  (let lp ((j start-idx))
    (if (fx>= j nops)
      #t
      (let* ((op (%read-op-cached bank j))
             (k  (u32vector-ref op 0)))
        ;; Conservatively treat any reference in b0..b5 as potentially live
        ;; unless it's strictly a write-only destination (`b1` of RMSNORM/LINEAR/GLU
        ;; when `b0 != bid` and `add_y == 0`).
        (let ((b0 (u32vector-ref op 1)) (b1 (u32vector-ref op 2))
              (b2 (u32vector-ref op 3)) (b3 (u32vector-ref op 4))
              (b4 (u32vector-ref op 5)) (b5 (u32vector-ref op 6)))
          (cond
            ((or (fx= b0 bid) (fx= b2 bid) (fx= b3 bid) (fx= b4 bid) (fx= b5 bid)) #f)
            ((fx= b1 bid)
             (cond
               ((or (fx= k +op-rmsnorm+) (fx= k +op-glu-linear+)) #t) ;; fully overwritten
               ((and (fx= k +op-linear+) (fx= (u32vector-ref op 27) 0)) #t) ;; add_y == 0 overwrite
               (else #f)))
            (else (lp (fx+ j 1)))))))))

;; Pattern match a single 3-op or 4-op `Q4_0` FFN subgraph starting at `idx`.
(def (%match-ffn-at (bank : persistent-megakernel-bank) (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 3)
    #f
    (let* ((o0 (%read-op-cached bank idx))
           (o1 (%read-op-cached bank (fx+ idx 1)))
           (o2 (%read-op-cached bank (fx+ idx 2))))
      (if (not (and (fx= (u32vector-ref o0 0) +op-rmsnorm+)
                    (fx= (u32vector-ref o1 0) +op-glu-linear+)
                    (fx= (u32vector-ref o2 0) +op-linear+)))
        #f
        (let* ((x-in   (u32vector-ref o0 1))
               (x-norm (u32vector-ref o0 2))
               (w-norm (u32vector-ref o0 9))
               (has-wn (if (%valid-buf? w-norm) 1 0))
               (H0     (u32vector-ref o0 25))
               (eps0   (u32vector-ref o0 33))
               ;; GLU_LINEAR: w0=W_gate, w1=W_up, t0=tt_gate, t1=tt_up, b0=x_norm, b1=h_mid, u0=F, u1=H, u2=act
               (g-in   (u32vector-ref o1 1))
               (h-mid  (u32vector-ref o1 2))
               (w-gate (u32vector-ref o1 9))
               (w-up   (u32vector-ref o1 10))
               (t-gate (u32vector-ref o1 17))
               (t-up   (u32vector-ref o1 18))
               (F1     (u32vector-ref o1 25))
               (H1     (u32vector-ref o1 26))
               (act1   (u32vector-ref o1 27))
               ;; LINEAR(Down): w0=W_down, t0=tt_down, b0=h_mid, b1=y_down, u0=H, u1=F, u2=add_y, u3=mult
               (d-in   (u32vector-ref o2 1))
               (y-down (u32vector-ref o2 2))
               (w-down (u32vector-ref o2 9))
               (t-down (u32vector-ref o2 17))
               (H2     (u32vector-ref o2 25))
               (F2     (u32vector-ref o2 26))
               (add-y  (u32vector-ref o2 27))
               (mult2  (u32vector-ref o2 28))
               (base-ok?
                 (and (%valid-buf? x-in) (%valid-buf? x-norm) (%valid-buf? h-mid)
                      (%valid-buf? w-gate) (%valid-buf? w-up) (%valid-buf? w-down)
                      (not (fx= x-in x-norm)) (not (fx= x-in h-mid)) (not (fx= x-norm h-mid))
                      (fx= g-in x-norm) (fx= d-in h-mid)
                      (%dim-valid? H0) (fx= H1 H0) (fx= H2 H0)
                      (%dim-valid? F1) (fx= F2 F1)
                      (fx= t-gate +persistent-vm-quant-q4-0+)
                      (or (fx= t-up 0) (fx= t-up +persistent-vm-quant-q4-0+))
                      (fx= t-down +persistent-vm-quant-q4-0+)
                      (or (fx= mult2 0) (fx= mult2 1)))))
          (if (not base-ok?)
            #f
            (cond
              ;; 3-op FFN: LINEAR directly accumulates into `x_in` (`add_y == 1`)
              ((and (fx= add-y 1) (fx= y-down x-in))
               (make-pvm-ffn-match
                 3 x-in x-norm h-mid (if (fx= has-wn 1) w-norm 0) has-wn
                 w-gate w-up w-down H0 F1 act1 eps0 #x3F800000 0 y-down))
              ;; 4-op FFN: `LINEAR(add_y=0, dst=y_down)` followed by `RESIDUAL_ADD(dst=x_in, src=y_down)`
              ((and (fx= add-y 0) (fx>= (fx- op-end idx) 4)
                    (not (fx= y-down x-in)) (not (fx= y-down h-mid)))
               (let ((o3 (%read-op-cached bank (fx+ idx 3))))
                 (if (and (fx= (u32vector-ref o3 0) +op-residual-add+)
                          (fx= (u32vector-ref o3 1) x-in)
                          (fx= (u32vector-ref o3 2) y-down)
                          (fx= (u32vector-ref o3 25) H0)
                          (%scratch-buf-dead-after? bank y-down (fx+ idx 4) op-end))
                   (make-pvm-ffn-match
                     4 x-in x-norm h-mid (if (fx= has-wn 1) w-norm 0) has-wn
                     w-gate w-up w-down H0 F1 act1 eps0 (u32vector-ref o3 33) 1 y-down)
                   #f)))
              (else #f))))))))

;; Pattern match a 4-op `RMSNORM -> LINEAR_Q -> LINEAR_K -> LINEAR_V` (`Q4_0`) subgraph.
(def (%match-qkv-at (bank : persistent-megakernel-bank) (idx : :fixnum) (op-end : :fixnum))
  (if (fx< (fx- op-end idx) 4)
    #f
    (let* ((o0 (%read-op-cached bank idx))
           (o1 (%read-op-cached bank (fx+ idx 1)))
           (o2 (%read-op-cached bank (fx+ idx 2)))
           (o3 (%read-op-cached bank (fx+ idx 3))))
      (if (not (and (fx= (u32vector-ref o0 0) +op-rmsnorm+)
                    (fx= (u32vector-ref o1 0) +op-linear+)
                    (fx= (u32vector-ref o2 0) +op-linear+)
                    (fx= (u32vector-ref o3 0) +op-linear+)))
        #f
        (let* ((x-in   (u32vector-ref o0 1))
               (x-norm (u32vector-ref o0 2))
               (w-norm (u32vector-ref o0 9))
               (has-wn (if (%valid-buf? w-norm) 1 0))
               (H0     (u32vector-ref o0 25))
               (eps0   (u32vector-ref o0 33))
               (wq (u32vector-ref o1 9))  (wk (u32vector-ref o2 9))  (wv (u32vector-ref o3 9))
               (tq (u32vector-ref o1 17)) (tk (u32vector-ref o2 17)) (tv (u32vector-ref o3 17))
               (oq (u32vector-ref o1 2))  (ok (u32vector-ref o2 2))  (ov (u32vector-ref o3 2))
               (nq (u32vector-ref o1 25)) (nk (u32vector-ref o2 25)) (nv (u32vector-ref o3 25))
               (kq (u32vector-ref o1 26)) (kk (u32vector-ref o2 26)) (kv (u32vector-ref o3 26))
               (aq (u32vector-ref o1 27)) (ak (u32vector-ref o2 27)) (av (u32vector-ref o3 27))
               (mq (u32vector-ref o1 28)) (mk (u32vector-ref o2 28)) (mv (u32vector-ref o3 28)))
          (if (and (%valid-buf? x-in) (%valid-buf? x-norm)
                   (%valid-buf? wq) (%valid-buf? wk) (%valid-buf? wv)
                   (%valid-buf? oq) (%valid-buf? ok) (%valid-buf? ov)
                   (not (fx= x-in x-norm))
                   (not (fx= oq x-norm)) (not (fx= ok x-norm)) (not (fx= ov x-norm))
                   (not (fx= oq ok)) (not (fx= oq ov)) (not (fx= ok ov))
                   (fx= (u32vector-ref o1 1) x-norm)
                   (fx= (u32vector-ref o2 1) x-norm)
                   (fx= (u32vector-ref o3 1) x-norm)
                   (%dim-valid? H0) (fx= kq H0) (fx= kk H0) (fx= kv H0)
                   (fx> nq 0) (fx> nk 0) (fx> nv 0)
                   (fx= tq +persistent-vm-quant-q4-0+)
                   (fx= tk +persistent-vm-quant-q4-0+)
                   (fx= tv +persistent-vm-quant-q4-0+)
                   (or (fx= mq 0) (fx= mq 1))
                   (or (fx= mk 0) (fx= mk 1))
                   (or (fx= mv 0) (fx= mv 1)))
            (make-pvm-qkv-match
              x-in x-norm (if (fx= has-wn 1) w-norm 0) has-wn
              wq wk wv oq ok ov H0 nq nk nv eps0 aq ak av)
            #f))))))

(def (%alloc-ctrl-offset! (bank : persistent-megakernel-bank)) => :fixnum
  (using (b bank :- persistent-megakernel-bank)
    (let ((slot (fxmodulo b.next-ctrl-slot +persistent-vm-max-ctrl-slots+)))
      (set! b.next-ctrl-slot (fx+ b.next-ctrl-slot 1))
      (fx* slot +persistent-vm-ctrl-slot-bytes+))))

;; Create and compile the Persistent Megakernel VM shader library (`slot 7`,
;; `fast-math = 1` matching `slot 0`/`slot 1`) and allocate the zero-initialized
;; self-resetting `ctrl` buffer.
(def (persistent-megakernel-bank-create!
       (prog : gpu-program)
       k-res: (k-res : :fixnum := +persistent-vm-default-k-res+)
       q4gpu-arena: (q4gpu-arena #f))
  (let* ((cores (max 1 (%active-gpu-cores)))
         (kr    (max 1 k-res))
         (wmap  (and (q4gpu-weight-arena? q4gpu-arena)
                     (q4gpu-weight-arena-wmap q4gpu-arena)))
         (nops  (gpu-prog-op-count prog))
         (msl   (emit-persistent-megakernel-vm-msl))
         ;; `fast-math = 1` matches `slot 0` (`mg_glu_q4_0`/`mg_gemv_q4_0`) & `slot 1` (`mg_rmsnorm_b`, `Q4_0_GPU`).
         (rc    (gpu-prog-load-library! prog +persistent-vm-lib-slot+ msl 1)))
    (if (not (fx= rc 0))
      (error "failed to compile Persistent Megakernel VM library" rc)
      (let* ((p-ffn     (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_persistent_ffn_vm_block"        -1 0 0 0 0))
             (p-qkv     (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_persistent_qkv_vm_block"        -1 0 0 0 0))
             (p-ch2     (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_persistent_ffn_vm_chain2"       -1 0 0 0 0))
             (p-g-ffn   (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_persistent_ffn_vm_q4gpu_block"  -1 0 0 0 0))
             (p-g-qkv   (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_persistent_qkv_vm_q4gpu_block"  -1 0 0 0 0))
             (p-g-ch2   (gpu-prog-resolve-pso! prog +persistent-vm-lib-slot+ "kont_persistent_ffn_vm_q4gpu_chain2" -1 0 0 0 0))
             (c-bytes   (fx* +persistent-vm-max-ctrl-slots+ +persistent-vm-ctrl-slot-bytes+))
             (c-buf     (gpu-prog-alloc-raw-buf! prog c-bytes 0)))
        (if (or (fx< p-ffn 0) (fx< p-qkv 0) (fx< p-ch2 0)
                (fx< p-g-ffn 0) (fx< p-g-qkv 0) (fx< p-g-ch2 0)
                (fx< c-buf 0))
          (begin
            (when (fx>= c-buf 0) (gpu-prog-free-buf! prog c-buf))
            (error "failed to resolve Persistent Megakernel VM PSOs or ctrl buffer"
                   p-ffn p-qkv p-ch2 p-g-ffn p-g-qkv p-g-ch2 c-buf))
          (begin
            ;; Zero-initialize `ctrl` once at creation; kernels self-reset on exit.
            (let ((zeros (make-u32vector (fx* +persistent-vm-max-ctrl-slots+ +persistent-vm-ctrl-slot-words+) 0)))
              (gpu-prog-write-u32! prog c-buf 0 zeros (u32vector-length zeros)))
            (make-persistent-megakernel-bank
              prog cores kr c-buf p-ffn p-qkv p-ch2
              wmap p-g-ffn p-g-qkv p-g-ch2
              (make-vector (max 1 nops) #f)
              0 0 0 0 0 0 0 0 #f)))))))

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
         (%dim-valid-64? (pvm-ffn-match-H m))
         (%dim-valid-64? (pvm-ffn-match-F m))
         (let ((bg (hash-get wmap (pvm-ffn-match-w-gate m)))
               (bu (hash-get wmap (pvm-ffn-match-w-up m)))
               (bd (hash-get wmap (pvm-ffn-match-w-down m))))
           (and (fixnum? bg) (fixnum? bu) (fixnum? bd)
                (vector bg bu bd))))))

(def (%qkv-q4gpu-bids (b : persistent-megakernel-bank) (m : pvm-qkv-match))
  (let ((wmap (persistent-megakernel-bank-q4gpu-wmap b)))
    (and (hash-table? wmap)
         (fx>= (persistent-megakernel-bank-p-q4gpu-qkv-block b) 0)
         (%dim-valid-64? (pvm-qkv-match-H m))
         (let ((bq (hash-get wmap (pvm-qkv-match-w-q m)))
               (bk (hash-get wmap (pvm-qkv-match-w-k m)))
               (bv (hash-get wmap (pvm-qkv-match-w-v m))))
           (and (fixnum? bq) (fixnum? bk) (fixnum? bv)
                (vector bq bk bv))))))

;; Emit a single `kont_persistent_ffn_vm[_q4gpu]_block` dispatch (`3` or `4` ops -> `1` dispatch).
(def (%emit-ffn-block! (b : persistent-megakernel-bank) (m : pvm-ffn-match) emit-tg!) => :fixnum
  (using (m :- pvm-ffn-match)
    (let* ((gbids      (%ffn-q4gpu-bids b m))
           (q4gpu?     (and gbids #t))
           (tg-thr     (if q4gpu? +persistent-vm-q4gpu-tg-threads+ 128))
           (max-tiles  (if q4gpu?
                         (fxmax (%ceil-div32 m.F) (%ceil-div32 m.H))
                         (fxmax (%ceil-div8 m.F) (%ceil-div8 m.H))))
           (active-tgs (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                      (persistent-megakernel-bank-k-res b)
                                      tg-thr
                                      max-tiles))
           (ctrl-off   (%alloc-ctrl-offset! b))
           (flags      (fxior m.has-wn (fxarithmetic-shift-left m.is-res4 1)))
           (pso        (if q4gpu?
                         (persistent-megakernel-bank-p-q4gpu-ffn-block b)
                         (persistent-megakernel-bank-p-ffn-block b)))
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
      (when q4gpu?
        (set! (persistent-megakernel-bank-q4gpu-dispatches b)
              (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1)))
      (set! (persistent-megakernel-bank-ffn-block-hits b)
            (fx+ (persistent-megakernel-bank-ffn-block-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b)
            (fx+ (persistent-megakernel-bank-ops-collapsed b) m.ops-consumed))
      (set! (persistent-megakernel-bank-dispatches-saved b)
            (fx+ (persistent-megakernel-bank-dispatches-saved b) (fx- m.ops-consumed 1)))
      m.ops-consumed)))

;; Emit a single `kont_persistent_ffn_vm[_q4gpu]_chain2` dispatch (`6..8` ops -> `1` dispatch).
(def (%emit-ffn-chain2! (b : persistent-megakernel-bank) (m0 : pvm-ffn-match) (m1 : pvm-ffn-match) emit-tg!) => :fixnum
  (let* ((H          (pvm-ffn-match-H m0))
         (F0         (pvm-ffn-match-F m0))
         (F1         (pvm-ffn-match-F m1))
         (g0         (%ffn-q4gpu-bids b m0))
         (g1         (%ffn-q4gpu-bids b m1))
         (q4gpu?     (and g0 g1 (fx>= (persistent-megakernel-bank-p-q4gpu-ffn-chain2 b) 0) #t))
         (tg-thr     (if q4gpu? +persistent-vm-q4gpu-tg-threads+ 128))
         (max-tiles  (if q4gpu?
                       (fxmax (%ceil-div32 (fxmax F0 F1)) (%ceil-div32 H))
                       (fxmax (%ceil-div8 (fxmax F0 F1)) (%ceil-div8 H))))
         (active-tgs (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                    (persistent-megakernel-bank-k-res b)
                                    tg-thr
                                    max-tiles))
         (ctrl-off   (%alloc-ctrl-offset! b))
         (pf         (fxior (fxand (pvm-ffn-match-act-kind m0) 3)
                            (fxarithmetic-shift-left (fxand (pvm-ffn-match-act-kind m1) 3) 2)
                            (fxarithmetic-shift-left (pvm-ffn-match-has-wn m0) 4)
                            (fxarithmetic-shift-left (pvm-ffn-match-has-wn m1) 5)
                            (fxarithmetic-shift-left (pvm-ffn-match-is-res4 m0) 6)
                            (fxarithmetic-shift-left (pvm-ffn-match-is-res4 m1) 7)))
         (total-ops  (fx+ (pvm-ffn-match-ops-consumed m0) (pvm-ffn-match-ops-consumed m1)))
         (pso        (if q4gpu?
                       (persistent-megakernel-bank-p-q4gpu-ffn-chain2 b)
                       (persistent-megakernel-bank-p-ffn-chain2 b))))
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

;; Emit a single `kont_persistent_qkv_vm[_q4gpu]_block` dispatch (`4` ops -> `1` dispatch).
(def (%emit-qkv-block! (b : persistent-megakernel-bank) (m : pvm-qkv-match) emit-tg!) => :fixnum
  (using (m :- pvm-qkv-match)
    (let* ((gbids       (%qkv-q4gpu-bids b m))
           (q4gpu?      (and gbids #t))
           (tg-thr      (if q4gpu? +persistent-vm-q4gpu-tg-threads+ 128))
           (total-tiles (if q4gpu?
                          (fx+ (%ceil-div32 m.Nq) (fx+ (%ceil-div32 m.Nk) (%ceil-div32 m.Nv)))
                          (fx+ (%ceil-div8 m.Nq) (fx+ (%ceil-div8 m.Nk) (%ceil-div8 m.Nv)))))
           (active-tgs  (%resident-tgs (persistent-megakernel-bank-gpu-cores b)
                                       (persistent-megakernel-bank-k-res b)
                                       tg-thr
                                       total-tiles))
           (ctrl-off    (%alloc-ctrl-offset! b))
           (flags       (fxior m.has-wn
                               (fxarithmetic-shift-left m.add-q 1)
                               (fxarithmetic-shift-left m.add-k 2)
                               (fxarithmetic-shift-left m.add-v 3)))
           (pso         (if q4gpu?
                          (persistent-megakernel-bank-p-q4gpu-qkv-block b)
                          (persistent-megakernel-bank-p-qkv-block b))))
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
      (when q4gpu?
        (set! (persistent-megakernel-bank-q4gpu-dispatches b)
              (fx+ (persistent-megakernel-bank-q4gpu-dispatches b) 1)))
      (set! (persistent-megakernel-bank-qkv-block-hits b)
            (fx+ (persistent-megakernel-bank-qkv-block-hits b) 1))
      (set! (persistent-megakernel-bank-ops-collapsed b)
            (fx+ (persistent-megakernel-bank-ops-collapsed b) 4))
      (set! (persistent-megakernel-bank-dispatches-saved b)
            (fx+ (persistent-megakernel-bank-dispatches-saved b) 3))
      4)))

;; Install a composable multi-op `op-rewriter` on `tenc` that collapses `B = 1`
;; Q4_0 FFN chains (6-8 ops), FFN blocks (3-4 ops), and QKV blocks (4 ops) into
;; single hardware-resident Persistent Megakernel VM dispatches.
;; Composes cleanly with any prior rewriter (such as `super32-layer-bank`).
(def (persistent-megakernel-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : persistent-megakernel-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev))))
    (using (b bank :- persistent-megakernel-bank)
      (graph-tape-set-op-rewriter!
        tenc
        (list 'persistent-megakernel-bank b.gpu-cores b.k-res (and (hash-table? b.q4gpu-wmap) #t) (and prev (car prev)))
        (lambda (i op B emit-tg! rem)
          (let ((op-end (fx+ i rem)))
            (if (or b.freed? (not (fx= B 1)) (not (fx= (u32vector-ref op 0) +op-rmsnorm+)))
              (begin
                (when (and (not b.freed?) (fx= (u32vector-ref op 0) +op-rmsnorm+) (not (fx= B 1)))
                  (set! b.fallback-skips (fx+ b.fallback-skips 1)))
                (if prev-fn (prev-fn i op B emit-tg! rem) 0))
              (let ((m0 (%match-ffn-at bank i op-end)))
                (cond
                  (m0
                   (let* ((next-i (fx+ i (pvm-ffn-match-ops-consumed m0)))
                          (m1     (%match-ffn-at bank next-i op-end)))
                     (if (and m1
                              (fx= (pvm-ffn-match-x-in m1)   (pvm-ffn-match-x-in m0))
                              (fx= (pvm-ffn-match-x-norm m1) (pvm-ffn-match-x-norm m0))
                              (fx= (pvm-ffn-match-h-mid m1)  (pvm-ffn-match-h-mid m0))
                              (fx= (pvm-ffn-match-H m1)      (pvm-ffn-match-H m0)))
                       (%emit-ffn-chain2! bank m0 m1 emit-tg!)
                       (%emit-ffn-block! bank m0 emit-tg!))))
                  ((%match-qkv-at bank i op-end)
                   => (lambda (mq) (%emit-qkv-block! bank mq emit-tg!)))
                  (else
                   (set! b.fallback-skips (fx+ b.fallback-skips 1))
                   (if prev-fn (prev-fn i op B emit-tg! rem) 0)))))))))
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

(def (persistent-megakernel-bank-reset-stats! (bank : persistent-megakernel-bank)) => :void
  (using (b bank :- persistent-megakernel-bank)
    (set! b.next-ctrl-slot 0)
    (set! b.ffn-chain2-hits 0)
    (set! b.ffn-block-hits 0)
    (set! b.qkv-block-hits 0)
    (set! b.q4gpu-dispatches 0)
    (set! b.ops-collapsed 0)
    (set! b.dispatches-saved 0)
    (set! b.fallback-skips 0))
  (void))

(def (persistent-megakernel-bank-stats (bank : persistent-megakernel-bank)) => :list
  (using (b bank :- persistent-megakernel-bank)
    (let* ((q4gpu? (persistent-megakernel-bank-q4gpu-enabled? bank))
           (tg-thr (if q4gpu? +persistent-vm-q4gpu-tg-threads+ 128))
           (eff-k  (persistent-megakernel-effective-k-res b.k-res tg-thr)))
      `((gpu-cores        . ,b.gpu-cores)
        (k-res            . ,b.k-res)
        (effective-k-res  . ,eff-k)
        (tg-threads       . ,tg-thr)
        (q4gpu-enabled?   . ,q4gpu?)
        (max-active-tgs   . ,(fx* b.gpu-cores eff-k))
        (ffn-chain2-hits  . ,b.ffn-chain2-hits)
        (ffn-block-hits   . ,b.ffn-block-hits)
        (qkv-block-hits   . ,b.qkv-block-hits)
        (q4gpu-dispatches . ,b.q4gpu-dispatches)
        (ops-collapsed    . ,b.ops-collapsed)
        (dispatches-saved . ,b.dispatches-saved)
        (fallback-skips   . ,b.fallback-skips)
        (freed?           . ,b.freed?)))))
