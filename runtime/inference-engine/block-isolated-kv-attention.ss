;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/inference-engine/block-isolated-kv-attention
;;; Module:    Runtime.InferenceEngine
;;; Block-Isolated Prefill, Multi-Turn Archived `<think>` Spans & Dual-View KV (`0-ULP`).

(import :std/sync/atomic)

(export
  (struct-out block-isolated-kv-layout)
  create-block-isolated-kv-layout
  block-isolated-retract-block! block-isolated-restore-block! block-isolated-purge-block!
  block-isolated-set-audit-view! block-isolated-block-active? block-isolated-block-auditable?
  block-isolated-begin-think-span! block-isolated-close-think-span!
  block-isolated-retract-think-span! block-isolated-restore-think-span!
  block-isolated-think-span-retracted?
  block-isolated-tombstone-branch-span! block-isolated-dead-branch-count
  block-isolated-dead-branch-retracted-at?
  block-isolated-archive-think-span! block-isolated-archived-think-count
  block-isolated-retracted-think-spans
  block-isolated-clone-layout block-isolated-allows-key?
  attach-seq-block-isolated-layout! detach-seq-block-isolated-layout!
  seq-block-isolated-layout)

(declare (block) (standard-bindings) (extended-bindings))

(def +bi-max-dead-branches+ 64)

