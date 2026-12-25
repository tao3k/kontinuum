;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Generalized Staged `:std/encoding/json` Partial-Evaluation Wire Codec Engine
;;; (`std/codec/staged-json.ss`, ADR-0202 Wave-15).
;;;
;;; Zero raw JSON string literals in Scheme source (`RAW_JSON_STRINGS=0`):
;;;   - Declarative `:std/list/walist` schemas are compiled ONCE at load time
;;;     through Gerbil's standard `:std/encoding/json` (`json->u8vector`).
;;;   - Static byte slices are promoted to Gambit `still` immutable `u8vector`s.
;;;   - Request-time `staged-plan-encode-into!` / macro-specialized encoders splice
;;;     dynamic scalars (`str` with exact RFC-8259 UTF-8 escaping, `fx` unboxed
;;;     decimal, `bool` `true`/`false`) directly into a caller `still` scratch
;;;     buffer at `0 B/op` with fail-closed `-1` bounds checks.
;;;   - Implements Gerbil v0.19 native `interface StagedWireCodec` AND `{:json ...}`!
;;;
;;; Strictly ZERO C/FFI imports.

(declare (not safe) (block))

(import :std/sync/atomic
        :std/encoding/json
        :std/list/walist
        (only-in :clan/poo/object .def .@ .call)
        :tao3k/kontinuum/std/protocols/objects
        "types.ss")

(export
  make-still-wire-scratch-u8
  still-u8vector-copy
  (struct-out still-wire-ring)
  still-wire-ring-create
  still-wire-ring-try-borrow-slot!
  still-wire-ring-release-slot!
  still-wire-ring-active-borrows
  still-wire-ring-saturation-fallbacks
  still-wire-ring-dispatches
  still-wire-ring-overflows
  staged-slot-sentinel-str
  staged-slot-sentinel-fx
  staged-slot-sentinel-bool
  make-slot-sentinel-resolver
  compile-staged-json-plan
  compile-staged-sse-plan
  staged-write-raw-bytes!
  staged-write-json-escaped-str!
  staged-write-fixnum-decimal!
  staged-write-json-bool!
  staged-escaped-string-byte-len
  staged-fixnum-decimal-len
  staged-bool-byte-len
  staged-plan-encode-into!
  staged-plan-encode-u8
  StagedJsonCodecBase.)

;; -------------------------------------------------------------------------
;; 1. Immortal Gambit `still` Byte-Buffer Helpers & RFC-8259 Primitives
;; -------------------------------------------------------------------------

