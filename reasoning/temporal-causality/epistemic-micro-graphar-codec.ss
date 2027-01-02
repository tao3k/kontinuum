;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/reasoning/temporal-causality/epistemic-micro-graphar-codec
;;;
;;; Constitutional Law 14 — Pure-Scheme Binary Columnar `Micro-GraphAr` Codec
;;; (`KONTGAR1` — `epistemic-micro-graphar-codec.ss`).
;;;
;;; Encodes and decodes the 4 physically decoupled columnar chunks of
;;; `micro-graphar-projection` as self-verifying little-endian `u8vector` buffers:
;;;   1. `structural_hot`    (kind = 1): `PhysicalVertexIndex` entities + dense
;;;      `u32`/`u8`/`s64` Hot Structural columns;
;;;   2. `ordered_by_source` (kind = 2): contiguous `u32` CSR offsets/dst/edge-idx,
;;;      `u8` rel-codes, and semantic edge temporal/validity structural arrays;
;;;   3. `ordered_by_dest`   (kind = 3): contiguous `u32` CSC offsets/src/edge-idx
;;;      and `u8` rel-codes;
;;;   4. `verbatim_cold`     (kind = 4): offset-indexed Cold Verbatim column group
;;;      enabling `O(|CausalCut|)` selective slice decoding with strictly `0` cold
;;;      bytes decoded for pruned/defeated vertices (`Theorem CP-2a`).
;;;
;;; Strictly inside `Reasoning.temporal-causality`: ZERO host I/O, ZERO `runtime/*`,
;;; ZERO Org syntax, ZERO raw `box`, ZERO `eval`, ZERO `with-catch`, ZERO C/FFI.

(import :std/sync/atomic
        (only-in :clan/poo/object .def)
        "epistemic-micro-graphar.ss")

(export
  +KONTGAR-MAGIC+
  +KONTGAR-VERSION+
  +KONTGAR-HEADER-BYTES+
  +KONTGAR-KIND-HOT+
  +KONTGAR-KIND-CSR+
  +KONTGAR-KIND-CSC+
  +KONTGAR-KIND-COLD+
  MicroGraphArCodec.
  micro-graphar-encode-hot-chunk
  micro-graphar-encode-csr-chunk
  micro-graphar-encode-csc-chunk
  micro-graphar-encode-cold-chunk
  micro-graphar-decode-hot-csr-csc
  micro-graphar-decode-cold-selective
  micro-graphar-decode-cold-all)

(def +KONTGAR-MAGIC+        (string->bytes "KONTGAR1"))
(def +KONTGAR-VERSION+      1)
(def +KONTGAR-HEADER-BYTES+ 24)
(def +KONTGAR-KIND-HOT+     1)
(def +KONTGAR-KIND-CSR+     2)
(def +KONTGAR-KIND-CSC+     3)
(def +KONTGAR-KIND-COLD+    4)

;; ============================================================================
;; 1. Pure Little-Endian Binary Primitives & Fail-Closed Header Validation
;; ============================================================================

