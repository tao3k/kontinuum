;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/emmu-kv/features/dual-view-isolation/dual-view-mask
;;; Feature:   `(emmu-kv +dual-view-isolation)` — Canonical EMUU-KV Dual-View Block
;;;            Masks, Ephemeral `<think>` KV Retraction, Dead-Branch KV Tombstones &
;;;            Lock-Free Per-Sequence Layout Registry (`< 400 LOC`).

(import :std/sync/atomic
        (only-in :clan/poo/object .def .@ force-object)
        (only-in :clan/poo/object/slot-observation without-observation)
        (only-in :clan/poo/mop .defmethod prototype)
        :tao3k/kontinuum/std/contracts/protocols
        (only-in :tao3k/kontinuum/std/contracts/shannon-channel
                 ShannonSourceChannelContractMixin. shannon-source-channel-contract-valid?)
        (only-in :tao3k/kontinuum/std/contracts/thermodynamic-hierarchy ThermodynamicContinuumMixin.))

(export
  DualViewIsolationProto.
  +max-dead-branches+
  (struct-out dual-view-layout)
  create-layout
  retract-block!
  restore-block!
  purge-block!
  set-audit-view!
  block-active?
  block-auditable?
  begin-think-span!
  close-think-span!
  retract-think-span!
  restore-think-span!
  think-span-retracted?
  tombstone-branch-span!
  dead-branch-count
  dead-branch-retracted-at?
  archive-think-span!
  archived-think-count
  retracted-think-spans
  archived-think-retracted-at?
  clone-layout
  find-block-for-pos
  mask-bit-set?
  attach-seq-layout!
  detach-seq-layout!
  seq-layout)

(declare (block) (standard-bindings) (extended-bindings))

(def +max-dead-branches+ 64)

(.def (DualViewIsolationProto. self
        [ShannonSourceChannelContractMixin. ThermodynamicContinuumMixin.])
  feature-name:                 'emmu-kv-dual-view-and-clause-filtered-bitplane-cut
  implementation-name:          'dual-view-bitmask-tombstone-and-cegar-clause-cut
  zero-ulp-exact?:              #t
  default-tombstone-stub-bytes: 8
  default-merkle-digest-bytes:  32
  default-msb-header-bytes:     8
  default-cegar-margin-bp:      20000)

(without-observation
  (lambda ()
    (.defmethod (engine-contract-admissible? (m (prototype DualViewIsolationProto.)) _ctx)
      (qualifier (contract-and))
      (and (shannon-source-channel-contract-valid? m)
           (fx> (:- (.@ m default-tombstone-stub-bytes) :fixnum) 0)
           (fx>= (:- (.@ m default-cegar-margin-bp) :fixnum) 20000)))))

(force-object DualViewIsolationProto.)

