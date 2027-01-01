;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/features/quaternary-state-manifold/objects
;;; Feature:   `(wavefront +quaternary-state-manifold)` — Live GPU Executor for
;;;            `SGPT` Attention-as-Page-Fault, Cone-Isolated `SI-Plasticity` (`LoRA-WY` +
;;;            `LeanPoo` `closePending64` Quiescent `SkillCartridge`), `0-ULP` Chunked-WY
;;;            3-Tap Causal Seam Refold, and Hybrid-SSM `<think>` Clean Turn Compaction.

(import :std/sync/concurrent
        (only-in :clan/poo/object .o object?)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 f32->u32-bits pack-gpu-dispatch-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-clock-now-s)
        (only-in :tao3k/kontinuum/std/contracts/formal-proof-kernel-capability
                 active-formal-proof-kernel-capability
                 formal-proof-kernel-pending-mask
                 formal-proof-kernel-close-pending-mask)
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 quaternary-surgery-admissible?
                 quaternary-project-plasticity-trust-ball)
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/sgpt-plasticity-tiles
                 emit-sgpt-plasticity-tiles-ast)
        (only-in :tao3k/kontinuum/compiler/abi/c-ast render-msl-ast)
        (only-in :tao3k/kontinuum/kernel/s-tile-lang/interface MetalTileLowering.)
        "../../device-program.ss"
        "../../gdn-lineage-pool.ss"
        "../../wavefront-dispatch-mop.ss"
        "./types.ss"
        "./func.ss")

(export
  quaternary-gpu-manifold-create
  quaternary-gpu-manifold-bump-dred-epoch!
  quaternary-gpu-sgpt-eval-gate!
  quaternary-gpu-fork-cone!
  quaternary-gpu-stage-cone!
  quaternary-gpu-apply-lora-wy!
  quaternary-gpu-abort-cone!
  quaternary-gpu-consolidate-cartridge!
  quaternary-gpu-surgical-refold!
  quaternary-gpu-capture-pre-think!
  quaternary-gpu-restore-pre-think!
  quaternary-gpu-manifold-stats
  quaternary-gpu-manifold-close!
  QuaternaryStateManifoldFeatureExports
  EnableQuaternaryStateManifoldFeature)

(declare (block) (standard-bindings) (extended-bindings))