(def (%put-u32! (buf : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (u8vector-set! buf off        (fxand v #xFF))
  (u8vector-set! buf (fx+ off 1) (fxand (fxarithmetic-shift-right v 8) #xFF))
  (u8vector-set! buf (fx+ off 2) (fxand (fxarithmetic-shift-right v 16) #xFF))
  (u8vector-set! buf (fx+ off 3) (fxand (fxarithmetic-shift-right v 24) #xFF))
  (void))

(def (%get-u32 (buf : :u8vector) (off : :fixnum)) => :fixnum
  (fxior (u8vector-ref buf off)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 1)) 8)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 2)) 16)
         (fxarithmetic-shift-left (u8vector-ref buf (fx+ off 3)) 24)))

(def (%put-s64! (buf : :u8vector) (off : :fixnum) v) => :void
  (let ((x (if (< v 0) (+ v (arithmetic-shift 1 64)) v)))
    (do ((i 0 (fx+ i 1))) ((fx>= i 8))
      (u8vector-set! buf (fx+ off i)
                     (bitwise-and (arithmetic-shift x (fx- 0 (fx* i 8))) #xFF))))
  (void))

(def (%get-s64 (buf : :u8vector) (off : :fixnum))
  (let ((acc 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i 8))
      (set! acc (bitwise-ior acc (arithmetic-shift (u8vector-ref buf (fx+ off i)) (fx* i 8)))))
    (if (not (zero? (bitwise-and (u8vector-ref buf (fx+ off 7)) #x80)))
      (- acc (arithmetic-shift 1 64))
      acc)))

(def (%copy-u8! (dst : :u8vector) (doff : :fixnum)
                (src : :u8vector) (soff : :fixnum) (len : :fixnum)) => :void
  (do ((i 0 (fx+ i 1))) ((fx>= i len))
    (u8vector-set! dst (fx+ doff i) (u8vector-ref src (fx+ soff i))))
  (void))

(def (%write-header! (buf : :u8vector) (kind : :fixnum) (cnt-a : :fixnum) (cnt-b : :fixnum)) => :void
  (%copy-u8! buf 0 +KONTGAR-MAGIC+ 0 8)
  (%put-u32! buf 8 +KONTGAR-VERSION+)
  (%put-u32! buf 12 kind)
  (%put-u32! buf 16 cnt-a)
  (%put-u32! buf 20 cnt-b)
  (void))

(def (%header-ok? (buf : :u8vector) (expected-kind : :fixnum)) => :boolean
  (and (u8vector? buf)
       (fx>= (u8vector-length buf) +KONTGAR-HEADER-BYTES+)
       (let lp ((i 0))
         (or (fx>= i 8)
             (and (fx= (u8vector-ref buf i) (u8vector-ref +KONTGAR-MAGIC+ i))
                  (lp (fx+ i 1)))))
       (fx= (%get-u32 buf 8) +KONTGAR-VERSION+)
       (fx= (%get-u32 buf 12) expected-kind)))

(def (%val->code (v : :symbol)) => :fixnum
  (case v
    ((valid)    0)
    ((defeated) 1)
    ((closed)   2)
    (else       1)))

(def (%code->val (c : :fixnum)) => :symbol
  (case c
    ((0)  'valid)
    ((1)  'defeated)
    ((2)  'closed)
    (else 'defeated)))

(def (%write-lp-bytes! (buf : :u8vector) (off : :fixnum) (bs : :u8vector)) => :fixnum
  (let ((len (u8vector-length bs)))
    (%put-u32! buf off len)
    (%copy-u8! buf (fx+ off 4) bs 0 len)
    (fx+ off 4 len)))

(def (%read-lp-string (buf : :u8vector) (off : :fixnum) (limit : :fixnum))
  (if (fx> (fx+ off 4) limit)
    (values #f off)
    (let* ((len (%get-u32 buf off))
           (end (fx+ off 4 len)))
      (if (or (fx< len 0) (fx> end limit))
        (values #f off)
        (values (bytes->string (subu8vector buf (fx+ off 4) end)) end)))))

;; ============================================================================
;; 2. Chunk Encoders (`structural_hot`, `ordered_by_source`, `ordered_by_dest`, `verbatim_cold`)
;; ============================================================================

(def (micro-graphar-encode-hot-chunk (proj : micro-graphar-projection)) => :u8vector
  (let* ((vidx     (micro-graphar-projection-vertex-index proj))
         (vc       (micro-graphar-vertex-index-vertex-count vidx))
         (ents     (micro-graphar-vertex-index-entities-vec vidx))
         (hot      (micro-graphar-projection-hot-cols proj))
         (rk-col   (micro-graphar-hot-columns-rank-col hot))
         (st-col   (micro-graphar-hot-columns-stratum-col hot))
         (au-col   (micro-graphar-hot-columns-authority-col hot))
         (vs-col   (micro-graphar-hot-columns-vt-start-col hot))
         (ve-col   (micro-graphar-hot-columns-vt-end-col hot))
         (kt-col   (micro-graphar-hot-columns-kt-col hot))
         (fl-col   (micro-graphar-hot-columns-flags-col hot))
         (pb-col   (micro-graphar-hot-columns-payload-bytes-col hot))
         (eb-vec   (make-vector vc #f))
         (str-tot  0))
    (do ((v 0 (fx+ v 1))) ((fx>= v vc))
      (let ((bs (string->bytes (vector-ref ents v))))
        (vector-set! eb-vec v bs)
        (set! str-tot (fx+ str-tot 4 (u8vector-length bs)))))
    ;; Per-vertex numeric payload = 4 + 1 + 1 + 8 + 8 + 8 + 4 + 4 = 38 bytes
    (let* ((total (fx+ +KONTGAR-HEADER-BYTES+ str-tot (fx* vc 38)))
           (buf   (make-u8vector total 0))
           (pos   +KONTGAR-HEADER-BYTES+))
      (%write-header! buf +KONTGAR-KIND-HOT+ vc (micro-graphar-projection-generation-id proj))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (set! pos (%write-lp-bytes! buf pos (vector-ref eb-vec v))))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (%put-u32! buf pos (u32vector-ref rk-col v))
        (set! pos (fx+ pos 4)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (u8vector-set! buf pos (u8vector-ref st-col v))
        (set! pos (fx+ pos 1)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (u8vector-set! buf pos (u8vector-ref au-col v))
        (set! pos (fx+ pos 1)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (%put-s64! buf pos (s64vector-ref vs-col v))
        (set! pos (fx+ pos 8)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (%put-s64! buf pos (s64vector-ref ve-col v))
        (set! pos (fx+ pos 8)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (%put-s64! buf pos (s64vector-ref kt-col v))
        (set! pos (fx+ pos 8)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (%put-u32! buf pos (u32vector-ref fl-col v))
        (set! pos (fx+ pos 4)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (%put-u32! buf pos (u32vector-ref pb-col v))
        (set! pos (fx+ pos 4)))
      buf)))

(def (micro-graphar-encode-csr-chunk (proj : micro-graphar-projection)) => :u8vector
  (let* ((vidx     (micro-graphar-projection-vertex-index proj))
         (vc       (micro-graphar-vertex-index-vertex-count vidx))
         (ec       (micro-graphar-projection-edge-count proj))
         (evec     (micro-graphar-projection-edges-vec proj))
         (csr-off  (micro-graphar-projection-csr-offsets proj))
         (csr-dst  (micro-graphar-projection-csr-dst proj))
         (csr-rel  (micro-graphar-projection-csr-rel-code proj))
         (csr-eidx (micro-graphar-projection-csr-edge-idx proj))
         ;; CSR: (V+1)*4 + E*(4+1+4) ; Edge structural table: E*(4+4+1+1+1+8+8+8) = E*35
         (total    (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4) (fx* ec 9) (fx* ec 35)))
         (buf      (make-u8vector total 0))
         (pos      +KONTGAR-HEADER-BYTES+))
    (%write-header! buf +KONTGAR-KIND-CSR+ vc ec)
    (do ((i 0 (fx+ i 1))) ((fx> i vc))
      (%put-u32! buf pos (u32vector-ref csr-off i))
      (set! pos (fx+ pos 4)))
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (%put-u32! buf pos (u32vector-ref csr-dst i))
      (set! pos (fx+ pos 4)))
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (u8vector-set! buf pos (u8vector-ref csr-rel i))
      (set! pos (fx+ pos 1)))
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (%put-u32! buf pos (u32vector-ref csr-eidx i))
      (set! pos (fx+ pos 4)))
    ;; Semantic edge structural metadata (enables standalone cold-restart `DRed` without Cold chunk!)
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (let* ((er  (vector-ref evec i))
             (sv  (or (micro-graphar-entity->vid vidx (micro-graphar-edge-record-source-entity er)) 0))
             (dv  (or (micro-graphar-entity->vid vidx (micro-graphar-edge-record-dest-entity er)) 0)))
        (%put-u32! buf pos sv) (set! pos (fx+ pos 4))
        (%put-u32! buf pos dv) (set! pos (fx+ pos 4))
        (u8vector-set! buf pos (micro-graphar-rel->code (micro-graphar-edge-record-rel-kind er)))
        (set! pos (fx+ pos 1))
        (u8vector-set! buf pos (fxmin 255 (fxmax 0 (micro-graphar-edge-record-authority er))))
        (set! pos (fx+ pos 1))
        (u8vector-set! buf pos (%val->code (micro-graphar-edge-record-validity er)))
        (set! pos (fx+ pos 1))
        (%put-s64! buf pos (micro-graphar-edge-record-vt-start er)) (set! pos (fx+ pos 8))
        (%put-s64! buf pos (micro-graphar-edge-record-vt-end er))   (set! pos (fx+ pos 8))
        (%put-s64! buf pos (micro-graphar-edge-record-kt er))       (set! pos (fx+ pos 8))))
    buf))

(def (micro-graphar-encode-csc-chunk (proj : micro-graphar-projection)) => :u8vector
  (let* ((vc       (micro-graphar-vertex-index-vertex-count
                     (micro-graphar-projection-vertex-index proj)))
         (ec       (micro-graphar-projection-edge-count proj))
         (csc-off  (micro-graphar-projection-csc-offsets proj))
         (csc-src  (micro-graphar-projection-csc-src proj))
         (csc-rel  (micro-graphar-projection-csc-rel-code proj))
         (csc-eidx (micro-graphar-projection-csc-edge-idx proj))
         (total    (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4) (fx* ec 9)))
         (buf      (make-u8vector total 0))
         (pos      +KONTGAR-HEADER-BYTES+))
    (%write-header! buf +KONTGAR-KIND-CSC+ vc ec)
    (do ((i 0 (fx+ i 1))) ((fx> i vc))
      (%put-u32! buf pos (u32vector-ref csc-off i))
      (set! pos (fx+ pos 4)))
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (%put-u32! buf pos (u32vector-ref csc-src i))
      (set! pos (fx+ pos 4)))
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (u8vector-set! buf pos (u8vector-ref csc-rel i))
      (set! pos (fx+ pos 1)))
    (do ((i 0 (fx+ i 1))) ((fx>= i ec))
      (%put-u32! buf pos (u32vector-ref csc-eidx i))
      (set! pos (fx+ pos 4)))
    buf))

;; Offset-indexed Cold Verbatim chunk (`Theorem CP-2a`):
;;   [24B header] [cold_off[0..V] u32] [per-vertex slice: fact-id, domain-id, digest, payload]
(def (micro-graphar-encode-cold-chunk (proj : micro-graphar-projection)) => :u8vector
  (let* ((vidx      (micro-graphar-projection-vertex-index proj))
         (vc        (micro-graphar-vertex-index-vertex-count vidx))
         (cells-vec (micro-graphar-cold-column-group-cells-vec
                      (micro-graphar-projection-cold-cols proj)))
         (parts     (make-vector vc #f))
         (offs      (make-u32vector (fx+ vc 1) 0))
         (body-tot  0))
    (do ((v 0 (fx+ v 1))) ((fx>= v vc))
      (u32vector-set! offs v body-tot)
      (let* ((cell (vector-ref cells-vec v))
             (fb   (string->bytes (micro-graphar-cold-cell-fact-id cell)))
             (db   (string->bytes (micro-graphar-cold-cell-domain-id cell)))
             (dg   (string->bytes (micro-graphar-cold-cell-raw-content-digest cell)))
             (pb   (string->bytes (micro-graphar-cold-cell-verbatim-payload cell)))
             (sz   (fx+ 16 (u8vector-length fb) (u8vector-length db)
                           (u8vector-length dg) (u8vector-length pb))))
        (vector-set! parts v (vector fb db dg pb))
        (set! body-tot (fx+ body-tot sz))))
    (u32vector-set! offs vc body-tot)
    (let* ((hdr-off (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4)))
           (buf     (make-u8vector (fx+ hdr-off body-tot) 0))
           (pos     +KONTGAR-HEADER-BYTES+))
      (%write-header! buf +KONTGAR-KIND-COLD+ vc body-tot)
      (do ((i 0 (fx+ i 1))) ((fx> i vc))
        (%put-u32! buf pos (u32vector-ref offs i))
        (set! pos (fx+ pos 4)))
      (do ((v 0 (fx+ v 1))) ((fx>= v vc))
        (let ((pv (vector-ref parts v)))
          (set! pos (%write-lp-bytes! buf pos (vector-ref pv 0)))
          (set! pos (%write-lp-bytes! buf pos (vector-ref pv 1)))
          (set! pos (%write-lp-bytes! buf pos (vector-ref pv 2)))
          (set! pos (%write-lp-bytes! buf pos (vector-ref pv 3)))))
      buf)))

;; ============================================================================
;; 3. Fail-Closed Decoders (Hot+CSR+CSC Zero-Cold Decode + Selective Cold Slice)
;; ============================================================================

(def (%offsets-monotonic? (offs : :u32vector) (vc : :fixnum) (ec : :fixnum)) => :boolean
  (and (fx= (u32vector-ref offs 0) 0)
       (fx= (u32vector-ref offs vc) ec)
       (let lp ((i 0))
         (or (fx>= i vc)
             (and (fx<= (u32vector-ref offs i) (u32vector-ref offs (fx+ i 1)))
                  (lp (fx+ i 1)))))))

;; Reconstruct a runnable Hot+CSR+CSC `micro-graphar-projection` WITHOUT reading
;; or decoding a single byte of `verbatim_cold/chunk0.kgar`! Returns `#f` fail-closed
;; on any header/magic/bounds/monotonicity violation.
(def (micro-graphar-decode-hot-csr-csc
       (hot-u8 : :u8vector)
       (csr-u8 : :u8vector)
       (csc-u8 : :u8vector)
       domain-id:   (dom-id : :string := "kontinuum/default")
       relation-id: (rel-id : :string := "kontinuum/epistemic-causal-edge")
       predicate:   (pred : :string := "epistemic_causal_link"))
  (if (not (and (%header-ok? hot-u8 +KONTGAR-KIND-HOT+)
                (%header-ok? csr-u8 +KONTGAR-KIND-CSR+)
                (%header-ok? csc-u8 +KONTGAR-KIND-CSC+)))
    #f
    (let* ((vc       (%get-u32 hot-u8 16))
           (gen-id   (%get-u32 hot-u8 20))
           (vc-csr   (%get-u32 csr-u8 16))
           (ec       (%get-u32 csr-u8 20))
           (vc-csc   (%get-u32 csc-u8 16))
           (ec-csc   (%get-u32 csc-u8 20))
           (hot-len  (u8vector-length hot-u8))
           (csr-exp  (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4) (fx* ec 44)))
           (csc-exp  (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4) (fx* ec 9))))
      (if (or (fx< vc 0) (fx< ec 0)
              (not (fx= vc vc-csr)) (not (fx= vc vc-csc))
              (not (fx= ec ec-csc))
              (not (fx= (u8vector-length csr-u8) csr-exp))
              (not (fx= (u8vector-length csc-u8) csc-exp)))
        #f
        ;; Decode Hot entity table + dense columns
        (let* ((ents    (make-vector vc ""))
               (ent->id (make-hash-table))
               (pos     +KONTGAR-HEADER-BYTES+)
               (ok?     #t))
          (do ((v 0 (fx+ v 1))) ((or (fx>= v vc) (not ok?)))
            (let-values (((s nxt) (%read-lp-string hot-u8 pos hot-len)))
              (if (string? s)
                (begin
                  (vector-set! ents v s)
                  (hash-put! ent->id s v)
                  (set! pos nxt))
                (set! ok? #f))))
          (if (or (not ok?) (not (fx= (fx+ pos (fx* vc 38)) hot-len)))
            #f
            (let ((rk-col (make-u32vector vc 0))
                  (st-col (make-u8vector vc 0))
                  (au-col (make-u8vector vc 0))
                  (vs-col (make-s64vector vc 0))
                  (ve-col (make-s64vector vc 0))
                  (kt-col (make-s64vector vc 0))
                  (fl-col (make-u32vector vc 0))
                  (pb-col (make-u32vector vc 0))
                  (csr-off  (make-u32vector (fx+ vc 1) 0))
                  (csr-dst  (make-u32vector ec 0))
                  (csr-rel  (make-u8vector ec 0))
                  (csr-eidx (make-u32vector ec 0))
                  (csc-off  (make-u32vector (fx+ vc 1) 0))
                  (csc-src  (make-u32vector ec 0))
                  (csc-rel  (make-u8vector ec 0))
                  (csc-eidx (make-u32vector ec 0))
                  (evec     (make-vector ec #f))
                  (cold-ph  (make-vector vc #f)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (u32vector-set! rk-col v (%get-u32 hot-u8 pos)) (set! pos (fx+ pos 4)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (u8vector-set! st-col v (u8vector-ref hot-u8 pos)) (set! pos (fx+ pos 1)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (u8vector-set! au-col v (u8vector-ref hot-u8 pos)) (set! pos (fx+ pos 1)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (s64vector-set! vs-col v (%get-s64 hot-u8 pos)) (set! pos (fx+ pos 8)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (s64vector-set! ve-col v (%get-s64 hot-u8 pos)) (set! pos (fx+ pos 8)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (s64vector-set! kt-col v (%get-s64 hot-u8 pos)) (set! pos (fx+ pos 8)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (u32vector-set! fl-col v (%get-u32 hot-u8 pos)) (set! pos (fx+ pos 4)))
              (do ((v 0 (fx+ v 1))) ((fx>= v vc))
                (u32vector-set! pb-col v (%get-u32 hot-u8 pos)) (set! pos (fx+ pos 4)))
              ;; Decode CSR + structural edge metadata
              (let ((cpos +KONTGAR-HEADER-BYTES+)
                    (bounds-ok? #t))
                (do ((i 0 (fx+ i 1))) ((fx> i vc))
                  (u32vector-set! csr-off i (%get-u32 csr-u8 cpos)) (set! cpos (fx+ cpos 4)))
                (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                  (let ((d (%get-u32 csr-u8 cpos)))
                    (when (fx>= d vc) (set! bounds-ok? #f))
                    (u32vector-set! csr-dst i d)
                    (set! cpos (fx+ cpos 4))))
                (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                  (u8vector-set! csr-rel i (u8vector-ref csr-u8 cpos)) (set! cpos (fx+ cpos 1)))
                (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                  (let ((ei (%get-u32 csr-u8 cpos)))
                    (when (fx>= ei ec) (set! bounds-ok? #f))
                    (u32vector-set! csr-eidx i ei)
                    (set! cpos (fx+ cpos 4))))
                (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                  (let* ((sv   (%get-u32 csr-u8 cpos))
                         (dv   (%get-u32 csr-u8 (fx+ cpos 4)))
                         (rc   (u8vector-ref csr-u8 (fx+ cpos 8)))
                         (au   (u8vector-ref csr-u8 (fx+ cpos 9)))
                         (vcod (u8vector-ref csr-u8 (fx+ cpos 10)))
                         (vts  (%get-s64 csr-u8 (fx+ cpos 11)))
                         (vte  (%get-s64 csr-u8 (fx+ cpos 19)))
                         (kt   (%get-s64 csr-u8 (fx+ cpos 27))))
                    (set! cpos (fx+ cpos 35))
                    (if (or (fx>= sv vc) (fx>= dv vc))
                      (set! bounds-ok? #f)
                      (vector-set! evec i
                        (make-micro-graphar-edge-record
                          (vector-ref ents sv) (vector-ref ents dv)
                          (string-append "edge:" (number->string gen-id) ":" (number->string (fx+ i 1)))
                          rel-id gen-id au "kontgar-columnar" 'complete (%code->val vcod)
                          (micro-graphar-code->rel rc) dom-id vts vte kt)))))
                ;; Decode CSC
                (let ((spos +KONTGAR-HEADER-BYTES+))
                  (do ((i 0 (fx+ i 1))) ((fx> i vc))
                    (u32vector-set! csc-off i (%get-u32 csc-u8 spos)) (set! spos (fx+ spos 4)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                    (let ((s (%get-u32 csc-u8 spos)))
                      (when (fx>= s vc) (set! bounds-ok? #f))
                      (u32vector-set! csc-src i s)
                      (set! spos (fx+ spos 4))))
                  (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                    (u8vector-set! csc-rel i (u8vector-ref csc-u8 spos)) (set! spos (fx+ spos 1)))
                  (do ((i 0 (fx+ i 1))) ((fx>= i ec))
                    (let ((ei (%get-u32 csc-u8 spos)))
                      (when (fx>= ei ec) (set! bounds-ok? #f))
                      (u32vector-set! csc-eidx i ei)
                      (set! spos (fx+ spos 4)))))
                (if (not (and bounds-ok?
                              (%offsets-monotonic? csr-off vc ec)
                              (%offsets-monotonic? csc-off vc ec)))
                  #f
                  (make-micro-graphar-projection
                    (make-micro-graphar-vertex-index ents ent->id vc +GRAPHAR-VERTEX-CHUNK-SIZE+)
                    rel-id pred gen-id +GRAPHAR-EDGE-CHUNK-SIZE+
                    evec ec
                    csr-off csr-dst csr-rel csr-eidx
                    csc-off csc-src csc-rel csc-eidx
                    (make-micro-graphar-hot-columns
                      rk-col st-col au-col vs-col ve-col kt-col fl-col pb-col)
                    (make-micro-graphar-cold-column-group
                      cold-ph (make-atomic-fxbox 0) (make-atomic-fxbox 0))))))))))))

;; Selective Zero-Cold-Read Decoder (`Theorem CP-2a`):
;; Decodes ONLY the `[cold_off[v], cold_off[v+1])` payload slices for `selected-vids`,
;; decoding STRICTLY `0` bytes for every pruned or defeated vertex!
;; Returns `(values cells-alist decoded-count decoded-bytes)` or `(values #f 0 0)` fail-closed.
(def (micro-graphar-decode-cold-selective
       (cold-u8 : :u8vector)
       (vidx : micro-graphar-vertex-index)
       (selected-vids : :list))
  (if (not (%header-ok? cold-u8 +KONTGAR-KIND-COLD+))
    (values #f 0 0)
    (let* ((vc       (%get-u32 cold-u8 16))
           (body-tot (%get-u32 cold-u8 20))
           (hdr-off  (fx+ +KONTGAR-HEADER-BYTES+ (fx* (fx+ vc 1) 4)))
           (exp-len  (fx+ hdr-off body-tot)))
      (if (or (not (fx= vc (micro-graphar-vertex-index-vertex-count vidx)))
              (not (fx= (u8vector-length cold-u8) exp-len)))
        (values #f 0 0)
        (let ((offs (make-u32vector (fx+ vc 1) 0)))
          (do ((i 0 (fx+ i 1))) ((fx> i vc))
            (u32vector-set! offs i (%get-u32 cold-u8 (fx+ +KONTGAR-HEADER-BYTES+ (fx* i 4)))))
          (if (not (%offsets-monotonic? offs vc body-tot))
            (values #f 0 0)
            (let ((ents  (micro-graphar-vertex-index-entities-vec vidx))
                  (seen  (make-u8vector vc 0))
                  (out   '())
                  (cnt   0)
                  (bytes 0)
                  (ok?   #t))
              (for-each
                (lambda (vid)
                  (when (and ok? (fixnum? vid) (fx>= vid 0) (fx< vid vc)
                             (fx= (u8vector-ref seen vid) 0))
                    (u8vector-set! seen vid 1)
                    (let* ((lo  (fx+ hdr-off (u32vector-ref offs vid)))
                           (hi  (fx+ hdr-off (u32vector-ref offs (fx+ vid 1)))))
                      (let-values (((fid p1) (%read-lp-string cold-u8 lo hi)))
                        (let-values (((did p2) (if (string? fid) (%read-lp-string cold-u8 p1 hi) (values #f p1))))
                          (let-values (((dig p3) (if (string? did) (%read-lp-string cold-u8 p2 hi) (values #f p2))))
                            (let-values (((pay p4) (if (string? dig) (%read-lp-string cold-u8 p3 hi) (values #f p3))))
                              (if (and (string? pay) (fx= p4 hi))
                                (begin
                                  (set! out
                                    (cons (cons (vector-ref ents vid)
                                                (make-micro-graphar-cold-cell
                                                  (vector-ref ents vid) fid did dig pay))
                                          out))
                                  (set! cnt (fx+ cnt 1))
                                  (set! bytes (fx+ bytes (string-length pay))))
                                (set! ok? #f)))))))))
                selected-vids)
              (if ok?
                (values (reverse out) cnt bytes)
                (values #f 0 0)))))))))

(def (micro-graphar-decode-cold-all
       (cold-u8 : :u8vector)
       (vidx : micro-graphar-vertex-index))
  (let* ((vc   (micro-graphar-vertex-index-vertex-count vidx))
         (vids (let lp ((i 0) (acc '()))
                 (if (fx>= i vc) (reverse acc) (lp (fx+ i 1) (cons i acc))))))
    (micro-graphar-decode-cold-selective cold-u8 vidx vids)))

(.def MicroGraphArCodec.
  feature-name:                'law14-binary-columnar-micro-graphar-codec
  implementation-name:         'kontgar-v1-zero-cold-selective-column-codec
  magic:                       "KONTGAR1"
  version:                     1
  zero-cold-selective-decode?: #t
  encode-hot:                  micro-graphar-encode-hot-chunk
  encode-csr:                  micro-graphar-encode-csr-chunk
  encode-csc:                  micro-graphar-encode-csc-chunk
  encode-cold:                 micro-graphar-encode-cold-chunk
  decode-hot-csr-csc:          micro-graphar-decode-hot-csr-csc
  decode-cold-selective:       micro-graphar-decode-cold-selective
  decode-cold-all:             micro-graphar-decode-cold-all)
