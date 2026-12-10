;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Split-Merkle CST Differ & Scope-Header Sibling Reuse Planner
;;; (`server/actor-protocol/epistemic-mmu-cst.ss`, ADR-0081, REQ-EMMU-1, REQ-TRAP-3):
;;;   - Builds immutable Split-Merkle CST trees (`H_spine` vs `H_dirty`) via
;;;     pure C11 FIPS 180-4 SHA-256 (`emmu-split-merkle`).
;;;   - Diffs old vs new CST in O(depth) by pruning unchanged `H_dirty` subtrees.
;;;   - Computes exact token-recompute plan comparing EMMU (Split-Merkle +
;;;     Scope-Header sibling exact fork) against a traditional 1D prefix cache.
;;;   - Provides zero-AST plain-text chunk fallback (`emmu-cst-from-plain-text`)
;;;     ensuring zero regression on unstructured workloads (REQ-TRAP-3).

(import :tao3k/kontinuum/runtime/emmu-kv/features/epistemic-mmu/arena)

(export (struct-out emmu-cst-node)
        (struct-out emmu-diff-plan)
        emmu-cst-make-node
        emmu-cst-edit-child
        emmu-cst-from-plain-text
        emmu-cst-total-tokens
        emmu-cst-diff-and-plan
        emmu-1d-prefix-recompute-tokens
        (struct-out emmu-tok-cache-stats)
        emmu-cst-make-tok-cache
        emmu-cst-tokenize-incremental!)

