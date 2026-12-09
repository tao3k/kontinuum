;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0194 (Wave-11): Zero-FFI Pure-Scheme Layer-Slice Extent Indexer,
;;; Distinct-Page Cold-Tail Calculator & Global-Guarded Evict/Prefetch
;;; Span Planner (`runtime/emmu-kv/layer-slice-extents.ss`).
;;;
;;; Replaces `csrc/core/layer_slice.c` & `csrc/core/layer_slice_bounds.h`
;;; (plus 4 explicit FFI bindings in `csrc/ffi-looped.ss`) with a prototype-
;;; inherited pure-Scheme table matching `ActiveWeightProbe.lean` monotonicity
;;; and minimality. ZERO `csrc/ffi*` imports!

(import (only-in :clan/poo/object .def .o .@ .call)
        (only-in :tao3k/kontinuum/runtime/emmu-kv/lazy-model-extents
                 gguf-index-model-extents))

(export LayerSliceExtentTable.
        build-layer-slice-extents
        layer-extents-cold-tail-bytes
        layer-extents-min-cold-tail-layers
        layer-extents-prefetch-span
        layer-extents-evict-spans
        layer-extents-evict-bytes
        layer-extents-prefetch-bytes)

(def +default-page-size+ 16384)
(def +global-page-tag+   65535)

