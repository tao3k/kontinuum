;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; ADR-0194 (Wave-11): Zero-FFI Pure-Scheme GGUF Physical Extent Indexer,
;;; Emergent Physical Floor Calculator, Tier-1 Hot-Slab Pool Actuator &
;;; Prototype Backing Hierarchy (`runtime/emmu-kv/lazy-model-extents.ss`).
;;;
;;; Replaces ALL 4 C lazy-expert files (`lazy_expert_overclock.c`,
;;; `lazy_expert_model.c`, `lazy_expert_slab_xfer.c`, `lazy_expert_telemetry.c`)
;;; and 29 explicit FFI bindings with prototype-inherited Scheme objects.
;;; ZERO `csrc/ffi*` imports!

(import (only-in :clan/poo/object .def .o .@ .call .mix object? force-object)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-u8vector-range +u64-mask+)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gguf-magic+ gguf-scalar-bytes str-prefix? str-suffix? str-find-sub
                 u8-ref-u16-le u8-ref-u32-le u8-ref-u64-le)
        :tao3k/kontinuum/runtime/emmu-kv/lazy-overclock
        :tao3k/kontinuum/runtime/emmu-kv/lazy-expert-hot-reload
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-storage-call-with-input-file host-storage-directory-files host-storage-file-exists? host-storage-file-size host-storage-file-type host-storage-path-expand)
        (only-in :tao3k/kontinuum/std/contracts/host-console-port-capability host-console-error-port)
        (only-in :tao3k/kontinuum/std/contracts/host-endpoints-and-paths-capability host-port-read-subu8vector!) :std/sync/atomic)

(export LazyModelBacking. GgufExtentBacking.
        lazy-model-slot-bounds-valid? lazy-model-floor-budget-valid? lazy-model-extents-sealed?
        gguf-index-model-extents make-lazy-model-backing lazy-model-physical-floor-report
        lazy-model-attach-ctx lazy-model-slot-mmap-offset lazy-model-slot-segment-count
        lazy-model-slot-segment-offset lazy-model-slot-segment-len lazy-model-resident-mmap-bytes
        lazy-model-slot-hits lazy-model-slot-in-hot-pool? lazy-model-sync-hot-pool!
        lazy-model-verify-hot-pool-0ulp? lazy-model-expert-slab-bytes lazy-model-export-slab-u8
        lazy-model-import-slab-u8! lazy-model-hot-reload-expert-slab! lazy-model-expert-reload-gen
        lazy-model-record-wave! lazy-model-record-routed-experts!
        lazy-model-extents-fault-count reset-lazy-model-extents-fault-count!)