(defstruct dual-view-layout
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
  id: tao3k/kontinuum/runtime/emmu-kv#dual-view-layout)

(def (%mask-set-bit! (m : :u64vector) (b : :fixnum)) => :void
  (let ((wi (##fxarithmetic-shift-right b 6)) (bi (##fxand b 63)))
    (when (and (##fx>= wi 0) (##fx< wi (##u64vector-length m)))
      (u64vector-set! m wi (bitwise-ior (u64vector-ref m wi) (arithmetic-shift 1 bi)))))
  (void))

(def (%mask-clear-bit! (m : :u64vector) (b : :fixnum)) => :void
  (let ((wi (##fxarithmetic-shift-right b 6)) (bi (##fxand b 63)))
    (when (and (##fx>= wi 0) (##fx< wi (##u64vector-length m)))
      (u64vector-set! m wi
        (bitwise-and (u64vector-ref m wi)
                     (bitwise-xor #xFFFFFFFFFFFFFFFF (arithmetic-shift 1 bi))))))
  (void))

(def (mask-bit-set? (m : :u64vector) (b : :fixnum)) => :boolean
  (let ((wi (##fxarithmetic-shift-right b 6)) (bi (##fxand b 63)))
    (if (and (##fx>= wi 0) (##fx< wi (##u64vector-length m)))
      (if (bit-set? bi (u64vector-ref m wi)) #t #f)
      #f)))

(def (create-layout (shared-prefix-len : :fixnum) (block-lengths : :list)
                    audit-view?: (audit-view? : :boolean := #f)) => dual-view-layout
  (let* ((pref (fxmax 0 shared-prefix-len))
         (nb   (length block-lengths))
         (nw   (fxmax 1 (fx+ 1 (fxquotient (fxmax 0 (fx- nb 1)) 64))))
         (bs   (make-s32vector nb 0)) (be (make-s32vector nb 0))
         (am   (make-u64vector nw 0)) (hm (make-u64vector nw 0))
         (dbs  (make-s32vector +max-dead-branches+ 0))
         (dbe  (make-s32vector +max-dead-branches+ 0))
         (ats  (make-s32vector +max-dead-branches+ 0))
         (ate  (make-s32vector +max-dead-branches+ 0)))
    (let lp ((xs block-lengths) (i 0) (cur pref))
      (if (null? xs)
        (make-dual-view-layout
          pref bs be nb cur am hm audit-view? -1 -1 #f #f #t dbs dbe 0 ats ate 0)
        (let* ((len (fxmax 1 (car xs))) (nxt (fx+ cur len)))
          (s32vector-set! bs i cur) (s32vector-set! be i nxt)
          (%mask-set-bit! am i) (%mask-set-bit! hm i)
          (lp (cdr xs) (fx+ i 1) nxt))))))

(def (retract-block! (lay : dual-view-layout) (b : :fixnum)) => :void
  (using (l lay :- dual-view-layout)
    (when (and (fx>= b 0) (fx< b l.block-count)) (%mask-clear-bit! l.active-mask b))) (void))

(def (restore-block! (lay : dual-view-layout) (b : :fixnum)) => :void
  (using (l lay :- dual-view-layout)
    (when (and (fx>= b 0) (fx< b l.block-count) (mask-bit-set? l.audit-mask b))
      (%mask-set-bit! l.active-mask b))) (void))

(def (purge-block! (lay : dual-view-layout) (b : :fixnum)) => :void
  (using (l lay :- dual-view-layout)
    (when (and (fx>= b 0) (fx< b l.block-count))
      (%mask-clear-bit! l.active-mask b) (%mask-clear-bit! l.audit-mask b))) (void))

(def (set-audit-view! (lay : dual-view-layout) (on? : :boolean)) => :void
  (set! (dual-view-layout-audit-view? lay) on?) (void))

(def (block-active? (lay : dual-view-layout) (b : :fixnum)) => :boolean
  (using (l lay :- dual-view-layout)
    (and (fx>= b 0) (fx< b l.block-count) (mask-bit-set? l.active-mask b))))

(def (block-auditable? (lay : dual-view-layout) (b : :fixnum)) => :boolean
  (using (l lay :- dual-view-layout)
    (and (fx>= b 0) (fx< b l.block-count) (mask-bit-set? l.audit-mask b))))

(def (begin-think-span! (lay : dual-view-layout) (start-pos : :fixnum)) => :void
  (using (l lay :- dual-view-layout)
    (set! l.think-start (fxmax 0 start-pos)) (set! l.think-end -1)
    (set! l.think-span-active? #t) (set! l.think-retracted? #f) (set! l.think-audit-retained? #t))
  (void))

(def (close-think-span! (lay : dual-view-layout) (end-pos : :fixnum)
                        retract?: (retract? : :boolean := #t)) => :void
  (using (l lay :- dual-view-layout)
    (when l.think-span-active?
      (set! l.think-end (fxmax l.think-start end-pos))
      (when retract? (set! l.think-retracted? #t))))
  (void))

(def (retract-think-span! (lay : dual-view-layout)) => :void
  (using (l lay :- dual-view-layout)
    (when (and l.think-span-active? (fx>= l.think-end l.think-start)) (set! l.think-retracted? #t)))
  (void))

(def (restore-think-span! (lay : dual-view-layout)) => :void
  (using (l lay :- dual-view-layout)
    (when (and l.think-span-active? l.think-audit-retained?) (set! l.think-retracted? #f)))
  (void))

(def (think-span-retracted? (lay : dual-view-layout)) => :boolean
  (using (l lay :- dual-view-layout) (and l.think-span-active? l.think-retracted?)))

(def (tombstone-branch-span! (lay : dual-view-layout)
                             (start-pos : :fixnum) (end-pos : :fixnum)) => :boolean
  (using (l lay :- dual-view-layout)
    (let ((s (fxmax l.shared-prefix-len start-pos)) (cnt l.dead-branch-count))
      (if (and (fx< s end-pos) (fx< cnt +max-dead-branches+))
        (begin (##s32vector-set! l.dead-branch-starts cnt s)
               (##s32vector-set! l.dead-branch-ends cnt end-pos)
               (set! l.dead-branch-count (fx+ cnt 1)) #t)
        #f))))

(def (dead-branch-count (lay : dual-view-layout)) => :fixnum
  (dual-view-layout-dead-branch-count lay))

(def (%span-array-retracted-at? (starts : :s32vector) (ends : :s32vector)
                                (cnt : :fixnum) (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (if (##fx<= cnt 0) #f
    (let lp ((i 0))
      (cond ((##fx>= i cnt) #f)
            ((let ((bs (##s32vector-ref starts i))
                   (be (##s32vector-ref ends i)))
               (and (##fx>= k-pos bs) (##fx< k-pos be) (##fx>= q-pos be))) #t)
            (else (lp (##fx+ i 1)))))))

(def (dead-branch-retracted-at? (lay : dual-view-layout)
                                (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (using (l lay :- dual-view-layout)
    (%span-array-retracted-at? l.dead-branch-starts l.dead-branch-ends l.dead-branch-count q-pos k-pos)))

(def (archived-think-retracted-at? (lay : dual-view-layout)
                                   (q-pos : :fixnum) (k-pos : :fixnum)) => :boolean
  (using (l lay :- dual-view-layout)
    (%span-array-retracted-at? l.archived-think-starts l.archived-think-ends l.archived-think-count q-pos k-pos)))

(def (archive-think-span! (lay : dual-view-layout)) => :boolean
  (using (l lay :- dual-view-layout)
    (let ((s l.think-start) (e l.think-end) (cnt l.archived-think-count))
      (if (and l.think-span-active? (fx>= s 0) (fx< s e) (fx< cnt +max-dead-branches+))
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

(def (archived-think-count (lay : dual-view-layout)) => :fixnum
  (dual-view-layout-archived-think-count lay))

(def (retracted-think-spans (lay : dual-view-layout)) => :list
  (using (l lay :- dual-view-layout)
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

(def (clone-layout (lay : dual-view-layout)
                   retract-think?: (retract-think? : :boolean := #f)
                   archive-think?: (archive-think? : :boolean := #f)) => dual-view-layout
  (using (l lay :- dual-view-layout)
    (let* ((ret? (if (and retract-think? l.think-span-active?) #t l.think-retracted?))
           (cloned (make-dual-view-layout
                     l.shared-prefix-len (s32vector-copy l.block-starts) (s32vector-copy l.block-ends)
                     l.block-count l.total-fact-end (u64vector-copy l.active-mask) (u64vector-copy l.audit-mask)
                     l.audit-view? l.think-start l.think-end l.think-span-active? ret? l.think-audit-retained?
                     (s32vector-copy l.dead-branch-starts) (s32vector-copy l.dead-branch-ends)
                     l.dead-branch-count (s32vector-copy l.archived-think-starts)
                     (s32vector-copy l.archived-think-ends) l.archived-think-count)))
      (when archive-think? (archive-think-span! cloned))
      cloned)))

(def (find-block-for-pos (bs : :s32vector) (be : :s32vector) (nb : :fixnum) (pos : :fixnum)) => :fixnum
  (:- (let lp ((lo 0) (hi (##fx- nb 1)))
        (if (##fx> lo hi) -1
          (let* ((mid (##fxarithmetic-shift-right (##fx+ lo hi) 1))
                 (s (##s32vector-ref bs mid)) (e (##s32vector-ref be mid)))
            (cond ((##fx< pos s) (lp lo (##fx- mid 1)))
                  ((##fx>= pos e) (lp (##fx+ mid 1) hi))
                  (else mid))))) :fixnum))

(def %seq-block-layout-box (make-atomic-box '()))

(def (seq-layout seq)
  (let lp ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire))))
    (cond ((null? cur) #f) ((eq? (caar cur) seq) (cdar cur)) (else (lp (cdr cur))))))

(def (attach-seq-layout! seq (lay : dual-view-layout)) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (caar xs) seq) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc))))))
           (nxt (cons (cons seq lay) flt)))
      (unless (eq? (atomic-box-compare-and-swap! %seq-block-layout-box cur nxt (memory-order acquire-release)) cur)
        (cas-lp)))) (void))

(def (detach-seq-layout! seq) => :void
  (let cas-lp ()
    (let* ((cur (atomic-box-ref %seq-block-layout-box (memory-order acquire)))
           (flt (let lp ((xs cur) (acc '()))
                  (cond ((null? xs) (reverse acc))
                        ((eq? (caar xs) seq) (lp (cdr xs) acc))
                        (else (lp (cdr xs) (cons (car xs) acc)))))))
      (unless (eq? (atomic-box-compare-and-swap! %seq-block-layout-box cur flt (memory-order acquire-release)) cur)
        (cas-lp)))) (void))
