;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme Executable Reference Oracles for Zero-Copy Container Bounds,
;;; Cross-Backend COW Lineage Clustering & CUDA Lineage-GQA DAG Gating
;;; (`models/oracles/container-and-lineage-oracles.ss`):
;;;   Typed AOT module (zero `Any`/`:t`) compiling both under
;;;   Yuanxu typed-module mounts and AOT Actor-Fanout `kontinuum-serve`.

(export +st-max-header-bytes+
        +lineage-min-shared-blks+
        +cuda-lin-gqa-smem-cow4+
        +cuda-lin-gqa-smem-cow8+
        oracle-st-header-bounds-valid?
        oracle-st-safe-shard-filename?
        oracle-gguf-cursor-can-advance?
        oracle-gguf-align-data-offset
        oracle-lineage-row-full-blocks
        oracle-lineage-lcp-blocks
        oracle-lineage-cluster-plan
        oracle-cuda-lineage-gqa-allowed?)

(def +st-max-header-bytes+ 67108864) ;; 64 MiB
(def +lineage-min-shared-blks+ 4)
(def +cuda-lin-gqa-smem-cow4+ 5184)
(def +cuda-lin-gqa-smem-cow8+ 6272)

(def (oracle-st-header-bounds-valid? (hdr-len : :integer) (file-size : :integer))
  => :boolean
  (and (>= file-size 16)
       (> hdr-len 0)
       (<= hdr-len +st-max-header-bytes+)
       (<= hdr-len (- file-size 8))))