(declare (block) (standard-bindings) (extended-bindings))
(def *lazy-model-extents-fault-count* (make-atomic-fxbox 0))
(def (lazy-model-extents-fault-count) => :fixnum (atomic-fxbox-ref *lazy-model-extents-fault-count* (memory-order acquire)))
(def (reset-lazy-model-extents-fault-count!) => :void (atomic-fxbox-set! *lazy-model-extents-fault-count* 0 (memory-order release)) (void))
(def (%lazy-model-extents-record-fault-false! _e) => :boolean (atomic-fxbox-fetch-add! *lazy-model-extents-fault-count* 1 (memory-order relaxed)) #f)

(def (lazy-model-slot-bounds-valid? layer expert n-layers n-experts) => :boolean
  (if (and (fixnum? layer) (fixnum? expert) (fixnum? n-layers) (fixnum? n-experts)
           (fx> n-layers 0) (fx> n-experts 0)
           (fx>= layer 0) (fx< layer n-layers)
           (fx>= expert 0) (fx< expert n-experts))
    #t #f))

(def (lazy-model-floor-budget-valid? floor-b per-exp usable-b) => :boolean
  (if (and (integer? floor-b) (> floor-b 0)
           (integer? per-exp) (> per-exp 0)
           (integer? usable-b) (>= usable-b 0)
           (or (= usable-b 0) (>= usable-b (+ floor-b per-exp))))
    #t #f))

(def +u64-max+ +u64-mask+)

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

(def (%read-u8 r) (u8vector-ref (%read-n! r 1) 0))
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
;; Returns `#f` if not a valid GGUF file/dir, else a hash table with:
;;   "path", "shards" (#(#(path fsize ver data-off) ...)), "shard_count",
;;   "file_size" (sum across all shards), "data_offset", "tensors" (name -> #(abs-off byte-len gtype dims shard-idx)).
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

;; Build multi-shard 3-segment `(gate, up, down)` physical extents for `(layer, expert)`.
;; Each segment is `(off len . shard-path)` (`car` = off, `cadr` = len, `cddr` = path).
(def (%seg-off seg)  (car seg))
(def (%seg-len seg)  (if (pair? (cdr seg)) (cadr seg) (cdr seg)))
(def (%seg-path seg fallback) (if (pair? (cdr seg)) (cddr seg) fallback))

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

;; Prototype hierarchy for lazy model backing (`LazyModelBacking.` -> `GgufExtentBacking.`).
(def (%segs-total-bytes segs)
  (let lp ((xs segs) (sum 0))
    (if (null? xs) sum (lp (cdr xs) (+ sum (%seg-len (car xs)))))))

(.def (LazyModelBacking. self [])
  path: #f
  file-size: 0
  n-layers: 0
  n-experts: 0
  n-experts-per-tok: 1
  total-routed-bytes: 0
  slot-extents: #()
  .slot-segs:
    (lambda (layer expert)
      (let ((nl (.@ self n-layers))
            (ne (.@ self n-experts))
            (ev (.@ self slot-extents)))
        (if (lazy-model-slot-bounds-valid? layer expert nl ne)
          (vector-ref ev (fx+ (fx* layer ne) expert))
          '())))
  .slab-bytes:
    (lambda (layer expert)
      (%segs-total-bytes (.call self .slot-segs layer expert)))
  .read-slab-u8:
    (lambda (_layer _expert) #f))

(.def (GgufExtentBacking. self [LazyModelBacking.])
  .read-slab-u8:
    (lambda (layer expert)
      (let* ((def-p (.@ self path))
             (segs  (.call self .slot-segs layer expert))
             (tot   (%segs-total-bytes segs)))
        (if (or (null? segs) (<= tot 0))
          #f
          (with-catch
            (lambda (e)
              (atomic-fxbox-fetch-add! *lazy-model-extents-fault-count* 1 (memory-order relaxed))
              (display-exception e (host-console-error-port))
              #f)
            (lambda ()
              (let ((buf (make-u8vector tot 0)))
                (let lp ((xs segs) (cur 0))
                  (unless (null? xs)
                    (let* ((seg (car xs))
                           (sp  (%seg-path seg def-p))
                           (off (%seg-off seg))
                           (len (%seg-len seg)))
                      (unless (and (string? sp) (host-storage-file-exists? sp))
                        (error "gguf-shard-missing" sp))
                      (host-storage-call-with-input-file (list path: sp)
                        (lambda (ip)
                          (input-port-byte-position ip off)
                          (let ((got (host-port-read-subu8vector! buf cur (+ cur len) ip)))
                            (when (< got len) (error "gguf-short-read")))))
                      (lp (cdr xs) (+ cur len)))))
                buf)))))))

(for-each force-object (list LazyModelBacking. GgufExtentBacking.))

(def (make-lazy-model-backing gguf-idx nl ne nept trb)
  (let* ((exts  (if gguf-idx (%build-gguf-slot-extents gguf-idx nl ne)
                  (make-vector (fxmax 1 (fx* nl (fxmax 1 ne))) '())))
         (p     (and gguf-idx (hash-get gguf-idx "path")))
         (fsize (if gguf-idx (hash-get gguf-idx "file_size") 0))
         (k-tok (max 1 nept))
         (base  (.o path: p
                    file-size: fsize
                    n-layers: nl
                    n-experts: ne
                    n-experts-per-tok: k-tok
                    total-routed-bytes: trb
                    slot-extents: exts))
         (bk    (if gguf-idx
                  (.mix base GgufExtentBacking.)
                  (.mix base LazyModelBacking.))))
    (force-object bk)
    bk))

(def (lazy-model-attach-ctx gguf-idx n-layers hidden-dim vocab-size
                            n-experts n-experts-per-tok kv-blk-bytes mmap-bytes
                            usable-bytes rolling-window-layers active-batch-cap cooldown-epochs)
  (if (not (and (fixnum? n-layers) (fx> n-layers 0)
                (fixnum? hidden-dim) (fx> hidden-dim 0)
                (fixnum? vocab-size) (fx> vocab-size 0)
                (fixnum? n-experts) (fx>= n-experts 0)
                (integer? usable-bytes) (>= usable-bytes 0)))
    #f
    (let* ((rep     (lazy-model-physical-floor-report
                      gguf-idx n-layers hidden-dim vocab-size n-experts
                      kv-blk-bytes mmap-bytes rolling-window-layers active-batch-cap))
           (eb      (max 4096 (hash-get rep "per_expert_bytes")))
           (floor-b (hash-get rep "emergent_floor_bytes"))
           (min-req (+ floor-b eb)))
      ;; Fail closed whenever a positive hard memory ceiling `usable-bytes`
      ;; cannot even cover `emergent_floor_bytes + per_expert_bytes` (zero silent inflation!).
      (if (not (lazy-model-floor-budget-valid? floor-b eb usable-bytes))
        #f
        (let* ((eff-use (if (> usable-bytes 0) usable-bytes min-req))
               (ne      (max 1 n-experts))
               (ctx     (lazy-overclock-create n-layers ne eb eff-use floor-b (max 1 cooldown-epochs))))
          (when ctx
            (let ((bk (make-lazy-model-backing
                        gguf-idx n-layers ne n-experts-per-tok
                        (hash-get rep "total_routed_expert_bytes"))))
              (lazy-overclock-ctx-backing-set! ctx bk)))
          ctx)))))

(def (lazy-model-slot-segment-count ctx (layer : :fixnum) (expert : :fixnum)) => :fixnum
  (let ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx))))
    (if bk (:- (length (.call bk .slot-segs layer expert)) :fixnum) 0)))
(def (lazy-model-slot-segment-offset ctx (layer : :fixnum) (expert : :fixnum) (seg : :fixnum))
  (let* ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx)))
         (segs (if bk (.call bk .slot-segs layer expert) '())))
    (if (and (fx>= seg 0) (fx< seg (length segs))) (%seg-off (list-ref segs seg)) +u64-max+)))
(def (lazy-model-slot-segment-len ctx (layer : :fixnum) (expert : :fixnum) (seg : :fixnum))
  (let* ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx)))
         (segs (if bk (.call bk .slot-segs layer expert) '())))
    (if (and (fx>= seg 0) (fx< seg (length segs))) (%seg-len (list-ref segs seg)) 0)))
(def (lazy-model-slot-mmap-offset ctx (layer : :fixnum) (expert : :fixnum))
  (lazy-model-slot-segment-offset ctx layer expert 0))

(def (lazy-model-resident-mmap-bytes ctx)
  (if (not (lazy-overclock-ctx? ctx))
    0
    (let ((bk (lazy-overclock-ctx-backing ctx)))
      (if (not bk)
        0
        (lazy-overclock-with-lock ctx
          (lambda ()
            (let* ((nl   (lazy-overclock-ctx-n-layers ctx))
                   (ne   (lazy-overclock-ctx-n-experts ctx))
                   (tot  (fx* nl ne))
                   (eb   (lazy-overclock-ctx-expert-bytes ctx))
                   (ents (lazy-overclock-ctx-entries ctx))
                   (ev   (.@ bk slot-extents))
                   (evl  (if (vector? ev) (vector-length ev) 0))
                   (sum  0))
              (let lp ((i 0 :- :fixnum))
                (when (fx< i tot)
                  (let ((st (lazy-unpack-state (u64vector-ref ents i))))
                    (when (or (fx= st 2) (fx= st 3))
                      (let ((sb (if (fx< i evl) (%segs-total-bytes (vector-ref ev i)) 0)))
                        (set! sum (+ sum (if (> sb 0) sb eb))))))
                  (lp (fx+ i 1))))
              sum)))))))

(def (lazy-model-slot-hits ctx (layer : :fixnum) (expert : :fixnum))
  (if (not (lazy-overclock-ctx? ctx))
    0
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (if (and (fx>= layer 0) (fx< layer nl) (fx>= expert 0) (fx< expert ne))
        (u64vector-ref (lazy-overclock-ctx-slot-hits ctx) (fx+ (fx* layer ne) expert))
        0))))

(def (lazy-model-slot-in-hot-pool? ctx (layer : :fixnum) (expert : :fixnum)) => :boolean
  (if (not (lazy-overclock-ctx? ctx))
    #f
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx)))
      (and (fx>= layer 0) (fx< layer nl) (fx>= expert 0) (fx< expert ne)
           (u8vector? (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx)
                                  (fx+ (fx* layer ne) expert)))))))

(def (lazy-model-expert-slab-bytes ctx (layer : :fixnum) (expert : :fixnum))
  (let ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx))))
    (if bk (.call bk .slab-bytes layer expert) 0)))

