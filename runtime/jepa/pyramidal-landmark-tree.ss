;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/jepa/pyramidal-landmark-tree
;;; Module:    Runtime.Jepa (Independent Joint-Embedding World & Duplex Framework)
;;;
;;; Hidden-Dimension-Free 8-Point Barycentric `FWHT` Bounding-Box Pyramidal
;;; Subgoal Landmark Tree (`O(log_B N)` persistent path-copy append, exact
;;; per-lane `[min, max]` lower-bound pruning with `0` false negatives, zero-fold
;;; `< 640` BPE/hop, and Atomic AGM `DRed` Tombstone Closure)
;;; (`< 400` LOC, `JEPA_SIBLING_RUNTIME_IMPORTS = 0`, zero C/FFI, zero OS mutexes).
;;;
;;; Bound 1-to-1 with:
;;;   `dev/proofs/lean/BeyondTransformerEdvm/JepaCausalMonoidAndPyramidalLandmarkLaw.lean`

(import (only-in :tao3k/kontinuum/std/algorithms/sgpt-page-table
                 sgpt-page-table-rectification-epoch)
        "./speculative-causal-contracts.ss"
        "./types.ss"
        "./quotient-manifold.ss"
        "./duplex-provenance.ss"
        "./causal-premise-rollout.ss")

(export
  jepa-world-compute-fwht-box-coords
  jepa-make-subgoal-landmark
  jepa-landmark-pyramid-build
  jepa-landmark-pyramid-append
  jepa-landmark-pyramid-tombstone
  jepa-landmark-pyramid-route)

(declare (block) (standard-bindings) (extended-bindings))

;; ── 1. Hidden-Dimension-Free 8-Point Barycentric `FWHT` Box Coordinates ──────

