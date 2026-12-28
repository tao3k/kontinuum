;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
;;; Module:    Runtime.InferenceEngine
;;;
;;; True Block-Isolated Prefill & Dual-View Block Visibility Control for
;;; `EMUU-KV` (`< 200` LOC, zero C/FFI, zero OS mutexes, `0-ULP` exact):
;;;   - Shared immutable system prefix `[0 .. shared-prefix-len)` is visible
;;;     to every fact block and query.
;;;   - Fact blocks `B_0 .. B_{k-1}` are prefilled with strict block-diagonal
;;;     isolation (no block `B_i` attends to `B_j` for `i != j`), eliminating
;;;     cross-block semantic ghosting when a block is later retracted.
;;;   - Dual visibility bitmasks (`active-mask` vs `audit-mask`) decouple
;;;     logical retraction (hidden from active queries, retained for `:OLD_VALUE:`
;;;     change-audit views) from irreversible purge (`0` KV recomputation).

(import :std/sync/atomic)

(export
  (struct-out block-isolated-kv-layout)
  create-block-isolated-kv-layout
  block-isolated-retract-block!
  block-isolated-restore-block!
  block-isolated-purge-block!
  block-isolated-set-audit-view!
  block-isolated-block-active?
  block-isolated-block-auditable?
  block-isolated-allows-key?
  attach-seq-block-isolated-layout!
  detach-seq-block-isolated-layout!
  seq-block-isolated-layout)

(declare (block) (standard-bindings) (extended-bindings))

