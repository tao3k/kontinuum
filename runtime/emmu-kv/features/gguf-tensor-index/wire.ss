;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Numeric C-ABI Wire Projections, Cyclic Jacobi PCA Orthonormal Basis,
;;; and `GgufTensorIndexIface` Adapter
;;; (`runtime/emmu-kv/features/gguf-tensor-index/wire.ss`).

(import (only-in :clan/poo/object .ref)
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        "types.ss"
        "parser.ss"
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s host-storage-file-exists?))

(export
  (import: "types.ss")
  (import: "parser.ss")
  scheme-jacobi-orthonormal-basis
  gguf-index->sparse-pager-rows
  gguf-index->sparse-pager-open
  gguf-open-sparse-pager-cached
  gguf-sparse-pager-stats
  gguf-sparse-pager-unregister!
  gguf-index->dense-router-wire
  gguf-index->dense-router-open
  gguf-index->embd-head-wire
  gguf-index->embd-head-open
  gguf-index->bitplane-split
  gguf-index->spectral-meta-wire
  gguf-index->spectral-exps-wire
  gguf-index->spectral-bank-build
  gguf-index->spectral-bank-build+vr
  make-gguf-tensor-index-iface)

;; ============================================================================
;; Pure-Numeric Wire Projections from Single Scheme GGUF Index
;; ============================================================================

