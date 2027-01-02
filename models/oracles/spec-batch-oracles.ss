;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Reference Oracles for Coalesced Speculative Batch Packing &
;;; Prefix-Block Merkle LCP Admission (ADR-0046).
;;;
;;; Strictly Typed AOT module compiling identically
;;; into Yuanxu test suites AND AOT Actor-Fanout `kontinuum-serve` (`gsc -O`).

(import (only-in :tao3k/kontinuum/std/ops/hash-ops
                 fnv64-mix-u8 fnv64-mix-string fnv64-u8vector-range)
        (only-in :tao3k/kontinuum/std/ops/byte-codec-ops utf8-decode-cp-at))

(export oracle-spec-batch-pack-wave
        oracle-spec-batch-keep-blks
        oracle-prefix-block-lcp-blocks
        oracle-prefix-scope-salt-u64
        oracle-utf8-decode-cp
        oracle-bpe-greedy-merge
        oracle-st-hdr-bounds-valid?
        oracle-st-shard-filename-safe?
        oracle-gguf-align-up
        oracle-format-fnv64-span-u8
        oracle-plas-step
        oracle-dtype-matrix-bytes
        oracle-mxfp4-shared-exp-safe
        oracle-fwht-block-valid?
        oracle-spec-mask-resolve)

;; Exact 64-bit FNV-1a salt over an ASCII scope string (matches C11
;; `kont_prefix_block_hashes_s32` scope_salt & `server/http-json.ss` domain).
(def (oracle-prefix-scope-salt-u64 (salt : :string)) => :integer
  (:- (fnv64-mix-u8 (fnv64-mix-string 1469598103934665603 salt) 124) :integer))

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
    (if (or (fx<= n 0) (fx> n 64) (fx<= max-batch 0) (fx<= max-seq-len 0) (fx< draft-stride 0))
      #f
      (let ((row-cap (if (fx< draft-stride 15) draft-stride 15))
            (eff-w (make-vector n 0))
            (row-off (make-vector n 0)))
        (let lp ((r 0) (total 0))
          (if (fx>= r n)
            (vector eff-w row-off total)
            (let ((req (vector-ref reqs r)))
              (if (not (and (vector? req) (fx>= (vector-length req) 4)
                            (fixnum? (vector-ref req 0))
                            (fixnum? (vector-ref req 1))))
                #f
                (let* ((cur-pos (vector-ref req 0))
                       (req-w   (vector-ref req 1))
                       (unsat?  (vector-ref req 2))
                       (null-d? (vector-ref req 3)))
                  (cond
                   ((or (fx< cur-pos 0) (fx>= cur-pos max-seq-len) (fx< req-w 0))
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
                               (w0 (if null-d? 0 req-w))
                               (w1 (fxmin w0 row-cap))
                               (w2 (fxmin w1 max-seq-w))
                               (w3 (fxmin w2 avail-w)))
                          (vector-set! eff-w r w3)
                          (vector-set! row-off r total)
                          (lp (fx+ r 1) (fx+ total (fx+ 1 w3)))))))))))))))))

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

;; Exact pure-Scheme UTF-8 decoder oracle matching `kont_bpe_decode_utf8_cp`
;; (`csrc/tokenizers/hf_bpe_loader.c`, ADR-0047): validates every continuation
;; byte `(b & 0xC0) == 0x80` and fails closed on empty input or truncated/bad
;; sequences by advancing 1 raw byte. Returns `(values cp consumed)`.
(def (oracle-utf8-decode-cp (bytes : :u8vector) (len : :fixnum))
  (utf8-decode-cp-at bytes len))