(defstruct block-isolated-kv-layout
  ((shared-prefix-len : :fixnum)
   (block-starts      : :s32vector)
   (block-ends        : :s32vector)
   (block-count       : :fixnum)
   (total-fact-end    : :fixnum)
   (active-mask       : :u64vector)
   (audit-mask        : :u64vector)
   (audit-view?       : :boolean))
  transparent: #t final: #t
  id: tao3k/kontinuum/runtime/inference-engine#block-isolated-kv-layout)

(def (%mask-set-bit! (m : :u64vector) (b : :fixnum)) => :void
  (let ((wi (##fxarithmetic-shift-right b 6))
        (bi (##fxand b 63)))
    (when (and (##fx>= wi 0) (##fx< wi (##u64vector-length m)))
      (u64vector-set! m wi (bitwise-ior (u64vector-ref m wi) (arithmetic-shift 1 bi)))))
  (void))

(def (%mask-clear-bit! (m : :u64vector) (b : :fixnum)) => :void
  (let ((wi (##fxarithmetic-shift-right b 6))
        (bi (##fxand b 63)))
    (when (and (##fx>= wi 0) (##fx< wi (##u64vector-length m)))
      (u64vector-set! m wi
        (bitwise-and (u64vector-ref m wi)
                     (bitwise-xor #xFFFFFFFFFFFFFFFF (arithmetic-shift 1 bi))))))
  (void))

(def (%mask-bit-set? (m : :u64vector) (b : :fixnum)) => :boolean
  (let ((wi (##fxarithmetic-shift-right b 6))
        (bi (##fxand b 63)))
    (if (and (##fx>= wi 0) (##fx< wi (##u64vector-length m)))
      (if (bit-set? bi (u64vector-ref m wi)) #t #f)
      #f)))

;; `block-lengths` is a list of positive token counts for isolated fact blocks
;; placed contiguously after `shared-prefix-len`.
(def (create-block-isolated-kv-layout
       (shared-prefix-len : :fixnum)
       (block-lengths : :list)
       audit-view?: (audit-view? : :boolean := #f))
  => block-isolated-kv-layout
  (let* ((pref  (fxmax 0 shared-prefix-len))
         (nb    (length block-lengths))
         (nw    (fxmax 1 (fx+ 1 (fxquotient (fxmax 0 (fx- nb 1)) 64))))
         (bs    (make-s32vector nb 0))
         (be    (make-s32vector nb 0))
         (am    (make-u64vector nw 0))
         (hm    (make-u64vector nw 0)))
    (let lp ((xs block-lengths) (i 0) (cur pref))
      (if (null? xs)
        (make-block-isolated-kv-layout pref bs be nb cur am hm audit-view?)
        (let* ((len (fxmax 1 (:- (car xs) :fixnum)))
               (end (fx+ cur len)))
          (s32vector-set! bs i cur)
          (s32vector-set! be i end)
          (%mask-set-bit! am i)
          (%mask-set-bit! hm i)
          (lp (cdr xs) (fx+ i 1) end))))))

(def (block-isolated-retract-block! (lay : block-isolated-kv-layout) (b : :fixnum)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (when (and (fx>= b 0) (fx< b l.block-count))
      (%mask-clear-bit! l.active-mask b)))
  (void))

(def (block-isolated-restore-block! (lay : block-isolated-kv-layout) (b : :fixnum)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (when (and (fx>= b 0) (fx< b l.block-count))
      (%mask-set-bit! l.active-mask b)
      (%mask-set-bit! l.audit-mask b)))
  (void))

(def (block-isolated-purge-block! (lay : block-isolated-kv-layout) (b : :fixnum)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (when (and (fx>= b 0) (fx< b l.block-count))
      (%mask-clear-bit! l.active-mask b)
      (%mask-clear-bit! l.audit-mask b)))
  (void))

(def (block-isolated-set-audit-view! (lay : block-isolated-kv-layout) (on? : :boolean)) => :void
  (set! (block-isolated-kv-layout-audit-view? lay) on?)
  (void))

(def (block-isolated-block-active? (lay : block-isolated-kv-layout) (b : :fixnum)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (and (fx>= b 0) (fx< b l.block-count) (%mask-bit-set? l.active-mask b))))

(def (block-isolated-block-auditable? (lay : block-isolated-kv-layout) (b : :fixnum)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (and (fx>= b 0) (fx< b l.block-count)
         (or (%mask-bit-set? l.active-mask b) (%mask-bit-set? l.audit-mask b)))))

(def (%find-block-for-pos (bs : :s32vector) (be : :s32vector) (nb : :fixnum) (pos : :fixnum))
  => :fixnum
  (:- (let lp ((lo 0) (hi (##fx- nb 1)))
        (if (##fx> lo hi)
          -1
          (let* ((mid (##fxarithmetic-shift-right (##fx+ lo hi) 1))
                 (s   (##s32vector-ref bs mid))
                 (e   (##s32vector-ref be mid)))
            (cond
              ((##fx< pos s) (lp lo (##fx- mid 1)))
              ((##fx>= pos e) (lp (##fx+ mid 1) hi))
              (else mid)))))
      :fixnum))

;; Core block-isolated prefill & dual-view query visibility predicate (`0-ULP`).
(def (block-isolated-allows-key? (lay : block-isolated-kv-layout)
                                 (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (cond
      ((##fx< k-pos l.shared-prefix-len) #t)
      ((##fx< q-pos l.shared-prefix-len) #t)
      ((##fx< q-pos l.total-fact-end)
       ;; Block-Isolated Prefill: `q-pos` in block `qb` may ONLY attend to `k-pos` in `qb`.
       (let ((qb (%find-block-for-pos l.block-starts l.block-ends l.block-count q-pos)))
         (if (##fx< qb 0)
           #f
           (and (##fx>= k-pos (##s32vector-ref l.block-starts qb))
                (##fx<  k-pos (##s32vector-ref l.block-ends qb))))))
      ((##fx>= k-pos l.total-fact-end) #t)
      (else
       ;; Query/Decode phase: check active-mask (or active U audit when audit-view? is #t).
       (let ((kb (%find-block-for-pos l.block-starts l.block-ends l.block-count k-pos)))
         (if (##fx< kb 0)
           #t
           (or (%mask-bit-set? l.active-mask kb)
               (and l.audit-view? (%mask-bit-set? l.audit-mask kb)))))))))

;; Lock-free CAS per-sequence layout registry (0 OS mutexes, 0 overhead when empty).
(def %seq-block-layout-box (make-atomic-box '()))

(def (seq-block-isolated-layout seq)
  (let ((xs (atomic-box-ref %seq-block-layout-box (memory-order acquire))))
    (if (null? xs)
      #f
      (let lp ((cur xs))
        (cond
          ((null? cur) #f)
          ((eq? (caar cur) seq) (cdar cur))
          (else (lp (cdr cur))))))))

(def (attach-seq-block-isolated-layout! seq (lay : block-isolated-kv-layout)) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (caar xs) seq) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc))))))
           (nxt (cons (cons seq lay) flt)))
      (unless (eq? (atomic-box-compare-and-swap!
                     %seq-block-layout-box cur nxt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (void))

(def (detach-seq-block-isolated-layout! seq) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (caar xs) seq) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc)))))))
      (unless (eq? (atomic-box-compare-and-swap!
                     %seq-block-layout-box cur flt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (void))