(def (lazy-model-export-slab-u8 ctx (layer : :fixnum) (expert : :fixnum))
  (let ((bk (and (lazy-overclock-ctx? ctx)
                 (not (lazy-overclock-closed? ctx))
                 (lazy-overclock-ctx-backing ctx))))
    (if (not bk)
      (values #f 0 0)
      (let ((nl (lazy-overclock-ctx-n-layers ctx))
            (ne (lazy-overclock-ctx-n-experts ctx)))
        (if (not (lazy-model-slot-bounds-valid? layer expert nl ne))
          (values #f 0 0)
          (let* ((idx  (fx+ (fx* layer ne) expert))
                 (hp   (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) idx))
                 (buf  (if (u8vector? hp) (u8vector-copy hp) (.call bk .read-slab-u8 layer expert))))
            (if (not (u8vector? buf))
              (values #f 0 0)
              (let* ((len (u8vector-length buf))
                     (dg  (fnv64-u8vector-range buf 0 len)))
                (values buf len dg)))))))))

(def (%u8vec-equal? a b len)
  (let lp ((i 0 :- :fixnum))
    (cond
      ((fx>= i len) #t)
      ((fx= (u8vector-ref a i) (u8vector-ref b i)) (lp (fx+ i 1)))
      (else #f))))

(def (lazy-model-import-slab-u8! ctx (layer : :fixnum) (expert : :fixnum)
                                 (src-u8 : :u8vector) src-len expected-digest)
  => :fixnum
  (let ((bk (and (lazy-overclock-ctx? ctx)
                 (not (lazy-overclock-closed? ctx))
                 (lazy-overclock-ctx-backing ctx))))
    (if (or (not bk) (<= src-len 0) (> src-len (u8vector-length src-u8))
            (not (lazy-model-slot-bounds-valid?
                   layer expert
                   (lazy-overclock-ctx-n-layers ctx)
                   (lazy-overclock-ctx-n-experts ctx))))
      0
      (let ((expect-len (.call bk .slab-bytes layer expert)))
        (if (or (<= expect-len 0) (not (= src-len expect-len)))
          0
          (let ((actual-dg (fnv64-u8vector-range src-u8 0 src-len)))
            (if (not (= actual-dg expected-digest))
              0
              (let ((ref (.call bk .read-slab-u8 layer expert)))
                (if (or (not (u8vector? ref)) (not (%u8vec-equal? src-u8 ref src-len)))
                  0
                  (if (not (fx= (lazy-load-expert! ctx layer expert) 1))
                    0
                    (:- (lazy-overclock-with-lock ctx
                      (lambda ()
                        (if (lazy-overclock-closed? ctx)
                          0
                          (let* ((ne    (lazy-overclock-ctx-n-experts ctx))
                                 (idx   (fx+ (fx* layer ne) expert))
                                 (w     (u64vector-ref (lazy-overclock-ctx-entries ctx) idx))
                                 (slabs (lazy-overclock-ctx-hot-pool-slabs ctx))
                                 (eb    (lazy-overclock-ctx-expert-bytes ctx))
                                 (oc0   (u64vector-ref (lazy-overclock-ctx-oc-lane-bytes ctx) 0))
                                 (hpb   (lazy-overclock-ctx-hot-pool-bytes ctx)))
                            (if (and (not (vector-ref slabs idx))
                                     (not (fx= (lazy-unpack-state w) 3))
                                     (fx= (lazy-unpack-pins w) 0)
                                     (<= (+ hpb eb) oc0))
                              (let ((cp (make-u8vector src-len 0)))
                                (subu8vector-move! src-u8 0 src-len cp 0)
                                (vector-set! slabs idx cp)
                                (lazy-overclock-ctx-hot-pool-slots-set! ctx (fx+ (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                                (lazy-overclock-ctx-hot-pool-bytes-set! ctx (+ hpb eb))
                                (lazy-overclock-ctx-hot-pool-promotions-set! ctx (+ (lazy-overclock-ctx-hot-pool-promotions ctx) 1))
                                2)
                              1))))) :fixnum)))))))))))

;; Strictly fail-closed on closed `ctx` AND NEVER evict pinned GPU-active
;; (`+lazy-pinned-active+` or `pins > 0`) slabs during hot-pool reconciliation!
(def (lazy-model-sync-hot-pool! ctx) => :fixnum
  (let ((bk (and (lazy-overclock-ctx? ctx)
                 (not (lazy-overclock-closed? ctx))
                 (lazy-overclock-ctx-backing ctx))))
    (if (not bk)
      0
      (:- (lazy-overclock-with-lock ctx
        (lambda ()
          (if (lazy-overclock-closed? ctx)
            0
            (let* ((nl    (lazy-overclock-ctx-n-layers ctx))
                   (ne    (lazy-overclock-ctx-n-experts ctx))
                   (tot   (fx* nl ne))
                   (eb    (lazy-overclock-ctx-expert-bytes ctx))
                   (oc0   (u64vector-ref (lazy-overclock-ctx-oc-lane-bytes ctx) 0))
                   (cap   (if (> eb 0) (min tot (quotient oc0 eb)) 0))
                   (ents  (lazy-overclock-ctx-entries ctx))
                   (hits  (lazy-overclock-ctx-slot-hits ctx))
                   (slabs (lazy-overclock-ctx-hot-pool-slabs ctx))
                   (acts  (lazy-overclock-ctx-hot-pool-auto-evicts ctx)))
              (lazy-overclock-ctx-hot-pool-auto-evicts-set! ctx 0)
              ;; 1. Evict ONLY UNPINNED excess promoted hot slabs in descending C4 rank
              (let evict-lp ()
                (when (fx> (lazy-overclock-ctx-hot-pool-slots ctx) cap)
                  (let ((vic -1) (best-r -1) (worst-h #xFFFFFFFFFFFFFFFF))
                    (let lp ((i 0 :- :fixnum))
                      (when (fx< i tot)
                        (when (vector-ref slabs i)
                          (let* ((w    (u64vector-ref ents i))
                                 (st   (lazy-unpack-state w))
                                 (pins (lazy-unpack-pins w)))
                            (when (and (not (fx= st 3)) (fx= pins 0))
                              (let ((r (lazy-unpack-c4-rank w))
                                    (h (u64vector-ref hits i)))
                                (when (or (fx< vic 0)
                                          (fx> r best-r)
                                          (and (fx= r best-r) (< h worst-h)))
                                  (set! vic i) (set! best-r r) (set! worst-h h))))))
                        (lp (fx+ i 1))))
                    (when (fx>= vic 0)
                      (vector-set! slabs vic #f)
                      (lazy-overclock-ctx-hot-pool-slots-set! ctx (fx- (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                      (lazy-overclock-ctx-hot-pool-bytes-set! ctx (max 0 (- (lazy-overclock-ctx-hot-pool-bytes ctx) eb)))
                      (lazy-overclock-ctx-hot-pool-evictions-set! ctx (+ (lazy-overclock-ctx-hot-pool-evictions ctx) 1))
                      (set! acts (fx+ acts 1))
                      (evict-lp)))))
              ;; 2. Promote HOT_RESIDENT / PINNED slots up to `cap` in highest-hit / lowest-rank order
              (let prom-lp ()
                (when (fx< (lazy-overclock-ctx-hot-pool-slots ctx) cap)
                  (let ((cand -1) (best-h -1) (best-r 256))
                    (let lp ((i 0 :- :fixnum))
                      (when (fx< i tot)
                        (let* ((w  (u64vector-ref ents i))
                               (st (lazy-unpack-state w)))
                          (when (and (not (vector-ref slabs i)) (or (fx= st 2) (fx= st 3)))
                            (let ((h (u64vector-ref hits i)) (r (lazy-unpack-c4-rank w)))
                              (when (or (fx< cand 0) (> h best-h) (and (= h best-h) (fx< r best-r)))
                                (set! cand i) (set! best-h h) (set! best-r r)))))
                        (lp (fx+ i 1))))
                    (when (fx>= cand 0)
                      (let ((buf (.call bk .read-slab-u8 (fxquotient cand ne) (fxmodulo cand ne))))
                        (when (u8vector? buf)
                          (vector-set! slabs cand buf)
                          (lazy-overclock-ctx-hot-pool-slots-set! ctx (fx+ (lazy-overclock-ctx-hot-pool-slots ctx) 1))
                          (lazy-overclock-ctx-hot-pool-bytes-set! ctx (+ (lazy-overclock-ctx-hot-pool-bytes ctx) eb))
                          (lazy-overclock-ctx-hot-pool-promotions-set! ctx (+ (lazy-overclock-ctx-hot-pool-promotions ctx) 1))
                          (set! acts (fx+ acts 1))
                          (prom-lp)))))))
              acts)))) :fixnum))))

(def (lazy-model-verify-hot-pool-0ulp? ctx) => :boolean
  (let ((bk (and (lazy-overclock-ctx? ctx) (lazy-overclock-ctx-backing ctx))))
    (if (not bk)
      #t
      (let* ((nl    (lazy-overclock-ctx-n-layers ctx))
             (ne    (lazy-overclock-ctx-n-experts ctx))
             (tot   (fx* nl ne))
             (slabs (lazy-overclock-ctx-hot-pool-slabs ctx)))
        (if (let lp ((i 0 :- :fixnum))
              (if (fx>= i tot)
                #t
                (let ((hp (vector-ref slabs i)))
                  (if (not (u8vector? hp))
                    (lp (fx+ i 1))
                    (let* ((l   (fxquotient i ne))
                           (e   (fxmodulo i ne))
                           (ovd (lazy-model-expert-override-digest ctx l e)))
                      (if ovd
                        (if (= (fnv64-u8vector-range hp 0 (u8vector-length hp)) ovd)
                          (lp (fx+ i 1))
                          #f)
                        (let ((ref (.call bk .read-slab-u8 l e)))
                          (if (and (u8vector? ref)
                                   (fx= (u8vector-length hp) (u8vector-length ref))
                                   (%u8vec-equal? hp ref (u8vector-length hp)))
                            (lp (fx+ i 1))
                            #f))))))))
          #t
          #f)))))

;; Record REAL live GPU-routed `(layer . expert)` activations into LazyLoader
;; (`slot-hits`, `hot-pool-dispatch-hits`, and fail-closed `lazy-load-expert!`).
;; Returns `(values warm-hot-hits cold-rescues)`.
(def (lazy-model-record-routed-experts! ctx (coords : :list) (backend-name : :string := "metal"))
  (if (or (not (lazy-overclock-ctx? ctx)) (lazy-overclock-closed? ctx))
    (values 0 0)
    (let ((nl (lazy-overclock-ctx-n-layers ctx))
          (ne (lazy-overclock-ctx-n-experts ctx))
          (bk (lazy-overclock-ctx-backing ctx))
          (warm 0) (cold 0))
      (for-each
        (lambda (coord)
          (let ((l (car coord)) (e (cdr coord)))
            (when (and (fixnum? l) (fixnum? e) (fx>= l 0) (fx< l nl) (fx>= e 0) (fx< e ne))
              (let* ((w0 (lazy-slot-word ctx l e)) (st0 (lazy-unpack-state w0))
                     (hot? (or (fx= st0 2) (fx= st0 3))))
                (if hot? (set! warm (fx+ warm 1)) (begin (set! cold (fx+ cold 1)) (lazy-load-expert! ctx l e)))
                (lazy-overclock-with-lock ctx
                  (lambda ()
                    (unless (lazy-overclock-closed? ctx)
                      (let* ((idx (fx+ (fx* l ne) e)) (hits (lazy-overclock-ctx-slot-hits ctx)))
                        (u64vector-set! hits idx (+ (u64vector-ref hits idx) 1))
                        (when (u8vector? (vector-ref (lazy-overclock-ctx-hot-pool-slabs ctx) idx))
                          (lazy-overclock-ctx-hot-pool-dispatch-hits-set! ctx (+ (lazy-overclock-ctx-hot-pool-dispatch-hits ctx) 1)))))))))))
        coords)
      (when (and (string? backend-name) (string=? backend-name "metal"))
        (lazy-overclock-with-lock ctx
          (lambda ()
            (unless (lazy-overclock-closed? ctx)
              (when bk
                (lazy-overclock-ctx-gpu-zero-copy-moe-bytes-set! ctx (.@ bk total-routed-bytes))
                (lazy-overclock-ctx-gpu-copied-moe-bytes-set! ctx 0))
              (lazy-overclock-ctx-gpu-fence-epoch-set! ctx (+ (lazy-overclock-ctx-gpu-fence-epoch ctx) 1))
              (lazy-overclock-ctx-gpu-wave-retires-set! ctx (+ (lazy-overclock-ctx-gpu-wave-retires ctx) 1))))))
      (values warm cold))))

(def (lazy-model-record-wave! ctx backend-name) => :void
  (when (and (lazy-overclock-ctx? ctx) (not (lazy-overclock-closed? ctx)))
    (let* ((nl (lazy-overclock-ctx-n-layers ctx))
           (ne (lazy-overclock-ctx-n-experts ctx))
           (bk (lazy-overclock-ctx-backing ctx))
           (k  (if bk (min ne (max 1 (.@ bk n-experts-per-tok))) (min ne 2)))
           (coords '()))
      (let llp ((l 0 :- :fixnum))
        (when (fx< l nl)
          (let elp ((e 0 :- :fixnum))
            (when (fx< e ne)
              (when (or (fx< e k) (fx= l 0)) (set! coords (cons (cons l e) coords)))
              (elp (fx+ e 1))))
          (llp (fx+ l 1))))
      (lazy-model-record-routed-experts! ctx (reverse coords) (if (string? backend-name) backend-name ""))))
  (void))

(def (lazy-model-extents-sealed?) => :boolean
  (if (and (object? LazyModelBacking.)
           (object? GgufExtentBacking.)
           (lazy-model-slot-bounds-valid? 0 0 1 1)
           (lazy-model-floor-budget-valid? 4096 4096 8192))
    #t #f))
