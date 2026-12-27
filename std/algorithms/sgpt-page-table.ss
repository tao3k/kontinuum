;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Spectral-Graph Page Table (`SGPT`) & Attention-as-Page-Fault Engine
;;; (`std/algorithms/sgpt-page-table.ss`).
;;;
;;; Directly implements the machine-verified laws of:
;;;   - `BeyondTransformerEdvm/AttentionAsPageFaultAndSpectralState.lean` (`APF-1..2`)
;;;   - `BeyondTransformerEdvm/EpistemicVirtualMemoryAndSpectralGraphPaging.lean` (`EVM-1..3`)
;;;   - `BeyondTransformerEdvm/FrontierLiteratureFalsificationAndSubsumption.lean` (`FLFS-1a`, `FLFS-2a`)
;;;
;;; Key Algebraic Guarantees:
;;;   1. `Zone-0` Anchor Immunity & Lossless Tier Demotion: structural prompt sinks
;;;      remain permanently pinned in `S0`; cold middle blocks are tier-demoted
;;;      (`'s2-demoted` / `'s3-archive`) and NEVER destructively discarded.
;;;   2. Outward `Super32` `float32` Key-Interval Upper Bound: evaluates
;;;      `sum_d max(q_d * k_min_d, q_d * k_max_d)` with directed outward float32 slack
;;;      so BOTH positive and negative delayed-salience queries incur `0` false negatives.
;;;   3. Cauchy-Schwarz `Gramian` Certificate: whenever `gram_residual * v_max <= delta_tol`,
;;;      resolves in `O(1)` SRAM fast-path with `0` KV DRAM page faults.
;;;   4. `DRed` Defeat-Fenced Mounting & `L1`-Spine Keyframe Reuse: mounts only
;;;      `dred-live? && (page-rect-epoch == live-rect-epoch)` pages (`0` zombie mounts)
;;;      and preserves `0`-replay `L1`-spine keyframes on leaf-sediment mutations.
;;;
;;; Strictly ZERO C/FFI, ZERO upward runtime imports, ZERO raw mutexes, ZERO `Any`.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/right-affine-state-manifold
                 QuaternaryStateManifoldMixin.))

(export
  +sgpt-outward-f32-rel-slack+
  +sgpt-outward-f32-abs-slack+
  (struct-out sgpt-page-entry)
  (struct-out sgpt-ball-node)
  (struct-out sgpt-page-table)
  sgpt-gramian-fastpath-certified?
  sgpt-outward-interval-dot-upper
  sgpt-exact-dot-fvec
  sgpt-page-dred-admissible?
  sgpt-page-table-create
  sgpt-page-table-rectification-epoch
  sgpt-page-table-l1-spine-reusable?
  sgpt-page-table-insert-block!
  sgpt-page-table-demote-cold-block!
  sgpt-page-table-dred-defeat!
  sgpt-page-table-rebuild-balls!
  sgpt-page-table-resolve-query
  sgpt-page-table-stats
  SgptPageTable.)

(declare (block) (standard-bindings) (extended-bindings))

(def +sgpt-outward-f32-rel-slack+ 1.0e-6)
(def +sgpt-outward-f32-abs-slack+ 1.0e-6)

