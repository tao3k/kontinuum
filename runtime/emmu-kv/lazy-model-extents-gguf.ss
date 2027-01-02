;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme GGUF Binary Cursor, Multi-Shard Extent Indexer & Emergent
;;; Physical Floor Calculator (`runtime/emmu-kv/lazy-model-extents-gguf.ss`).
;;;
;;; Extracted from `lazy-model-extents.ss` to maintain clean Vyzo `26.02`
;;; modularity while preserving `100%` export parity on the facade.

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gguf-magic+ gguf-scalar-bytes str-prefix? str-suffix? str-find-sub
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability
                 host-storage-call-with-input-file
                 host-storage-directory-files
                 host-storage-file-exists?
                 host-storage-file-size
                 host-storage-file-type
                 host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability
                 host-port-read-subu8vector!))

(export
  lazy-model-extents-fault-count
  reset-lazy-model-extents-fault-count!
  %lazy-model-extents-record-fault-false!
  %seg-off
  %seg-len
  %seg-path
  %segs-total-bytes
  gguf-index-model-extents
  %build-gguf-slot-extents
  lazy-model-physical-floor-report)

(declare (block) (standard-bindings) (extended-bindings))

(def *lazy-model-extents-fault-count* (make-atomic-fxbox 0))

(def (lazy-model-extents-fault-count) => :fixnum
  (atomic-fxbox-ref *lazy-model-extents-fault-count* (memory-order acquire)))

(def (reset-lazy-model-extents-fault-count!) => :void
  (atomic-fxbox-set! *lazy-model-extents-fault-count* 0 (memory-order release))
  (void))