;; Sparse Pager wire rows: `n_tensors * 6` u64 words.
(def (gguf-index->sparse-pager-rows (idx : gguf-index))
  (let* ((tv (gguf-index-tensors idx))
         (nt (vector-length tv))
         (w  (make-u64vector (* nt 6) 0)))
    (let lp ((i 0))
      (when (fx< i nt)
        (let ((t (vector-ref tv i))
              (o (fx* i 6)))
          (u64vector-set! w o       (bitwise-ior (bitwise-and (gguf-tensor-layer t) #xffffffff)
                                                 (arithmetic-shift (gguf-tensor-stratum t) 32)))
          (u64vector-set! w (fx+ o 1) (bitwise-ior (gguf-tensor-n-experts t)
                                                   (arithmetic-shift (gguf-tensor-role t) 32)))
          (u64vector-set! w (fx+ o 2) (bitwise-ior (gguf-tensor-dtype t)
                                                   (arithmetic-shift (gguf-tensor-d0 t) 32)))
          (u64vector-set! w (fx+ o 3) (gguf-tensor-d1 t))
          (u64vector-set! w (fx+ o 4) (gguf-tensor-abs-off t))
          (u64vector-set! w (fx+ o 5) (gguf-tensor-byte-len t)))
        (lp (fx+ i 1))))
    (values w nt)))

(def +gguf-pager-meta-mu+ (make-completion-fifo-gate 'gguf-pager-meta))
(def +gguf-pager-meta+ (make-hash-table-eq))

(def (%register-pager-meta! pg idx-or-path)
  (when pg
    (with-completion-fifo-gate +gguf-pager-meta-mu+
      (hash-put! +gguf-pager-meta+ pg idx-or-path)))
  pg)

(def (gguf-sparse-pager-unregister! pg)
  (when pg
    (with-completion-fifo-gate +gguf-pager-meta-mu+
      (hash-remove! +gguf-pager-meta+ pg))))

(def (gguf-sparse-pager-stats pg)
  (let* ((meta (and pg (with-completion-fifo-gate +gguf-pager-meta-mu+
                         (hash-get +gguf-pager-meta+ pg))))
         (idx  (cond
                ((gguf-index? meta) meta)
                ((string? meta) (gguf-parse-header-scheme-cached meta))
                (else #f))))
    (unless idx
      (error "gguf-sparse-pager-stats: unregistered sparse pager handle"))
    (let* ((tv (gguf-index-tensors idx))
           (nt (vector-length tv)))
      (let lp ((i 0) (sp 0) (ex 0) (pl 0) (nex 0) (mxe 0))
        (if (fx>= i nt)
          `((file-bytes            . ,(gguf-index-file-bytes idx))
            (spine-bytes           . ,sp)
            (expert-bytes          . ,ex)
            (ple-bytes             . ,pl)
            (n-tensors             . ,nt)
            (n-expert-tensors      . ,nex)
            (max-experts-per-layer . ,mxe)
            (prefetch-bytes-total  . 0)
            (evict-bytes-total     . 0)
            (phys-footprint-kb     . ,(c-kont-idwr-phys-footprint-kb)))
          (let* ((t   (vector-ref tv i))
                 (st  (gguf-tensor-stratum t))
                 (bl  (gguf-tensor-byte-len t)))
            (cond
             ((fx= st 2) (lp (fx+ i 1) sp ex (+ pl bl) nex mxe))
             ((fx= st 1) (lp (fx+ i 1) sp (+ ex bl) pl (fx+ nex 1) (max mxe (gguf-tensor-n-experts t))))
             (else       (lp (fx+ i 1) (+ sp bl) ex pl nex mxe)))))))))

(def (gguf-index->sparse-pager-open (idx : gguf-index) (kidx-path : :string)
                                    (hot-mb : :integer) (ple-mb : :integer))
  (let-values (((rows nt) (gguf-index->sparse-pager-rows idx)))
    (let ((out-us (make-f64vector 1 0.0))
          (out-hit (make-u32vector 1 0)))
      (let ((pg (idwr-pager-open-table (gguf-index-path idx) kidx-path
                                       hot-mb ple-mb rows nt out-us out-hit)))
        (unless pg (error "kont_idwr_sparse_pager_open_table failed" (gguf-index-path idx)))
        (%register-pager-meta! pg idx)
        (values pg (f64vector-ref out-us 0) (u32vector-ref out-hit 0))))))

;; Pure-Scheme cached sparse-pager opener: tries `.kidx` direct path first,
;; otherwise parses GGUF header natively in Scheme and sends pure u64 offset rows.
(def (gguf-open-sparse-pager-cached (gguf-path : :string) (kidx-path : :string)
                                    (hot-mb : :integer := 512) (ple-mb : :integer := 16))
  (let ((out-us  (make-f64vector 1 0.0))
        (out-hit (make-u32vector 1 0)))
    (let ((fast (and (string? kidx-path) (> (string-length kidx-path) 0)
                     (host-storage-file-exists? kidx-path)
                     (idwr-pager-open-table gguf-path kidx-path
                                            hot-mb ple-mb '#u64() 0 out-us out-hit))))
      (if fast
        (begin
          (%register-pager-meta! fast gguf-path)
          (values fast (f64vector-ref out-us 0) (= (u32vector-ref out-hit 0) 1)))
        (let-values (((pg us hit) (gguf-index->sparse-pager-open
                                    (gguf-parse-header-scheme gguf-path)
                                    (or kidx-path "") hot-mb ple-mb)))
          (values pg us (= hit 1)))))))

;; Dense Router per-layer wire: `total_layers * 17` u64 words.
(def (%pack-zdr-tloc! (w : :u64vector) (off : :fixnum) (t : gguf-tensor) (nb : :integer))
  (u64vector-set! w off        (gguf-tensor-abs-off t))
  (u64vector-set! w (fx+ off 1) nb)
  (u64vector-set! w (fx+ off 2) (bitwise-ior (gguf-tensor-d0 t)
                                             (arithmetic-shift (gguf-tensor-d1 t) 32)))
  (u64vector-set! w (fx+ off 3) (bitwise-ior (gguf-tensor-dtype t)
                                             (arithmetic-shift 1 32))))

(def (gguf-index->dense-router-wire (idx : gguf-index) (total-layers : :fixnum)
                                    (taxonomy : :t := +default-gguf-taxonomy+))
  (let* ((tv      (gguf-index-tensors idx))
         (nt      (vector-length tv))
         (w       (make-u64vector (* total-layers 17) 0))
         (blk-pfx (.ref taxonomy 'block_prefix))
         (rt-sfx  (.ref taxonomy 'router_suffix))
         (sg-sfxs (.ref taxonomy 'shared_gate_suffixes))
         (su-sfxs (.ref taxonomy 'shared_up_suffixes))
         (sd-sfxs (.ref taxonomy 'shared_down_suffixes))
         (tot-b   0))
    (let lp ((i 0))
      (when (fx< i nt)
        (let* ((t  (vector-ref tv i))
               (nm (gguf-tensor-name t)))
          (when (and (%str-has-prefix? nm blk-pfx) (not (%str-contains? nm "_exps.")))
            (let-values (((L sfx) (%parse-blk-layer-and-suffix nm blk-pfx)))
              (when (and (fx>= L 0) (fx< L total-layers) sfx)
                (let* ((ne (* (gguf-tensor-d0 t) (gguf-tensor-d1 t)
                              (gguf-tensor-d2 t) (gguf-tensor-d3 t)))
                       (nb (%ggml-tensor-bytes (gguf-tensor-dtype t) ne))
                       (lo (fx* L 17)))
                  (u64vector-set! w (fx+ lo 16) (+ (u64vector-ref w (fx+ lo 16)) nb))
                  (set! tot-b (+ tot-b nb))
                  (when (fx= (gguf-tensor-ndims t) 2)
                    (cond
                     ((string=? sfx rt-sfx)        (%pack-zdr-tloc! w (fx+ lo 0)  t nb))
                     ((member sfx sg-sfxs)         (%pack-zdr-tloc! w (fx+ lo 4)  t nb))
                     ((member sfx su-sfxs)         (%pack-zdr-tloc! w (fx+ lo 8)  t nb))
                     ((member sfx sd-sfxs)         (%pack-zdr-tloc! w (fx+ lo 12) t nb)))))))))
        (lp (fx+ i 1))))
    (values w tot-b)))

(def (gguf-index->dense-router-open (idx : gguf-index) (total-layers : :fixnum)
                                    (taxonomy : :t := +default-gguf-taxonomy+))
  (let-values (((lw tot-b) (gguf-index->dense-router-wire idx total-layers taxonomy)))
    (unless (and (> total-layers 0) (> tot-b 0))
      (error "gguf-index->dense-router-open: empty dense router wire" (gguf-index-path idx)))
    (cons tot-b lw)))

;; Zero-Copy Embd + LM-Head pair wire: 10 u64 words.
(def (gguf-index->embd-head-wire (idx : gguf-index) (taxonomy : :t := +default-gguf-taxonomy+))
  (let ((w    (make-u64vector 10 0))
        (embd (gguf-index-find idx (.ref taxonomy 'token_embd_name)))
        (head (gguf-index-find idx (.ref taxonomy 'lm_head_name))))
    (when (and embd (fx= (gguf-tensor-ndims embd) 2))
      (u64vector-set! w 0 (gguf-tensor-abs-off embd)) (u64vector-set! w 1 (gguf-tensor-d0 embd))
      (u64vector-set! w 2 (gguf-tensor-d1 embd)) (u64vector-set! w 3 (gguf-tensor-dtype embd))
      (u64vector-set! w 4 1))
    (when (and head (fx= (gguf-tensor-ndims head) 2))
      (u64vector-set! w 5 (gguf-tensor-abs-off head)) (u64vector-set! w 6 (gguf-tensor-d0 head))
      (u64vector-set! w 7 (gguf-tensor-d1 head)) (u64vector-set! w 8 (gguf-tensor-dtype head))
      (u64vector-set! w 9 1))
    w))

(def (gguf-index->embd-head-open (idx : gguf-index) (taxonomy : :t := +default-gguf-taxonomy+))
  (let* ((w    (gguf-index->embd-head-wire idx taxonomy))
         (e-ok (= (u64vector-ref w 4) 1))
         (ed   (u64vector (u64vector-ref w 0) (u64vector-ref w 1) (u64vector-ref w 2) (u64vector-ref w 3)))
         (hd   (if (= (u64vector-ref w 9) 1)
                 (u64vector (u64vector-ref w 5) (u64vector-ref w 6) (u64vector-ref w 7) (u64vector-ref w 8))
                 ed)))
    (unless e-ok (error "gguf-index->embd-head-open: missing token_embd" (gguf-index-path idx)))
    (cons ed hd)))

;; Bit-Plane Q4_0 splitter at Scheme-resolved file offset via unified `bitplane-op` mode=3.
(def (gguf-index->bitplane-split (idx : gguf-index) (tensor-name : :string) (kbp-path : :string))
  (let ((t (gguf-index-find idx tensor-name)))
    (unless (and t (fx= (gguf-tensor-dtype t) 2))
      (error "gguf-index->bitplane-split: Q4_0 tensor not found" tensor-name))
    (let* ((n-cols (gguf-tensor-d0 t))
           (n-rows (* (gguf-tensor-d1 t) (gguf-tensor-d2 t) (gguf-tensor-d3 t)))
           (meta   (u64vector (gguf-tensor-abs-off t) n-rows n-cols))
           (dum-f  (make-f32vector 1 0.0)) (dum-u (make-u32vector 1 0)) (out8 (make-u64vector 8 0))
           (ok     (= 1 (idwr-neon-bitplane-op!
                          3 (gguf-index-path idx) kbp-path meta dum-f 0 0 0 0 dum-u 1 dum-f out8))))
      (unless ok (error "kont_idwr_neon_bitplane_op (split) failed" tensor-name))
      out8)))

;; Pure-Scheme Cyclic Jacobi PCA + 2-Pass Modified Gram-Schmidt.
(def (%f32-dot-slice a oa b ob n)
  (declare (standard-bindings) (extended-bindings) (block) (not safe) (not interrupts-enabled))
  (let ((n4 (##fx- n 3)))
    (let lp ((i 0) (s0 0.0) (s1 0.0) (s2 0.0) (s3 0.0))
      (if (##fx< i n4)
        (let ((ia (##fx+ oa i)) (ib (##fx+ ob i)))
          (lp (##fx+ i 4)
              (##fl+ s0 (##fl* (##f32vector-ref a ia) (##f32vector-ref b ib)))
              (##fl+ s1 (##fl* (##f32vector-ref a (##fx+ ia 1)) (##f32vector-ref b (##fx+ ib 1))))
              (##fl+ s2 (##fl* (##f32vector-ref a (##fx+ ia 2)) (##f32vector-ref b (##fx+ ib 2))))
              (##fl+ s3 (##fl* (##f32vector-ref a (##fx+ ia 3)) (##f32vector-ref b (##fx+ ib 3))))))
        (let lp2 ((j i) (s (##fl+ (##fl+ s0 s1) (##fl+ s2 s3))))
          (if (##fx< j n)
            (lp2 (##fx+ j 1)
                 (##fl+ s (##fl* (##f32vector-ref a (##fx+ oa j))
                                 (##f32vector-ref b (##fx+ ob j)))))
            s))))))

(def (%f32-mgs-orth! vr ok eff-r h-dim)
  (declare (standard-bindings) (extended-bindings) (block) (not safe) (not interrupts-enabled))
  (let mgs ((pass 0))
    (when (##fx< pass 2)
      (let lprev ((pr 0))
        (when (##fx< pr eff-r)
          (let* ((op   (##fx* pr h-dim))
                 (proj (%f32-dot-slice vr ok vr op h-dim)))
            (let ld ((d 0))
              (when (##fx< d h-dim)
                (##f32vector-set! vr (##fx+ ok d)
                  (##fl- (##f32vector-ref vr (##fx+ ok d))
                         (##fl* proj (##f32vector-ref vr (##fx+ op d)))))
                (ld (##fx+ d 1)))))
          (lprev (##fx+ pr 1))))
      (mgs (##fx+ pass 1)))))

(def (%f32-scale-slice! vr ok h-dim inv)
  (let ld ((d 0))
    (when (fx< d h-dim)
      (f32vector-set! vr (fx+ ok d) (fl* (f32vector-ref vr (fx+ ok d)) inv))
      (ld (fx+ d 1)))))

(def (scheme-jacobi-orthonormal-basis g-f32 n-rows h-dim rank-r)
  (let* ((t0 (host-clock-now-s))
         (n  n-rows)
         (K  (make-f64vector (fx* n n) 0.0))
         (U  (make-f64vector (fx* n n) 0.0)))
    (let li ((i 0))
      (when (fx< i n)
        (f64vector-set! U (fx+ (fx* i n) i) 1.0)
        (let ((oi (fx* i h-dim)))
          (let lj ((j i))
            (when (fx< j n)
              (let ((d (%f32-dot-slice g-f32 oi g-f32 (fx* j h-dim) h-dim)))
                (f64vector-set! K (fx+ (fx* i n) j) d)
                (f64vector-set! K (fx+ (fx* j n) i) d))
              (lj (fx+ j 1)))))
        (li (fx+ i 1))))
    (let sw ((sweep 0))
      (when (fx< sweep 18)
        (let ((off-nrm (let lp ((p 0) (acc 0.0))
                         (if (fx< p n)
                           (lp (fx+ p 1)
                               (let lq ((q (fx+ p 1)) (a2 acc))
                                 (if (fx< q n)
                                   (let ((apq (f64vector-ref K (fx+ (fx* p n) q))))
                                     (lq (fx+ q 1) (fl+ a2 (fl* apq apq))))
                                   a2)))
                           acc))))
          (when (fl> off-nrm 1e-18)
            (let lp ((p 0))
              (when (fx< p n)
                (let lq ((q (fx+ p 1)))
                  (when (fx< q n)
                    (let ((apq (f64vector-ref K (fx+ (fx* p n) q))))
                      (when (fl>= (flabs apq) 1e-12)
                        (let* ((app (f64vector-ref K (fx+ (fx* p n) p)))
                               (aqq (f64vector-ref K (fx+ (fx* q n) q)))
                               (tau (fl/ (fl- aqq app) (fl* 2.0 apq)))
                               (t   (if (fl>= tau 0.0)
                                      (fl/ 1.0 (fl+ tau (flsqrt (fl+ 1.0 (fl* tau tau)))))
                                      (fl/ -1.0 (fl+ (fl- tau) (flsqrt (fl+ 1.0 (fl* tau tau)))))))
                               (c   (fl/ 1.0 (flsqrt (fl+ 1.0 (fl* t t)))))
                               (s   (fl* t c)))
                          (f64vector-set! K (fx+ (fx* p n) p) (fl- app (fl* t apq)))
                          (f64vector-set! K (fx+ (fx* q n) q) (fl+ aqq (fl* t apq)))
                          (f64vector-set! K (fx+ (fx* p n) q) 0.0)
                          (f64vector-set! K (fx+ (fx* q n) p) 0.0)
                          (let lr ((r 0))
                            (when (fx< r n)
                              (unless (or (fx= r p) (fx= r q))
                                (let* ((rp (fx+ (fx* r n) p)) (rq (fx+ (fx* r n) q))
                                       (arp (f64vector-ref K rp)) (arq (f64vector-ref K rq))
                                       (nrp (fl- (fl* c arp) (fl* s arq)))
                                       (nrq (fl+ (fl* s arp) (fl* c arq))))
                                  (f64vector-set! K rp nrp) (f64vector-set! K (fx+ (fx* p n) r) nrp)
                                  (f64vector-set! K rq nrq) (f64vector-set! K (fx+ (fx* q n) r) nrq)))
                              (let* ((vp (fx+ (fx* r n) p)) (vq (fx+ (fx* r n) q))
                                     (vrp (f64vector-ref U vp)) (vrq (f64vector-ref U vq)))
                                (f64vector-set! U vp (fl- (fl* c vrp) (fl* s vrq)))
                                (f64vector-set! U vq (fl+ (fl* s vrp) (fl* c vrq))))
                              (lr (fx+ r 1)))))))
                    (lq (fx+ q 1))))
                (lp (fx+ p 1))))
            (sw (fx+ sweep 1))))))
    (let* ((ord (make-vector n 0)) (evals (make-f64vector n 0.0)) (tot-e 0.0))
      (let lp ((i 0))
        (when (fx< i n)
          (vector-set! ord i i)
          (let ((ev (f64vector-ref K (fx+ (fx* i n) i))))
            (f64vector-set! evals i ev)
            (when (fl> ev 0.0) (set! tot-e (fl+ tot-e ev))))
          (lp (fx+ i 1))))
      (let li ((i 0))
        (when (fx< i n)
          (let ((best i))
            (let lj ((j (fx+ i 1)))
              (when (fx< j n)
                (when (fl> (f64vector-ref evals (vector-ref ord j))
                           (f64vector-ref evals (vector-ref ord best)))
                  (set! best j))
                (lj (fx+ j 1))))
            (let ((tmp (vector-ref ord i)))
              (vector-set! ord i (vector-ref ord best))
              (vector-set! ord best tmp)))
          (li (fx+ i 1))))
      (let ((vr (make-f32vector (fx* rank-r h-dim) 0.0)) (top-e 0.0) (eff-r 0))
        (let lk ((k 0))
          (when (fx< k rank-r)
            (let* ((idx (vector-ref ord k)) (ev (f64vector-ref evals idx)) (ok (fx* k h-dim)))
              (when (fl> ev 0.0) (set! top-e (fl+ top-e ev)))
              (let li ((i 0))
                (when (fx< i n)
                  (let ((uik (f64vector-ref U (fx+ (fx* i n) idx))) (oi (fx* i h-dim)))
                    (let ld ((d 0))
                      (when (fx< d h-dim)
                        (f32vector-set! vr (fx+ ok d)
                          (fl+ (f32vector-ref vr (fx+ ok d)) (fl* uik (f32vector-ref g-f32 (fx+ oi d)))))
                        (ld (fx+ d 1)))))
                  (li (fx+ i 1))))
              (%f32-mgs-orth! vr ok eff-r h-dim)
              (let ((nrm (flsqrt (%f32-dot-slice vr ok vr ok h-dim))))
                (if (fl> nrm 1e-6)
                  (%f32-scale-slice! vr ok h-dim (fl/ 1.0 nrm))
                  (begin
                    (let ld ((d 0)) (when (fx< d h-dim) (f32vector-set! vr (fx+ ok d) 0.0) (ld (fx+ d 1))))
                    (f32vector-set! vr (fx+ ok (modulo (fx* k 37) h-dim)) 1.0)
                    (%f32-mgs-orth! vr ok eff-r h-dim)
                    (let ((n2 (flsqrt (%f32-dot-slice vr ok vr ok h-dim))))
                      (when (fl> n2 1e-12) (%f32-scale-slice! vr ok h-dim (fl/ 1.0 n2))))))
                (set! eff-r (fx+ eff-r 1))))
            (lk (fx+ k 1))))
        (let ((oerr 0.0))
          (let li ((i 0))
            (when (fx< i rank-r)
              (let lj ((j i))
                (when (fx< j rank-r)
                  (let ((err (flabs (fl- (%f32-dot-slice vr (fx* i h-dim) vr (fx* j h-dim) h-dim)
                                         (if (fx= i j) 1.0 0.0)))))
                    (when (fl> err oerr) (set! oerr err)))
                  (lj (fx+ j 1))))
              (li (fx+ i 1))))
          (values vr oerr
                  (if (fl> tot-e 1e-12) (fl* 100.0 (fl/ top-e tot-e)) 0.0)
                  (fl* (fl- (host-clock-now-s) t0) 1000.0)))))))

;; Spectral Basis pair wire: 10 u64 words.
(def (gguf-index->spectral-meta-wire (idx : gguf-index) (router-name : :string) (exps-name : :string))
  (let ((rt (gguf-index-find idx router-name))
        (et (gguf-index-find idx exps-name))
        (w  (make-u64vector 10 0)))
    (unless (and rt et)
      (error "gguf-index->spectral-meta-wire: missing router or expert tensor" router-name exps-name))
    (u64vector-set! w 0 (gguf-tensor-abs-off rt))
    (u64vector-set! w 1 (gguf-tensor-d0 rt))
    (u64vector-set! w 2 (gguf-tensor-d1 rt))
    (u64vector-set! w 3 (gguf-tensor-dtype rt))
    (u64vector-set! w 4 0)
    (u64vector-set! w 5 (gguf-tensor-abs-off et))
    (u64vector-set! w 6 (gguf-tensor-d0 et))
    (u64vector-set! w 7 (gguf-tensor-d1 et))
    (u64vector-set! w 8 (gguf-tensor-d2 et))
    (u64vector-set! w 9 (gguf-tensor-dtype et))
    w))

(def (gguf-index->spectral-exps-wire (idx : gguf-index) (exps-name : :string))
  (let ((et (gguf-index-find idx exps-name)) (w (make-u64vector 10 0)))
    (unless et (error "gguf-index->spectral-exps-wire: missing expert tensor" exps-name))
    (u64vector-set! w 5 (gguf-tensor-abs-off et)) (u64vector-set! w 6 (gguf-tensor-d0 et))
    (u64vector-set! w 7 (gguf-tensor-d1 et)) (u64vector-set! w 8 (gguf-tensor-d2 et))
    (u64vector-set! w 9 (gguf-tensor-dtype et)) w))

(def (gguf-index->spectral-bank-build+vr (idx : gguf-index) (router-name : :string) (exps-name : :string)
                                         (rank-r : :integer) (n-exp : :integer) (rpe : :integer))
  (let-values (((g-f32 n-rows h-dim) (gguf-index-read-f32-tensor idx router-name)))
    (let-values (((vr-f32 oerr epct pca-ms) (scheme-jacobi-orthonormal-basis g-f32 n-rows h-dim rank-r)))
      (let* ((w      (gguf-index->spectral-meta-wire idx router-name exps-name))
             (et-off (u64vector-ref w 5)) (H (u64vector-ref w 6)) (R-exp (u64vector-ref w 7))
             (rb     (* (quotient H 32) 18)) (eb (* R-exp rb))
             (t0     (* (host-clock-now-s) 1000.0))
             (coeffs (make-f32vector (* n-exp rpe rank-r) 0.0)))
        (let lp ((e 0))
          (when (< e n-exp)
            (unless (= 1 (idwr-neon-file-quant-matmul!
                           (gguf-index-path idx) (+ et-off (* e eb)) 2
                           R-exp H vr-f32 rank-r 0 rpe 8 2 coeffs (* e rpe rank-r)))
              (error "kont_idwr_neon_file_quant_matmul failed" router-name exps-name e))
            (lp (+ e 1))))
        (let* ((pms (- (* (host-clock-now-s) 1000.0) t0))
               (fp16-b (* rpe rank-r 2)) (q4-b (* rpe rb))
               (outf (f64vector (+ pms pca-ms) oerr epct (if (> fp16-b 0) (/ (* 1.0 q4-b) (* 1.0 fp16-b)) 1.0)))
               (outu (u64vector rank-r H rpe n-exp (quotient (+ fp16-b 1023) 1024) (quotient (+ q4-b 1023) 1024))))
          (values coeffs outf outu vr-f32))))))

(def (gguf-index->spectral-bank-build (idx : gguf-index) (router-name : :string) (exps-name : :string)
                                      (rank-r : :integer) (n-exp : :integer) (rpe : :integer))
  (let-values (((sb outf outu _vr) (gguf-index->spectral-bank-build+vr idx router-name exps-name rank-r n-exp rpe)))
    (values sb outf outu)))

;; ============================================================================
;; `:std/interface` Adapter for `GgufTensorIndexIface`
;; ============================================================================

(defstruct gguf-tensor-index-adapter () final: #t)

(defmethod {parse-header gguf-tensor-index-adapter}
  (lambda (_self path taxonomy)
    (gguf-parse-header-scheme path (or taxonomy +default-gguf-taxonomy+))))

(defmethod {parse-header-cached gguf-tensor-index-adapter}
  (lambda (_self path taxonomy)
    (gguf-parse-header-scheme-cached path (or taxonomy +default-gguf-taxonomy+))))

(defmethod {find-tensor gguf-tensor-index-adapter}
  (lambda (_self idx name)
    (gguf-index-find idx name)))

(defmethod {read-f32-tensor gguf-tensor-index-adapter}
  (lambda (_self idx tensor-name)
    (gguf-index-read-f32-tensor idx tensor-name)))

(defmethod {sparse-pager-rows gguf-tensor-index-adapter}
  (lambda (_self idx)
    (gguf-index->sparse-pager-rows idx)))

(defmethod {dense-router-wire gguf-tensor-index-adapter}
  (lambda (_self idx total-layers taxonomy)
    (gguf-index->dense-router-wire idx total-layers (or taxonomy +default-gguf-taxonomy+))))

(defmethod {embd-head-wire gguf-tensor-index-adapter}
  (lambda (_self idx taxonomy)
    (gguf-index->embd-head-wire idx (or taxonomy +default-gguf-taxonomy+))))

(defmethod {bitplane-split gguf-tensor-index-adapter}
  (lambda (_self idx tensor-name kbp-path)
    (gguf-index->bitplane-split idx tensor-name kbp-path)))

(def (make-gguf-tensor-index-iface)
  (GgufTensorIndexIface (make-gguf-tensor-index-adapter)))
