;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/edvm/ssm-manifold
;;; Feature:   Beyond-Transformer EDVM Quaternary Right-Affine Hybrid Gated-DeltaNet + Short-Conv1D Manifold (`RFC-0008`)
;;;
;;; Stateful Causal-DAG sequence manifold & surgical seam restitcher (< 400 LOC):
;;;   - Per-clause right-affine summaries `(M_full, D_full)` & `(M_interior, D_interior)`,
;;;   - Causal ancestor DAG resolution (`0-ULP` parent snapshot or multi-branch right-affine JOIN),
;;;   - `O(ck - 1)` `Short-Conv1D` boundary-tap seam restitch + `O(1)` right-affine interior jump.

(import (only-in :tao3k/kontinuum/std/ops/tensor-ops matvec-f32!)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        (only-in :tao3k/kontinuum/std/contracts/model-lifecycle-capability
                 model-prop model-n-layers model-hidden-dim
                 model-ssm-n-heads model-ssm-head-k-dim model-ssm-head-v-dim
                 model-ssm-conv-kernel model-ssm-snapshot-bytes
                 layer-weights-ssm-wqkv layer-weights-ssm-wz
                 layer-weights-ssm-wa layer-weights-ssm-wb
                 layer-weights-ssm-conv-w layer-weights-ssm-a-bias
                 layer-weights-ssm-a-scale layer-weights-ssm-norm-w
                 layer-weights-wo)
        "./manifold-state.ss"
        "./ssm-algebra.ss")

(export
  (import: "./ssm-algebra.ss")
  (struct-out edvm-ssm-seam-tap)
  (struct-out edvm-ssm-clause-record)
  (struct-out edvm-ssm-layer-manifold)
  exec-edvm-ssm-layer!
  edvm-ssm-restitch-excised-chain!)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct edvm-ssm-seam-tap
  ((qkv   : :f32vector)
   (a-raw : :f32vector)
   (b-raw : :f32vector))
  transparent: #t
  final: #t)

