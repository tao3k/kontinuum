;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/layout
;;; Feature:   `(emmu-kv +dual-view-isolation)` — Re-exports `./dual-view-mask.ss`
;;;            and implements EMUU-KV Causal-Clause Filtered Progressive Bitplane
;;;            Cut Codec (`< 400 LOC`).
;;;
;;; Exported with clean unprefixed names so downstream modules consume this
;;; feature idiomatically via `(prefix-in ... emuu-kv.)`.

(import (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/edvm/canonical-cut-migration
        :tao3k/kontinuum/runtime/edvm/manifold-state
        "types.ss"
        "./dual-view-mask.ss")

(export
  (import: "./dual-view-mask.ss")
  (struct-out clause-filtered-slab-op)
  (struct-out clause-filtered-cut-packet)
  split-slab-cegar-bitplanes
  reconstruct-slab-from-bitplanes
  cegar-msb-certified-no-flip?
  build-clause-filtered-cut
  hydrate-clause-filtered-cut!
  make-dual-view-isolation-iface)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct clause-filtered-slab-op
  ((block-idx : :fixnum) (key : :t) (canonical-pos : :fixnum) (mode : :symbol)
   (elided-cids : :list) (raw-byte-len : :fixnum) (msb-payload : :t)
   (lsb-shipped : :t) (lsb-deferred : :t) (residual-l2-bound : :flonum) (wire-bytes : :fixnum))
  transparent: #t final: #t)

(defstruct clause-filtered-cut-packet
  ((total-blocks : :fixnum) (shared-merkle-blocks : :fixnum) (elided-tombstone-blocks : :fixnum)
   (cegar-msb-blocks : :fixnum) (cegar-lsb-blocks : :fixnum)
   (clause-filtered-wire-bytes : :fixnum) (unfiltered-progressive-wire-bytes : :fixnum)
   (split-merkle-full-wire-bytes : :fixnum) (monolithic-wire-bytes : :fixnum)
   (wire-shannon-gain : :flonum) (slab-ops : :list))
  transparent: #t final: #t)

(def (%f32-trunc-err (b0 : :fixnum) (b1 : :fixnum) (b2 : :fixnum) (b3 : :fixnum)) => :flonum
  (let ((mlo (fxior (fxarithmetic-shift-left b1 8) b0)))
    (if (fx= mlo 0) 0.0
      (let ((e (fxior (fxarithmetic-shift-left (fxand b3 #x7F) 1) (fxarithmetic-shift-right b2 7))))
        (cond ((fx= e 255) 1.0e6)
              ((fx= e 0) (fl* (exact->inexact mlo) (expt 2.0 -149)))
              (else (fl* (exact->inexact mlo) (expt 2.0 (fx- e 150)))))))))

(def (split-slab-cegar-bitplanes (slab : :u8vector))
  (let* ((n (u8vector-length slab)) (words (fxquotient n 4)) (rem (fxmodulo n 4))
         (msb (make-u8vector (fx+ (fx* words 2) rem) 0)) (lsb (make-u8vector (fx* words 2) 0)))
    (let lp ((w 0) (ss 0.0))
      (if (fx>= w words)
        (begin
          (let tlp ((r 0))
            (when (fx< r rem)
              (u8vector-set! msb (fx+ (fx* words 2) r) (u8vector-ref slab (fx+ (fx* words 4) r)))
              (tlp (fx+ r 1))))
          (values msb lsb (if (fl= ss 0.0) 0.0 (fl+ (fl* (flsqrt ss) 1.0001) 1.0e-6))))
        (let* ((o (fx* w 4)) (mo (fx* w 2))
               (b0 (u8vector-ref slab o)) (b1 (u8vector-ref slab (fx+ o 1)))
               (b2 (u8vector-ref slab (fx+ o 2))) (b3 (u8vector-ref slab (fx+ o 3)))
               (err (%f32-trunc-err b0 b1 b2 b3)))
          (u8vector-set! lsb mo b0) (u8vector-set! lsb (fx+ mo 1) b1)
          (u8vector-set! msb mo b2) (u8vector-set! msb (fx+ mo 1) b3)
          (lp (fx+ w 1) (fl+ ss (fl* err err))))))))

(def (reconstruct-slab-from-bitplanes (raw-len : :fixnum) (msb : :u8vector) (lsb-opt #f)) => :u8vector
  (let* ((words (fxquotient raw-len 4)) (rem (fxmodulo raw-len 4)) (out (make-u8vector raw-len 0))
         (has-l (and (u8vector? lsb-opt) (fx>= (u8vector-length lsb-opt) (fx* words 2)))))
    (let lp ((w 0))
      (when (fx< w words)
        (let ((o (fx* w 4)) (mo (fx* w 2)))
          (when has-l
            (u8vector-set! out o (u8vector-ref lsb-opt mo))
            (u8vector-set! out (fx+ o 1) (u8vector-ref lsb-opt (fx+ mo 1))))
          (u8vector-set! out (fx+ o 2) (u8vector-ref msb mo))
          (u8vector-set! out (fx+ o 3) (u8vector-ref msb (fx+ mo 1)))
          (lp (fx+ w 1)))))
    (let tlp ((r 0))
      (when (fx< r rem)
        (u8vector-set! out (fx+ (fx* words 4) r) (u8vector-ref msb (fx+ (fx* words 2) r)))
        (tlp (fx+ r 1))))
    out))

(def (cegar-msb-certified-no-flip? (margin : :flonum) (q-norm : :flonum) (rbound : :flonum)) => :boolean
  (and (fl> margin 0.0) (fl>= q-norm 0.0) (fl>= rbound 0.0)
       (fl> margin (fl* 2.0 (fl* q-norm rbound)))))

(def (%block-retracted-cids (mf : :t) (lay : :t) (lo : :fixnum) (hi : :fixnum) (extra-cids : :list)) => :list
  (if (or (fx>= lo hi) (not (edvm-seq-manifold? mf))) '()
    (using (m mf :- edvm-seq-manifold)
      (let lp ((p lo) (cids '()))
        (if (fx>= p (fxmin hi m.max-tokens)) cids
          (let* ((cid (s32vector-ref m.clause-ids p))
                 (think-ret? (and (dual-view-layout? lay)
                                  (think-span-retracted? lay)
                                  (fx>= p (dual-view-layout-think-start lay))
                                  (fx<  p (dual-view-layout-think-end lay))))
                 (ret? (or (and (fx> cid 0) (or (edvm-manifold-clause-retracted? mf cid)
                                                (and (memv cid extra-cids) #t)))
                           think-ret?)))
            (if (not ret?) '()
              (lp (fx+ p 1) (if (or (fx<= cid 0) (memv cid cids))
                              (if (memv 1 cids) cids (cons (fxmax 1 cid) cids))
                              (cons cid cids))))))))))

(def (build-clause-filtered-cut
       (src-arena : emmu-slab-arena) (src-seq : emmu-seq) (peer-pool : emuu-canonical-pool)
       (total-stamped-pos : :fixnum)
       model-epoch: (model-epoch 1) plasticity-epoch: (plasticity-epoch 1)
       tokens-per-block: (tpb 4) query-l2-norm: (q-norm 1.0) observed-margin: (margin 1.2)
       require-exact-0ulp?: (exact-0ulp? #f) extra-tombstoned-clauses: (extra-cids '())
       proto: (proto DualViewIsolationProto.)) => clause-filtered-cut-packet
  (let* ((nblks (emmu-seq-block-count src-seq)) (bpb (emmu-slab-arena-bytes-per-block src-arena))
         (tstub (:- (.@ proto default-tombstone-stub-bytes) :fixnum))
         (mdig  (:- (.@ proto default-merkle-digest-bytes) :fixnum))
         (mhdr  (:- (.@ proto default-msb-header-bytes) :fixnum))
         (mf    (seq-edvm-manifold src-seq)) (lay (seq-layout src-seq)))
    (let lp ((bi 0) (sh 0) (el 0) (mc 0) (ec 0) (cwire 0) (uwire 0) (swire 0) (ops '()))
      (if (fx>= bi nblks)
        (let* ((mono (fxmax 1 (fx* nblks bpb))) (cw (fxmax 1 cwire))
               (gain (exact->inexact (.call proto shannon-compression-gain mono cw))))
          (make-clause-filtered-cut-packet
            nblks sh el mc ec cw (fxmax 1 uwire) (fxmax 1 swire) mono gain (reverse ops)))
        (let* ((bid (emmu-seq-block-at src-seq bi)) (buf (make-u8vector bpb 0))
               (cpos (fx* bi tpb)) (hi (fxmin total-stamped-pos (fx+ cpos tpb))))
          (when (fx>= bid 0) (emmu-slab-read-bytes! src-arena bid buf 0 bpb))
          (let* ((dig (emuu-clause-digest-u8 buf))
                 (key (make-emuu-canonical-clause-key model-epoch plasticity-epoch dig))
                 (hit (emuu-canonical-pool-lookup peer-pool key)))
            (let-values (((msb lsb rb) (split-slab-cegar-bitplanes buf)))
              (let* ((mcert? (and (not exact-0ulp?) (cegar-msb-certified-no-flip? margin q-norm rb)))
                     (unfilt-wb (cond (hit mdig) (mcert? (fx+ mhdr (u8vector-length msb)))
                                      (else (fx+ mhdr (u8vector-length msb) (u8vector-length lsb)))))
                     (split-wb  (if hit mdig bpb))
                     (rcids     (if (fx< cpos hi) (%block-retracted-cids mf lay cpos hi extra-cids) '())))
                (cond
                  ((pair? rcids)
                   (lp (fx+ bi 1) sh (fx+ el 1) mc ec (fx+ cwire tstub) (fx+ uwire unfilt-wb) (fx+ swire split-wb)
                       (cons (make-clause-filtered-slab-op
                               bi key cpos 'dred-tombstone-elided rcids bpb #f #f #f 0.0 tstub) ops)))
                  (hit
                   (lp (fx+ bi 1) (fx+ sh 1) el mc ec (fx+ cwire mdig) (fx+ uwire mdig) (fx+ swire mdig)
                       (cons (make-clause-filtered-slab-op
                               bi key cpos 'shared-merkle-hit '() bpb #f #f #f 0.0 mdig) ops)))
                  (mcert?
                   (let ((wb (fx+ mhdr (u8vector-length msb))))
                     (lp (fx+ bi 1) sh el (fx+ mc 1) ec (fx+ cwire wb) (fx+ uwire wb) (fx+ swire bpb)
                         (cons (make-clause-filtered-slab-op
                                 bi key cpos 'cegar-msb-certified '() bpb msb #f lsb rb wb) ops))))
                  (else
                   (let ((wb (fx+ mhdr (u8vector-length msb) (u8vector-length lsb))))
                     (lp (fx+ bi 1) sh el mc (fx+ ec 1) (fx+ cwire wb) (fx+ uwire wb) (fx+ swire bpb)
                         (cons (make-clause-filtered-slab-op
                                 bi key cpos 'cegar-lsb-escalated '() bpb msb lsb #f rb wb) ops)))))))))))))

(def (hydrate-clause-filtered-cut!
       (dst-arena : emmu-slab-arena) (dst-seq : emmu-seq)
       (peer-pool : emuu-canonical-pool) (pkt : clause-filtered-cut-packet)
       dst-manifold: (dst-mf #f)
       extra-tombstoned-clauses: (extra-cids : :list := '())) => :boolean
  (when (edvm-seq-manifold? dst-mf)
    (for-each (lambda (cid)
                (when (and (fixnum? cid) (fx> cid 0)
                           (not (edvm-manifold-clause-retracted? dst-mf cid)))
                  (edvm-manifold-dred-retract-clause! dst-mf cid)))
              extra-cids))
  (let lp ((ops (clause-filtered-cut-packet-slab-ops pkt)))
    (if (null? ops) #t
      (using (op (:- (car ops) clause-filtered-slab-op) :- clause-filtered-slab-op)
        (let lp-grow ()
          (when (fx<= (emmu-seq-block-count dst-seq) op.block-idx)
            (emmu-seq-append-new-block! dst-seq) (lp-grow)))
        (cond
          ((eq? op.mode 'dred-tombstone-elided)
           (when (edvm-seq-manifold? dst-mf)
             (for-each (lambda (cid)
                         (when (and (fx> cid 0) (not (edvm-manifold-clause-retracted? dst-mf cid)))
                           (edvm-manifold-dred-retract-clause! dst-mf cid)))
                       op.elided-cids))
           (lp (cdr ops)))
          ((eq? op.mode 'shared-merkle-hit)
           (let ((ent (emuu-canonical-pool-lookup peer-pool op.key)))
             (and ent (begin (emuu-mount-canonical-slab-into-seq! dst-arena dst-seq op.block-idx ent)
                             (lp (cdr ops))))))
          (else
           (let ((slab (reconstruct-slab-from-bitplanes op.raw-byte-len op.msb-payload op.lsb-shipped)))
             (when (eq? op.mode 'cegar-lsb-escalated)
               (using (k op.key :- emuu-canonical-clause-key)
                 (emuu-canonical-pool-intern! peer-pool k.model-epoch k.plasticity-epoch op.canonical-pos slab)))
             (let ((bid (emmu-seq-ensure-writable-block! dst-seq op.block-idx)))
               (emmu-slab-write-bytes! dst-arena bid slab 0 (u8vector-length slab))
               (lp (cdr ops))))))))))

(defstruct dual-view-isolation-adapter () final: #t)
(defmethod {create-layout dual-view-isolation-adapter} (lambda (_s p bl) (create-layout p bl)))
(defmethod {retract-block! dual-view-isolation-adapter} (lambda (_s l b) (retract-block! l b)))
(defmethod {restore-block! dual-view-isolation-adapter} (lambda (_s l b) (restore-block! l b)))
(defmethod {set-audit-view! dual-view-isolation-adapter} (lambda (_s l on?) (set-audit-view! l on?)))
(defmethod {begin-think-span! dual-view-isolation-adapter} (lambda (_s l sp) (begin-think-span! l sp)))
(defmethod {close-think-span! dual-view-isolation-adapter} (lambda (_s l ep r?) (close-think-span! l ep retract?: r?)))
(defmethod {tombstone-branch-span! dual-view-isolation-adapter} (lambda (_s l s e) (tombstone-branch-span! l s e)))
(defmethod {build-clause-filtered-cut dual-view-isolation-adapter} (lambda (_s sa ss pp tot) (build-clause-filtered-cut sa ss pp tot)))
(defmethod {hydrate-clause-filtered-cut! dual-view-isolation-adapter} (lambda (_s da ds pp pkt) (hydrate-clause-filtered-cut! da ds pp pkt)))

(def (make-dual-view-isolation-iface)
  (EmuuDualViewIsolationIface (make-dual-view-isolation-adapter)))