(def +quaternary-dep-masks+ '(#b0001 #b0010 #b0100 #b1000))

;; Persistent grow-only SGPT device scratch bank keyed by manifold identity (`0` struct ABI break,
;; eliminates 7 per-call `MTLBuffer` heap alloc+free roundtrips in `quaternary-gpu-sgpt-eval-gate!`).
(def +quaternary-sgpt-scratch-banks+ (make-concurrent-table 16 eq? eq?-hash))

;; Zero-ABI-break side table tracking closed manifolds (`gpu_lifecycle_monitor_preserves_zero_leak_and_uaf`).
(def +quaternary-closed-manifolds+ (make-concurrent-table 16 eq? eq?-hash))

(def (%manifold-closed? mf) => :boolean
  (if (concurrent-table-ref +quaternary-closed-manifolds+ mf #f) #t #f))

(def (%assert-manifold-open! mf (op : :symbol) (caller : :string)) => :void
  (unless (wavefront-lifecycle-admit-op?/fast GpuLifecycleWavePolicy. (%manifold-closed? mf) #f op)
    (error (string-append caller ": quaternary-gpu-manifold is closed") op))
  (void))

(def (%free-sgpt-bank! prog bank) => :void
  (when (vector? bank)
    (%free-bufs! prog (list (vector-ref bank 3) (vector-ref bank 4) (vector-ref bank 5)
                            (vector-ref bank 6) (vector-ref bank 7) (vector-ref bank 8)
                            (vector-ref bank 9))))
  (void))

(def (%ensure-sgpt-scratch-bank! (mf : quaternary-gpu-manifold) prog
                                 (nb : :fixnum) (dh : :fixnum) (fcap : :fixnum))
  (let ((cur (concurrent-table-ref +quaternary-sgpt-scratch-banks+ mf #f)))
    (if (and (vector? cur)
             (fx>= (:- (vector-ref cur 0) :fixnum) nb)
             (fx>= (:- (vector-ref cur 1) :fixnum) dh)
             (fx>= (:- (vector-ref cur 2) :fixnum) fcap))
      cur
      (begin
        (%free-sgpt-bank! prog cur)
        (let* ((nb-c (fxmax 16 nb))
               (dh-c (fxmax 64 dh))
               (fc-c (fxmax 16 fcap))
               (bq    (gpu-prog-alloc-buf! prog (fxmax 64 (fx* dh-c 4)) 0))
               (bkmin (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fx* nb-c dh-c) 4)) 0))
               (bkmax (gpu-prog-alloc-buf! prog (fxmax 64 (fx* (fx* nb-c dh-c) 4)) 0))
               (bflg  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* nb-c 4)) 0))
               (bep   (gpu-prog-alloc-buf! prog (fxmax 64 (fx* nb-c 4)) 0))
               (bfid  (gpu-prog-alloc-buf! prog (fxmax 64 (fx* fc-c 4)) 0))
               (bind  (gpu-prog-alloc-buf! prog 64 0))
               (bnk   (vector nb-c dh-c fc-c bq bkmin bkmax bflg bep bfid bind
                              (make-u32vector 4 0) (make-u32vector fc-c 0))))
          (concurrent-table-set! +quaternary-sgpt-scratch-banks+ mf bnk)
          bnk)))))

;; Resolve all 3 S-Tile-Lang PSOs from `lib_slot 1` (falling back to strict-IEEE
;; `lib_slot 6` compiled with `fast_math = 0` when running on a bare `gpu-program`).
(def (%resolve-quaternary-psos! prog)
  (let ((ps (:- (gpu-prog-resolve-pso! prog 1 "mg_sgpt_gramian_outward_fault_gate" -1 0 0 0 0) :fixnum))
        (pl (:- (gpu-prog-resolve-pso! prog 1 "mg_si_plasticity_lora_wy_epilogue"  -1 0 0 0 0) :fixnum))
        (pr (:- (gpu-prog-resolve-pso! prog 1 "mg_quaternary_wy_seam_refold"       -1 0 0 0 0) :fixnum)))
    (if (and (fx>= ps 0) (fx>= pl 0) (fx>= pr 0))
      (values ps pl pr)
      (let* ((msl (render-msl-ast
                    (cons 'msl-unit
                          (append '((include "<metal_stdlib>") (using metal))
                                  (emit-sgpt-plasticity-tiles-ast MetalTileLowering.)))))
             (rc  (:- (gpu-prog-load-library! prog 6 msl 0) :fixnum)))
        (if (fx< rc 0)
          (values -1 -1 -1)
          (values (:- (gpu-prog-resolve-pso! prog 6 "mg_sgpt_gramian_outward_fault_gate" -1 0 0 0 0) :fixnum)
                  (:- (gpu-prog-resolve-pso! prog 6 "mg_si_plasticity_lora_wy_epilogue"  -1 0 0 0 0) :fixnum)
                  (:- (gpu-prog-resolve-pso! prog 6 "mg_quaternary_wy_seam_refold"       -1 0 0 0 0) :fixnum)))))))

(def (%free-bufs! prog bids) => :void
  (for-each (lambda (b) (when (fx>= b 0) (gpu-prog-free-buf! prog b))) bids)
  (void))

(def (quaternary-gpu-manifold-create prog
       gdn-pool: (gdn-pool #f) trust-radius-q: (trust-r : :fixnum := 25)
       tau-cert-mnats: (tau-c : :fixnum := +quaternary-tau-cert-mnats+)) => quaternary-gpu-manifold
  (let-values (((ps pl pr) (%resolve-quaternary-psos! prog)))
    (when (or (fx< ps 0) (fx< pl 0) (fx< pr 0))
      (error "quaternary-gpu-manifold-create: failed to resolve Quaternary GPU PSOs" ps pl pr))
    (make-quaternary-gpu-manifold
      prog gdn-pool ps pl pr 1 1 (fxmax 1 trust-r) (fxmax 0 tau-c)
      (make-hash-table) '() (make-u8vector 256 0) 0 0 0 0 0 0 0 0 #f 0 #f)))

(def (%ensure-scratch-bank! prog cur-cap cur-vec (need-d : :fixnum) (n-bufs : :fixnum))
  (if (and (vector? cur-vec) (fx>= cur-cap need-d))
    (values cur-cap cur-vec)
    (begin
      (when (vector? cur-vec) (%free-bufs! prog (vector->list cur-vec)))
      (let* ((cap  (fxmax 256 need-d))
             (nbyt (fxmax 64 (fx* cap 4)))
             (nv   (make-vector n-bufs -1)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n-bufs))
          (vector-set! nv i (gpu-prog-alloc-buf! prog nbyt 0)))
        (values cap nv)))))

(def (quaternary-gpu-manifold-bump-dred-epoch! (mf : quaternary-gpu-manifold)) => :fixnum
  (using (m mf :- quaternary-gpu-manifold)
    (let ((nxt (fx+ m.dred-epoch 1))) (set! m.dred-epoch nxt) nxt)))

;; 1. Live GPU `SGPT` Attention-as-Page-Fault Gate (`mg_sgpt_gramian_outward_fault_gate`)
(def (quaternary-gpu-sgpt-eval-gate!
       (mf : quaternary-gpu-manifold)
       (q-f32 : :f32vector) (kmin-f32 : :f32vector) (kmax-f32 : :f32vector)
       (page-flags : :u32vector) (page-epochs : :u32vector)
       (num-blocks : :fixnum) (d-head : :fixnum) (gram-res : :fixnum) (v-max : :fixnum)
       (delta-tol : :fixnum) (query-rect-epoch : :fixnum) (tau-fault : :flonum) (fault-cap : :fixnum))
  => sgpt-gpu-gate-result
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-sgpt-eval-gate!")
  (using (m mf :- quaternary-gpu-manifold)
    (let* ((nb   (fxmax 1 num-blocks)) (dh (fxmax 1 d-head)) (fcap (fxmax 1 fault-cap))
           (bnk  (%ensure-sgpt-scratch-bank! mf m.prog nb dh fcap))
           (bq    (:- (vector-ref bnk 3) :fixnum))
           (bkmin (:- (vector-ref bnk 4) :fixnum))
           (bkmax (:- (vector-ref bnk 5) :fixnum))
           (bflg  (:- (vector-ref bnk 6) :fixnum))
           (bep   (:- (vector-ref bnk 7) :fixnum))
           (bfid  (:- (vector-ref bnk 8) :fixnum))
           (bind  (:- (vector-ref bnk 9) :fixnum))
           (ind-v (:- (vector-ref bnk 10) :u32vector))
           (fv    (:- (vector-ref bnk 11) :u32vector)))
      (gpu-prog-write-f32! m.prog bq 0 q-f32 dh)
      (gpu-prog-write-f32! m.prog bkmin 0 kmin-f32 (fx* nb dh))
      (gpu-prog-write-f32! m.prog bkmax 0 kmax-f32 (fx* nb dh))
      (gpu-prog-write-u32! m.prog bflg 0 page-flags nb)
      (gpu-prog-write-u32! m.prog bep  0 page-epochs nb)
      (pack-gpu-dispatch-256b!
        m.tape-u8 0 +dev-disp-tg+ m.pso-sgpt 1 1 1 128 1 1
        (list (list 0 (bitwise-ior +dev-buf-device+ bq))
              (list 1 (bitwise-ior +dev-buf-device+ bkmin))
              (list 2 (bitwise-ior +dev-buf-device+ bkmax))
              (list 3 (bitwise-ior +dev-buf-device+ bflg))
              (list 4 (bitwise-ior +dev-buf-device+ bep))
              (list 5 (bitwise-ior +dev-buf-device+ bfid))
              (list 6 (bitwise-ior +dev-buf-device+ bind)))
        (list (list 7 nb) (list 8 dh)
              (list 9 gram-res) (list 10 v-max) (list 11 delta-tol)
              (list 12 query-rect-epoch) (list 13 (f32->u32-bits tau-fault))
              (list 14 fcap)))
      (let* ((t0 (host-clock-now-s))
             (tk (:- (gpu-prog-submit-tape! m.prog m.tape-u8 1) :fixnum))
             (rc (if (fx>= tk 0) (:- (gpu-prog-wait-ticket! m.prog tk) :fixnum) -1))
             (ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
        (when (fx>= tk 0) (gpu-prog-release-tickets! m.prog))
        (when (not (fx= rc 0))
          (error "quaternary-gpu-sgpt-eval-gate!: GPU dispatch failed" tk rc))
        (gpu-prog-read-u32! m.prog bind 0 ind-v 3)
        (let* ((cnt  (:- (u32vector-ref ind-v 0) :fixnum))
               (iy   (:- (u32vector-ref ind-v 1) :fixnum))
               (iz   (:- (u32vector-ref ind-v 2) :fixnum))
               (ids  (if (fx> cnt 0)
                       (begin
                         (gpu-prog-read-u32! m.prog bfid 0 fv cnt)
                         (let lp ((i 0) (acc '()))
                           (if (fx>= i cnt) (reverse acc)
                             (lp (fx+ i 1) (cons (:- (u32vector-ref fv i) :fixnum) acc)))))
                       '()))
               (mode (if (fx= (quaternary-sgpt-fault-dispatch-mode gram-res v-max delta-tol) 0)
                       'sram-fastpath 'sgpt-page-fault)))
          (if (eq? mode 'sram-fastpath)
            (set! m.sgpt-sram-hits (fx+ m.sgpt-sram-hits 1))
            (set! m.sgpt-page-faults (fx+ m.sgpt-page-faults 1)))
          (make-sgpt-gpu-gate-result mode cnt ids cnt iy iz ms))))))

;; ── 2. Live GPU Cone-Isolated `SI-Plasticity` (`mg_si_plasticity_lora_wy_epilogue`) ─

(def (quaternary-gpu-fork-cone!
       (mf : quaternary-gpu-manifold) (cone-id : :fixnum) (dim : :fixnum) (rank : :fixnum))
  => si-plasticity-gpu-cone
  (%assert-manifold-open! mf 'fork-cone "quaternary-gpu-fork-cone!")
  (using (m mf :- quaternary-gpu-manifold)
    ;; Abort-before-overwrite (`gpu_lifecycle_monitor_preserves_zero_leak_and_uaf`):
    ;; free any existing cone's 2 `MTLBuffer`s before binding a fresh cone at `cone-id`.
    (when (hash-key? m.cones-tbl cone-id)
      (quaternary-gpu-abort-cone! mf cone-id))
    (let* ((rk   (fxmax 1 (fxmin 16 rank)))
           (nflo (fx* (fxmax 1 dim) rk))
           (nbyt (fxmax 64 (fx* nflo 4)))
           (bu   (gpu-prog-alloc-buf! m.prog nbyt 0))
           (bv   (gpu-prog-alloc-buf! m.prog nbyt 0))
           (zvec (make-f32vector nflo 0.0)))
      (gpu-prog-write-f32! m.prog bu 0 zvec nflo)
      (gpu-prog-write-f32! m.prog bv 0 zvec nflo)
      (let ((c (make-si-plasticity-gpu-cone cone-id dim rk bu bv 0 #f #f #f)))
        (hash-put! m.cones-tbl cone-id c)
        c))))

(def (quaternary-gpu-stage-cone!
       (mf : quaternary-gpu-manifold) (cone : si-plasticity-gpu-cone)
       (u-f32 : :f32vector) (v-f32 : :f32vector) (step-delta-q : :fixnum)) => :fixnum
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-stage-cone!")
  (using ((m mf :- quaternary-gpu-manifold)
          (c cone :- si-plasticity-gpu-cone))
    (when (or c.aborted? c.committed?)
      (error "quaternary-gpu-stage-cone!: cone is not writable" c.cone-id))
    (let* ((nflo (fx* c.dim c.rank))
           (clmp (quaternary-project-plasticity-trust-ball
                   c.accumulated-q step-delta-q m.trust-radius-q)))
      (gpu-prog-write-f32! m.prog c.b-u 0 u-f32 nflo)
      (gpu-prog-write-f32! m.prog c.b-v 0 v-f32 nflo)
      (set! c.accumulated-q clmp)
      (set! c.mutated? #t)
      clmp)))

;; Execute `y_out = y_base + U_cone * (V_cone^T * x_in)` on live Metal GPU.
;; `y_base` is read-only; aborted cones return bitwise `0-ULP` copy of `y_base`.
(def (quaternary-gpu-apply-lora-wy!
       (mf : quaternary-gpu-manifold) (cone : si-plasticity-gpu-cone)
       (y-base : :f32vector) (x-in : :f32vector))
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-apply-lora-wy!")
  (using ((m mf :- quaternary-gpu-manifold)
          (c cone :- si-plasticity-gpu-cone))
    (let ((d c.dim)
          (out (make-f32vector c.dim 0.0)))
      (if c.aborted?
        (begin
          (do ((i 0 (fx+ i 1))) ((fx>= i d))
            (f32vector-set! out i (f32vector-ref y-base i)))
          (values out 0.0))
        (let-values (((lcap lvec) (%ensure-scratch-bank! m.prog m.lora-cap m.lora-bufs d 3)))
          (set! m.lora-cap lcap)
          (set! m.lora-bufs lvec)
          (let ((byb (vector-ref lvec 0)) (bx (vector-ref lvec 1)) (byo (vector-ref lvec 2)))
            (gpu-prog-write-f32! m.prog byb 0 y-base d)
            (gpu-prog-write-f32! m.prog bx  0 x-in   d)
            (pack-gpu-dispatch-256b!
              m.tape-u8 0 +dev-disp-tg+ m.pso-lora 1 1 1 128 1 1
              (list (list 0 (bitwise-ior +dev-buf-device+ byb))
                    (list 1 (bitwise-ior +dev-buf-device+ bx))
                    (list 2 (bitwise-ior +dev-buf-device+ c.b-u))
                    (list 3 (bitwise-ior +dev-buf-device+ c.b-v))
                    (list 4 (bitwise-ior +dev-buf-device+ byo)))
              (list (list 5 d) (list 6 c.rank)))
            (let* ((t0 (host-clock-now-s))
                   (tk (:- (gpu-prog-submit-tape! m.prog m.tape-u8 1) :fixnum))
                   (rc (if (fx>= tk 0) (:- (gpu-prog-wait-ticket! m.prog tk) :fixnum) -1))
                   (ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
              (when (fx>= tk 0) (gpu-prog-release-tickets! m.prog))
              (when (not (fx= rc 0))
                (error "quaternary-gpu-apply-lora-wy!: GPU dispatch failed" tk rc))
              (gpu-prog-read-f32! m.prog byo 0 out d)
              (set! m.lora-dispatches (fx+ m.lora-dispatches 1))
              (values out ms))))))))

(def (quaternary-gpu-abort-cone! (mf : quaternary-gpu-manifold) (cone-id : :fixnum)) => :boolean
  (using (m mf :- quaternary-gpu-manifold)
    (let ((c (hash-ref m.cones-tbl cone-id #f)))
      (if (not (si-plasticity-gpu-cone? c)) #f
        (using (cn c :- si-plasticity-gpu-cone)
          (unless cn.aborted?
            (set! cn.aborted? #t)
            (%free-bufs! m.prog (list cn.b-u cn.b-v))
            (set! cn.b-u -1) (set! cn.b-v -1)
            (set! m.cones-aborted (fx+ m.cones-aborted 1)))
          (hash-remove! m.cones-tbl cone-id) #t)))))

;; Live `LeanPoo` `closePending64` selective recertification + quiescent `SkillCartridge` commit.
(def (%certify-close-pending-mask (recertified-mask : :fixnum)) => :fixnum
  (if (active-formal-proof-kernel-capability)
    (let ((pend (formal-proof-kernel-pending-mask +quaternary-dep-masks+ +quaternary-plasticity-slot-mask+)))
      (:- (formal-proof-kernel-close-pending-mask
            +quaternary-full-obligation-mask+ +quaternary-full-obligation-mask+ pend recertified-mask)
          :fixnum))
    (if (fx= (fxand recertified-mask +quaternary-plasticity-slot-mask+) +quaternary-plasticity-slot-mask+)
      +quaternary-full-obligation-mask+
      (fxand +quaternary-full-obligation-mask+ (fxnot +quaternary-plasticity-slot-mask+)))))

(def (quaternary-gpu-consolidate-cartridge!
       (mf : quaternary-gpu-manifold) (cone : si-plasticity-gpu-cone)
       (quiescent? : :boolean) (ascent-ok? : :boolean) (base-untouched? : :boolean)
       (risk-mnats : :fixnum)
       recertified-mask: (recert-mask : :fixnum := +quaternary-plasticity-slot-mask+))
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-consolidate-cartridge!")
  (using ((m mf :- quaternary-gpu-manifold)
          (c cone :- si-plasticity-gpu-cone))
    (let* ((dsq   (fx* c.accumulated-q c.accumulated-q))
           (rsq   (fx* m.trust-radius-q m.trust-radius-q))
           (cmask (%certify-close-pending-mask recert-mask))
           (ok?   (and (not c.aborted?)
                       (not c.committed?)
                       (quaternary-plasticity-commit-gate
                         quiescent? ascent-ok? base-untouched?
                         risk-mnats m.tau-cert-mnats dsq rsq cmask +quaternary-full-obligation-mask+))))
      (if (not ok?)
        (values #f m.plasticity-epoch cmask #f)
        (let* ((nep (fx+ m.plasticity-epoch 1))
               (cid (fx+ m.cartridges-committed 1))
               (rec (make-skill-cartridge-record cid c.cone-id nep risk-mnats dsq cmask c.dim c.rank)))
          (set! m.plasticity-epoch nep)
          (set! c.committed? #t)
          (set! m.cartridges-committed cid)
          (set! m.cartridges (cons rec m.cartridges))
          (values #t nep cmask rec))))))

;; ── 3. Live GPU `0-ULP` Chunked-WY + 3-Tap Conv1D Seam Surgery (`< 0.5 ms`) ─

(def (quaternary-gpu-surgical-refold!
       (mf : quaternary-gpu-manifold)
       (emuu-disjoint? : :boolean) (excised-mutated? : :boolean) (suffix-reads-uncommitted? : :boolean)
       (cut-pos : :fixnum) (floor-pos : :fixnum)
       (s-base : :f32vector) (r0 : :f32vector) (r1 : :f32vector) (r2 : :f32vector)
       (decay-a : :flonum) (inject-b : :f32vector) (first-tok : :f32vector) (theta-scale : :flonum))
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-surgical-refold!")
  (using (m mf :- quaternary-gpu-manifold)
    (if (not (quaternary-surgery-admissible?
               emuu-disjoint? excised-mutated? suffix-reads-uncommitted? cut-pos floor-pos))
      (values #f 0.0)
      (let* ((d   (f32vector-length s-base))
             (gx  (fxquotient (fx+ d 127) 128))
             (out (make-f32vector d 0.0)))
        (let-values (((rcap rvec) (%ensure-scratch-bank! m.prog m.refold-cap m.refold-bufs d 7)))
          (set! m.refold-cap rcap)
          (set! m.refold-bufs rvec)
          (let ((bs (vector-ref rvec 0)) (br0 (vector-ref rvec 1)) (br1 (vector-ref rvec 2))
                (br2 (vector-ref rvec 3)) (binj (vector-ref rvec 4))
                (bft (vector-ref rvec 5)) (bout (vector-ref rvec 6)))
            (gpu-prog-write-f32! m.prog bs   0 s-base    d)
            (gpu-prog-write-f32! m.prog br0  0 r0        d)
            (gpu-prog-write-f32! m.prog br1  0 r1        d)
            (gpu-prog-write-f32! m.prog br2  0 r2        d)
            (gpu-prog-write-f32! m.prog binj 0 inject-b  d)
            (gpu-prog-write-f32! m.prog bft  0 first-tok d)
            (pack-gpu-dispatch-256b!
              m.tape-u8 0 +dev-disp-tg+ m.pso-refold gx 1 1 128 1 1
              (list (list 0 (bitwise-ior +dev-buf-device+ bs))
                    (list 1 (bitwise-ior +dev-buf-device+ br0))
                    (list 2 (bitwise-ior +dev-buf-device+ br1))
                    (list 3 (bitwise-ior +dev-buf-device+ br2))
                    (list 4 (bitwise-ior +dev-buf-device+ binj))
                    (list 5 (bitwise-ior +dev-buf-device+ bft))
                    (list 6 (bitwise-ior +dev-buf-device+ bout)))
              (list (list 7 d) (list 8 (f32->u32-bits decay-a)) (list 9 (f32->u32-bits theta-scale))))
            (let* ((t0 (host-clock-now-s))
                   (tk (:- (gpu-prog-submit-tape! m.prog m.tape-u8 1) :fixnum))
                   (rc (if (fx>= tk 0) (:- (gpu-prog-wait-ticket! m.prog tk) :fixnum) -1))
                   (ms (fl* 1000.0 (fl- (host-clock-now-s) t0))))
              (when (fx>= tk 0) (gpu-prog-release-tickets! m.prog))
              (when (not (fx= rc 0))
                (error "quaternary-gpu-surgical-refold!: GPU dispatch failed" tk rc))
              (gpu-prog-read-f32! m.prog bout 0 out d)
              (set! m.wy-refolds (fx+ m.wy-refolds 1))
              (values out ms))))))))

;; ── 4. Live GPU Hybrid-SSM Pre-`<think>` Clean Checkpoint Capture & Restore ─

(def (quaternary-gpu-capture-pre-think!
       (mf : quaternary-gpu-manifold) (next-in-tok : :fixnum)
       epoch: (ep : :fixnum := 1) unified-floor: (ufloor : :fixnum := 0))
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-capture-pre-think!")
  (using (m mf :- quaternary-gpu-manifold)
    (let* ((pool (or m.gdn-pool (make-gdn-lineage-pool m.prog 4)))
           (_    (unless m.gdn-pool (set! m.gdn-pool pool)))
           (sid  (gdn-pool-alloc-and-snapshot! pool -1 ep next-in-tok)))
      (if (fx< sid 0)
        #f
        (make-cot-pre-think-gpu-checkpoint
          sid (gpu-prog-pos m.prog) ep next-in-tok ufloor #t)))))

(def (quaternary-gpu-restore-pre-think!
       (mf : quaternary-gpu-manifold) (ckpt : cot-pre-think-gpu-checkpoint)
       (body-len : :fixnum) unified-floor: (ufloor : :fixnum := -1))
  (%assert-manifold-open! mf 'dispatch "quaternary-gpu-restore-pre-think!")
  (using ((m mf :- quaternary-gpu-manifold)
          (ck ckpt :- cot-pre-think-gpu-checkpoint))
    (let* ((eff-floor (if (fx>= ufloor 0) ufloor ck.unified-floor))
           (plan      (quaternary-cot-turn-compaction-plan
                        #t (and ck.active? (fx>= ck.slot-id 0))
                        ck.think-start-pos eff-floor body-len)))
      (if (fx= plan 0)
        (values -3 0 0 -1)
        (let-values (((rc rpos rep rtok)
                      (gdn-pool-restore-slot! m.gdn-pool ck.slot-id eff-floor ck.epoch)))
          (when (fx= rc 0)
            (set! m.cot-compactions (fx+ m.cot-compactions 1)))
          (values rc rpos rep rtok))))))

(def (quaternary-gpu-manifold-stats (mf : quaternary-gpu-manifold)) => :list
  (using (m mf :- quaternary-gpu-manifold)
    `((plasticity-epoch . ,m.plasticity-epoch) (dred-epoch . ,m.dred-epoch)
      (sgpt-sram-hits . ,m.sgpt-sram-hits) (sgpt-page-faults . ,m.sgpt-page-faults)
      (lora-dispatches . ,m.lora-dispatches) (cones-aborted . ,m.cones-aborted)
      (cartridges-committed . ,m.cartridges-committed) (wy-refolds . ,m.wy-refolds)
      (cot-compactions . ,m.cot-compactions))))

(def (quaternary-gpu-manifold-close! (mf : quaternary-gpu-manifold)) => :void
  (unless (%manifold-closed? mf)
    (concurrent-table-set! +quaternary-closed-manifolds+ mf #t)
    (using (m mf :- quaternary-gpu-manifold)
      (for-each (lambda (kv) (quaternary-gpu-abort-cone! mf (car kv))) (hash->list m.cones-tbl))
      (let ((sbnk (concurrent-table-ref +quaternary-sgpt-scratch-banks+ mf #f)))
        (when (vector? sbnk)
          (concurrent-table-delete! +quaternary-sgpt-scratch-banks+ mf)
          (%free-sgpt-bank! m.prog sbnk)))
      (when (vector? m.refold-bufs)
        (%free-bufs! m.prog (vector->list m.refold-bufs))
        (set! m.refold-bufs #f) (set! m.refold-cap 0))
      (when (vector? m.lora-bufs)
        (%free-bufs! m.prog (vector->list m.lora-bufs))
        (set! m.lora-bufs #f) (set! m.lora-cap 0))))
  (void))

(def QuaternaryStateManifoldFeatureExports
  (.o (proto := QuaternaryGpuManifoldProto.) (create := quaternary-gpu-manifold-create)
      (sgpt-eval-gate! := quaternary-gpu-sgpt-eval-gate!) (fork-cone! := quaternary-gpu-fork-cone!)
      (stage-cone! := quaternary-gpu-stage-cone!) (apply-lora-wy! := quaternary-gpu-apply-lora-wy!)
      (abort-cone! := quaternary-gpu-abort-cone!) (consolidate-cartridge! := quaternary-gpu-consolidate-cartridge!)
      (surgical-refold! := quaternary-gpu-surgical-refold!) (capture-pre-think! := quaternary-gpu-capture-pre-think!)
      (restore-pre-think! := quaternary-gpu-restore-pre-think!) (stats := quaternary-gpu-manifold-stats)
      (close! := quaternary-gpu-manifold-close!)))

(def (EnableQuaternaryStateManifoldFeature base)
  (.o (:: self base) (quaternary-state-manifold := QuaternaryStateManifoldFeatureExports)))