;; Immutable Split-Merkle CST node (`role` in `+emmu-role-*+`).
(defstruct emmu-cst-node
  ((id          : :string)
   (role        : :fixnum)
   (spine-sig   : :string)
   (body-text   : :string)
   (spine-toks  : :fixnum)
   (body-toks   : :fixnum)
   (children    : :list)
   (h-spine     : :u8vector)
   (h-dirty     : :u8vector))
  transparent: #t
  final: #t)

;; Deterministic diff & reuse plan emitted by `emmu-cst-diff-and-plan`.
(defstruct emmu-diff-plan
  ((total-tokens          : :fixnum)
   (emmu-recompute-tokens : :fixnum)
   (prefix1d-recompute-tokens : :fixnum)
   (spine-hits            : :fixnum)
   (pruned-subtrees       : :fixnum)
   (dirty-leaf-ids        : :list)
   (untouched-sibling-ids : :list))
  transparent: #t
  final: #t)

(def (emmu-cst-make-node (domain-tag : :fixnum)
                         (id : :string)
                         (role : :fixnum)
                         (spine-sig : :string)
                         (body-text : :string)
                         (spine-toks : :fixnum)
                         (body-toks : :fixnum)
                         (children : :list))
  (let ((child-dirties (map emmu-cst-node-h-dirty children)))
    (let-values (((h-sp h-dr) (emmu-split-merkle domain-tag spine-sig body-text child-dirties)))
      (make-emmu-cst-node id role spine-sig body-text spine-toks body-toks children h-sp h-dr))))

;; Path-copying leaf/child body update (preserves spine-sig of every ancestor!).
(def (emmu-cst-edit-child (domain-tag : :fixnum)
                          (node : emmu-cst-node)
                          (path : :list)
                          (new-body : :string)
                          (new-body-toks : :fixnum))
  (if (null? path)
    (emmu-cst-make-node domain-tag
                        (emmu-cst-node-id node)
                        (emmu-cst-node-role node)
                        (emmu-cst-node-spine-sig node)
                        new-body
                        (emmu-cst-node-spine-toks node)
                        new-body-toks
                        (emmu-cst-node-children node))
    (let* ((idx  (car path))
           (rest (cdr path))
           (new-children
            (let loop ((xs (emmu-cst-node-children node)) (i 0) (acc '()))
              (if (null? xs)
                (reverse acc)
                (let ((ch (car xs)))
                  (loop (cdr xs) (+ i 1)
                        (cons (if (= i idx)
                                (emmu-cst-edit-child domain-tag ch rest new-body new-body-toks)
                                ch)
                              acc)))))))
      (emmu-cst-make-node domain-tag
                          (emmu-cst-node-id node)
                          (emmu-cst-node-role node)
                          (emmu-cst-node-spine-sig node)
                          (emmu-cst-node-body-text node)
                          (emmu-cst-node-spine-toks node)
                          (emmu-cst-node-body-toks node)
                          new-children))))

;; Unstructured plain-text fallback (zero AST parsing tax; REQ-TRAP-3).
(def (emmu-cst-from-plain-text (domain-tag : :fixnum) (chunks : :list) (toks-per-chunk : :fixnum))
  (let ((leaves
         (let loop ((xs chunks) (i 0) (acc '()))
           (if (null? xs)
             (reverse acc)
             (loop (cdr xs) (+ i 1)
                   (cons (emmu-cst-make-node domain-tag
                                             (string-append "chunk-" (number->string i))
                                             +emmu-role-tail+
                                             ""
                                             (car xs)
                                             0
                                             toks-per-chunk
                                             '())
                         acc))))))
    (emmu-cst-make-node domain-tag "plain-root" +emmu-role-tail+ "" "" 0 0 leaves)))

(def (emmu-cst-total-tokens (node : emmu-cst-node)) => :fixnum
  (let loop ((cs (emmu-cst-node-children node))
             (acc (+ (emmu-cst-node-spine-toks node) (emmu-cst-node-body-toks node))))
    (if (null? cs)
      acc
      (loop (cdr cs) (+ acc (emmu-cst-total-tokens (car cs)))))))

;; Flatten tree to linear 1D sequence of `(list id spine-toks body-toks h-spine h-dirty)`
;; to compute the exact 1D strict-prefix cache recomputation cost for ablation comparison.
(def (%flatten-1d (node : emmu-cst-node) acc)
  (let ((self (list (emmu-cst-node-id node)
                    (+ (emmu-cst-node-spine-toks node) (emmu-cst-node-body-toks node))
                    (emmu-cst-node-h-spine node)
                    (emmu-cst-node-body-text node))))
    (let loop ((cs (emmu-cst-node-children node)) (a (cons self acc)))
      (if (null? cs)
        a
        (loop (cdr cs) (%flatten-1d (car cs) a))))))

(def (emmu-1d-prefix-recompute-tokens (old-root : emmu-cst-node) (new-root : emmu-cst-node)) => :fixnum
  (let ((old-seq (reverse (%flatten-1d old-root '())))
        (new-seq (reverse (%flatten-1d new-root '()))))
    ;; Walk common strict prefix; once ANY entry diverges, ALL remaining tokens must recompute!
    (let loop ((os old-seq) (ns new-seq) (diverged? #f) (recomp 0))
      (if (null? ns)
        recomp
        (let* ((n-item (car ns))
               (ntoks  (list-ref n-item 1)))
          (if (or diverged? (null? os))
            (loop (if (null? os) '() (cdr os)) (cdr ns) #t (+ recomp ntoks))
            (let* ((o-item (car os))
                   (same?  (and (equal? (list-ref o-item 2) (list-ref n-item 2))
                                (string=? (list-ref o-item 3) (list-ref n-item 3)))))
              (if same?
                (loop (cdr os) (cdr ns) #f recomp)
                (loop (cdr os) (cdr ns) #t (+ recomp ntoks))))))))))

;; O(depth) Split-Merkle diff & Scope-Header exact sibling reuse planner:
;; - Subtrees with equal `H_dirty` are pruned in O(1) (0 recompute).
;; - Ancestors/containers with equal `H_spine` keep 100% spine hit (0 spine recompute).
;; - Siblings under a shared Scope Header whose `H_dirty` is unchanged stay untouched.
(def (emmu-cst-diff-and-plan (old-root : emmu-cst-node) (new-root : emmu-cst-node))
  (let ((recomp 0)
        (spine-hits 0)
        (pruned 0)
        (dirty-leaves '())
        (untouched-sibs '()))
    (def (walk old-n new-n)
      (cond
       ((equal? (emmu-cst-node-h-dirty old-n) (emmu-cst-node-h-dirty new-n))
        (set! pruned (+ pruned 1))
        (set! untouched-sibs (cons (emmu-cst-node-id new-n) untouched-sibs)))
       (else
        ;; Check spine contract preservation
        (if (equal? (emmu-cst-node-h-spine old-n) (emmu-cst-node-h-spine new-n))
          (set! spine-hits (+ spine-hits 1))
          (set! recomp (+ recomp (emmu-cst-node-spine-toks new-n))))
        ;; Check own body change
        (unless (string=? (emmu-cst-node-body-text old-n) (emmu-cst-node-body-text new-n))
          (set! recomp (+ recomp (emmu-cst-node-body-toks new-n)))
          (set! dirty-leaves (cons (emmu-cst-node-id new-n) dirty-leaves)))
        ;; Recurse over children pairwise (untouched siblings prune in O(1)!)
        (let loop ((ocs (emmu-cst-node-children old-n))
                   (ncs (emmu-cst-node-children new-n)))
          (cond
           ((null? ncs) (void))
           ((null? ocs)
            (set! recomp (+ recomp (emmu-cst-total-tokens (car ncs))))
            (set! dirty-leaves (cons (emmu-cst-node-id (car ncs)) dirty-leaves))
            (loop '() (cdr ncs)))
           (else
            (walk (car ocs) (car ncs))
            (loop (cdr ocs) (cdr ncs))))))))
    (walk old-root new-root)
    (make-emmu-diff-plan (emmu-cst-total-tokens new-root)
                         recomp
                         (emmu-1d-prefix-recompute-tokens old-root new-root)
                         spine-hits
                         pruned
                         (reverse dirty-leaves)
                         (reverse untouched-sibs))))

;; --- EMMU Split-Merkle Zero-Retokenization BPE Token-Span Cache ---
;; Maps leaf/node `H_dirty` (32B u8vector) -> cached token-ID u32vector so
;; untouched CST subtrees skip BOTH BPE tokenization AND Prefill!

(defstruct emmu-tok-cache-stats
  ((cached-hits     : :fixnum)
   (retokenized     : :fixnum)
   (tokens-reused   : :fixnum)
   (tokens-encoded  : :fixnum))
  transparent: #t
  final: #t)

(def (emmu-cst-make-tok-cache)
  (make-hash-table test: equal?))

;; Walks `root`, invoking `encode-fn` ONLY for nodes whose `H_dirty` misses
;; `tok-cache`. Returns `(values flat-token-count emmu-tok-cache-stats)`.
(def (emmu-cst-tokenize-incremental! (tok-cache : :t) (root : emmu-cst-node) encode-fn)
  (let ((hits 0) (misses 0) (reused 0) (encoded 0) (total 0))
    (def (visit (n : emmu-cst-node))
      (let* ((cs (emmu-cst-node-children n))
             (key (emmu-cst-node-h-dirty n)))
        (if (null? cs)
          ;; Leaf node: look up exact token-ID vector by `H_dirty`
          (let ((hit (hash-get tok-cache key)))
            (if hit
              (let ((len (u32vector-length hit)))
                (set! hits (+ hits 1))
                (set! reused (+ reused len))
                (set! total (+ total len)))
              (let* ((ids (encode-fn (emmu-cst-node-spine-sig n)
                                     (emmu-cst-node-body-text n)
                                     (+ (emmu-cst-node-spine-toks n)
                                        (emmu-cst-node-body-toks n))))
                     (len (u32vector-length ids)))
                (hash-put! tok-cache key ids)
                (set! misses (+ misses 1))
                (set! encoded (+ encoded len))
                (set! total (+ total len)))))
          ;; Internal container: if whole subtree `H_dirty` is cached, prune in O(1)!
          (let ((sub-hit (hash-get tok-cache key)))
            (if sub-hit
              (begin
                (set! hits (+ hits 1))
                (set! reused (+ reused sub-hit))
                (set! total (+ total sub-hit)))
              (let ((before total))
                (let ((sp-key (emmu-cst-node-h-spine n)))
                  (let ((sp-hit (hash-get tok-cache sp-key)))
                    (if sp-hit
                      (let ((len (u32vector-length sp-hit)))
                        (set! hits (+ hits 1))
                        (set! reused (+ reused len))
                        (set! total (+ total len)))
                      (let* ((ids (encode-fn (emmu-cst-node-spine-sig n) "" (emmu-cst-node-spine-toks n)))
                             (len (u32vector-length ids)))
                        (hash-put! tok-cache sp-key ids)
                        (set! misses (+ misses 1))
                        (set! encoded (+ encoded len))
                        (set! total (+ total len))))))
                (for-each visit cs)
                (hash-put! tok-cache key (- total before))))))))
    (visit root)
    (values total (make-emmu-tok-cache-stats hits misses reused encoded))))