(defstruct edvm-ssm-clause-record
  ((clause-id       : :fixnum)
   (ingest-anc-mask : :integer)
   (token-count     : :fixnum)
   (entry-conv      : :f32vector)
   (exit-state      : :f32vector)
   (full-m          : :f64vector)
   (full-d          : :f64vector)
   (interior-m      : :f64vector)
   (interior-d      : :f64vector)
   (seam-taps       : :vector))
  transparent: #t
  final: #t)

(defstruct edvm-ssm-layer-manifold
  ((snh              : :fixnum)
   (shk              : :fixnum)
   (shv              : :fixnum)
   (ck               : :fixnum)
   (dqkv             : :fixnum)
   (conv-n           : :fixnum)
   (nelem            : :fixnum)
   (running-cid      : :fixnum)
   (running-anc-mask : :integer)
   (running-state    : :f32vector)
   (clause-order-rev : :list)
   (clauses-ht       : :t))
  transparent: #t
  final: #t)

(def (%clone-seam-tap (t : edvm-ssm-seam-tap)) => edvm-ssm-seam-tap
  (using (s t :- edvm-ssm-seam-tap)
    (make-edvm-ssm-seam-tap
      (f32vector-copy s.qkv) (f32vector-copy s.a-raw) (f32vector-copy s.b-raw))))

(def (%clone-clause-record (r : edvm-ssm-clause-record)) => edvm-ssm-clause-record
  (using (c r :- edvm-ssm-clause-record)
    (let* ((ns (vector-length c.seam-taps))
           (sv (make-vector ns #f)))
      (let lp ((i 0))
        (when (fx< i ns)
          (let ((t (vector-ref c.seam-taps i)))
            (vector-set! sv i (and t (%clone-seam-tap t))))
          (lp (fx+ i 1))))
      (make-edvm-ssm-clause-record
        c.clause-id c.ingest-anc-mask c.token-count
        (f32vector-copy c.entry-conv) (f32vector-copy c.exit-state)
        (f64vector-copy c.full-m) (f64vector-copy c.full-d)
        (f64vector-copy c.interior-m) (f64vector-copy c.interior-d) sv))))

(def (%clone-ssm-layer-manifold (sm : edvm-ssm-layer-manifold)) => edvm-ssm-layer-manifold
  (using (s sm :- edvm-ssm-layer-manifold)
    (let ((ht (make-hash-table-eq)))
      (hash-for-each (lambda (k v) (hash-put! ht k (%clone-clause-record v))) s.clauses-ht)
      (make-edvm-ssm-layer-manifold
        s.snh s.shk s.shv s.ck s.dqkv s.conv-n s.nelem
        s.running-cid s.running-anc-mask
        (f32vector-copy s.running-state) (append s.clause-order-rev '()) ht))))

(edvm-register-ssm-cloner! %clone-ssm-layer-manifold)

(def (%resolve-incoming-ssm-state (smf : edvm-ssm-layer-manifold)
                                  (cid : :fixnum)
                                  (vis-anc-mask : :integer)
                                  (rmask : :integer))
  => :f32vector
  (using (s smf :- edvm-ssm-layer-manifold)
    (if (and (fx= cid s.running-cid) (= vis-anc-mask s.running-anc-mask))
      s.running-state
      (let ((strict-anc (bitwise-and vis-anc-mask (bitwise-not (arithmetic-shift 1 cid)))))
        (if (= strict-anc 0)
          (make-f32vector s.nelem 0.0)
          (let find-exact ((xs s.clause-order-rev))
            (if (pair? xs)
              (let* ((pcid (car xs))
                     (pbit (arithmetic-shift 1 pcid))
                     (prec (hash-ref s.clauses-ht pcid #f)))
                (if (and prec
                         (not (= 0 (bitwise-and strict-anc pbit)))
                         (= 0 (bitwise-and (edvm-ssm-clause-record-ingest-anc-mask prec) rmask))
                         (= (edvm-ssm-clause-record-ingest-anc-mask prec) strict-anc))
                  (f32vector-copy (edvm-ssm-clause-record-exit-state prec))
                  (find-exact (cdr xs))))
              (let ((st (make-f32vector s.nelem 0.0)))
                (for-each
                  (lambda (acid)
                    (let ((abit (arithmetic-shift 1 acid))
                          (arec (hash-ref s.clauses-ht acid #f)))
                      (when (and arec (not (= 0 (bitwise-and strict-anc abit))))
                        (using (ar arec :- edvm-ssm-clause-record)
                          (edvm-right-affine-gdn-apply!
                            st ar.full-m ar.full-d s.snh s.shk s.shv s.conv-n)
                          (when (fx> ar.token-count 0)
                            (let cp ((i 0))
                              (when (fx< i s.conv-n)
                                (f32vector-set! st i (f32vector-ref ar.exit-state i))
                                (cp (fx+ i 1)))))))))
                  (reverse s.clause-order-rev))
                st))))))))

(def (exec-edvm-ssm-layer! (mf : edvm-seq-manifold)
                           m lw (lslot : :fixnum) (seq : emmu-seq) (pos : :fixnum)
                           (xb : :f32vector) (out-buf : :f32vector) capture-vec write-ssm-fn)
  => :void
  (using (man mf :- edvm-seq-manifold)
    (edvm-stamp-token-clause! mf pos)
    (let* ((hdim   (model-hidden-dim m))
           (snh    (fxmax 1 (model-ssm-n-heads m)))
           (shk    (fxmax 1 (model-ssm-head-k-dim m)))
           (shv    (fxmax 1 (model-ssm-head-v-dim m)))
           (ck     (fxmax 1 (model-ssm-conv-kernel m)))
           (dk     (fx* snh shk))
           (dv     (fx* snh shv))
           (dqkv   (fx+ (fx* 2 dk) dv))
           (conv-n (fx* (fxmax 0 (fx- ck 1)) dqkv))
           (ssm-sb (model-ssm-snapshot-bytes m))
           (nelem  (fxmax (fx+ conv-n (fx* snh shk shv)) (fxquotient ssm-sb 4)))
           (smf    (or (vector-ref man.layer-ssm-manifolds lslot)
                       (let ((ns (make-edvm-ssm-layer-manifold
                                   snh shk shv ck dqkv conv-n nelem
                                   -1 0 (make-f32vector nelem 0.0) '() (make-hash-table-eq))))
                         (vector-set! man.layer-ssm-manifolds lslot ns)
                         ns))))
      (using (s smf :- edvm-ssm-layer-manifold)
        (let* ((cid      man.active-clause-id)
               (rmask    man.retracted-clause-mask)
               (vis-anc  (bitwise-and man.active-ancestor-mask (bitwise-not rmask)))
               (state    (%resolve-incoming-ssm-state smf cid vis-anc rmask))
               (seam-cap (fxmax 0 (fx- ck 1)))
               (rec      (or (and (fx= cid s.running-cid)
                                  (= vis-anc s.running-anc-mask)
                                  (hash-ref s.clauses-ht cid #f))
                             (let ((ec (make-f32vector conv-n 0.0)))
                               (let cp ((i 0))
                                 (when (fx< i conv-n)
                                   (f32vector-set! ec i (f32vector-ref state i))
                                   (cp (fx+ i 1))))
                               (let ((nr (make-edvm-ssm-clause-record
                                           cid vis-anc 0 ec (f32vector-copy state)
                                           (make-edvm-gdn-identity-m snh shk)
                                           (make-f64vector (fx* snh shk shv) 0.0)
                                           (make-edvm-gdn-identity-m snh shk)
                                           (make-f64vector (fx* snh shk shv) 0.0)
                                           (make-vector seam-cap #f))))
                                 (unless (memv cid s.clause-order-rev)
                                   (set! s.clause-order-rev (cons cid s.clause-order-rev)))
                                 (hash-put! s.clauses-ht cid nr)
                                 nr))))
               (qkv   (make-f32vector dqkv 0.0))
               (z     (make-f32vector dv 0.0))
               (a-raw (make-f32vector snh 0.0))
               (b-raw (make-f32vector snh 0.0))
               (y-out (make-f32vector dv 0.0)))
          (matvec-f32! (layer-weights-ssm-wqkv lw) xb qkv   dqkv hdim)
          (matvec-f32! (layer-weights-ssm-wz lw)   xb z     dv   hdim)
          (matvec-f32! (layer-weights-ssm-wa lw)   xb a-raw snh  hdim)
          (matvec-f32! (layer-weights-ssm-wb lw)   xb b-raw snh  hdim)
          (using (r rec :- edvm-ssm-clause-record)
            (let ((t-idx r.token-count))
              (when (fx< t-idx seam-cap)
                (vector-set! r.seam-taps t-idx
                             (make-edvm-ssm-seam-tap
                               (f32vector-copy qkv) (f32vector-copy a-raw) (f32vector-copy b-raw))))
              (edvm-step-conv-and-gdn!
                state qkv a-raw b-raw z
                (layer-weights-ssm-conv-w lw)
                (layer-weights-ssm-a-bias lw)
                (layer-weights-ssm-a-scale lw)
                (layer-weights-ssm-norm-w lw)
                y-out snh shk shv ck dk dqkv conv-n
                r.full-m r.full-d
                (and (fx>= t-idx seam-cap) r.interior-m)
                (and (fx>= t-idx seam-cap) r.interior-d))
              (set! r.token-count (fx+ t-idx 1))
              (set! r.exit-state (f32vector-copy state))))
          (set! s.running-cid cid)
          (set! s.running-anc-mask vis-anc)
          (set! s.running-state state)
          (write-ssm-fn m lslot seq pos state)
          (when (and (vector? capture-vec) (fx< lslot (vector-length capture-vec)))
            (vector-set! capture-vec lslot state))
          (matvec-f32! (layer-weights-wo lw) y-out out-buf hdim dv)))))
  (void))

;; Surgical `O(ck - 1)` boundary-tap seam restitching + `O(1)` right-affine
;; interior jump for sequential dependent chains `parent-cid -> excised -> target-cid`.
(def (edvm-ssm-restitch-excised-chain! m (seq : emmu-seq)
                                       (parent-cid : :fixnum) (target-cid : :fixnum))
  => :fixnum
  (let ((mf (seq-edvm-manifold seq)))
    (unless mf
      (error "edvm-ssm-restitch-excised-chain!: sequence lacks EDVM manifold"))
    (using (man mf :- edvm-seq-manifold)
      (let ((lvec (model-prop m 'layers))
            (nl   (model-n-layers m))
            (snh  (fxmax 1 (model-ssm-n-heads m)))
            (shk  (fxmax 1 (model-ssm-head-k-dim m)))
            (shv  (fxmax 1 (model-ssm-head-v-dim m)))
            (ck   (fxmax 1 (model-ssm-conv-kernel m))))
        (let llp ((l 0) (restitched 0))
          (if (fx>= l nl)
            restitched
            (let ((smf (and (fx< l (vector-length man.layer-ssm-manifolds))
                            (vector-ref man.layer-ssm-manifolds l)))
                  (lw  (vector-ref lvec l)))
              (if (not smf)
                (llp (fx+ l 1) restitched)
                (using (s smf :- edvm-ssm-layer-manifold)
                  (let ((prec (hash-ref s.clauses-ht parent-cid #f))
                        (trec (hash-ref s.clauses-ht target-cid #f)))
                    (if (not (and prec trec))
                      (llp (fx+ l 1) restitched)
                      (using (tr trec :- edvm-ssm-clause-record)
                        (let* ((pexit  (edvm-ssm-clause-record-exit-state prec))
                               (state  (f32vector-copy pexit))
                               (seam-m (make-edvm-gdn-identity-m snh shk))
                               (seam-d (make-f64vector (fx* snh shk shv) 0.0))
                               (w      (fxmin tr.token-count (vector-length tr.seam-taps)))
                               (dk     (fx* snh shk)))
                          (let slp ((k 0))
                            (when (fx< k w)
                              (let ((tap (vector-ref tr.seam-taps k)))
                                (when tap
                                  (using (tp tap :- edvm-ssm-seam-tap)
                                    (edvm-step-conv-and-gdn!
                                      state tp.qkv tp.a-raw tp.b-raw #f
                                      (layer-weights-ssm-conv-w lw)
                                      (layer-weights-ssm-a-bias lw)
                                      (layer-weights-ssm-a-scale lw)
                                      #f #f snh shk shv ck dk s.dqkv s.conv-n
                                      seam-m seam-d #f #f))))
                              (slp (fx+ k 1))))
                          (if (fx> tr.token-count w)
                            (let ((comp (edvm-right-affine-gdn-compose
                                          seam-m seam-d tr.interior-m tr.interior-d snh shk shv)))
                              (edvm-right-affine-gdn-apply!
                                state tr.interior-m tr.interior-d snh shk shv s.conv-n)
                              (let cp ((i 0))
                                (when (fx< i s.conv-n)
                                  (f32vector-set! state i (f32vector-ref tr.exit-state i))
                                  (cp (fx+ i 1))))
                              (set! tr.full-m (car comp))
                              (set! tr.full-d (cdr comp)))
                            (begin
                              (set! tr.full-m seam-m)
                              (set! tr.full-d seam-d)))
                          (set! tr.exit-state state)
                          (set! tr.ingest-anc-mask
                                (bitwise-ior (edvm-ssm-clause-record-ingest-anc-mask prec)
                                             (arithmetic-shift 1 target-cid)))
                          (set! s.running-cid -1)
                          (llp (fx+ l 1) (fx+ restitched 1)))))))))))))))
