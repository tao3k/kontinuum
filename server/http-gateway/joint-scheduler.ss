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
        "../../kernel/tile-schedule/online-solver.ss"
        "./serve-types.ss")

(export pack-decode-candidates
        choose-cut-plan
        choose-cut-policy
        capture-clause-cut-k
        resume-clause-cut-k)

(def %eff-clause-extent-cut (make-effect 'kont-serve-clause-extent-cut))

;;; Extract hierarchical physical prefix slab key `(blk0 blk1 blk-deep)` for a
;;; ready request. Requests sharing a root Radix-TTL prefix share `(blk0 blk1)`,
;;; while depth >= 2 children of the same frontier additionally share `blk-deep`
;;; (the deepest COW-cached frontier slab).
(def (req-prefix-lineage-key (req : gen-req))
  (using (r req :- gen-req)
    (let ((nblks (if r.seq (c-kont-seq-block-count r.seq) 0)))
      (if (fx> nblks 0)
        (let* ((b0 (c-kont-seq-block-at r.seq 0))
               (b1 (if (fx> nblks 1) (c-kont-seq-block-at r.seq 1) -1))
               (deep-idx (if (fx> r.ttl-cached 0)
                           (fxquotient (fx- r.ttl-cached 1) 16)
                           0))
               (b-deep (if (and (fx> deep-idx 1) (fx< deep-idx nblks))
                         (c-kont-seq-block-at r.seq deep-idx)
                         -1)))
          (list b0 b1 b-deep))
        '(-1 -1 -1)))))

;;; Group ready decode candidates hierarchically by shared physical prefix lineage:
;;; first by root family `(blk0 . blk1)` (largest root family first), and within
;;; each root family by deepest COW frontier slab `blk-deep` (largest sub-family
;;; first) so contiguous 8-row Split-8 FlashGQA tiles maximize uniform-slab depth
;;; across both depth-1 and depth >= 2 multi-family trees.
(def (pack-decode-candidates (cands : :list) (enabled? : :boolean) (pack-width : :fixnum := 8))
  (if (or (not enabled?) (fx<= pack-width 1) (null? cands) (null? (cdr cands)))
    (values cands 0)
    (let ((root-groups (make-hash-table))
          (root-keys '()))
      (for-each
        (lambda ((r :- gen-req))
          (let* ((k (req-prefix-lineage-key r))
                 (rk (cons (car k) (cadr k)))
                 (sub-tbl (hash-get root-groups rk)))
            (unless sub-tbl
              (set! sub-tbl (make-hash-table))
              (set! root-keys (cons rk root-keys))
              (hash-put! root-groups rk (cons '() sub-tbl)))
            (let* ((entry (hash-ref root-groups rk))
                   (sub-keys (car entry))
                   (tbl (cdr entry))
                   (dk (caddr k))
                   (cur (hash-get tbl dk)))
              (if cur
                (hash-put! tbl dk (cons r cur))
                (begin
                  (set-car! entry (cons dk sub-keys))
                  (hash-put! tbl dk (list r)))))))
        cands)
      (let* ((sort-buckets-desc
              (lambda (buckets)
                (let sort-lp ((xs buckets) (acc '()))
                  (if (null? xs)
                    acc
                    (let ((item (car xs)))
                      (sort-lp (cdr xs)
                               (let ins ((ys acc))
                                 (cond
                                  ((null? ys) (list item))
                                  ((fx>= (car item) (caar ys)) (cons item ys))
                                  (else (cons (car ys) (ins (cdr ys))))))))))))
             (root-buckets
              (map (lambda (rk)
                     (let* ((entry (hash-ref root-groups rk))
                            (sub-keys (reverse (car entry)))
                            (tbl (cdr entry))
                            (sub-buckets
                             (sort-buckets-desc
                               (map (lambda (dk)
                                      (let ((ms (reverse (hash-ref tbl dk))))
                                        (cons (length ms) ms)))
                                    sub-keys)))
                            (members (apply append (map cdr sub-buckets))))
                       (cons (length members) members)))
                   (reverse root-keys)))
             (sorted (sort-buckets-desc root-buckets))
             (coalesced
              (let count-lp ((bs sorted) (n 0))
                (if (null? bs)
                  n
                  (count-lp (cdr bs)
                            (if (fx> (caar bs) 1) (fx+ n (caar bs)) n)))))
             (packed (apply append (map cdr sorted))))
        (values packed coalesced)))))

;;; Joint budget-aware cut solver (`kernel/tile-schedule/online-solver.ss` +
;;; `kernel/tile-schedule/funcs.ss`, mirroring `ContinuationSchedule.lean`):
;;; Evaluates live `('keep, 'replay) x ('serial, 'adaptive-best)` via
;;; `evaluate-layout-trace` using live backend hardware profile, KV arena slab
;;; residency, in-flight orphan slots, and measured prefill/decode latency.
(def (choose-cut-plan (mode : :string)
                      (has-contract? : :boolean)
                      (backend-name : :string)
                      (arena-blocks : :fixnum)
                      (live-blocks : :fixnum)
                      (clause-tokens : :fixnum)
                      (tokens-per-block : :fixnum)
                      (active-count : :fixnum)
                      (inflight-slots : :fixnum)
                      (live-pf-us-per-tok : :integer)
                      (live-dec-us-per-wave : :integer)
                      (prefill-chunk : :fixnum)
                      (pack-width :? :fixnum := #f))
  => online-exec-plan
  (solve-online-cut-plan
    mode has-contract? backend-name arena-blocks live-blocks clause-tokens
    tokens-per-block active-count inflight-slots live-pf-us-per-tok
    live-dec-us-per-wave prefill-chunk pack-width))

(def (choose-cut-policy (mode : :string)
                        (has-contract? : :boolean)
                        (arena-blocks : :fixnum)
                        (live-blocks : :fixnum)
                        (active-count : :fixnum))
  => :symbol
  (online-exec-plan-cut-policy
    (choose-cut-plan mode has-contract? "auto" arena-blocks live-blocks
                     32 16 active-count 0 0 0 128 #f)))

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