;; Exact pure-Scheme greedy rank-ordered BPE merge oracle matching
;; `bpe_encode_chunk` (`csrc/tokenizers/hf_bpe_encode.c`, ADR-0047):
;; `merge-rules` is a list of `(a b rank merged)` 4-tuples. Repeatedly merges
;; the leftmost adjacent pair with strictly lowest rank until no merge applies.
(def (oracle-bpe-greedy-merge (ids-list : :list) (merge-rules : :list)) => :list
  (for-each
    (lambda (id)
      (unless (fixnum? id)
        (error "oracle-bpe-greedy-merge: token id must be fixnum" id)))
    ids-list)
  (for-each
    (lambda (rule)
      (unless (and (list? rule) (fx= (length rule) 4)
                   (fixnum? (car rule))
                   (fixnum? (cadr rule))
                   (fixnum? (caddr rule))
                   (fx>= (caddr rule) 0)
                   (fixnum? (cadddr rule)))
        (error "oracle-bpe-greedy-merge: invalid merge rule" rule)))
    merge-rules)
  (let ((lookup-merge
         (lambda (a b)
           (let lp ((rs merge-rules))
             (cond
              ((null? rs) #f)
              ((and (fx= (car (car rs)) a) (fx= (cadr (car rs)) b))
               (cddr (car rs)))
              (else (lp (cdr rs))))))))
    (let outer ((cur ids-list))
      (if (or (null? cur) (null? (cdr cur)))
        cur
        (let find-best ((xs cur) (pos 0) (best-pos -1) (best-rank -1) (best-m 0))
          (if (or (null? xs) (null? (cdr xs)))
            (if (fx< best-pos 0)
              cur
              (let rebuild ((ys cur) (i 0) (acc '()))
                (cond
                 ((null? ys) (outer (reverse acc)))
                 ((fx= i best-pos)
                  (rebuild (cddr ys) (fx+ i 2) (cons best-m acc)))
                 (else
                  (rebuild (cdr ys) (fx+ i 1) (cons (car ys) acc))))))
            (let ((hit (lookup-merge (car xs) (cadr xs))))
              (if (and hit (or (fx< best-pos 0) (fx< (car hit) best-rank)))
                (find-best (cdr xs) (fx+ pos 1) pos (car hit) (cadr hit))
                (find-best (cdr xs) (fx+ pos 1) best-pos best-rank best-m)))))))))

;; Exact pure-Scheme Safetensors header bounds oracle (`kont_st_hdr_bounds_valid`,
;; ADR-0048): enforces `file-size >= 16`, `1 <= hdr-len <= max-hdr`, and
;; overflow-proof `hdr-len <= file-size - 8`.
(def (oracle-st-hdr-bounds-valid? (file-size : :integer)
                                  (hdr-len : :integer)
                                  (max-hdr : :integer)) => :boolean
  (and (>= file-size 16)
       (> hdr-len 0)
       (<= hdr-len max-hdr)
       (<= hdr-len (- file-size 8))))

;; Exact pure-Scheme Safetensors shard filename traversal guard
;; (`kont_st_shard_filename_safe`, ADR-0048): rejects empty, leading `.`,
;; `/`, `\`, `..`, or `len >= 250`.
(def (oracle-st-shard-filename-safe? (fname : :string)) => :boolean
  (let ((n (string-length fname)))
    (if (or (fx<= n 0) (fx>= n 250) (char=? (string-ref fname 0) #\.))
      #f
      (let lp ((i 0))
        (if (fx>= i n)
          #t
          (let* ((ch (string-ref fname i))
                 (code (char->integer ch)))
            (cond
             ((or (fx< code 32) (fx= code 127)
                  (char=? ch #\/) (char=? ch #\\) (char=? ch #\:))
              #f)
             ((and (char=? ch #\.)
                   (fx< (fx+ i 1) n)
                   (char=? (string-ref fname (fx+ i 1)) #\.))
              #f)
             (else (lp (fx+ i 1))))))))))

;; Exact pure-Scheme GGUF power-of-two `data_off` align-up oracle
;; (`kont_gguf_align_up_checked`, ADR-0048): returns aligned offset or `-1`.
(def (oracle-gguf-align-up (pos : :integer)
                           (alignment : :integer)
                           (file-size : :integer)) => :integer
  (if (or (<= alignment 0)
          (> alignment 4096)
          (not (= (bitwise-and alignment (- alignment 1)) 0))
          (< pos 0)
          (< file-size 0))
    -1
    (let* ((rem (- alignment 1))
           (aligned (bitwise-and (+ pos rem) (bitwise-not rem))))
      (if (or (> aligned file-size) (> aligned #x7fffffffffffffff))
        -1
        aligned))))

;; Exact pure-Scheme 64-bit FNV-1a span integrity oracle
;; (`kont_format_fnv64_span`, ADR-0048): returns `0` on OOB, nonzero FNV-64 on valid span.
(def (oracle-format-fnv64-span-u8 (buf : :u8vector)
                                  (off : :integer)
                                  (len : :integer)) => :integer
  (let ((blen (u8vector-length buf)))
    (if (or (< off 0) (< len 0) (> off blen) (> len (- blen off)))
      0
      (let ((h (fnv64-u8vector-range buf off (+ off len))))
        (if (= h 0) 1 (:- h :integer))))))

;; Exact pure-Scheme Autellix PLAS / FIFO scheduler oracle (`kont_plas_step` &
;; `kont_plas_step_arrays`, ADR-0049):
;; `progs` is a vector of `#(active? prog-id attained remaining arrival)`.
;; Enforces strict deterministic lexicographic priority `(attained, arrival, prog-id)`
;; under PLAS (or `(arrival, prog-id)` under FIFO), saturating `attained` at `UINT32_MAX`,
;; unique selection per step, and exact `remaining` conservation.
;; Returns `(values picked-prog-ids-list next-progs-vec)`.
(def (oracle-plas-step (progs : :vector)
                       (token-budget : :fixnum)
                       (use-plas? : :boolean))
  (unless (fx>= token-budget 0)
    (error "oracle-plas-step: token-budget must be non-negative" token-budget))
  (let* ((n (vector-length progs))
         (eff-budget (fxmin token-budget n))
         (next (make-vector n #f))
         (chosen (make-vector n #f))
         (better?
          (lambda (a b)
            (let ((att-a (vector-ref a 2)) (arr-a (vector-ref a 4)) (id-a (vector-ref a 1))
                  (att-b (vector-ref b 2)) (arr-b (vector-ref b 4)) (id-b (vector-ref b 1)))
              (if use-plas?
                (cond
                 ((not (= att-a att-b)) (< att-a att-b))
                 ((not (= arr-a arr-b)) (< arr-a arr-b))
                 (else (< id-a id-b)))
                (if (not (= arr-a arr-b)) (< arr-a arr-b) (< id-a id-b)))))))
    (let cp ((i 0))
      (when (fx< i n)
        (let ((e (vector-ref progs i)))
          (unless (and (vector? e) (fx= (vector-length e) 5)
                       (integer? (vector-ref e 1))
                       (integer? (vector-ref e 2)) (>= (vector-ref e 2) 0)
                       (integer? (vector-ref e 3)) (>= (vector-ref e 3) 0)
                       (integer? (vector-ref e 4)) (>= (vector-ref e 4) 0))
            (error "oracle-plas-step: malformed program descriptor" i e))
          (vector-set! next i
            (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2)
                    (vector-ref e 3) (vector-ref e 4))))
        (cp (fx+ i 1))))
    (let slp ((slot 0) (picked '()))
      (if (fx>= slot eff-budget)
        (values (reverse picked) next)
        (let find ((i 0) (best -1))
          (if (fx>= i n)
            (if (fx< best 0)
              (values (reverse picked) next)
              (let* ((e (vector-ref next best))
                     (att (vector-ref e 2))
                     (rem (vector-ref e 3))
                     (n-att (if (< att #xffffffff) (+ att 1) #xffffffff))
                     (n-rem (- rem 1)))
                (vector-set! chosen best #t)
                (vector-set! e 2 n-att)
                (vector-set! e 3 n-rem)
                (when (= n-rem 0) (vector-set! e 0 #f))
                (slp (fx+ slot 1) (cons (vector-ref e 1) picked))))
            (let ((e (vector-ref next i)))
              (if (and (vector-ref e 0)
                       (> (vector-ref e 3) 0)
                       (not (vector-ref chosen i))
                       (or (fx< best 0)
                           (better? e (vector-ref next best))))
                (find (fx+ i 1) i)
                (find (fx+ i 1) best)))))))))

;; Exact pure-Scheme 12-dtype matrix byte-size oracle matching
;; `kont_dtype_matrix_bytes` / `kont_dtype_matrix_bytes_u64`
;; (`csrc/core/dtype_traits.c` + `csrc/core/kont_internal.h`, ADR-0050).
;; Returns `0` fail-closed on invalid dtype, zero dims, misaligned `cols`, or
;; 64-bit overflow (`> 2^64 - 1`).
(def (oracle-dtype-matrix-bytes (dtype-int : :fixnum)
                                (rows : :integer)
                                (cols : :integer)) => :integer
  (let ((max-u64 #xffffffffffffffff))
    (if (or (<= rows 0) (<= cols 0) (< dtype-int 0) (>= dtype-int 12))
      0
      (if (fx= dtype-int 2)
        ;; Q4_0 split-SoA: align16(rows * (cols / 2)) + rows * (cols / 32) * 2
        (if (not (= (remainder cols 32) 0))
          0
          (let* ((raw-qs (* rows (quotient cols 2)))
                 (qs-aligned (bitwise-and (+ raw-qs 15) (bitwise-not 15)))
                 (scales (* rows (quotient cols 32) 2))
                 (total (+ qs-aligned scales)))
            (if (> total max-u64) 0 total)))
        (let-values (((be bb)
                      (case dtype-int
                        ((0)  (values 1 4))     ;; F32
                        ((1)  (values 1 2))     ;; F16
                        ((3)  (values 1 2))     ;; BF16
                        ((4)  (values 1 1))     ;; FP8_E4M3
                        ((5)  (values 1 1))     ;; FP8_E5M2
                        ((6)  (values 32 34))   ;; Q8_0
                        ((7)  (values 256 144)) ;; Q4_K_M
                        ((8)  (values 256 210)) ;; Q6_K
                        ((9)  (values 128 72))  ;; AWQ_INT4
                        ((10) (values 32 17))   ;; MXFP4
                        ((11) (values 128 28))  ;; PTQ1_0
                        (else (values 0 0)))))
          (if (or (fx= be 0) (not (= (remainder cols be) 0)))
            0
            (let ((total (* rows (quotient cols be) bb)))
              (if (> total max-u64) 0 total))))))))

;; Exact pure-Scheme OCP MXFP4 E8M0 shared-exponent oracle matching
;; `kont_quantize_f32_to_mxfp4_block` (ADR-0050): guards subnormal underflow
;; (`amax / 6.0 <= 0.0`) so the biased E8M0 exponent code always lies in `[0..252]`.
(def (oracle-mxfp4-shared-exp-safe (amax : :real)) => :fixnum
  (let ((a (exact->inexact amax)))
    (cond
     ((or (not (finite? a)) (<= a 0.0)) 127)
     (else
      (let ((ratio (/ a 6.0)))
        (if (or (not (finite? ratio)) (<= ratio 0.0))
          0
          (let* ((sh (inexact->exact (ceiling (/ (log ratio) (log 2.0)))))
                 (clamped (max -127 (min 125 sh))))
            (+ clamped 127))))))))

;; Exact pure-Scheme FWHT block-size guard oracle matching `kont_fwht_f32`
;; (`csrc/core/dtype_traits.c`, ADR-0050): `width > 0`, `1 <= block <= 2^20`,
;; power of two, and `width % block == 0`.
(def (oracle-fwht-block-valid? (width : :integer)
                               (block : :integer)) => :boolean
  (and (> width 0)
       (> block 0)
       (<= block (arithmetic-shift 1 20))
       (= (bitwise-and block (- block 1)) 0)
       (= (remainder width block) 0)))

;; Unified 4-state speculative mask resolution contract (ADR-0051) shared by
;; BOTH `csrc/core/spec_batch.c` AND `server/fanout-spec-verify.ss`:
;;   - `'unconstrained`: no DFA and no `base-mask`
;;   - `'mask-failed`:   active DFA enabled (`has-dfa?`), yet `tok`/state/lookup
;;                       or `bitset_create` intersection failed (fail-closed!)
;;   - `'unsat`:         effective mask materialized with `popcount == 0`
;;   - `'ready`:         effective mask materialized with `popcount > 0`
(def (oracle-spec-mask-resolve (has-dfa? : :boolean)
                               (dfa-ok? : :boolean)
                               (has-base? : :boolean)
                               (inter-ok? : :boolean)
                               (popcount : :fixnum)) => :symbol
  (cond
   ((and has-dfa? (not dfa-ok?)) 'mask-failed)
   ((and has-dfa? has-base? (not inter-ok?)) 'mask-failed)
   ((and (not has-dfa?) (not has-base?)) 'unconstrained)
   ((fx<= popcount 0) 'unsat)
   (else 'ready)))