;; Parse `"blk.<L>."` prefix -> integer layer index `L`, or `#f` for global tensors.
(def (%parse-layer-prefix (name : :string))
  (let ((len (string-length name)))
    (if (or (fx< len 6) (not (string-prefix? "blk." name)))
      #f
      (let lp ((i 4) (acc 0) (digits 0))
        (if (fx>= i len)
          #f
          (let ((ch (string-ref name i)))
            (cond
              ((char=? ch #\.) (if (fx> digits 0) acc #f))
              ((and (char>=? ch #\0) (char<=? ch #\9))
               (lp (fx+ i 1)
                   (fx+ (fx* acc 10) (fx- (char->integer ch) (char->integer #\0)))
                   (fx+ digits 1)))
              (else #f))))))))

(def (%mark-page-dist! page-dist (n-pages : :fixnum) (psz : :fixnum)
                       (file-size : :integer) (off : :integer) (len : :integer)
                       (dist : :fixnum))
  (when (and (> len 0) (>= off 0) (< off file-size))
    (let* ((end (min file-size (+ off len)))
           (pg0 (quotient off psz))
           (pg1 (min n-pages (quotient (+ end (- psz 1)) psz))))
      (let lp ((pg pg0))
        (when (< pg pg1)
          (when (fx> dist (u16vector-ref page-dist pg))
            (u16vector-set! page-dist pg dist))
          (lp (+ pg 1)))))))

;; Outward page-aligned prefetch span clamped inside `[0, file-size]`.
(def (layer-extents-prefetch-span lo hi file-size (psz +default-page-size+))
  (if (or (< psz 4096) (<= file-size 0) (< lo 0) (> hi file-size) (<= hi lo))
    #f
    (let* ((mask (- psz 1))
           (p-lo (max 0 (bitwise-and lo (bitwise-not mask))))
           (p-hi (min file-size (bitwise-and (+ hi mask) (bitwise-not mask)))))
      (if (<= p-hi p-lo) #f (cons p-lo p-hi)))))

;; Global-tensor exclusion + strict inward full-page shrink matching
;; `kont_slice_split_evict_spans` in `layer_slice_bounds.h`.
(def (layer-extents-evict-spans lo hi globals (psz +default-page-size+))
  (if (or (< psz 4096) (<= hi lo))
    '()
    (let* ((mask (- psz 1))
           ;; Iteratively subtract every global interval `[glo . ghi)` from active intervals
           (intervals
            (let glp ((gs globals) (segs (list (cons lo hi))))
              (if (or (null? gs) (null? segs))
                segs
                (let* ((g   (car gs))
                       (glo (car g))
                       (ghi (cdr g)))
                  (glp (cdr gs)
                       (let slp ((ss segs) (acc '()))
                         (if (null? ss)
                           (reverse acc)
                           (let* ((s (car ss)) (a (car s)) (b (cdr s)))
                             (cond
                               ((or (<= ghi a) (>= glo b))
                                (slp (cdr ss) (cons s acc)))
                               ((and (<= glo a) (>= ghi b))
                                (slp (cdr ss) acc))
                               ((and (<= glo a) (< ghi b))
                                (slp (cdr ss) (cons (cons ghi b) acc)))
                               ((and (> glo a) (>= ghi b))
                                (slp (cdr ss) (cons (cons a glo) acc)))
                               (else
                                (slp (cdr ss)
                                     (cons (cons ghi b) (cons (cons a glo) acc))))))))))))))
      ;; Inward full-page shrink on every remaining global-free interval
      (let flp ((ss intervals) (out '()))
        (if (null? ss)
          (reverse out)
          (let* ((s    (car ss))
                 (a    (car s))
                 (b    (cdr s))
                 (p-lo (bitwise-and (+ a mask) (bitwise-not mask)))
                 (p-hi (bitwise-and b (bitwise-not mask))))
            (if (> p-hi p-lo)
              (flp (cdr ss) (cons (cons p-lo p-hi) out))
              (flp (cdr ss) out))))))))

;; Prototype base for layer-slice extent tables (`ActiveWeightProbe.lean` index).
(.def (LayerSliceExtentTable. self)
  path:            ""
  file-size:       0
  page-size:       +default-page-size+
  n-layers:        0
  layer-lo:        '#()
  layer-hi:        '#()
  globals:         '()
  cold-tail-bytes: '#(0)

  .cold-tail-bytes:
   (lambda (tail-layers)
     (let ((nl   (.@ self n-layers))
           (pref (.@ self cold-tail-bytes)))
       (if (or (<= tail-layers 0) (> tail-layers nl) (>= tail-layers (vector-length pref)))
         0
         (vector-ref pref tail-layers))))

  .min-cold-tail-layers:
   (lambda (deficit-bytes max-tail-layers)
     (let* ((nl   (.@ self n-layers))
            (pref (.@ self cold-tail-bytes))
            (lim  (min max-tail-layers (min nl (- (vector-length pref) 1)))))
       (if (or (<= deficit-bytes 0) (<= lim 0))
         0
         (let lp ((d 1))
           (cond
             ((> d lim) 0)
             ((>= (vector-ref pref d) deficit-bytes) d)
             (else (lp (+ d 1))))))))

  .layer-range-span:
   (lambda (ls le)
     (let ((nl  (.@ self n-layers))
           (llo (.@ self layer-lo))
           (lhi (.@ self layer-hi))
           (fsz (.@ self file-size)))
       (if (or (<= nl 0) (<= le ls) (< ls 0) (>= ls nl) (<= fsz 0))
         #f
         (let ((end (min le nl)))
           (let lp ((l ls) (lo fsz) (hi 0))
             (if (>= l end)
               (if (> hi lo) (cons lo hi) #f)
               (let ((a (vector-ref llo l))
                     (b (vector-ref lhi l)))
                 (if (> b a)
                   (lp (+ l 1) (min lo a) (max hi b))
                   (lp (+ l 1) lo hi)))))))))

  .prefetch-span:
   (lambda (ls le)
     (let ((sp (.call self .layer-range-span ls le)))
       (and sp (layer-extents-prefetch-span (car sp) (cdr sp)
                                            (.@ self file-size)
                                            (.@ self page-size)))))

  .evict-spans:
   (lambda (ls le)
     (let ((sp (.call self .layer-range-span ls le)))
       (if sp
         (layer-extents-evict-spans (car sp) (cdr sp)
                                    (.@ self globals)
                                    (.@ self page-size))
         '()))))

;; Build a complete `LayerSliceExtentTable.` from a single- or multi-shard GGUF
;; path/dir and `n-layers` (`RT-70`: sums distinct cold-tail pages across ALL shards).
(def (build-layer-slice-extents fpath (nl : :fixnum) (page-size +default-page-size+))
  (let ((idx (gguf-index-model-extents fpath)))
    (if (or (not idx) (fx<= nl 0))
      #f
      (let* ((fsize   (hash-ref idx "file_size" 0))
             (tensors (hash-ref idx "tensors" #f))
             (shards  (hash-ref idx "shards" #f))
             (psz     (max 4096 page-size))
             (nsh     (if (vector? shards) (vector-length shards) 1))
             (s-offs  (make-vector nsh 0))
             (s-sizes (make-vector nsh fsize)))
        (when (vector? shards)
          (let slp ((i 0 :- :fixnum) (acc 0))
            (when (fx< i nsh)
              (let* ((sz   (vector-ref (vector-ref shards i) 1))
                     (al-s (* (quotient (+ sz (- psz 1)) psz) psz)))
                (vector-set! s-offs i acc)
                (vector-set! s-sizes i sz)
                (slp (fx+ i 1) (+ acc al-s))))))
        (let* ((v-size  (if (and (vector? shards) (fx> nsh 1))
                          (+ (vector-ref s-offs (fx- nsh 1))
                             (vector-ref s-sizes (fx- nsh 1)))
                          fsize))
               (n-pages (quotient (+ v-size (- psz 1)) psz)))
          (if (or (not tensors) (<= v-size 0) (<= n-pages 0) (> n-pages 16777216))
            #f
            (let ((page-dist (make-u16vector n-pages 0))
                  (llo-v     (make-vector nl v-size))
                  (lhi-v     (make-vector nl 0))
                  (globs     '()))
              (hash-for-each
                (lambda (tname info)
                  (let* ((si  (if (>= (vector-length info) 5) (vector-ref info 4) 0))
                         (off (+ (if (fx< si nsh) (vector-ref s-offs si) 0) (vector-ref info 0)))
                         (len (vector-ref info 1)))
                    (when (> len 0)
                      (let ((li (%parse-layer-prefix tname)))
                        (if (and li (fx>= li 0) (fx< li nl))
                          (let ((dist (fx- nl li)))
                            (when (< off (vector-ref llo-v li))
                              (vector-set! llo-v li off))
                            (when (> (+ off len) (vector-ref lhi-v li))
                              (vector-set! lhi-v li (+ off len)))
                            (%mark-page-dist! page-dist n-pages psz v-size off len dist))
                          (begin
                            (set! globs (cons (cons off (+ off len)) globs))
                            (%mark-page-dist! page-dist n-pages psz v-size off len +global-page-tag+)))))))
                tensors)
              ;; Exact distinct-page prefix sums `cold-tail[1..n-layers]` across all shards
              (let ((pref (make-vector (fx+ nl 1) 0)))
                (let plp ((pg 0))
                  (when (< pg n-pages)
                    (let ((d (u16vector-ref page-dist pg)))
                      (when (and (fx>= d 1) (fx<= d nl))
                        (vector-set! pref d (+ (vector-ref pref d) psz))))
                    (plp (+ pg 1))))
                (let slp ((d 1))
                  (when (fx<= d nl)
                    (vector-set! pref d (+ (vector-ref pref d) (vector-ref pref (fx- d 1))))
                    (slp (fx+ d 1))))
                (.o (:: @ LayerSliceExtentTable.)
                    path:            (hash-ref idx "path" fpath)
                    file-size:       v-size
                    page-size:       psz
                    n-layers:        nl
                    layer-lo:        llo-v
                    layer-hi:        lhi-v
                    globals:         globs
                    cold-tail-bytes: pref)))))))))

(def (layer-extents-cold-tail-bytes tbl (tail-layers : :fixnum))
  (if tbl (.call tbl .cold-tail-bytes tail-layers) 0))

(def (layer-extents-min-cold-tail-layers tbl deficit-bytes (max-tail-layers : :fixnum))
  (if tbl (.call tbl .min-cold-tail-layers deficit-bytes max-tail-layers) 0))

(def (layer-extents-prefetch-bytes tbl (ls : :fixnum) (le : :fixnum))
  (let ((sp (and tbl (.call tbl .prefetch-span ls le))))
    (if sp (- (cdr sp) (car sp)) 0)))

(def (layer-extents-evict-bytes tbl (ls : :fixnum) (le : :fixnum))
  (if (not tbl)
    0
    (let lp ((ss (.call tbl .evict-spans ls le)) (tot 0))
      (if (null? ss)
        tot
        (lp (cdr ss) (+ tot (- (cdar ss) (caar ss))))))))