(def (oracle-st-safe-shard-filename? (fname : :string))
  => :boolean
  (let ((n (string-length fname)))
    (and (> n 0)
         (< n 250)
         (not (char=? (string-ref fname 0) #\.))
         (let lp ((i 0))
           (if (fx= i n)
             #t
             (let* ((ch (string-ref fname i))
                    (code (char->integer ch)))
               (cond
                ((or (fx< code #x20) (fx= code #x7f)) #f)
                ((or (char=? ch #\/) (char=? ch #\\)) #f)
                ((and (char=? ch #\.)
                      (fx< (fx+ i 1) n)
                      (char=? (string-ref fname (fx+ i 1)) #\.)) #f)
                (else (lp (fx+ i 1))))))))))

(def (oracle-gguf-cursor-can-advance? (pos : :integer) (size : :integer) (need : :integer))
  => :boolean
  (and (>= pos 0)
       (>= size 0)
       (>= need 0)
       (<= pos size)
       (<= need (- size pos))))

;; Returns aligned offset (>= 0) on success, or -1 on fail-closed rejection.
(def (oracle-gguf-align-data-offset (pos : :integer) (alignment : :integer) (file-size : :integer))
  => :integer
  (if (or (< pos 0) (< file-size 0) (> pos file-size)
          (< alignment 1) (> alignment 4096)
          (not (= (bitwise-and alignment (- alignment 1)) 0)))
    -1
    (let* ((rem (modulo pos alignment))
           (pad (if (= rem 0) 0 (- alignment rem))))
      (if (> pad (- file-size pos))
        -1
        (+ pos pad)))))

(def (oracle-lineage-row-full-blocks (pos : :fixnum) (max-blks : :fixnum) (tpb : :fixnum))
  => :fixnum
  (if (or (fx<= tpb 0) (fx<= max-blks 0) (fx< pos 0))
    0
    (let ((full (fxquotient (fx+ pos 1) tpb)))
      (if (fx> full max-blks) max-blks full))))

(def (oracle-lineage-lcp-blocks (pt : :s32vector)
                                (pos-vec : :u32vector)
                                (a : :fixnum)
                                (b : :fixnum)
                                (max-blks : :fixnum)
                                (tpb : :fixnum))
  => :fixnum
  (let ((n-pos (u32vector-length pos-vec))
        (n-pt  (s32vector-length pt)))
    (if (or (fx< a 0) (fx< b 0) (fx>= a n-pos) (fx>= b n-pos)
            (fx<= max-blks 0) (fx<= tpb 0)
            (fx> (fx* (fx+ (fxmax a b) 1) max-blks) n-pt))
      0
      (let* ((fa (oracle-lineage-row-full-blocks (u32vector-ref pos-vec a) max-blks tpb))
             (fb (oracle-lineage-row-full-blocks (u32vector-ref pos-vec b) max-blks tpb))
             (lim (if (fx< fa fb) fa fb))
             (oa (fx* a max-blks))
             (ob (fx* b max-blks)))
        (let lp ((k 0))
          (if (fx>= k lim)
            k
            (let ((ba (s32vector-ref pt (fx+ oa k)))
                  (bb (s32vector-ref pt (fx+ ob k))))
              (if (and (fx>= ba 0) (fx= ba bb))
                (lp (fx+ k 1))
                k))))))))

(def (%lineage-cmp-rows (pt : :s32vector)
                        (pos-vec : :u32vector)
                        (a : :fixnum)
                        (b : :fixnum)
                        (max-blks : :fixnum)
                        (tpb : :fixnum))
  => :fixnum
  (let* ((fa (oracle-lineage-row-full-blocks (u32vector-ref pos-vec a) max-blks tpb))
         (fb (oracle-lineage-row-full-blocks (u32vector-ref pos-vec b) max-blks tpb))
         (lim (if (fx< fa fb) fa fb))
         (oa (fx* a max-blks))
         (ob (fx* b max-blks)))
    (let lp ((k 0))
      (if (fx>= k lim)
        (cond
         ((fx> fa fb) -1)
         ((fx< fa fb) 1)
         ((fx< a b) -1)
         ((fx> a b) 1)
         (else 0))
        (let ((ba (s32vector-ref pt (fx+ oa k)))
              (bb (s32vector-ref pt (fx+ ob k))))
          (cond
           ((fx< ba bb) -1)
           ((fx> ba bb) 1)
           (else (lp (fx+ k 1)))))))))

;; Pure-Scheme executable reference oracle matching `kont_lineage_build_plan_flat`.
;; Returns `(values active? tg-rows n-groups slabs-saved rows-vec sh-vec)`.
(def (oracle-lineage-cluster-plan (pt : :s32vector)
                                  (pos-vec : :u32vector)
                                  (B : :fixnum)
                                  (max-blks : :fixnum)
                                  (tpb : :fixnum))
  (if (or (fx< B 2) (fx> B 256) (fx<= max-blks 0) (not (fx= tpb 16))
          (fx> B (u32vector-length pos-vec))
          (fx> (fx* B max-blks) (s32vector-length pt)))
    (values #f 0 0 0 '#() '#())
    (let ((sorted (make-vector B 0)))
      (let lp ((i 0))
        (when (fx< i B)
          (vector-set! sorted i i)
          (lp (fx+ i 1))))
      ;; Insertion sort identical to C11 `kont_lineage_build_plan_flat`.
      (let lp ((i 1))
        (when (fx< i B)
          (let ((key (vector-ref sorted i)))
            (let ilp ((j i))
              (if (and (fx> j 0)
                       (fx< (%lineage-cmp-rows pt pos-vec key (vector-ref sorted (fx- j 1)) max-blks tpb) 0))
                (begin
                  (vector-set! sorted j (vector-ref sorted (fx- j 1)))
                  (ilp (fx- j 1)))
                (vector-set! sorted j key))))
          (lp (fx+ i 1))))
      ;; Partition into pure-lineage clusters (LCP >= 4 blocks).
      (let ((clusters '())
            (max-cl 0))
        (let clp ((i 0))
          (when (fx< i B)
            (let jlp ((j (fx+ i 1)))
              (if (and (fx< j B)
                       (fx>= (oracle-lineage-lcp-blocks pt pos-vec
                                                        (vector-ref sorted i)
                                                        (vector-ref sorted j)
                                                        max-blks tpb)
                             +lineage-min-shared-blks+))
                (jlp (fx+ j 1))
                (let ((len (fx- j i)))
                  (set! clusters (cons (cons i len) clusters))
                  (when (fx> len max-cl) (set! max-cl len))
                  (clp j))))))
        (let* ((ordered-cl (reverse clusters))
               (tg-rows (if (fx<= max-cl 4) 4 8))
               (rows-acc '())
               (sh-acc '())
               (n-groups 0)
               (saved 0)
               (active? #f))
          (let glp ((cs ordered-cl))
            (if (null? cs)
              (let* ((rows-v (list->vector (reverse rows-acc)))
                     (sh-v (list->vector (reverse sh-acc))))
                (values active? tg-rows n-groups saved rows-v sh-v))
              (let ((c-pos (caar cs))
                    (c-rem (cdar cs)))
                (let rlp ((pos c-pos) (rem c-rem))
                  (cond
                   ((fx<= rem 0) (glp (cdr cs)))
                   ((fx>= n-groups 64)
                    (values #f 0 0 0 '#() '#()))
                   (else
                    (let* ((cnt (if (fx< rem tg-rows) rem tg-rows))
                           (sh (if (fx< cnt 2)
                                 0
                                 (let slp ((k 2)
                                           (acc (oracle-lineage-lcp-blocks
                                                  pt pos-vec
                                                  (vector-ref sorted pos)
                                                  (vector-ref sorted (fx+ pos 1))
                                                  max-blks tpb)))
                                   (if (or (fx>= k cnt) (fx= acc 0))
                                     acc
                                     (let ((lcp (oracle-lineage-lcp-blocks
                                                  pt pos-vec
                                                  (vector-ref sorted pos)
                                                  (vector-ref sorted (fx+ pos k))
                                                  max-blks tpb)))
                                       (slp (fx+ k 1) (if (fx< lcp acc) lcp acc))))))))
                      (let klp ((k 0))
                        (when (fx< k tg-rows)
                          (set! rows-acc
                            (cons (if (fx< k cnt) (vector-ref sorted (fx+ pos k)) #xffffffff)
                                  rows-acc))
                          (klp (fx+ k 1))))
                      (set! sh-acc (cons sh sh-acc))
                      (when (and (fx>= cnt 2) (fx>= sh +lineage-min-shared-blks+))
                        (set! saved (+ saved (* (fx- cnt 1) sh)))
                        (set! active? #t))
                      (set! n-groups (fx+ n-groups 1))
                      (rlp (fx+ pos cnt) (fx- rem cnt))))))))))))))

(def (oracle-cuda-lineage-gqa-allowed? (flags : :integer) (batch-size : :fixnum))
  => :boolean
  (and (>= flags 0)
       (not (= (bitwise-and flags 16777216) 0))
       (fx>= batch-size 2)
       (fx<= batch-size 256)))