(def (jepa-world-compute-fwht-box-coords
       (rt : jepa-world-runtime)
       (raw-fvec : :f32vector)) => :vector
  (let* ((z   (jepa-world-project-latent rt raw-fvec))
         (n   (f32vector-length z))
         (sec (make-f32vector 8 0.0)))
    (when (fx> n 0)
      (let slp ((s 0))
        (when (fx< s 8)
          (let* ((lo  (fxquotient (fx* s n) 8))
                 (hi  (fxmax (fx+ lo 1) (fxquotient (fx* (fx+ s 1) n) 8)))
                 (hi1 (fxmin n hi))
                 (cnt (fxmax 1 (fx- hi1 lo))))
            (let ilp ((i lo) (acc 0.0))
              (if (fx>= i hi1)
                (begin (f32vector-set! sec s (fl/ acc (fixnum->flonum cnt)))
                       (slp (fx+ s 1)))
                (ilp (fx+ i 1) (fl+ acc (f32vector-ref z i)))))))))
    (for-each
      (lambda (stride)
        (let blp ((base 0))
          (when (fx< base 8)
            (let jlp ((j 0))
              (when (fx< j stride)
                (let* ((a (fx+ base j)) (b (fx+ a stride))
                       (u (f32vector-ref sec a)) (v (f32vector-ref sec b)))
                  (f32vector-set! sec a (fl+ u v))
                  (f32vector-set! sec b (fl- u v))
                  (jlp (fx+ j 1)))))
            (blp (fx+ base (fx* 2 stride))))))
      '(1 2 4))
    (let ((inv-s8 0.35355339059327373) (out (make-vector 8 0)))
      (let olp ((k 0))
        (if (fx>= k 8)
          out
          (begin
            (vector-set! out k
              (inexact->exact (flround (fl* 1000.0 (fl* inv-s8 (f32vector-ref sec k))))))
            (olp (fx+ k 1))))))))

;; ── 2. Persistent `O(log_B N)` `FWHT` Bounding-Box Pyramidal Landmark Tree ───

(def (jepa-make-subgoal-landmark
       (rt : jepa-world-runtime) (landmark-id : :string) (raw-fvec : :f32vector)
       clause-id: (cid : :fixnum := 0) sig-lo: (slo : :fixnum := 0)
       sig-hi: (shi : :fixnum := 0) payload: (payload #f))
  => jepa-subgoal-landmark
  (let* ((z    (jepa-world-project-latent rt raw-fvec))
         (d-ep (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt))))
    (make-jepa-subgoal-landmark
      landmark-id cid d-ep (jepa-world-compute-fwht-box-coords rt z)
      (jepa-world-compute-universal-fwht-lanes z) z slo shi payload)))

(def (%vec-extremum (vecs : :list) (pick-min? : :boolean)) => :vector
  (let* ((v0 (car vecs)) (n (vector-length v0)) (out (make-vector n 0)))
    (let ilp ((i 0))
      (if (fx>= i n) out
          (let vlp ((vs (cdr vecs)) (cur (:- (vector-ref v0 i) :fixnum)))
            (if (null? vs)
              (begin (vector-set! out i cur) (ilp (fx+ i 1)))
              (let ((x (:- (vector-ref (car vs) i) :fixnum)))
                (vlp (cdr vs) (if pick-min? (fxmin cur x) (fxmax cur x))))))))))

(def (%landmark->node (lm : jepa-subgoal-landmark)) => jepa-landmark-pyramid-node
  (using (l lm :- jepa-subgoal-landmark)
    (make-jepa-landmark-pyramid-node
      l.landmark-id 0 #t 1 l.fwht-box-coords l.fwht-box-coords
      l.sig-lo l.sig-hi 0 '() lm)))

(def (%make-internal-pyr-node (lvl : :fixnum) (kids : :list) (tag : :string))
  => jepa-landmark-pyramid-node
  (let* ((mins (%vec-extremum (map jepa-landmark-pyramid-node-min-box-coords kids) #t))
         (maxs (%vec-extremum (map jepa-landmark-pyramid-node-max-box-coords kids) #f))
         (cnt  (let lp ((ks kids) (n 0))
                 (if (null? ks) n (lp (cdr ks) (fx+ n (jepa-landmark-pyramid-node-leaf-count (car ks)))))))
         (slo  (let lp ((ks kids) (m 0))
                 (if (null? ks) m (lp (cdr ks) (fxior m (jepa-landmark-pyramid-node-sig-lo (car ks)))))))
         (shi  (let lp ((ks kids) (m 0))
                 (if (null? ks) m (lp (cdr ks) (fxior m (jepa-landmark-pyramid-node-sig-hi (car ks)))))))
         (bpe  (fx+ 16 (fx* 24 (length kids)))))
    (make-jepa-landmark-pyramid-node
      (string-append "jpyr_L" (number->string lvl) "_" tag)
      lvl #f cnt mins maxs slo shi bpe kids #f)))

(def (%chunk-k (xs : :list) (k : :fixnum)) => :list
  (let lp ((rest xs) (out '()))
    (if (null? rest) (reverse out)
        (let take ((r rest) (i 0) (grp '()))
          (if (or (null? r) (fx>= i k))
            (lp r (cons (reverse grp) out))
            (take (cdr r) (fx+ i 1) (cons (car r) grp)))))))

(def (%pyr-max-bpe nd) => :fixnum
  (if (not (jepa-landmark-pyramid-node? nd)) 0
      (let ((n (:- nd jepa-landmark-pyramid-node)))
        (:- (let lp ((ks (jepa-landmark-pyramid-node-children n))
                     (mx (jepa-landmark-pyramid-node-menu-bpe-tokens n)))
              (if (null? ks) mx (lp (cdr ks) (fxmax mx (%pyr-max-bpe (car ks))))))
            :fixnum))))

(def (jepa-landmark-pyramid-build
       (rt : jepa-world-runtime) (landmarks : :list)
       branching-factor: (bf : :fixnum := 4) fold-limit-bpe: (flim : :fixnum := 640))
  => jepa-landmark-pyramid
  (let ((d-ep (sgpt-page-table-rectification-epoch (jepa-world-runtime-page-table rt)))
        (ebf  (fxmax 2 bf)))
    (if (null? landmarks)
      (make-jepa-landmark-pyramid ebf flim 0 0 0 #t 0 d-ep '() #f)
      (let lp ((nodes (map %landmark->node landmarks)) (lvl 1))
        (if (fx<= (length nodes) 1)
          (let* ((root (car nodes)) (mx (%pyr-max-bpe root)))
            (make-jepa-landmark-pyramid
              ebf flim (jepa-landmark-pyramid-node-level root)
              (length landmarks) mx (fx< mx flim) 0 d-ep '() root))
          (let build ((gs (%chunk-k nodes ebf)) (idx 0) (acc '()))
            (if (null? gs)
              (lp (reverse acc) (fx+ lvl 1))
              (build (cdr gs) (fx+ idx 1)
                     (cons (%make-internal-pyr-node lvl (car gs) (number->string idx)) acc)))))))))

(def (jepa-landmark-pyramid-append
       (pyr : jepa-landmark-pyramid) (lm : jepa-subgoal-landmark))
  => jepa-landmark-pyramid
  (using (p pyr :- jepa-landmark-pyramid)
    (let ((bf (fxmax 2 p.branching-factor)) (ln (%landmark->node lm)))
      (cond
        ((not (jepa-landmark-pyramid-node? p.root))
         (make-jepa-landmark-pyramid bf p.fold-limit-bpe 0 1 0 #t 1 p.active-dred-epoch p.tombstoned-ids ln))
        ((jepa-landmark-pyramid-node-leaf? p.root)
         (let* ((nrt (%make-internal-pyr-node 1 (list p.root ln) "root")) (mx (%pyr-max-bpe nrt)))
           (make-jepa-landmark-pyramid bf p.fold-limit-bpe 1 2 mx (fx< mx p.fold-limit-bpe) 2
                                       p.active-dred-epoch p.tombstoned-ids nrt)))
        (else
         (letrec
           ((ins (lambda (nd)
                   (let ((lvl (jepa-landmark-pyramid-node-level nd))
                         (kids (jepa-landmark-pyramid-node-children nd)))
                     (if (fx= lvl 1)
                       (if (fx< (length kids) bf)
                         (values (%make-internal-pyr-node 1 (append kids (list ln)) "a") #f 2)
                         (values nd (%make-internal-pyr-node 1 (list ln) "s") 2))
                       (let* ((rev (reverse kids)) (lastk (car rev)) (pref (reverse (cdr rev))))
                         (let-values (((nl ovf c) (ins lastk)))
                           (cond
                             ((not ovf)
                              (values (%make-internal-pyr-node lvl (append pref (list nl)) "p") #f (fx+ c 1)))
                             ((fx< (length kids) bf)
                              (values (%make-internal-pyr-node
                                        lvl (append pref (list (if (eq? nl lastk) lastk nl) ovf)) "p")
                                      #f (fx+ c 1)))
                             (else
                              (values (if (eq? nl lastk)
                                        nd
                                        (%make-internal-pyr-node lvl (append pref (list nl)) "p"))
                                      (%make-internal-pyr-node lvl (list ovf) "s")
                                      (if (eq? nl lastk) c (fx+ c 1))))))))))))
           (let-values (((nrt ovf cloned) (ins p.root)))
             (let* ((frt (if ovf (%make-internal-pyr-node (fx+ 1 (jepa-landmark-pyramid-node-level nrt))
                                                          (list nrt ovf) "root") nrt))
                    (mx  (%pyr-max-bpe frt)))
               (make-jepa-landmark-pyramid
                 bf p.fold-limit-bpe (jepa-landmark-pyramid-node-level frt)
                 (fx+ 1 p.total-landmarks) mx (fx< mx p.fold-limit-bpe)
                 (if ovf (fx+ cloned 1) cloned) p.active-dred-epoch p.tombstoned-ids frt)))))))))

(def (jepa-landmark-pyramid-tombstone
       (pyr : jepa-landmark-pyramid) (landmark-or-clause-key : :t)
       bump-dred-epoch?: (bump? : :boolean := #f))
  => jepa-landmark-pyramid
  (using (p pyr :- jepa-landmark-pyramid)
    (make-jepa-landmark-pyramid
      p.branching-factor p.fold-limit-bpe p.depth p.total-landmarks
      p.max-internal-bpe p.all-levels-zero-fold? 0
      (if bump? (fx+ p.active-dred-epoch 1) p.active-dred-epoch)
      (if (member landmark-or-clause-key p.tombstoned-ids)
        p.tombstoned-ids
        (cons landmark-or-clause-key p.tombstoned-ids))
      p.root)))

(def (%insert-hit-asc item sorted)
  (if (or (null? sorted) (fx<= (cdr item) (cdr (car sorted))))
    (cons item sorted)
    (cons (car sorted) (%insert-hit-asc item (cdr sorted)))))

(def (%sort-hits-asc (xs : :list))
  (let lp ((rest xs) (acc '()))
    (if (null? rest) acc (lp (cdr rest) (%insert-hit-asc (car rest) acc)))))

(def (jepa-landmark-pyramid-route
       (rt : jepa-world-runtime) (pyr : jepa-landmark-pyramid) (query-fvec : :f32vector)
       fwht-radius:     (fwht-rad : :fixnum := 600)
       required-sig-lo: (req-lo : :fixnum := 0)
       required-sig-hi: (req-hi : :fixnum := 0)
       top-k:           (top-k : :fixnum := 8))
  => jepa-landmark-route-receipt
  (using (p pyr :- jepa-landmark-pyramid)
    (jepa-record-causal-pyramidal-telemetry! 5 1)
    (if (not (jepa-landmark-pyramid-node? p.root))
      (make-jepa-landmark-route-receipt '() 0 0 0 0 #t)
      (let* ((q-z    (jepa-world-project-latent rt query-fvec))
             (q-box  (jepa-world-compute-fwht-box-coords rt q-z))
             (peng   (jepa-world-runtime-provenance-engine rt))
             (visited 0) (pruned 0) (zombies 0) (max-bpe 0) (hits '()))
        (letrec
          ((walk
            (lambda (nd)
              (using (n (:- nd jepa-landmark-pyramid-node) :- jepa-landmark-pyramid-node)
                (set! visited (fx+ visited 1))
                (set! max-bpe (fxmax max-bpe n.menu-bpe-tokens))
                (if (or (not (fx= (fxand n.sig-lo req-lo) req-lo))
                        (not (fx= (fxand n.sig-hi req-hi) req-hi))
                        (not (jepa-fwht-box-may-contain-within-radius?
                               q-box n.min-box-coords n.max-box-coords fwht-rad)))
                  (begin (set! pruned (fx+ pruned 1))
                         (jepa-record-causal-pyramidal-telemetry! 6 1))
                  (if n.leaf?
                    (using (lm (:- n.landmark jepa-subgoal-landmark) :- jepa-subgoal-landmark)
                      (let* ((tomb? (if (or (member lm.landmark-id p.tombstoned-ids)
                                            (and (fx> lm.clause-id 0) (member lm.clause-id p.tombstoned-ids)))
                                      #t #f))
                             (asc?  (if (and (jepa-ascent-provenance-engine? peng) (fx> lm.clause-id 0)
                                             (or (jepa-ascent-clause-dred-retracted? peng lm.clause-id)
                                                 (jepa-ascent-clause-unendorsed-tainted? peng lm.clause-id)))
                                      #t #f))
                             (vis?  (jepa-landmark-dred-visible?
                                      tomb? asc? lm.dred-epoch p.active-dred-epoch)))
                        (if (not vis?)
                          (begin (set! zombies (fx+ zombies 1))
                                 (jepa-record-causal-pyramidal-telemetry! 7 1))
                          (let ((l1 (jepa-fwht-box-lower-bound-distance
                                      q-box lm.fwht-box-coords lm.fwht-box-coords)))
                            (when (fx<= l1 fwht-rad)
                              (set! hits (cons (cons lm l1) hits)))))))
                    (for-each walk n.children)))))))
          (walk p.root)
          (let* ((sorted (%sort-hits-asc hits))
                 (top    (let lp ((xs sorted) (i 0) (acc '()))
                           (if (or (null? xs) (fx>= i top-k)) (reverse acc)
                               (lp (cdr xs) (fx+ i 1) (cons (car xs) acc))))))
            (make-jepa-landmark-route-receipt
              top visited pruned zombies max-bpe (fx< max-bpe p.fold-limit-bpe))))))))