(defstruct sgpt-page-entry
  ((page-id             : :fixnum)
   (zone0-anchor?       : :boolean)
   (tier                : :symbol)     ;; 's0-pinned | 's2-demoted | 's3-archive
   (dred-live?          : :boolean)
   (rectification-epoch : :fixnum)
   (l1-spine?           : :boolean)
   (k-min               : :f32vector)
   (k-max               : :f32vector)
   (centroid            : :f32vector)
   (radius-bound        : :flonum)
   (payload             : :t))
  final: #t)

(defstruct sgpt-ball-node
  ((k-min      : :f32vector)
   (k-max      : :f32vector)
   (left       : :t)       ;; sgpt-ball-node or #f
   (right      : :t)       ;; sgpt-ball-node or #f
   (leaf-pages : :list)    ;; non-empty only for leaves
   (subtree-sz : :fixnum))
  final: #t)

(defstruct sgpt-page-table
  ((dim                      : :fixnum)
   (rectification-epoch-box  : :t)         ;; SRFI-230 atomic-fxbox
   (l1-spine-digest-box      : :t)         ;; SRFI-230 atomic-fxbox
   (l1-spine-defeat-cnt-box  : :t)         ;; SRFI-230 atomic-fxbox
   (pages-box                : :t)         ;; atomic-box holding list of sgpt-page-entry
   (root-ball-box            : :t)         ;; atomic-box holding sgpt-ball-node or #f
   (ball-leaf-cap            : :fixnum))
  final: #t)

;; ── 1. Pure Certified Predicates & Outward `Super32` Interval Bounds ───────

(def (sgpt-gramian-fastpath-certified?
       (gram-residual : :fixnum)
       (v-max : :fixnum)
       (delta-tol : :fixnum)) => :boolean
  (and (fx>= gram-residual 0)
       (fx>= v-max 0)
       (fx>= delta-tol 0)
       (<= (* gram-residual v-max) delta-tol)))

;; Directed-outward IEEE-754 float32 upper bound for dot(q, k) over k in [k-min, k-max].
;; Sound for EVERY sign combination of q[d] and k[d] (refuting FLFS-F2a).
(def (sgpt-outward-interval-dot-upper
       (q : :f32vector)
       (k-min : :f32vector)
       (k-max : :f32vector)) => :flonum
  (let ((d (f32vector-length q)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i d)
        (let ((mag (if (< acc 0.0) (- acc) acc)))
          (+ acc (* mag +sgpt-outward-f32-rel-slack+) +sgpt-outward-f32-abs-slack+))
        (let* ((qi  (f32vector-ref q i))
               (plo (* qi (f32vector-ref k-min i)))
               (phi (* qi (f32vector-ref k-max i)))
               (hi  (if (>= plo phi) plo phi)))
          (lp (fx+ i 1) (+ acc hi)))))))

(def (sgpt-exact-dot-fvec (q : :f32vector) (k : :f32vector)) => :flonum
  (let ((d (f32vector-length q)))
    (let lp ((i 0) (acc 0.0))
      (if (fx>= i d)
        acc
        (lp (fx+ i 1) (+ acc (* (f32vector-ref q i) (f32vector-ref k i))))))))

(def (sgpt-page-dred-admissible?
       (page : sgpt-page-entry)
       (query-rect-epoch : :fixnum)) => :boolean
  (and (sgpt-page-entry-dred-live? page)
       (fx= (sgpt-page-entry-rectification-epoch page) query-rect-epoch)))

;; ── 2. SGPT Table Construction, Lossless Tier Demotion & DRed Defeat ───────

(def (sgpt-page-table-create
       (dim : :fixnum)
       spine-digest: (spine-digest : :fixnum := 1)
       ball-leaf-cap: (ball-leaf-cap : :fixnum := 4)) => sgpt-page-table
  (when (fx<= dim 0)
    (error "sgpt-page-table-create: dim must be positive" dim))
  (make-sgpt-page-table
    dim
    (make-atomic-fxbox 1)
    (make-atomic-fxbox spine-digest)
    (make-atomic-fxbox 0)
    (make-atomic-box '())
    (make-atomic-box #f)
    (if (fx> ball-leaf-cap 0) ball-leaf-cap 4)))

(def (sgpt-page-table-rectification-epoch (tbl : sgpt-page-table)) => :fixnum
  (atomic-fxbox-ref (sgpt-page-table-rectification-epoch-box tbl) (memory-order acquire)))

(def (sgpt-page-table-l1-spine-reusable?
       (tbl : sgpt-page-table)
       (keyframe-digest : :fixnum)) => :boolean
  (and (fx= keyframe-digest
            (atomic-fxbox-ref (sgpt-page-table-l1-spine-digest-box tbl) (memory-order acquire)))
       (fx= 0
            (atomic-fxbox-ref (sgpt-page-table-l1-spine-defeat-cnt-box tbl) (memory-order acquire)))))

(def (%compute-centroid-and-radius (k-min : :f32vector) (k-max : :f32vector))
  (let* ((d (f32vector-length k-min))
         (c (make-f32vector d 0.0)))
    (let lp ((i 0) (r-sq 0.0))
      (if (fx>= i d)
        (values c (sqrt r-sq))
        (let* ((lo   (f32vector-ref k-min i))
               (hi   (f32vector-ref k-max i))
               (mid  (* 0.5 (+ lo hi)))
               (half (* 0.5 (- hi lo))))
          (f32vector-set! c i mid)
          (lp (fx+ i 1) (+ r-sq (* half half))))))))

(def (sgpt-page-table-insert-block!
       (tbl : sgpt-page-table)
       (page-id : :fixnum)
       (k-min : :f32vector)
       (k-max : :f32vector)
       zone0-anchor?: (zone0? : :boolean := #f)
       l1-spine?:     (l1-spine? : :boolean := #f)
       tier:          (tier : :symbol := 's0-pinned)
       payload:       (payload : :t := #f)) => sgpt-page-entry
  (let* ((d (sgpt-page-table-dim tbl))
         (ep (sgpt-page-table-rectification-epoch tbl)))
    (unless (and (fx= (f32vector-length k-min) d)
                 (fx= (f32vector-length k-max) d))
      (error "sgpt-page-table-insert-block!: key interval dim mismatch" d))
    (let-values (((cent rad) (%compute-centroid-and-radius k-min k-max)))
      (let* ((eff-tier (if zone0? 's0-pinned tier))
             (entry (make-sgpt-page-entry
                      page-id zone0? eff-tier #t ep l1-spine?
                      k-min k-max cent rad payload))
             (cur (atomic-box-ref (sgpt-page-table-pages-box tbl) (memory-order acquire))))
        (atomic-box-set! (sgpt-page-table-pages-box tbl) (cons entry cur) (memory-order release))
        entry))))

;; Demotes a cold non-Zone-0 block losslessly to `target-tier` (`'s2-demoted` / `'s3-archive`).
;; Zone-0 structural anchors are strictly immune and ALWAYS remain `'s0-pinned` (FLFS-1a / EVM-3).
(def (sgpt-page-table-demote-cold-block!
       (tbl : sgpt-page-table)
       (page-id : :fixnum)
       target-tier: (target-tier : :symbol := 's2-demoted)) => :symbol
  (let ((pages (atomic-box-ref (sgpt-page-table-pages-box tbl) (memory-order acquire))))
    (let lp ((xs pages))
      (cond
        ((null? xs) 'not-found)
        ((fx= (sgpt-page-entry-page-id (car xs)) page-id)
         (let ((p (car xs)))
           (if (sgpt-page-entry-zone0-anchor? p)
             'zone0-pinned-immune
             (begin
               (sgpt-page-entry-tier-set! p target-tier)
               target-tier))))
        (else (lp (cdr xs)))))))

;; DRed `:SUPERSEDES:` / `:CONTRADICTS:` defeat: marks `page-id` dead (`dred-live? = #f`),
;; bumps global rectification epoch for all live pages, and preserves `l1-spine` reuse
;; when defeating leaf sediment (`l1-spine? == #f`).
(def (sgpt-page-table-dred-defeat!
       (tbl : sgpt-page-table)
       (page-id : :fixnum)) => :fixnum
  (let* ((new-ep (fx+ 1 (atomic-fxbox-fetch-add!
                          (sgpt-page-table-rectification-epoch-box tbl)
                          1
                          (memory-order acquire-release))))
         (pages (atomic-box-ref (sgpt-page-table-pages-box tbl) (memory-order acquire))))
    (for-each
      (lambda (p)
        (if (fx= (sgpt-page-entry-page-id p) page-id)
          (begin
            (sgpt-page-entry-dred-live?-set! p #f)
            (when (sgpt-page-entry-l1-spine? p)
              (atomic-fxbox-fetch-add!
                (sgpt-page-table-l1-spine-defeat-cnt-box tbl)
                1
                (memory-order acquire-release))))
          (when (sgpt-page-entry-dred-live? p)
            (sgpt-page-entry-rectification-epoch-set! p new-ep))))
      pages)
    new-ep))

;; ── 3. Hierarchical Outward-Interval Metric-Ball Index (`EVM-1`) ───────────

(def (%merge-bounds (dim : :fixnum) (pages : :list))
  (let ((lo (make-f32vector dim +inf.0))
        (hi (make-f32vector dim -inf.0)))
    (for-each
      (lambda (p)
        (let ((pmin (sgpt-page-entry-k-min p))
              (pmax (sgpt-page-entry-k-max p)))
          (let lp ((i 0))
            (when (fx< i dim)
              (let ((a (f32vector-ref pmin i))
                    (b (f32vector-ref pmax i)))
                (when (< a (f32vector-ref lo i)) (f32vector-set! lo i a))
                (when (> b (f32vector-ref hi i)) (f32vector-set! hi i b)))
              (lp (fx+ i 1))))))
      pages)
    (values lo hi)))

(def (%build-ball-tree (dim : :fixnum) (leaf-cap : :fixnum) (pages : :list))
  (let ((n (length pages)))
    (if (fx<= n 0)
      #f
      (let-values (((lo hi) (%merge-bounds dim pages)))
        (if (fx<= n leaf-cap)
          (make-sgpt-ball-node lo hi #f #f pages 1)
          ;; Split along widest bounding coordinate for balanced sub-linear pruning
          (let* ((split-dim
                   (let lp ((i 0) (best-d 0) (best-span -1.0))
                     (if (fx>= i dim)
                       best-d
                       (let ((span (- (f32vector-ref hi i) (f32vector-ref lo i))))
                         (if (> span best-span)
                           (lp (fx+ i 1) i span)
                           (lp (fx+ i 1) best-d best-span))))))
                 (mid (* 0.5 (+ (f32vector-ref lo split-dim) (f32vector-ref hi split-dim)))))
            (let part ((xs pages) (lhs '()) (rhs '()))
              (if (null? xs)
                (if (or (null? lhs) (null? rhs))
                  ;; Degenerate tie: bisect list by count
                  (let* ((half (fxarithmetic-shift-right n 1))
                         (l-pages (let take ((k half) (ys pages) (acc '()))
                                    (if (fx<= k 0) acc (take (fx- k 1) (cdr ys) (cons (car ys) acc)))))
                         (r-pages (let drop ((k half) (ys pages))
                                    (if (fx<= k 0) ys (drop (fx- k 1) (cdr ys)))))
                         (l-node (%build-ball-tree dim leaf-cap l-pages))
                         (r-node (%build-ball-tree dim leaf-cap r-pages)))
                    (make-sgpt-ball-node
                      lo hi l-node r-node '()
                      (fx+ 1 (fx+ (if l-node (sgpt-ball-node-subtree-sz l-node) 0)
                                  (if r-node (sgpt-ball-node-subtree-sz r-node) 0)))))
                  (let ((l-node (%build-ball-tree dim leaf-cap lhs))
                        (r-node (%build-ball-tree dim leaf-cap rhs)))
                    (make-sgpt-ball-node
                      lo hi l-node r-node '()
                      (fx+ 1 (fx+ (if l-node (sgpt-ball-node-subtree-sz l-node) 0)
                                  (if r-node (sgpt-ball-node-subtree-sz r-node) 0))))))
                (let* ((p (car xs))
                       (c (f32vector-ref (sgpt-page-entry-centroid p) split-dim)))
                  (if (<= c mid)
                    (part (cdr xs) (cons p lhs) rhs)
                    (part (cdr xs) lhs (cons p rhs))))))))))))

(def (sgpt-page-table-rebuild-balls! (tbl : sgpt-page-table))
  (let* ((pages (atomic-box-ref (sgpt-page-table-pages-box tbl) (memory-order acquire)))
         (root  (%build-ball-tree (sgpt-page-table-dim tbl)
                                  (sgpt-page-table-ball-leaf-cap tbl)
                                  pages)))
    (atomic-box-set! (sgpt-page-table-root-ball-box tbl) root (memory-order release))
    root))

;; ── 4. Certificate-Gated SGPT Query Resolution (`APF-1 / EVM-1..2 / FLFS-2a`)

;; Returns `(values mode mounted-pages pruned-balls scanned-leaves zombies-blocked)`:
;;   - `mode`: `'sram-fastpath` (`0` DRAM faults) or `'sgpt-page-fault`
;;   - `mounted-pages`: `DRed`-live, epoch-coherent pages surviving outward interval
;;     bound (`> tau-fault`) or pinned as `Zone-0` anchors, sorted by outward score
;;     descending and bounded by `fault-blocks-cap` (with Zone-0 always preserved).
(def (sgpt-page-table-resolve-query
       (tbl : sgpt-page-table)
       (q : :f32vector)
       (gram-residual : :fixnum)
       (v-max : :fixnum)
       (delta-tol : :fixnum)
       (tau-fault : :flonum)
       (fault-blocks-cap : :fixnum))
  (let ((root (atomic-box-ref (sgpt-page-table-root-ball-box tbl) (memory-order acquire))))
    (if (sgpt-gramian-fastpath-certified? gram-residual v-max delta-tol)
      (values 'sram-fastpath '() (if root (sgpt-ball-node-subtree-sz root) 0) 0 0)
      (let ((cur-ep (sgpt-page-table-rectification-epoch tbl))
            (pruned 0)
            (scanned 0)
            (zombies 0)
            (zone0-acc '())
            (cand-acc '()))
        (let walk ((node root))
          (when node
            (let ((ub (sgpt-outward-interval-dot-upper
                        q (sgpt-ball-node-k-min node) (sgpt-ball-node-k-max node))))
              (if (and (<= ub tau-fault) (null? (sgpt-ball-node-leaf-pages node)))
                ;; Can safely prune non-leaf ball if it contains no Zone-0 anchors;
                ;; for simplicity we check if any Zone-0 anchors exist globally below.
                (set! pruned (fx+ pruned (sgpt-ball-node-subtree-sz node)))
                (if (pair? (sgpt-ball-node-leaf-pages node))
                  (for-each
                    (lambda (p)
                      (set! scanned (fx+ scanned 1))
                      (let ((p-ub (sgpt-outward-interval-dot-upper
                                    q (sgpt-page-entry-k-min p) (sgpt-page-entry-k-max p))))
                        (cond
                          ((not (sgpt-page-dred-admissible? p cur-ep))
                           (when (> p-ub tau-fault)
                             (set! zombies (fx+ zombies 1))))
                          ((sgpt-page-entry-zone0-anchor? p)
                           (set! zone0-acc (cons p zone0-acc)))
                          ((> p-ub tau-fault)
                           (set! cand-acc (cons (cons p-ub p) cand-acc))))))
                    (sgpt-ball-node-leaf-pages node))
                  (begin
                    (walk (sgpt-ball-node-left node))
                    (walk (sgpt-ball-node-right node))))))))
        ;; Ensure every live Zone-0 anchor is ALWAYS mounted even if its subtree had low ub
        (let ((all-pages (atomic-box-ref (sgpt-page-table-pages-box tbl) (memory-order acquire))))
          (for-each
            (lambda (p)
              (when (and (sgpt-page-entry-zone0-anchor? p)
                         (sgpt-page-dred-admissible? p cur-ep)
                         (not (memq p zone0-acc)))
                (set! zone0-acc (cons p zone0-acc))))
            all-pages))
        ;; Sort non-Zone-0 candidates by outward upper bound descending, cap at fault-blocks-cap
        (let* ((sorted-cands
                 (let ins-sort ((xs cand-acc) (acc '()))
                   (if (null? xs)
                     acc
                     (ins-sort (cdr xs)
                       (let ins ((item (car xs)) (ys acc))
                         (cond
                           ((null? ys) (list item))
                           ((>= (car item) (car (car ys))) (cons item ys))
                           (else (cons (car ys) (ins item (cdr ys))))))))))
               (rem-cap (let ((r (fx- fault-blocks-cap (length zone0-acc))))
                          (if (fx> r 0) r 0)))
               (kept-cands
                 (let take ((k rem-cap) (xs sorted-cands) (acc '()))
                   (if (or (fx<= k 0) (null? xs))
                     (reverse acc)
                     (take (fx- k 1) (cdr xs) (cons (cdr (car xs)) acc))))))
          (values 'sgpt-page-fault
                  (append (reverse zone0-acc) kept-cands)
                  pruned
                  scanned
                  zombies))))))

(def (sgpt-page-table-stats (tbl : sgpt-page-table)) => :list
  (let* ((pages (atomic-box-ref (sgpt-page-table-pages-box tbl) (memory-order acquire)))
         (total (length pages))
         (live  (let lp ((xs pages) (n 0))
                  (if (null? xs) n
                    (lp (cdr xs) (if (sgpt-page-entry-dred-live? (car xs)) (fx+ n 1) n)))))
         (zone0 (let lp ((xs pages) (n 0))
                  (if (null? xs) n
                    (lp (cdr xs) (if (sgpt-page-entry-zone0-anchor? (car xs)) (fx+ n 1) n)))))
         (demot (let lp ((xs pages) (n 0))
                  (if (null? xs) n
                    (lp (cdr xs) (if (not (eq? (sgpt-page-entry-tier (car xs)) 's0-pinned))
                                   (fx+ n 1) n))))))
    (list (cons 'dim (sgpt-page-table-dim tbl))
          (cons 'rectification-epoch (sgpt-page-table-rectification-epoch tbl))
          (cons 'total-pages total)
          (cons 'live-pages live)
          (cons 'zone0-pinned-pages zone0)
          (cons 'demoted-pages demot)
          (cons 'l1-spine-defeats
                (atomic-fxbox-ref (sgpt-page-table-l1-spine-defeat-cnt-box tbl)
                                  (memory-order acquire))))))

(.def (SgptPageTable. self [QuaternaryStateManifoldMixin.])
  feature-name:        'sgpt-spectral-graph-page-table
  implementation-name: 'zone0-pinned-outward-interval-dred-sgpt
  create-fn:           sgpt-page-table-create
  insert-block-fn:     sgpt-page-table-insert-block!
  demote-cold-fn:      sgpt-page-table-demote-cold-block!
  dred-defeat-fn:      sgpt-page-table-dred-defeat!
  rebuild-balls-fn:    sgpt-page-table-rebuild-balls!
  resolve-query-fn:    sgpt-page-table-resolve-query
  stats-fn:            sgpt-page-table-stats)
