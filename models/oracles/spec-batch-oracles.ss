;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Reference Oracles for Coalesced Speculative Batch Packing &
;;; Prefix-Block Merkle LCP Admission (ADR-0046).
;;;
;;; Strictly ZERO `:clan/poo` dependency so this module compiles identically
;;; into Yuanxu test suites AND AOT True-SMP `kontinuum-serve` (`gsc -O`).

(export oracle-spec-batch-pack-wave
        oracle-spec-batch-keep-blks
        oracle-prefix-block-lcp-blocks
        oracle-prefix-scope-salt-u64)

;; Exact 64-bit FNV-1a salt over an ASCII scope string (matches C11
;; `kont_prefix_block_hashes_s32` scope_salt & `server/http-json.ss` domain).
(def (oracle-prefix-scope-salt-u64 (salt : :string)) => :integer
  (let ((n (string-length salt))
        (mask64 #xffffffffffffffff))
    (let lp ((i 0) (h 1469598103934665603))
      (if (fx>= i n)
        (bitwise-and (* (bitwise-xor h 124) 1099511628211) mask64)
        (lp (fx+ i 1)
            (bitwise-and (* (bitwise-xor h (char->integer (string-ref salt i)))
                            1099511628211)
                         mask64))))))

;; Exact pure-Scheme oracle for `spec_batch_verify_core` Pass 1 (`csrc/core/spec_batch.c`):
;; Given:
;;   - `reqs`: vector of `(vector cur-pos req-w unsat? null-drafts?)`
;;   - `max-batch`: `bc->max_batch`
;;   - `max-seq-len`: `bc->max_seq_len`
;;   - `draft-stride`: `draft_stride` (clamped by `row-cap = min(draft-stride, 15)`)
;; Returns either `#f` (fail-closed rejection) or `(vector eff-w-vec row-off-vec total-rows)`.
(def (oracle-spec-batch-pack-wave (reqs : :vector)
                                  (max-batch : :fixnum)
                                  (max-seq-len : :fixnum)
                                  (draft-stride : :fixnum))
  (let ((n (vector-length reqs)))
    (if (or (fx<= n 0) (fx> n 64) (fx<= max-batch 0) (fx<= max-seq-len 0))
      #f
      (let ((row-cap (if (fx< draft-stride 15) (fxmax 0 draft-stride) 15))
            (eff-w (make-vector n 0))
            (row-off (make-vector n 0)))
        (let lp ((r 0) (total 0))
          (if (fx>= r n)
            (vector eff-w row-off total)
            (let* ((req (vector-ref reqs r))
                   (cur-pos (vector-ref req 0))
                   (req-w   (vector-ref req 1))
                   (unsat?  (vector-ref req 2))
                   (null-d? (vector-ref req 3)))
              (cond
               ((or (fx< cur-pos 0) (fx>= cur-pos max-seq-len))
                #f)
               (unsat?
                (vector-set! eff-w r 0)
                (vector-set! row-off r 0)
                (lp (fx+ r 1) total))
               (else
                (let* ((rest (fx- (fx- n 1) r))
                       (min-needed (fx+ total (fx+ 1 rest))))
                  (if (fx> min-needed max-batch)
                    #f
                    (let* ((avail-w (fx- max-batch min-needed))
                           (max-seq-w (fx- (fx- max-seq-len 1) cur-pos))
                           (w0 (if null-d? 0 (fxmax 0 req-w)))
                           (w1 (fxmin w0 row-cap))
                           (w2 (fxmin w1 max-seq-w))
                           (w3 (fxmin w2 avail-w)))
                      (vector-set! eff-w r w3)
                      (vector-set! row-off r total)
                      (lp (fx+ r 1) (fx+ total (fx+ 1 w3)))))))))))))))

;; Exact 64-bit safe `keep_blks = ceil((cur_pos + accepted) / tpb)` oracle
;; matching `csrc/core/spec_batch.c:317-318`.
(def (oracle-spec-batch-keep-blks (cur-pos : :integer)
                                  (accepted : :integer)
                                  (tpb : :integer)) => :integer
  (if (or (< cur-pos 0) (<= accepted 0) (<= tpb 0))
    0
    (quotient (+ cur-pos accepted (- tpb 1)) tpb)))

;; Exact Longest-Common-Prefix block match over chained 64-bit FNV-1a Merkle
;; block hash vectors: stops strictly at the first divergent block `k`.
(def (oracle-prefix-block-lcp-blocks (cached-hashes : :vector)
                                     (req-hashes : :vector)) => :fixnum
  (let ((lim (fxmin (vector-length cached-hashes) (vector-length req-hashes))))
    (let lp ((k 0))
      (if (and (fx< k lim)
               (= (vector-ref cached-hashes k) (vector-ref req-hashes k)))
        (lp (fx+ k 1))
        k))))
