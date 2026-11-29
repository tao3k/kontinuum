;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Continuation-Aware Online Joint Scheduler for `kontinuum-serve`:
;;;   1. Prefix-Lineage Decode Batch Packing (`pack-decode-candidates`):
;;;      Groups ready decode requests by shared physical prefix KV slab IDs so
;;;      contiguous 8-row Metal FlashGQA tiles activate uniform-slab COW
;;;      coalescing (`lineage-attention.org` & RFC 0002 H3) with 0-ULP parity.
;;;   2. Budget-Aware Joint Cut Admission (`choose-cut-policy`):
;;;      Applies `ContinuationSchedule.lean` / `OnlineContinuationSchedule.lean`
;;;      admission criteria to choose `'keep` vs. `'replay` at clause cuts under
;;;      live KV arena pressure and in-flight GPU slot load.
;;;   3. Extent-Captured SRFI-226 Clause Continuations (`capture-clause-cut-k`):
;;;      Captures a delimited multi-shot continuation AT the original clause
;;;      boundary (`clause-continuation.org`) instead of synthesizing a handler
;;;      only at rollback time.

(import :std/control
        :std/sync/atomic
        :kontinuum-substrate/ffi
        "./serve-types.ss")

(export pack-decode-candidates
        choose-cut-policy
        capture-clause-cut-k
        resume-clause-cut-k)

(def %eff-clause-extent-cut (make-effect 'kont-serve-clause-extent-cut))

;;; Extract physical root prefix slab key `(blk0 . blk1)` for a ready request.
;;; Requests forked from the same Radix-TTL / COW prefix share identical slab IDs.
(def (req-prefix-lineage-key (req : gen-req))
  (using (r req :- gen-req)
    (if (and r.seq (fx> (c-kont-seq-block-count r.seq) 0))
      (let* ((b0 (c-kont-seq-block-at r.seq 0))
             (b1 (if (fx> (c-kont-seq-block-count r.seq) 1)
                   (c-kont-seq-block-at r.seq 1)
                   -1)))
        (cons b0 b1))
      (cons -1 -1))))

;;; Group ready decode candidates by shared physical prefix lineage `(blk0 . blk1)`,
;;; ordering larger shared families first so 8-row Split-8 FlashGQA tiles stay
;;; uniform across contiguous rows. Returns `(values packed-list coalesced-rows)`.
;;; Safe under 0-ULP batch-invariant Metal execution (`memcmp == 0` under row perm).
(def (pack-decode-candidates (cands : :list) (enabled? : :boolean))
  (if (or (not enabled?) (null? cands) (null? (cdr cands)))
    (values cands 0)
    (let ((groups (make-hash-table))
          (keys '()))
      (for-each
        (lambda ((r :- gen-req))
          (let* ((k (req-prefix-lineage-key r))
                 (cur (hash-get groups k)))
            (if cur
              (hash-put! groups k (cons r cur))
              (begin
                (set! keys (cons k keys))
                (hash-put! groups k (list r))))))
        cands)
      ;; Build `(count . rev-members)` buckets and sort descending by bucket size
      ;; (insertion sort; `cands` length <= max_batch <= 128).
      (let* ((buckets
              (map (lambda (k)
                     (let ((ms (reverse (hash-ref groups k))))
                       (cons (length ms) ms)))
                   (reverse keys)))
             (sorted
              (let sort-lp ((xs buckets) (acc '()))
                (if (null? xs)
                  acc
                  (let ((item (car xs)))
                    (sort-lp (cdr xs)
                             (let ins ((ys acc))
                               (cond
                                ((null? ys) (list item))
                                ((fx>= (car item) (caar ys)) (cons item ys))
                                (else (cons (car ys) (ins (cdr ys)))))))))))
             (coalesced
              (let count-lp ((bs sorted) (n 0))
                (if (null? bs)
                  n
                  (count-lp (cdr bs)
                            (if (fx> (caar bs) 1) (fx+ n (caar bs)) n)))))
             (packed (apply append (map cdr sorted))))
        (values packed coalesced)))))

;;; Joint budget-aware cut policy (`ContinuationSchedule.lean`):
;;; Chooses `'keep` vs. `'replay` given configured mode (`"auto"`, `"always-keep"`,
;;; `"always-replay"`), whether the request has a semantic contract, arena slab
;;; headroom, and active batch width.
(def (choose-cut-policy (mode : :string)
                        (has-contract? : :boolean)
                        (arena-blocks : :fixnum)
                        (live-blocks : :fixnum)
                        (active-count : :fixnum))
  => :symbol
  (cond
   ((string=? mode "always-replay") 'replay)
   ((string=? mode "always-keep")   (if has-contract? 'keep 'replay))
   (else
    ;; "auto": retain COW clause cut for contracted requests whenever arena
    ;; headroom keeps >= 2 private slabs per active branch (preventing a retained
    ;; cut from starving paired sibling decode under tight budgets).
    (let* ((free-slabs (fx- arena-blocks live-blocks))
           (reserve-slabs (fxmax 8 (fx* 2 (fxmax 1 active-count)))))
      (if (and has-contract? (fx>= free-slabs reserve-slabs))
        'keep
        'replay)))))

;;; Capture a true SRFI-226 delimited continuation AT the original clause boundary.
;;; The captured continuation `k` closes over the immutable logical cut state
;;; `(ckpt-seq, ckpt-step, ckpt-pos, ckpt-last-tok, ckpt-gen-ids, generation)` and
;;; returns a fresh COW-forked restoration descriptor whenever resumed.
(def (capture-clause-cut-k (ckpt-seq : :foreign)
                           (ckpt-step : :fixnum)
                           (ckpt-pos : :fixnum)
                           (ckpt-last-tok : :fixnum)
                           (ckpt-gen-ids : :list)
                           (generation : :fixnum))
  (with-handler
    (((%eff-clause-extent-cut k _tag)
      ;; Return a reusable multi-shot resumption capability bound to this cut extent.
      (lambda (req-gen)
        (resume-multishot k req-gen)))
     (return: (v) v))
    (let ((resumed-gen (perform %eff-clause-extent-cut 'clause-boundary)))
      ;; Executing inside the captured delimited suffix: fork COW handle for the
      ;; requested recovery generation and return immutable cut restoration bundle.
      (vector (c-kont-seq-fork ckpt-seq)
              ckpt-step
              ckpt-pos
              ckpt-last-tok
              ckpt-gen-ids
              generation
              resumed-gen))))

;;; Resume an extent-captured clause continuation for a new recovery generation.
(def (resume-clause-cut-k (cut-k : :procedure) (next-gen : :fixnum))
  (cut-k next-gen))