(defstruct block-isolated-kv-layout
  ((shared-prefix-len     : :fixnum)
   (block-starts          : :s32vector)
   (block-ends            : :s32vector)
   (block-count           : :fixnum)
   (total-fact-end        : :fixnum)
   (active-mask           : :u64vector)
   (audit-mask            : :u64vector)
   (audit-view?           : :boolean)
   (think-start           : :fixnum)
   (think-end             : :fixnum)
   (think-span-active?    : :boolean)
   (think-retracted?      : :boolean)
   (think-audit-retained? : :boolean)
   (dead-branch-starts    : :s32vector)
   (dead-branch-ends      : :s32vector)
   (dead-branch-count     : :fixnum)
   (archived-think-starts : :s32vector)
   (archived-think-ends   : :s32vector)
   (archived-think-count  : :fixnum))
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
         (hm    (make-u64vector nw 0))
         (dbs   (make-s32vector +bi-max-dead-branches+ 0))
         (dbe   (make-s32vector +bi-max-dead-branches+ 0))
         (ats   (make-s32vector +bi-max-dead-branches+ 0))
         (ate   (make-s32vector +bi-max-dead-branches+ 0)))
    (let lp ((xs block-lengths) (i 0) (cur pref))
      (if (null? xs)
        (make-block-isolated-kv-layout
          pref bs be nb cur am hm audit-view? -1 -1 #f #f #t dbs dbe 0 ats ate 0)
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

;; Ephemeral `<think>` scratchpad span lifecycle (`ThinkingConvergenceAndEphemeralCotKvLaw.lean` TCC-3):
;;   - Active while reasoning (`[think-start, think-end)`): 100% causal self-visibility.
;;   - Once closed & retracted: `0` active attention mass on post-turn/next-turn queries,
;;     `100%` visibility under `audit-view? = #t` (`0` KV recomputation).
(def (block-isolated-begin-think-span! (lay : block-isolated-kv-layout) (start-pos : :fixnum)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (set! l.think-start (fxmax l.shared-prefix-len start-pos))
    (set! l.think-end -1)
    (set! l.think-span-active? #t)
    (set! l.think-retracted? #f)
    (set! l.think-audit-retained? #t))
  (void))

(def (block-isolated-close-think-span! (lay : block-isolated-kv-layout)
                                       (end-pos : :fixnum)
                                       retract?: (retract? : :boolean := #f)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (when l.think-span-active?
      (set! l.think-end (fxmax l.think-start end-pos))
      (when retract?
        (set! l.think-retracted? #t))))
  (void))

(def (block-isolated-retract-think-span! (lay : block-isolated-kv-layout)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (when l.think-span-active?
      (set! l.think-retracted? #t)))
  (void))

(def (block-isolated-restore-think-span! (lay : block-isolated-kv-layout)) => :void
  (using (l lay :- block-isolated-kv-layout)
    (when l.think-span-active?
      (set! l.think-retracted? #f)
      (set! l.think-audit-retained? #t)))
  (void))

(def (block-isolated-think-span-retracted? (lay : block-isolated-kv-layout)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (and l.think-span-active? l.think-retracted?)))

;; Mid-`<think>` dead-branch KV tombstoning (`CotPathologyTurnBoundaryAndDeadBranchLaw.lean` CP-2):
;; marks refuted sub-span `[start-pos, end-pos)` in O(1) without recomputing KV.
;; Active queries at `q-pos >= end-pos` get `0-ULP` zero bleed; `audit-view? = #t`
;; retains 100% forensic trace.
(def (block-isolated-tombstone-branch-span! (lay : block-isolated-kv-layout)
                                            (start-pos : :fixnum)
                                            (end-pos : :fixnum)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (let ((s (fxmax l.shared-prefix-len start-pos))
          (e end-pos)
          (cnt l.dead-branch-count))
      (if (and (fx< s e) (fx< cnt +bi-max-dead-branches+))
        (begin
          (##s32vector-set! l.dead-branch-starts cnt s)
          (##s32vector-set! l.dead-branch-ends cnt e)
          (set! l.dead-branch-count (fx+ cnt 1))
          #t)
        #f))))

(def (block-isolated-dead-branch-count (lay : block-isolated-kv-layout)) => :fixnum
  (block-isolated-kv-layout-dead-branch-count lay))

(def (%span-array-retracted-at? (starts : :s32vector) (ends : :s32vector)
                                (cnt : :fixnum) (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (if (##fx<= cnt 0)
    #f
    (let lp ((i 0))
      (cond
        ((##fx>= i cnt) #f)
        ((let ((bs (##s32vector-ref starts i)) (be (##s32vector-ref ends i)))
           (and (##fx>= k-pos bs) (##fx< k-pos be) (##fx>= q-pos be)))
         #t)
        (else (lp (##fx+ i 1)))))))

(def (block-isolated-dead-branch-retracted-at? (lay : block-isolated-kv-layout)
                                               (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (%span-array-retracted-at? l.dead-branch-starts l.dead-branch-ends l.dead-branch-count q-pos k-pos)))

;; Archives Turn N's closed `<think>` span into the persistent multi-turn retracted
;; table (`VPA-2`) and resets the active slot so Turn N+1 never clobbers Turn 1..N.
(def (block-isolated-archive-think-span! (lay : block-isolated-kv-layout)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (let ((s l.think-start) (e l.think-end) (cnt l.archived-think-count))
      (if (and l.think-span-active? (fx>= s 0) (fx< s e) (fx< cnt +bi-max-dead-branches+))
        (begin
          (##s32vector-set! l.archived-think-starts cnt s)
          (##s32vector-set! l.archived-think-ends cnt e)
          (set! l.archived-think-count (fx+ cnt 1))
          (set! l.think-start -1)
          (set! l.think-end -1)
          (set! l.think-span-active? #f)
          (set! l.think-retracted? #f)
          #t)
        #f))))

(def (block-isolated-archived-think-count (lay : block-isolated-kv-layout)) => :fixnum
  (block-isolated-kv-layout-archived-think-count lay))

;; Returns ascending list of `(start . end)` pairs for all archived & retracted `<think>` spans.
(def (block-isolated-retracted-think-spans (lay : block-isolated-kv-layout)) => :list
  (using (l lay :- block-isolated-kv-layout)
    (let ((acc (let lp ((i (fx- l.archived-think-count 1)) (res '()))
                 (if (fx< i 0) res
                   (lp (fx- i 1)
                       (cons (cons (s32vector-ref l.archived-think-starts i)
                                   (s32vector-ref l.archived-think-ends i))
                             res))))))
      (if (and l.think-span-active? l.think-retracted?
               (fx>= l.think-start 0) (fx> l.think-end l.think-start))
        (append acc (list (cons l.think-start l.think-end)))
        acc))))

(def (%copy-s32! (dst : :s32vector) (src : :s32vector) (n : :fixnum)) => :void
  (let lp ((i 0))
    (when (fx< i n)
      (s32vector-set! dst i (s32vector-ref src i))
      (lp (fx+ i 1))))
  (void))

;; Deep-clones a layout for COW session fork / Turn-Boundary KV pinning (`VPA-2`).
(def (block-isolated-clone-layout (lay : block-isolated-kv-layout)
                                  retract-think?: (retract-think? : :boolean := #f)
                                  archive-think?: (archive-think? : :boolean := #f))
  => block-isolated-kv-layout
  (using (l lay :- block-isolated-kv-layout)
    (let* ((nb  l.block-count)
           (nw  (u64vector-length l.active-mask))
           (bs  (make-s32vector nb 0))
           (be  (make-s32vector nb 0))
           (am  (make-u64vector nw 0))
           (hm  (make-u64vector nw 0))
           (dbs (make-s32vector +bi-max-dead-branches+ 0))
           (dbe (make-s32vector +bi-max-dead-branches+ 0))
           (ats (make-s32vector +bi-max-dead-branches+ 0))
           (ate (make-s32vector +bi-max-dead-branches+ 0)))
      (%copy-s32! bs l.block-starts nb)
      (%copy-s32! be l.block-ends nb)
      (let lp-w ((i 0))
        (when (fx< i nw)
          (u64vector-set! am i (u64vector-ref l.active-mask i))
          (u64vector-set! hm i (u64vector-ref l.audit-mask i))
          (lp-w (fx+ i 1))))
      (%copy-s32! dbs l.dead-branch-starts l.dead-branch-count)
      (%copy-s32! dbe l.dead-branch-ends l.dead-branch-count)
      (%copy-s32! ats l.archived-think-starts l.archived-think-count)
      (%copy-s32! ate l.archived-think-ends l.archived-think-count)
      (let* ((ret? (if (and retract-think? l.think-span-active?) #t l.think-retracted?))
             (cloned (make-block-isolated-kv-layout
                       l.shared-prefix-len bs be nb l.total-fact-end am hm l.audit-view?
                       l.think-start l.think-end l.think-span-active? ret? l.think-audit-retained?
                       dbs dbe l.dead-branch-count ats ate l.archived-think-count)))
        (when archive-think?
          (block-isolated-archive-think-span! cloned))
        cloned))))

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

;; Core block-isolated prefill, ephemeral `<think>` span & dual-view query visibility (`0-ULP`).
(def (block-isolated-allows-key? (lay : block-isolated-kv-layout)
                                 (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (using (l lay :- block-isolated-kv-layout)
    (cond
      ((##fx< k-pos l.shared-prefix-len) #t)
      ((and (##fx> l.dead-branch-count 0)
            (%span-array-retracted-at? l.dead-branch-starts l.dead-branch-ends l.dead-branch-count q-pos k-pos))
       l.audit-view?)
      ((and (##fx> l.archived-think-count 0)
            (%span-array-retracted-at? l.archived-think-starts l.archived-think-ends l.archived-think-count q-pos k-pos))
       (and l.audit-view? l.think-audit-retained?))
      ((and l.think-span-active?
            (##fx>= k-pos l.think-start)
            (or (##fx< l.think-end 0) (##fx< k-pos l.think-end)))
       (cond
         ((and (##fx>= q-pos l.think-start)
               (or (##fx< l.think-end 0) (##fx< q-pos l.think-end)))
          (##fx<= k-pos q-pos))
         ((and (##fx>= l.think-end 0) (##fx>= q-pos l.think-end))
          (or (not l.think-retracted?) (and l.audit-view? l.think-audit-retained?)))
         (else #f)))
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

(def (%filter-out-seq (xs : :list) seq) => :list
  (let lp ((cur xs) (acc '()))
    (cond ((null? cur) (reverse acc))
          ((eq? (caar cur) seq) (lp (cdr cur) acc))
          (else (lp (cdr cur) (cons (car cur) acc))))))

(def (attach-seq-block-isolated-layout! seq (lay : block-isolated-kv-layout)) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire)))
           (nxt (cons (cons seq lay) (%filter-out-seq cur seq))))
      (unless (eq? (atomic-box-compare-and-swap!
                     %seq-block-layout-box cur nxt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (void))

(def (detach-seq-block-isolated-layout! seq) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire)))
           (flt (%filter-out-seq cur seq)))
      (unless (eq? (atomic-box-compare-and-swap!
                     %seq-block-layout-box cur flt (memory-order acquire-release))
                   cur)
        (cas-lp))))
  (void))