(def (make-still-wire-scratch-u8 (cap : :fixnum := 4096)) => :u8vector
  (##still-copy (make-u8vector (fxmax 256 cap) 0)))

(def (still-u8vector-copy (src : :u8vector) (start : :fixnum) (end : :fixnum)) => :u8vector
  (let ((slen (##u8vector-length src)))
    (when (or (##fx< start 0) (##fx< end start) (##fx> end slen))
      (error "still-u8vector-copy: slice out of range" start end slen))
    (let* ((len (##fx- end start))
           (out (make-u8vector len 0)))
      (when (##fx> len 0)
        (##subu8vector-move! src start end out 0))
      (##still-copy out))))

(def +hex-digits-u8+ (##still-copy (string->utf8 "0123456789abcdef")))
(def +json-true-u8+  (##still-copy (json->u8vector #t)))
(def +json-false-u8+ (##still-copy (json->u8vector #f)))
(def +sse-data-prefix-u8+ (##still-copy (string->utf8 "data: ")))
(def +sse-frame-sep-u8+   (##still-copy (string->utf8 "\n\n")))
(def +sse-done-trailer-u8+ (##still-copy (string->utf8 "data: [DONE]\n\n")))

(def (staged-write-raw-bytes! (dst : :u8vector) (pos : :fixnum) (cap : :fixnum)
                              (src : :u8vector)) => :fixnum
  (let ((n (##u8vector-length src))
        (dlen (##u8vector-length dst)))
    (if (or (##fx< pos 0) (##fx< cap 0) (##fx> cap dlen) (##fx> pos cap)
            (##fx> n (##fx- cap pos)))
      -1
      (begin
        (when (##fx> n 0)
          (##subu8vector-move! src 0 n dst pos))
        (##fx+ pos n)))))

(def (staged-bool-byte-len (b : :boolean)) => :fixnum
  (if b 4 5))

(def (staged-write-json-bool! (dst : :u8vector) (pos : :fixnum) (cap : :fixnum)
                              (b : :boolean)) => :fixnum
  (staged-write-raw-bytes! dst pos cap (if b +json-true-u8+ +json-false-u8+)))

(def (staged-fixnum-decimal-len (v : :fixnum)) => :fixnum
  (if (##fx< v 0)
    ;; Peel one digit first so `most-negative-fixnum` never wraps on negation.
    (let ((q (##fx- 0 (##fxquotient v 10))))
      (if (##fx= q 0)
        2
        (let lp ((x q) (d 2))
          (if (##fx< x 10)
            (##fx+ d 1)
            (lp (##fxquotient x 10) (##fx+ d 1))))))
    (let lp ((x v) (d 1))
      (if (##fx< x 10)
        d
        (lp (##fxquotient x 10) (##fx+ d 1))))))

(def (staged-write-fixnum-decimal! (dst : :u8vector) (pos : :fixnum) (cap : :fixnum)
                                   (v : :fixnum)) => :fixnum
  (let* ((dlen (staged-fixnum-decimal-len v))
         (blen (##u8vector-length dst)))
    (if (or (##fx< pos 0) (##fx< cap 0) (##fx> cap blen) (##fx> pos cap)
            (##fx> dlen (##fx- cap pos)))
      -1
      (let ((end (##fx+ pos dlen)))
        (if (##fx< v 0)
          (let ((q (##fx- 0 (##fxquotient v 10)))
                (r (##fx- 0 (##fxremainder v 10))))
            (##u8vector-set! dst pos 45)
            (##u8vector-set! dst (##fx- end 1) (##fx+ 48 r))
            (if (##fx= q 0)
              end
              (let lp ((x q) (idx (##fx- end 2)))
                (##u8vector-set! dst idx (##fx+ 48 (##fxremainder x 10)))
                (let ((nq (##fxquotient x 10)))
                  (if (##fx> nq 0)
                    (lp nq (##fx- idx 1))
                    end)))))
          (let lp ((x v) (idx (##fx- end 1)))
            (##u8vector-set! dst idx (##fx+ 48 (##fxremainder x 10)))
            (let ((q (##fxquotient x 10)))
              (if (##fx> q 0)
                (lp q (##fx- idx 1))
                end))))))))

(def (%codepoint-utf8-len (cp : :fixnum)) => :fixnum
  (cond
    ((##fx< cp #x80)    1)
    ((##fx< cp #x800)   2)
    ((##fx< cp #x10000) 3)
    (else               4)))

(def (staged-escaped-string-byte-len (s : :string)) => :fixnum
  (let ((n (##string-length s)))
    (let lp ((i 0) (acc 0))
      (if (##fx>= i n)
        acc
        (let ((cp (##char->integer (##string-ref s i))))
          (lp (##fx+ i 1)
              (##fx+ acc
                     (cond
                       ((or (##fx= cp 34) (##fx= cp 92) (##fx= cp 8) (##fx= cp 12)
                            (##fx= cp 10) (##fx= cp 13) (##fx= cp 9)) 2)
                       ((##fx< cp 32) 6)
                       (else (%codepoint-utf8-len cp))))))))))

(def (staged-write-json-escaped-str! (dst : :u8vector) (pos : :fixnum) (cap : :fixnum)
                                     (s : :string)) => :fixnum
  (let ((blen (##u8vector-length dst)))
    (if (or (##fx< pos 0) (##fx< cap 0) (##fx> cap blen) (##fx> pos cap))
      -1
      (let ((n (##string-length s)))
        (let lp ((i 0) (p pos))
          (if (##fx>= i n)
            p
            (let ((cp (##char->integer (##string-ref s i))))
              (cond
                ((and (##fx>= cp 32) (##fx< cp 128) (not (##fx= cp 34)) (not (##fx= cp 92)))
                 (if (##fx>= p cap) -1
                   (begin (##u8vector-set! dst p cp) (lp (##fx+ i 1) (##fx+ p 1)))))
                ((or (##fx= cp 34) (##fx= cp 92) (##fx= cp 8) (##fx= cp 12)
                     (##fx= cp 10) (##fx= cp 13) (##fx= cp 9))
                 (if (##fx> 2 (##fx- cap p)) -1
                   (begin
                     (##u8vector-set! dst p 92)
                     (##u8vector-set! dst (##fx+ p 1)
                       (cond ((##fx= cp 34) 34) ((##fx= cp 92) 92) ((##fx= cp 8) 98)
                             ((##fx= cp 12) 102) ((##fx= cp 10) 110) ((##fx= cp 13) 114) (else 116)))
                     (lp (##fx+ i 1) (##fx+ p 2)))))
                ((##fx< cp 32)
                 (if (##fx> 6 (##fx- cap p)) -1
                   (begin
                     (##u8vector-set! dst p 92)
                     (##u8vector-set! dst (##fx+ p 1) 117)
                     (##u8vector-set! dst (##fx+ p 2) 48)
                     (##u8vector-set! dst (##fx+ p 3) 48)
                     (##u8vector-set! dst (##fx+ p 4) (##u8vector-ref +hex-digits-u8+ (##fxand (##fxarithmetic-shift-right cp 4) 15)))
                     (##u8vector-set! dst (##fx+ p 5) (##u8vector-ref +hex-digits-u8+ (##fxand cp 15)))
                     (lp (##fx+ i 1) (##fx+ p 6)))))
                ((##fx< cp #x800)
                 (if (##fx> 2 (##fx- cap p)) -1
                   (begin
                     (##u8vector-set! dst p (##fxior #xC0 (##fxarithmetic-shift-right cp 6)))
                     (##u8vector-set! dst (##fx+ p 1) (##fxior #x80 (##fxand cp #x3F)))
                     (lp (##fx+ i 1) (##fx+ p 2)))))
                ((##fx< cp #x10000)
                 (if (##fx> 3 (##fx- cap p)) -1
                   (begin
                     (##u8vector-set! dst p (##fxior #xE0 (##fxarithmetic-shift-right cp 12)))
                     (##u8vector-set! dst (##fx+ p 1) (##fxior #x80 (##fxand (##fxarithmetic-shift-right cp 6) #x3F)))
                     (##u8vector-set! dst (##fx+ p 2) (##fxior #x80 (##fxand cp #x3F)))
                     (lp (##fx+ i 1) (##fx+ p 3)))))
                (else
                 (if (##fx> 4 (##fx- cap p)) -1
                   (begin
                     (##u8vector-set! dst p (##fxior #xF0 (##fxarithmetic-shift-right cp 18)))
                     (##u8vector-set! dst (##fx+ p 1) (##fxior #x80 (##fxand (##fxarithmetic-shift-right cp 12) #x3F)))
                     (##u8vector-set! dst (##fx+ p 2) (##fxior #x80 (##fxand (##fxarithmetic-shift-right cp 6) #x3F)))
                     (##u8vector-set! dst (##fx+ p 3) (##fxior #x80 (##fxand cp #x3F)))
                     (lp (##fx+ i 1) (##fx+ p 4)))))))))))))

;; -------------------------------------------------------------------------
;; 2. Load-Time Partial-Evaluation Compiler Over `:std/encoding/json`
;; -------------------------------------------------------------------------
;;
;; Unique sentinel generators per slot index (impossible to collide with JSON keys):
;;   - `str`  slot i -> `"__KONT_STG_S_<i>__"` (escaped cleanly inside JSON quotes)
;;   - `fx`   slot i -> `987654321000 + i`     (unquoted JSON integer token)
;;   - `bool` slot i -> `"__KONT_STG_B_<i>__"` (quoted string sentinel; compiler
;;                      strips surrounding JSON quotes so runtime splices `true`/`false`!)

(def (staged-slot-sentinel-str (idx : :fixnum)) => :string
  (string-append "__KONT_STG_S_" (number->string idx) "__"))

(def (staged-slot-sentinel-fx (idx : :fixnum)) => :fixnum
  (fx+ 987654321000 idx))

(def (staged-slot-sentinel-bool (idx : :fixnum)) => :string
  (string-append "__KONT_STG_B_" (number->string idx) "__"))

(def (%u8-find-subseq (hay : :u8vector) (needle : :u8vector) (start : :fixnum)) => :fixnum
  (let ((hn (u8vector-length hay))
        (nn (u8vector-length needle)))
    (let lp ((i start))
      (cond
        ((fx> (fx+ i nn) hn) -1)
        ((let eq-lp ((j 0))
           (cond
             ((fx>= j nn) #t)
             ((fx= (u8vector-ref hay (fx+ i j)) (u8vector-ref needle j))
              (eq-lp (fx+ j 1)))
             (else #f)))
         i)
        (else (lp (fx+ i 1)))))))

(def (%validate-slot-specs! slot-specs)
  (unless (list? slot-specs)
    (error "staged-json: slot-specs must be a list" slot-specs))
  (let lp ((xs slot-specs) (seen '()))
    (when (pair? xs)
      (let ((entry (car xs)))
        (unless (and (pair? entry) (symbol? (car entry)) (symbol? (cdr entry)))
          (error "staged-json: malformed slot-spec entry" entry))
        (when (memq (car entry) seen)
          (error "staged-json: duplicate slot-spec name" (car entry)))
        (slot-kind-symbol->code (cdr entry))
        (lp (cdr xs) (cons (car entry) seen))))))

;; Scan `raw-u8` for ALL occurrences of all slot sentinels in exact left-to-right byte order.
;; Supports repeated slots across multi-frame SSE templates!
(def (%compile-raw-u8-plan (codec-id : :symbol)
                           (format : :symbol)
                           (raw-u8 : :u8vector)
                           (slot-specs : :list))
  (unless (or (eq? format 'json) (eq? format 'sse))
    (error "staged-json: unsupported wire format" format))
  (%validate-slot-specs! slot-specs)
  (let* ((k-slots (length slot-specs))
         (needles
           (let lp ((xs slot-specs) (idx 0) (acc '()))
             (if (null? xs)
               (reverse acc)
               (let* ((spec (car xs))
                      (kind (slot-kind-symbol->code (cdr spec)))
                      (nd-u8
                        (cond
                          ((fx= kind +SLOT-KIND-STR+)
                           (string->utf8 (staged-slot-sentinel-str idx)))
                          ((fx= kind +SLOT-KIND-FX+)
                           (string->utf8 (number->string (staged-slot-sentinel-fx idx))))
                          (else
                           ;; Include JSON quotes emitted around sentinel string so splice writes bare true/false
                           (json->u8vector (staged-slot-sentinel-bool idx))))))
                 (lp (cdr xs) (fx+ idx 1) (cons (vector idx kind nd-u8) acc)))))))
    ;; Find next earliest occurrence across all slot needles from `cursor`
    (let scan ((cursor 0) (slices '()) (h-idxs '()) (h-kinds '()))
      (let find-best ((ns needles) (best-pos -1) (best-entry #f))
        (if (null? ns)
          (if (fx< best-pos 0)
            (let* ((tail      (still-u8vector-copy raw-u8 cursor (u8vector-length raw-u8)))
                   (all-s     (list->vector (reverse (cons tail slices))))
                   (n-holes   (length h-idxs))
                   (idx-vec   (make-s64vector n-holes 0))
                   (knd-vec   (make-s64vector n-holes 0))
                   (min-b     (let sum ((i 0) (acc 0))
                                (if (fx>= i (vector-length all-s))
                                  acc
                                  (sum (fx+ i 1) (fx+ acc (u8vector-length (vector-ref all-s i))))))))
              (let fill ((i 0) (is (reverse h-idxs)) (ks (reverse h-kinds)))
                (when (fx< i n-holes)
                  (s64vector-set! idx-vec i (car is))
                  (s64vector-set! knd-vec i (car ks))
                  (fill (fx+ i 1) (cdr is) (cdr ks))))
              (make-staged-json-plan
                codec-id format all-s idx-vec knd-vec
                (map car slot-specs)
                (map (lambda (p) (slot-kind-code->symbol (slot-kind-symbol->code (cdr p)))) slot-specs)
                min-b))
            (let* ((s-idx  (vector-ref best-entry 0))
                   (s-kind (vector-ref best-entry 1))
                   (nd-u8  (vector-ref best-entry 2))
                   (chunk  (still-u8vector-copy raw-u8 cursor best-pos)))
              (scan (fx+ best-pos (u8vector-length nd-u8))
                    (cons chunk slices)
                    (cons s-idx h-idxs)
                    (cons s-kind h-kinds))))
          (let* ((entry (car ns))
                 (pos   (%u8-find-subseq raw-u8 (vector-ref entry 2) cursor)))
            (if (and (fx>= pos 0) (or (fx< best-pos 0) (fx< pos best-pos)))
              (find-best (cdr ns) pos entry)
              (find-best (cdr ns) best-pos best-entry))))))))

(def (%u8vector-concat (chunks : :list)) => :u8vector
  (let* ((tot (let lp ((xs chunks) (acc 0))
                (if (null? xs) acc (lp (cdr xs) (fx+ acc (u8vector-length (car xs)))))))
         (out (make-u8vector tot 0)))
    (let cp ((xs chunks) (off 0))
      (if (null? xs)
        out
        (let* ((c (car xs))
               (n (u8vector-length c)))
          (when (fx> n 0) (##subu8vector-move! c 0 n out off))
          (cp (cdr xs) (fx+ off n)))))))

(def (compile-staged-json-plan (codec-id : :symbol)
                               (slot-specs : :list)
                               schema-walist)
  (%compile-raw-u8-plan codec-id 'json (json->u8vector schema-walist) slot-specs))

(def (compile-staged-sse-plan (codec-id : :symbol)
                              (slot-specs : :list)
                              (frame-walists : :list)
                              (include-done? : :boolean := #t))
  (let* ((parts
           (let lp ((fs frame-walists) (acc '()))
             (if (null? fs)
               (reverse (if include-done? (cons +sse-done-trailer-u8+ acc) acc))
               (lp (cdr fs)
                   (cons +sse-frame-sep-u8+
                         (cons (json->u8vector (car fs))
                               (cons +sse-data-prefix-u8+ acc)))))))
         (raw-u8 (%u8vector-concat parts)))
    (%compile-raw-u8-plan codec-id 'sse raw-u8 slot-specs)))

;; -------------------------------------------------------------------------
;; 3. Generic Runtime Splice (Zero-Alloc `into!` & Exact-Sized `u8`)
;; -------------------------------------------------------------------------

(def (staged-plan-encode-into! (plan : staged-json-plan)
                               (dst : :u8vector)
                               (off : :fixnum)
                               (vals : :vector)) => :fixnum
  (let* ((slices  (staged-json-plan-template-slices plan))
         (h-idxs  (staged-json-plan-hole-slot-idxs plan))
         (h-kinds (staged-json-plan-hole-slot-kinds plan))
         (n-holes (##s64vector-length h-idxs))
         (n-slots (length (staged-json-plan-slot-names plan)))
         (n-vals  (##vector-length vals))
         (cap     (##u8vector-length dst)))
    (if (or (##fx< off 0) (##fx> off cap) (##fx< n-vals n-slots))
      -1
      (let ((p0 (staged-write-raw-bytes! dst off cap (##vector-ref slices 0))))
        (if (##fx< p0 0)
          -1
          (let lp ((h 0) (p p0))
            (if (##fx>= h n-holes)
              (##fx- p off)
              (let* ((si (:- (##s64vector-ref h-idxs h) :fixnum))
                     (sk (:- (##s64vector-ref h-kinds h) :fixnum)))
                (if (or (##fx< si 0) (##fx>= si n-vals))
                  -1
                  (let* ((v  (##vector-ref vals si))
                         (p1 (cond
                               ((##fx= sk +SLOT-KIND-STR+)
                                (if (string? v) (staged-write-json-escaped-str! dst p cap v) -1))
                               ((##fx= sk +SLOT-KIND-FX+)
                                (if (fixnum? v) (staged-write-fixnum-decimal! dst p cap v) -1))
                               (else
                                (if (boolean? v) (staged-write-json-bool! dst p cap v) -1)))))
                    (if (##fx< p1 0)
                      -1
                      (let ((p2 (staged-write-raw-bytes! dst p1 cap (##vector-ref slices (##fx+ h 1)))))
                        (if (##fx< p2 0) -1 (lp (##fx+ h 1) p2))))))))))))))

(def (staged-plan-exact-byte-len (plan : staged-json-plan) (vals : :vector)) => :fixnum
  (let* ((h-idxs  (staged-json-plan-hole-slot-idxs plan))
         (h-kinds (staged-json-plan-hole-slot-kinds plan))
         (n-holes (##s64vector-length h-idxs))
         (n-slots (length (staged-json-plan-slot-names plan)))
         (n-vals  (##vector-length vals)))
    (when (##fx< n-vals n-slots)
      (error "staged-plan-exact-byte-len: insufficient slot values" n-vals n-slots))
    (let lp ((h 0) (acc (staged-json-plan-min-bytes plan)))
      (if (##fx>= h n-holes)
        acc
        (let* ((si (:- (##s64vector-ref h-idxs h) :fixnum))
               (sk (:- (##s64vector-ref h-kinds h) :fixnum))
               (v  (##vector-ref vals si)))
          (lp (##fx+ h 1)
              (##fx+ acc
                     (cond
                       ((##fx= sk +SLOT-KIND-STR+)
                        (unless (string? v) (error "staged-json: expected string for str slot" si v))
                        (staged-escaped-string-byte-len v))
                       ((##fx= sk +SLOT-KIND-FX+)
                        (unless (fixnum? v) (error "staged-json: expected fixnum for fx slot" si v))
                        (staged-fixnum-decimal-len v))
                       (else
                        (unless (boolean? v) (error "staged-json: expected boolean for bool slot" si v))
                        (staged-bool-byte-len v))))))))))

(def (staged-plan-encode-u8 (plan : staged-json-plan) (vals : :vector)) => :u8vector
  (let* ((len (staged-plan-exact-byte-len plan vals))
         (out (make-u8vector len 0)))
    (staged-plan-encode-into! plan out 0 vals)
    out))

;; -------------------------------------------------------------------------
;; 4. Gerbil v0.19 Native `StagedWireCodec` Interface + `:json` Implementations
;; -------------------------------------------------------------------------

(defmethod {encode-into staged-json-plan}
  (lambda (self dst off vals)
    (staged-plan-encode-into! self dst off vals)))

(defmethod {encode-u8 staged-json-plan}
  (lambda (self vals)
    (staged-plan-encode-u8 self vals)))

(defmethod {slot-count staged-json-plan}
  (lambda (self)
    (length (staged-json-plan-slot-names self))))

(defmethod {min-bytes staged-json-plan}
  (lambda (self)
    (staged-json-plan-min-bytes self)))

(defmethod {:json staged-json-plan}
  (lambda (self)
    (walist (list (cons "codec_id"    (symbol->string (staged-json-plan-codec-id self)))
                  (cons "format"      (symbol->string (staged-json-plan-format self)))
                  (cons "slot_count"  (length (staged-json-plan-slot-names self)))
                  (cons "hole_count"  (s64vector-length (staged-json-plan-hole-slot-idxs self)))
                  (cons "min_bytes"   (staged-json-plan-min-bytes self))))))

;; -------------------------------------------------------------------------
;; 5. Open-Recursive POO Base Prototype (`StagedJsonCodecBase.`)
;; -------------------------------------------------------------------------

(def (make-slot-sentinel-resolver (slot-specs : :list))
  (let ((tbl (make-hash-table-eq)))
    (let lp ((xs slot-specs) (idx 0))
      (when (pair? xs)
        (let* ((nm (caar xs))
               (kd (slot-kind-symbol->code (cdar xs)))
               (sv (cond
                     ((fx= kd +SLOT-KIND-STR+)  (staged-slot-sentinel-str idx))
                     ((fx= kd +SLOT-KIND-FX+)   (staged-slot-sentinel-fx idx))
                     (else                      (staged-slot-sentinel-bool idx)))))
          (hash-put! tbl nm sv)
          (lp (cdr xs) (fx+ idx 1)))))
    (lambda (slot-name)
      (let ((v (hash-get tbl slot-name)))
        (if v v (error "unknown staged-json slot reference" slot-name))))))

(.def (StagedJsonCodecBase. self [LoweredSnapshotMixin.])
  component-id: 'staged-json-codec-base
  codec-id: 'staged-json-codec-base
  wire-format: 'json
  slot-specs: '()
  include-sse-done?: #t
  .contract: StagedCodecContract
  .build-schema: (lambda (_slot) (walist '()))
  .lower: (lambda ()
            (.call self .validate)
            (let* ((specs    (.@ self slot-specs))
                   (resolver (make-slot-sentinel-resolver specs))
                   (schema   ((.@ self .build-schema) resolver))
                   (fmt      (.@ self wire-format))
                   (cid      (.@ self codec-id)))
              (if (eq? fmt 'sse)
                (compile-staged-sse-plan cid specs schema (.@ self include-sse-done?))
                (compile-staged-json-plan cid specs schema))))
  .to-wire-codec: (lambda ()
                    (StagedWireCodec (.call self .lowered)))
  .encode-into!: (lambda (dst off vals)
                   (staged-plan-encode-into! (.call self .lowered) dst off vals))
  .encode-u8: (lambda (vals)
                (staged-plan-encode-u8 (.call self .lowered) vals)))

;; -------------------------------------------------------------------------
;; 6. Lock-Free SRFI-230 Atomic Preallocated `still` `u8vector` Wire Ring
;; -------------------------------------------------------------------------
;;
;; Eliminates per-response heap `u8vector` allocation and H19 `gc=2` pauses by
;; cycling preallocated immortal Gambit `still` byte-buffer slots across Actor-Fanout
;; HTTP/TLS serving cores with a single lock-free `atomic-fxbox-fetch-add!`.

(def (%ring-next-pow-two (n : :fixnum)) => :fixnum
  (let lp ((p 2 :- :fixnum))
    (if (fx>= p n) p (lp (fxarithmetic-shift-left p 1)))))

(defstruct still-wire-ring
  ((slot-count               : :fixnum)
   (slot-mask                : :fixnum)
   (slot-bytes               : :fixnum)
   (slots                    : :vector)
   (slot-busy                : :vector)  ;; per-slot atomic-fxbox 0=free, 1=borrowed
   (cursor-box               : :t)
   (dispatches-box           : :t)
   (overflows-box            : :t)
   (active-borrows-box       : :t)
   (saturation-fallbacks-box : :t))
  final: #t)

(def (still-wire-ring-create (slot-count : :fixnum := 16)
                             (slot-bytes : :fixnum := 4096))
  (when (or (fx<= slot-count 0) (fx> slot-count 4096)
            (fx<= slot-bytes 0) (fx> slot-bytes 16777216))
    (error "still-wire-ring-create: invalid ring geometry" slot-count slot-bytes))
  (let* ((cap   (%ring-next-pow-two (fxmax 2 slot-count)))
         (msk   (fx- cap 1))
         (bytes (fxmax 256 slot-bytes))
         (vec   (make-vector cap #f))
         (busy  (make-vector cap #f)))
    (let lp ((i 0 :- :fixnum))
      (when (fx< i cap)
        (vector-set! vec i (##still-copy (make-u8vector bytes 0)))
        (vector-set! busy i (make-atomic-fxbox 0))
        (lp (fx+ i 1))))
    (make-still-wire-ring
      cap msk bytes vec busy
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0)
      (make-atomic-fxbox 0))))

;; Lock-free per-slot exclusive borrow (`0 -> 1` CAS, `0 B/op`, `0 GC`).
;; Scans up to `slot-count` slots starting at the atomic ticket; returns
;; `(values idx buf)` on win or `(values -1 #f)` on full ring saturation so callers
;; fall back to a private buffer instead of EVER clobbering an in-flight peer slot!
(def (still-wire-ring-try-borrow-slot! (ring : still-wire-ring))
  (let* ((cap    (still-wire-ring-slot-count ring))
         (msk    (still-wire-ring-slot-mask ring))
         (busy-v (still-wire-ring-slot-busy ring))
         (start  (atomic-fxbox-fetch-add!
                   (still-wire-ring-cursor-box ring) 1 (memory-order relaxed))))
    (let lp ((probe 0 :- :fixnum))
      (if (fx>= probe cap)
        (begin
          (atomic-fxbox-fetch-add!
            (still-wire-ring-saturation-fallbacks-box ring) 1 (memory-order relaxed))
          (values -1 #f))
        (let* ((idx (fxand (fx+ start probe) msk))
               (bx  (vector-ref busy-v idx)))
          (if (fx= (atomic-fxbox-compare-and-swap! bx 0 1 (memory-order acquire-release)) 0)
            (begin
              (atomic-fxbox-fetch-add!
                (still-wire-ring-active-borrows-box ring) 1 (memory-order acquire-release))
              (values idx (vector-ref (still-wire-ring-slots ring) idx)))
            (lp (fx+ probe 1))))))))

;; Release an exclusively borrowed slot (`1 -> 0` CAS). Idempotent on bad/double release.
(def (still-wire-ring-release-slot! (ring : still-wire-ring) (idx : :fixnum)) => :boolean
  (let ((cap (still-wire-ring-slot-count ring)))
    (if (or (fx< idx 0) (fx>= idx cap))
      #f
      (let ((bx (vector-ref (still-wire-ring-slot-busy ring) idx)))
        (if (fx= (atomic-fxbox-compare-and-swap! bx 1 0 (memory-order acquire-release)) 1)
          (begin
            (atomic-fxbox-fetch-add!
              (still-wire-ring-active-borrows-box ring) -1 (memory-order acquire-release))
            #t)
          #f)))))

(def (still-wire-ring-active-borrows (ring : still-wire-ring)) => :fixnum
  (atomic-fxbox-ref (still-wire-ring-active-borrows-box ring) (memory-order acquire)))

(def (still-wire-ring-saturation-fallbacks (ring : still-wire-ring)) => :fixnum
  (atomic-fxbox-ref (still-wire-ring-saturation-fallbacks-box ring) (memory-order acquire)))

(def (still-wire-ring-dispatches (ring : still-wire-ring)) => :fixnum
  (atomic-fxbox-ref (still-wire-ring-dispatches-box ring) (memory-order acquire)))

(def (still-wire-ring-overflows (ring : still-wire-ring)) => :fixnum
  (atomic-fxbox-ref (still-wire-ring-overflows-box ring) (memory-order acquire)))