(def (%lazy-model-extents-record-fault-false! _e) => :boolean
  (atomic-fxbox-fetch-add! *lazy-model-extents-fault-count* 1 (memory-order relaxed))
  #f)

;; Explicit-cursor binary reader `(vector port pos file-size scratch8)` so Gambit
;; port buffering never desynchronizes byte offsets, delegating LE decoding to `Std.Ops`.
(def (%rdr-make ip fsize) (vector ip 0 fsize (make-u8vector 8 0)))
(def (%rdr-pos r) (vector-ref r 1))

(def (%read-n! r n)
  (let ((pos (vector-ref r 1)) (lim (vector-ref r 2)) (tmp (vector-ref r 3)))
    (when (> (+ pos n) lim) (error "gguf-eof"))
    (let ((got (host-port-read-subu8vector! tmp 0 n (vector-ref r 0))))
      (when (< got n) (error "gguf-eof"))
      (vector-set! r 1 (+ pos n))
      tmp)))

(def (%read-u16-le r) (u8-ref-u16-le (%read-n! r 2) 0))
(def (%read-u32-le r) (u8-ref-u32-le (%read-n! r 4) 0))
(def (%read-u64-le r) (u8-ref-u64-le (%read-n! r 8) 0))

(def (%skip-bytes! r n)
  (when (> n 0)
    (let* ((pos  (vector-ref r 1))
           (lim  (vector-ref r 2))
           (next (+ pos n)))
      (when (> next lim) (error "gguf-eof"))
      (input-port-byte-position (vector-ref r 0) next)
      (vector-set! r 1 next))))

(def (%read-gguf-str r)
  (let ((len (%read-u64-le r)))
    (cond
      ((<= len 0) "")
      ((> len 65536)
       (%skip-bytes! r len)
       "")
      (else
       (let* ((pos (vector-ref r 1))
              (lim (vector-ref r 2))
              (buf (make-u8vector len 0)))
         (when (> (+ pos len) lim) (error "gguf-eof"))
         (let ((got (host-port-read-subu8vector! buf 0 len (vector-ref r 0))))
           (when (< got len) (error "gguf-eof"))
           (vector-set! r 1 (+ pos len))
           (bytes->string buf)))))))

(def (%skip-gguf-val! r vtype)
  (let ((sb (gguf-scalar-bytes vtype)))
    (cond
      ((fx> sb 0) (%skip-bytes! r sb))
      ((fx= vtype 8) (%skip-bytes! r (%read-u64-le r)))
      ((fx= vtype 9)
       (let* ((et  (%read-u32-le r))
              (cnt (%read-u64-le r))
              (rem (- (vector-ref r 2) (vector-ref r 1)))
              (esb (gguf-scalar-bytes et)))
         (when (> cnt rem) (error "gguf-bad-array"))
         (if (fx> esb 0)
           (%skip-bytes! r (* cnt esb))
           (let lp ((i 0))
             (when (< i cnt)
               (%skip-gguf-val! r et)
               (lp (+ i 1)))))))
      (else (error "gguf-bad-vtype")))))

;; Exact zero-alloc GGML tensor byte length from `(ggml-type n-elems)`.
(def (%ggml-blk-bytes (be : :fixnum) (bb : :fixnum) n-elems)
  (* (quotient (+ n-elems (fx- be 1)) be) bb))

(def (%ggml-tensor-bytes (gtype : :fixnum) n-elems)
  (if (<= n-elems 0) 0
    (case gtype
      ((0) (%ggml-blk-bytes 1 4 n-elems))       ((1 30) (%ggml-blk-bytes 1 2 n-elems))
      ((2 20) (%ggml-blk-bytes 32 18 n-elems))  ((3) (%ggml-blk-bytes 32 20 n-elems))
      ((6) (%ggml-blk-bytes 32 22 n-elems))     ((7) (%ggml-blk-bytes 32 24 n-elems))
      ((8) (%ggml-blk-bytes 32 34 n-elems))     ((9) (%ggml-blk-bytes 32 36 n-elems))
      ((10) (%ggml-blk-bytes 256 84 n-elems))   ((11 18 21) (%ggml-blk-bytes 256 110 n-elems))
      ((12) (%ggml-blk-bytes 256 144 n-elems))  ((13) (%ggml-blk-bytes 256 176 n-elems))
      ((14) (%ggml-blk-bytes 256 210 n-elems))  ((15) (%ggml-blk-bytes 256 292 n-elems))
      ((16) (%ggml-blk-bytes 256 66 n-elems))   ((17) (%ggml-blk-bytes 256 74 n-elems))
      ((19) (%ggml-blk-bytes 256 54 n-elems))   ((22) (%ggml-blk-bytes 256 82 n-elems))
      ((23) (%ggml-blk-bytes 256 136 n-elems))  ((29) (%ggml-blk-bytes 256 56 n-elems))
      ((143) (%ggml-blk-bytes 128 28 n-elems))  (else (%ggml-blk-bytes 1 4 n-elems)))))

(def (%align-up x align)
  (let ((a (max 1 align)))
    (* (quotient (+ x (- a 1)) a) a)))

(def (%str-suffix? s sfx) (str-suffix? sfx s))
(def (%str-prefix? s pfx) (str-prefix? pfx s))

(def (%pad5 (n : :fixnum))
  (let* ((s (number->string n))
         (p (fxmax 0 (fx- 5 (string-length s)))))
    (string-append (make-string p #\0) s)))

;; Resolve directory -> primary GGUF file (preferring `*-00001-of-*.gguf`).
(def (%resolve-primary-gguf-path path)
  (cond
    ((not (and (string? path) (host-storage-file-exists? path))) #f)
    ((not (eq? (host-storage-file-type path) 'directory)) path)
    (else
     (with-catch
       %lazy-model-extents-record-fault-false!
       (lambda ()
         (let* ((fs (host-storage-directory-files path))
                (ggufs (filter (lambda (f) (%str-suffix? f ".gguf")) fs))
                (s1    (filter (lambda (f) (str-find-sub f "-00001-of-" 0)) ggufs)))
           (cond
             ((pair? s1)    (host-storage-path-expand (car s1) path))
             ((pair? ggufs) (host-storage-path-expand (car ggufs) path))
             (else #f))))))))

;; Discover all shard paths `[shard-1 ... shard-N]` for multi-shard 35B+ GGUFs.
(def (%discover-gguf-shard-paths primary-path)
  (let ((tagpos (str-find-sub primary-path "-00001-of-" 0)))
    (if (not (and tagpos (>= (string-length primary-path) (+ tagpos 20))))
      (list primary-path)
      (let* ((nstr  (substring primary-path (+ tagpos 10) (+ tagpos 15)))
             (tail  (substring primary-path (+ tagpos 15) (string-length primary-path)))
             (total (and (string=? tail ".gguf") (string->number nstr))))
        (if (not (and (fixnum? total) (fx>= total 2) (fx<= total 16)))
          (list primary-path)
          (let ((pre (substring primary-path 0 tagpos)))
            (let lp ((k 2) (acc (list primary-path)))
              (if (fx> k total)
                (reverse acc)
                (let ((sp (string-append pre "-" (%pad5 k) "-of-" (%pad5 total) ".gguf")))
                  (lp (fx+ k 1) (if (host-storage-file-exists? sp) (cons sp acc) acc)))))))))))

(def (%parse-one-gguf-shard! path si tbl)
  (with-catch
    %lazy-model-extents-record-fault-false!
    (lambda ()
      (let ((fsize (host-storage-file-size path)))
        (if (< fsize 24)
          #f
          (host-storage-call-with-input-file (list path: path)
            (lambda (ip)
              (let* ((r     (%rdr-make ip fsize))
                     (magic (%read-u32-le r)))
                (if (not (= magic +gguf-magic+))
                  #f
                  (let* ((ver   (%read-u32-le r))
                         (ntens (%read-u64-le r))
                         (nkv   (%read-u64-le r))
                         (align 32))
                    (when (or (> ntens 1000000) (> nkv 1000000))
                      (error "gguf-bad-header-counts"))
                    (let klp ((i 0))
                      (when (< i nkv)
                        (let* ((k  (%read-gguf-str r))
                               (vt (%read-u32-le r)))
                          (if (and (string=? k "general.alignment") (= vt 4))
                            (set! align (max 1 (%read-u32-le r)))
                            (%skip-gguf-val! r vt)))
                        (klp (+ i 1))))
                    (let ((raw '()))
                      (let tlp ((i 0))
                        (when (< i ntens)
                          (let* ((name  (%read-gguf-str r))
                                 (ndims (%read-u32-le r))
                                 (_     (when (> ndims 8) (error "gguf-bad-ndims")))
                                 (dims  (let dlp ((d 0) (acc '()))
                                          (if (fx>= d ndims)
                                            (reverse acc)
                                            (dlp (fx+ d 1) (cons (%read-u64-le r) acc)))))
                                 (gtype (%read-u32-le r))
                                 (rel-o (%read-u64-le r))
                                 (nelem (if (null? dims) 0 (apply * dims)))
                                 (blen  (%ggml-tensor-bytes gtype nelem)))
                            (set! raw (cons (list name rel-o blen gtype dims) raw)))
                          (tlp (+ i 1))))
                      (let ((data-off (%align-up (%rdr-pos r) align)))
                        (for-each
                          (lambda (t)
                            (let ((name  (car t))
                                  (abs-o (+ data-off (cadr t)))
                                  (blen  (caddr t))
                                  (gtype (cadddr t))
                                  (dims  (car (cddddr t))))
                              (hash-put! tbl name (vector abs-o blen gtype dims si))))
                          raw)
                        (vector path fsize ver data-off)))))))))))))

;; Parse single- or multi-shard GGUF v2/v3 headers & tensor directories.
(def (gguf-index-model-extents path)
  (let ((primary (%resolve-primary-gguf-path path)))
    (if (not primary)
      #f
      (let* ((spaths (list->vector (%discover-gguf-shard-paths primary)))
             (nsh    (vector-length spaths))
             (tbl    (make-hash-table))
             (parsed (make-vector nsh #f))
             (tot-sz 0)
             (ok?    #t))
        (let lp ((i 0 :- :fixnum))
          (when (and ok? (fx< i nsh))
            (let ((meta (%parse-one-gguf-shard! (vector-ref spaths i) i tbl)))
              (if meta
                (begin
                  (vector-set! parsed i meta)
                  (set! tot-sz (+ tot-sz (vector-ref meta 1)))
                  (lp (fx+ i 1)))
                (set! ok? #f)))))
        (if (or (not ok?) (fx<= nsh 0) (not (vector-ref parsed 0)))
          #f
          (let ((sh0 (vector-ref parsed 0)))
            (hash ("path"        primary)
                  ("shards"      parsed)
                  ("shard_count" nsh)
                  ("version"     (vector-ref sh0 2))
                  ("file_size"   tot-sz)
                  ("data_offset" (vector-ref sh0 3))
                  ("tensors"     tbl))))))))

;; Multi-shard 3-segment `(gate, up, down)` physical extent accessors.
(def (%seg-off seg)  (car seg))
(def (%seg-len seg)  (if (pair? (cdr seg)) (cadr seg) (cdr seg)))
(def (%seg-path seg fallback) (if (pair? (cdr seg)) (cddr seg) fallback))

(def (%segs-total-bytes segs)
  (let lp ((xs segs) (sum 0))
    (if (null? xs) sum (lp (cdr xs) (+ sum (%seg-len (car xs)))))))

(def (%build-gguf-slot-extents gguf-idx (n-layers : :fixnum) (n-experts : :fixnum))
  (let* ((tot    (fxmax 1 (fx* n-layers (fxmax 1 n-experts))))
         (exts   (make-vector tot '()))
         (tbl    (and gguf-idx (hash-get gguf-idx "tensors")))
         (shards (and gguf-idx (hash-get gguf-idx "shards")))
         (def-p  (and gguf-idx (hash-get gguf-idx "path"))))
    (when (and tbl (fx> n-experts 0))
      (let ((shard-path-of
             (lambda (tvec)
               (let ((si (if (>= (vector-length tvec) 5) (vector-ref tvec 4) 0)))
                 (if (and (vector? shards) (fx>= si 0) (fx< si (vector-length shards)))
                   (vector-ref (vector-ref shards si) 0)
                   def-p)))))
        (let llp ((l 0 :- :fixnum))
          (when (fx< l n-layers)
            (let* ((pfx   (string-append "blk." (number->string l) "."))
                   (tgu   (hash-get tbl (string-append pfx "ffn_gate_up_exps.weight")))
                   (tgate (hash-get tbl (string-append pfx "ffn_gate_exps.weight")))
                   (tup   (hash-get tbl (string-append pfx "ffn_up_exps.weight")))
                   (tdown (hash-get tbl (string-append pfx "ffn_down_exps.weight"))))
              (let elp ((e 0 :- :fixnum))
                (when (fx< e n-experts)
                  (let* ((idx (fx+ (fx* l n-experts) e))
                         (mk-seg
                           (lambda (packed-t split-name)
                             (cond
                               (packed-t
                                (let* ((base-o (vector-ref packed-t 0))
                                       (blen   (vector-ref packed-t 1))
                                       (stride (quotient blen n-experts)))
                                  (if (> stride 0)
                                    (cons (+ base-o (* e stride)) (cons stride (shard-path-of packed-t)))
                                    #f)))
                               ((hash-get tbl split-name)
                                => (lambda (st)
                                     (cons (vector-ref st 0)
                                           (cons (vector-ref st 1) (shard-path-of st)))))
                               (else #f))))
                         (es (number->string e))
                         (s0 (if tgu (mk-seg tgu "") (mk-seg tgate (string-append pfx "ffn_gate." es ".weight"))))
                         (s1 (if tgu #f (mk-seg tup (string-append pfx "ffn_up." es ".weight"))))
                         (s2 (mk-seg tdown (string-append pfx "ffn_down." es ".weight")))
                         (segs (filter (lambda (x) x) (list s0 s1 s2))))
                    (vector-set! exts idx segs))
                  (elp (fx+ e 1)))))
            (llp (fx+ l 1))))))
    exts))

;; Compute exact byte counts from GGUF tensor table (or geometry fallback).
(def (%compute-floor-components gguf-idx n-layers hidden-dim vocab-size n-experts kv-blk-bytes mmap-bytes)
  (let ((tbl (and gguf-idx (hash-get gguf-idx "tensors"))))
    (if tbl
      (let ((embed-b 0) (spine-b 0) (routed-b 0))
        (hash-for-each
          (lambda (name info)
            (let ((blen (vector-ref info 1)))
              (cond
                ((or (string=? name "token_embd.weight")
                     (string=? name "output.weight")
                     (string=? name "output_norm.weight"))
                 (set! embed-b (+ embed-b blen)))
                ((or (%str-suffix? name "ffn_gate_up_exps.weight")
                     (%str-suffix? name "ffn_gate_exps.weight")
                     (%str-suffix? name "ffn_up_exps.weight")
                     (%str-suffix? name "ffn_down_exps.weight")
                     (string=? name "per_layer_token_embd.weight"))
                 (set! routed-b (+ routed-b blen)))
                ((%str-prefix? name "blk.")
                 (set! spine-b (+ spine-b blen)))
                (else
                 (set! embed-b (+ embed-b blen))))))
          tbl)
        (values embed-b spine-b routed-b 1))
      (let* ((nl     (max 1 n-layers))
             (h      (max 1 hidden-dim))
             (v      (max 1 vocab-size))
             (e      (max 0 n-experts))
             (embed  (* (+ (* v h) h) 4))
             (spine  (* nl (+ (* 4 h h 4) (* 4 h 4))))
             (routed (if (> e 0) (* nl e 3 h h 4) 0))
             (mm?    (if (> mmap-bytes 0) 1 0)))
        (values embed spine routed mm?)))))

(def (lazy-model-physical-floor-report gguf-idx n-layers hidden-dim vocab-size
                                       n-experts kv-blk-bytes mmap-bytes
                                       (rolling-window-layers : :fixnum := 0)
                                       (active-batch-cap : :fixnum := 1))
  (let-values (((embed-b spine-b routed-b mm-flag)
                (%compute-floor-components
                  gguf-idx n-layers hidden-dim vocab-size n-experts kv-blk-bytes mmap-bytes)))
    (let* ((nl        (max 1 n-layers))
           (ne        (max 0 n-experts))
           (bcap      (max 1 active-batch-cap))
           (per-layer (if (> spine-b 0) (quotient (+ spine-b (- nl 1)) nl) 0))
           (res-l     (if (and (> rolling-window-layers 0) (< rolling-window-layers nl))
                        rolling-window-layers
                        nl))
           (res-spine (if (= res-l nl) spine-b (* per-layer res-l)))
           (per-exp   (if (and (> ne 0) (> routed-b 0))
                        (quotient routed-b (* nl ne))
                        (if (> ne 0) (* 3 hidden-dim hidden-dim 4) 0)))
           (scratch   (* bcap (+ (* (+ (* hidden-dim 8) vocab-size) 4) (max 4096 kv-blk-bytes))))
           (floor-b   (+ embed-b res-spine scratch)))
      (hash ("embed_and_head_bytes"      embed-b)
            ("per_layer_spine_bytes"     per-layer)
            ("total_spine_bytes"         spine-b)
            ("total_routed_expert_bytes" routed-b)
            ("per_expert_bytes"          per-exp)
            ("active_scratch_bytes"      scratch)
            ("emergent_floor_bytes"      floor-b)
            ("total_layers"              nl)
            ("resident_spine_layers"     res-l)
            ("n_routed_experts"          ne)
            ("mmap_backed"               mm-flag)))))
